import Foundation
@preconcurrency import AVFoundation
import ObjCExceptionCatcher
@preconcurrency import CoreMedia
import CoreAudio
import os.log

public enum MicCaptureError: Error {
    case cannotCreateTargetFormat
    case cannotCreateFormatDescription(OSStatus)
    case engineStartFailed(Error)
    case deviceNotFound
    case cannotSetInputDevice(OSStatus)
    case invalidInputFormat
    case cannotCreateConverter
    /// AVAudioEngine refused the tap, typically because the input device
    /// changed format between reading it and installing the tap.
    case tapInstallFailed(String)
}

/// Captures microphone audio via AVAudioEngine and emits CMSampleBuffers
/// with PTS aligned to the host-time clock (same clock SCK uses for video).
///
/// SCK's `captureMicrophone` output is unreliable on macOS 15 — it delivers
/// a burst of samples then stops — so we use AVAudioEngine instead.
///
/// AVAudioEngine stops itself and invalidates its taps whenever the input
/// hardware is reconfigured — a default-device change, a sample-rate change,
/// or Bluetooth headphones flipping into HFP mode when a call starts. Joining
/// a Discord or Zoom call does all three, so the engine is rebuilt in response
/// to `AVAudioEngineConfigurationChange` and by a stall watchdog behind it.
public final class MicCapture: @unchecked Sendable {
    // @unchecked: mutable state is only touched inside `lock`; restart epochs retire engine work queued by an earlier run.
    /// A timeline discontinuity larger than this re-anchors the mic clock.
    /// Comfortably above per-buffer host-time jitter (buffers arrive every
    /// ~21ms), and far below the gap a device change produces.
    private static let resyncThresholdSeconds = 0.1

    /// Restart attempts for a single configuration change. A device that has
    /// just changed is often briefly unavailable, so the first try can fail.
    private static let maximumRestartAttempts = 5

    /// Consecutive watchdog rebuilds allowed without a single sample arriving
    /// in between. A device that starts cleanly and stays silent — an unplugged
    /// USB mic whose endpoint still enumerates — would otherwise be rebuilt on
    /// every watchdog tick for the rest of the capture session. The counter
    /// clears the moment real audio arrives, so an intermittent device still
    /// gets recovered indefinitely.
    private static let maximumStallRecoveries = 3

    private let engine = AVAudioEngine()
    private let processingQueue = DispatchQueue(label: "com.replaycap.microphone.processing", qos: .userInitiated)
    private let restartQueue = DispatchQueue(label: "com.replaycap.microphone.restart", qos: .userInitiated)
    private let lock = NSLock()
    private let logger = Logger(subsystem: "com.replaycap", category: "MicCapture")
    private var handler: ((CMSampleBuffer) -> Void)?
    private var timeline = MicrophoneTimeline(resyncThresholdSeconds: MicCapture.resyncThresholdSeconds)

    private var converter: AVAudioConverter?
    /// Device-rate Float32 format the tap buffers are folded into before
    /// conversion, or nil when the device format cannot be folded and the
    /// converter takes the tap buffers as they are.
    private var foldFormat: AVAudioFormat?
    private var outputFormat: AVAudioFormat?
    private var outputFormatDescription: CMAudioFormatDescription?
    private var isRunning = false
    private var captureGeneration = 0
    private var volume: Double = 1.0

    /// Holds a boosted microphone under full scale. Only `handleInput` runs
    /// it, on the serial processing queue; `stop` clears it under `lock`.
    private var limiter = PeakLimiter()

    /// The device the caller asked for, retained so a restart can re-bind it.
    private var requestedDeviceID: String?

    /// Fixed for the lifetime of a capture run. The downstream asset-writer
    /// input is created once per segment and cannot accept a source channel
    /// count that changes mid-stream, so a restart converts back to the count
    /// negotiated at the original start.
    private var pinnedChannelCount: AVAudioChannelCount?

    private var configurationObserver: NSObjectProtocol?

    /// When the last real sample was delivered. Never set by a restart — a
    /// rebuilt engine that delivers nothing must not look healthy.
    private var lastSampleUptime: TimeInterval?

    /// When the engine last came up, which is what gives a fresh or rebuilt
    /// engine its grace period before the watchdog judges it.
    private var engineReadyUptime: TimeInterval?

    private var stallRecoveryAttempts = 0
    private var hasReportedStallGiveUp = false
    private var isRestarting = false

    /// Invalidates in-flight restart retries. `stop` and `start` bump it so a
    /// retry queued against a previous run cannot tear down a later engine.
    private var restartEpoch = 0

    public init() {}

    public func setHandler(_ handler: @escaping (CMSampleBuffer) -> Void) {
        lock.lock()
        self.handler = handler
        lock.unlock()
    }

    /// Gain applied to the microphone: 1 leaves it as captured, less turns it
    /// down, more boosts it. Boosted peaks are limited rather than clipped.
    public func setVolume(_ volume: Double) {
        lock.lock()
        self.volume = volume
        lock.unlock()
    }

    /// Age of the most recently delivered sample, or nil if none has arrived
    /// since `start`.
    public func secondsSinceLastSample() -> TimeInterval? {
        lock.lock()
        defer { lock.unlock() }
        guard let lastSampleUptime else { return nil }
        return max(0, ProcessInfo.processInfo.systemUptime - lastSampleUptime)
    }

    /// True once the mic watchdog has exhausted its rebuild attempts without
    /// receiving any audio samples.
    public var isStalled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return hasReportedStallGiveUp
    }

    public func start(deviceID: String? = nil) throws {
        lock.lock()
        requestedDeviceID = deviceID
        pinnedChannelCount = nil
        // Retire any retry still queued against a previous run.
        restartEpoch += 1
        isRestarting = false
        stallRecoveryAttempts = 0
        hasReportedStallGiveUp = false
        lock.unlock()

        try configureAndStartEngine(deviceID: deviceID, isRestart: false)

        lock.lock()
        isRunning = true
        engineReadyUptime = ProcessInfo.processInfo.systemUptime
        lastSampleUptime = nil
        lock.unlock()

        installConfigurationChangeObserver()
    }

    public func stop() {
        AudioLevelMonitor.shared.resetMicrophone()
        removeConfigurationChangeObserver()

        lock.lock()
        let wasRunning = isRunning
        isRunning = false
        // Always retire in-flight retries, even on a stop that finds nothing
        // running: a failed restart may still have one queued.
        restartEpoch += 1
        isRestarting = false
        stallRecoveryAttempts = 0
        hasReportedStallGiveUp = false
        lock.unlock()
        guard wasRunning else { return }

        engine.inputNode.removeTap(onBus: 0)
        engine.stop()

        lock.lock()
        captureGeneration += 1
        timeline.reset()
        limiter.reset()
        lastSampleUptime = nil
        engineReadyUptime = nil
        requestedDeviceID = nil
        pinnedChannelCount = nil
        converter = nil
        foldFormat = nil
        outputFormat = nil
        outputFormatDescription = nil
        lock.unlock()
    }

    /// Rebuilds the engine if no sample has arrived for `timeout`. Called by
    /// the capture watchdog; a no-op when the mic is healthy or stopped.
    ///
    /// `isSessionActive` mirrors the video watchdog's gate: a locked screen or
    /// sleeping display is not evidence of a broken microphone, and rebuilding
    /// the engine there would churn for no benefit.
    @discardableResult
    public func restartIfStalled(timeout: TimeInterval, isSessionActive: Bool) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime

        lock.lock()
        let running = isRunning
        // A rebuilt engine is judged from when it came up; a working one from
        // its last real sample. Whichever is later is the freshest evidence
        // that the microphone is alive.
        let reference = max(lastSampleUptime ?? 0, engineReadyUptime ?? 0)
        let attempts = stallRecoveryAttempts
        let alreadyReported = hasReportedStallGiveUp
        lock.unlock()

        let decision = MicrophoneStallPolicy.decide(
            isRunning: running,
            isSessionActive: isSessionActive,
            now: now,
            referenceUptime: reference,
            timeout: timeout,
            recoveriesUsed: attempts,
            maximumRecoveries: Self.maximumStallRecoveries
        )

        switch decision {
        case .wait:
            return false
        case .giveUp:
            if !alreadyReported {
                lock.lock()
                hasReportedStallGiveUp = true
                lock.unlock()
                logger.error(
                    "Microphone still silent after \(Self.maximumStallRecoveries, privacy: .public) rebuilds; leaving it alone until the device or settings change"
                )
            }
            return false
        case .rebuild:
            break
        }

        // A configuration-change rebuild already in flight does its own
        // retrying, so it must not spend the watchdog's budget.
        guard scheduleRestart() else { return false }

        lock.lock()
        stallRecoveryAttempts += 1
        let attempt = stallRecoveryAttempts
        lock.unlock()

        logger.error(
            "Microphone delivered nothing for \(timeout, privacy: .public)s; rebuilding engine (recovery \(attempt, privacy: .public) of \(Self.maximumStallRecoveries, privacy: .public))"
        )
        return true
    }

    // MARK: - Engine lifecycle

    private func configureAndStartEngine(deviceID: String?, isRestart: Bool) throws {
        if let deviceID, !deviceID.isEmpty {
            try setInputDevice(uid: deviceID)
        }

        let input = engine.inputNode
        let inputFormat = input.inputFormat(forBus: 0)

        // A device caught mid-transition reports a zero-rate format. Starting on
        // it yields an engine that runs and never delivers a sample, so fail
        // loudly instead and let the caller surface it.
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw MicCaptureError.invalidInputFormat
        }

        lock.lock()
        let pinned = pinnedChannelCount
        lock.unlock()

        let channelCount = pinned ?? Self.outputChannelCount(forInputChannels: inputFormat.channelCount)
        guard let conversion = Self.makeConversion(inputFormat: inputFormat, outputChannels: channelCount) else {
            if let pinned {
                logger.error(
                    "Microphone cannot convert \(inputFormat.channelCount, privacy: .public)ch to pinned \(pinned, privacy: .public)ch"
                )
            }
            throw MicCaptureError.cannotCreateConverter
        }
        let target = conversion.output
        let newConverter = conversion.converter

        var asbd = target.streamDescription.pointee
        var formatDescription: CMAudioFormatDescription?
        let fmtStatus = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &formatDescription
        )
        guard fmtStatus == noErr, let formatDescription else {
            throw MicCaptureError.cannotCreateFormatDescription(fmtStatus)
        }

        lock.lock()
        converter = newConverter
        foldFormat = conversion.fold
        outputFormat = target
        outputFormatDescription = formatDescription
        if pinnedChannelCount == nil {
            pinnedChannelCount = target.channelCount
        }
        captureGeneration += 1
        let generation = captureGeneration
        lock.unlock()

        logger.info(
            "Microphone \(isRestart ? "restarted" : "started", privacy: .public) input=\(inputFormat.channelCount, privacy: .public)ch@\(Int(inputFormat.sampleRate), privacy: .public) output=\(target.channelCount, privacy: .public)ch@48000"
        )

        // installTap raises an Objective-C exception, which would abort the
        // app, when the device's format moves under it mid-change (a headset
        // connecting, a call starting, a virtual device appearing). As an
        // error it goes through the same retry-with-backoff as any restart.
        try Self.installTapCatchingExceptions(on: input, bufferSize: 1024, format: inputFormat) { [weak self] buffer, time in
            guard let self, let copiedBuffer = Self.copyPCMBuffer(buffer) else { return }
            self.processingQueue.async { [weak self] in
                guard let self, self.shouldProcessTapBuffer(generation: generation) else { return }
                self.handleInput(buffer: copiedBuffer, time: time)
            }
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw MicCaptureError.engineStartFailed(error)
        }
    }

    /// Mono stays mono; anything wider is mixed down to stereo. Every consumer
    /// downstream (the AAC writers, the memory budget, the save-time mixer)
    /// is built for at most two channels: a 4-input interface or a 16-channel
    /// loopback device passed through at full width crashed the clip writer
    /// and used several times the memory the audio buffers were sized for.
    static func outputChannelCount(forInputChannels channels: AVAudioChannelCount) -> AVAudioChannelCount {
        min(max(1, channels), 2)
    }

    struct Conversion {
        /// Device-rate format the tap buffer is folded into first, or nil to
        /// hand the tap buffer to the converter as it is.
        let fold: AVAudioFormat?
        let converter: AVAudioConverter
        /// 48 kHz interleaved Float32 at the output channel count.
        let output: AVAudioFormat
    }

    /// Builds the tap-to-output conversion. Channels are folded down by hand
    /// and the converter only changes sample rate: asked to change the
    /// channel count too, AVAudioConverter mixes only channels it can place in
    /// space (surround layouts) and leaves the numbered inputs an audio
    /// interface reports silent, or keeps just the first two.
    static func makeConversion(inputFormat: AVAudioFormat, outputChannels: AVAudioChannelCount) -> Conversion? {
        guard let output = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 48000,
            channels: outputChannels,
            interleaved: true
        ) else { return nil }

        if inputFormat.commonFormat == .pcmFormatFloat32 {
            // Skip the intermediate fold allocation when the input already has
            // the target channel count without a custom discrete layout (for
            // mono, interleaved and non-interleaved share identical layout).
            let alreadyMatchedLayout = inputFormat.channelCount == outputChannels
                && (outputChannels == 1 || (!inputFormat.isInterleaved && inputFormat.channelLayout == nil))
            if alreadyMatchedLayout,
               let converter = AVAudioConverter(from: inputFormat, to: output) {
                return Conversion(fold: nil, converter: converter, output: output)
            }
            if let fold = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: inputFormat.sampleRate,
                channels: outputChannels,
                interleaved: false
            ),
               let converter = AVAudioConverter(from: fold, to: output) {
                return Conversion(fold: fold, converter: converter, output: output)
            }
        }

        // Non-float devices are rare; their channels go through the converter.
        guard let converter = AVAudioConverter(from: inputFormat, to: output) else { return nil }
        converter.downmix = true
        return Conversion(fold: nil, converter: converter, output: output)
    }

    /// Folds a Float32 buffer (interleaved or not) to `format`'s channel
    /// count at the same rate:
    /// - mono is copied to every output, and a matching count is copied;
    /// - stereo into mono is averaged, as Apple's own mixdown does: a stereo
    ///   mic carries the same signal on both sides, and summing it would be
    ///   6 dB hot and clip;
    /// - wider inputs (audio interfaces) are added onto the outputs in turn at
    ///   full level. An interface usually carries one mic on one input with
    ///   the rest silent, and scaling by outputs/inputs buried that voice
    ///   (12 dB down on 8 inputs). Peaks are limited after the mic volume is
    ///   applied, in `handleInput`, not here.
    static func fold(_ buffer: AVAudioPCMBuffer, into format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let source = buffer.floatChannelData,
              let folded = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: max(buffer.frameLength, 1)),
              let destination = folded.floatChannelData else {
            return nil
        }
        let frames = Int(buffer.frameLength)
        let inputChannels = Int(buffer.format.channelCount)
        let outputChannels = Int(format.channelCount)
        guard inputChannels > 0, outputChannels > 0 else { return nil }
        folded.frameLength = buffer.frameLength

        let interleaved = buffer.format.isInterleaved
        let stride = buffer.stride
        func sample(_ channel: Int, _ frame: Int) -> Float {
            interleaved ? source[0][frame * stride + channel] : source[channel][frame * stride]
        }

        for channel in 0..<outputChannels {
            destination[channel].update(repeating: 0, count: frames)
        }
        if inputChannels == 2 && outputChannels == 1 {
            for frame in 0..<frames {
                destination[0][frame] = (sample(0, frame) + sample(1, frame)) * 0.5
            }
        } else if inputChannels <= outputChannels {
            for channel in 0..<outputChannels {
                let sourceChannel = min(channel, inputChannels - 1)
                for frame in 0..<frames {
                    destination[channel][frame] = sample(sourceChannel, frame)
                }
            }
        } else {
            for channel in 0..<inputChannels {
                let target = destination[channel % outputChannels]
                for frame in 0..<frames {
                    target[frame] += sample(channel, frame)
                }
            }
        }
        return folded
    }

    /// Tap buffer in, 48 kHz output out: fold, then convert.
    static func convert(
        _ buffer: AVAudioPCMBuffer,
        fold foldFormat: AVAudioFormat?,
        converter: AVAudioConverter,
        output outputFormat: AVAudioFormat
    ) -> AVAudioPCMBuffer? {
        var source = buffer
        if let foldFormat {
            guard let folded = fold(buffer, into: foldFormat) else { return nil }
            source = folded
        }

        // Fast path: when already 48 kHz Float32 with matching layout (the
        // common built-in 48 kHz mono mic), reuse the owned tap buffer copy
        // directly without an AVAudioConverter pass or extra allocation.
        if source.format.commonFormat == .pcmFormatFloat32,
           source.format.sampleRate == outputFormat.sampleRate,
           source.format.channelCount == outputFormat.channelCount,
           (source.format.channelCount == 1 || source.format.isInterleaved == outputFormat.isInterleaved) {
            return source
        }

        let ratio = outputFormat.sampleRate / source.format.sampleRate
        let outputCapacity = AVAudioFrameCount(Double(source.frameLength) * ratio + 512)
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: outputCapacity) else {
            return nil
        }

        let inputState = AudioConversionInputState()
        var conversionError: NSError?
        let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
            if inputState.didReturnInput {
                outStatus.pointee = .noDataNow
                return nil
            }
            inputState.didReturnInput = true
            outStatus.pointee = .haveData
            return source
        }
        guard status != .error, outputBuffer.frameLength > 0 else { return nil }
        return outputBuffer
    }

    static func installTapCatchingExceptions(
        on node: AVAudioNode,
        bufferSize: AVAudioFrameCount,
        format: AVAudioFormat,
        block: @escaping AVAudioNodeTapBlock
    ) throws {
        do {
            try RCObjCException.performCatching {
                node.installTap(onBus: 0, bufferSize: bufferSize, format: format, block: block)
            }
        } catch {
            throw MicCaptureError.tapInstallFailed(error.localizedDescription)
        }
    }

    private func teardownEngine() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        lock.lock()
        captureGeneration += 1
        lock.unlock()
    }

    // MARK: - Configuration change recovery

    private func installConfigurationChangeObserver() {
        removeConfigurationChangeObserver()
        let observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { [weak self] _ in
            self?.handleConfigurationChange()
        }
        lock.lock()
        configurationObserver = observer
        lock.unlock()
    }

    private func removeConfigurationChangeObserver() {
        lock.lock()
        let observer = configurationObserver
        configurationObserver = nil
        lock.unlock()
        guard let observer else { return }
        NotificationCenter.default.removeObserver(observer)
    }

    private func handleConfigurationChange() {
        logger.info("Audio engine configuration changed; rebuilding microphone capture")
        scheduleRestart()
    }

    /// Returns false when a rebuild is already in flight or the mic is stopped.
    @discardableResult
    private func scheduleRestart() -> Bool {
        lock.lock()
        guard isRunning, !isRestarting else {
            lock.unlock()
            return false
        }
        isRestarting = true
        let epoch = restartEpoch
        lock.unlock()

        restartQueue.async { [weak self] in
            self?.performRestart(attempt: 0, epoch: epoch)
        }
        return true
    }

    private func performRestart(attempt: Int, epoch: Int) {
        lock.lock()
        let running = isRunning
        let deviceID = requestedDeviceID
        let isCurrent = epoch == restartEpoch
        // Only the run that owns this epoch may clear the flag; a retired
        // retry must not unlatch a restart belonging to a later run.
        if !running || !isCurrent {
            if isCurrent {
                isRestarting = false
            }
            lock.unlock()
            return
        }
        lock.unlock()

        teardownEngine()

        do {
            try configureAndStartEngine(deviceID: deviceID, isRestart: true)
            lock.lock()
            // `stop` may have landed while the engine was being rebuilt; the
            // rebuilt engine has to come straight back down in that case.
            let superseded = !isRunning || epoch != restartEpoch
            if !superseded {
                // The rebuilt engine has not proved itself yet, so only the
                // grace clock moves — `lastSampleUptime` stays where it was
                // until real audio arrives.
                engineReadyUptime = ProcessInfo.processInfo.systemUptime
                isRestarting = false
            }
            lock.unlock()
            if superseded {
                teardownEngine()
            }
            return
        } catch {
            logger.error(
                "Microphone restart attempt \(attempt + 1, privacy: .public) failed: \(String(describing: error), privacy: .public)"
            )
        }

        let nextAttempt = attempt + 1
        guard nextAttempt < Self.maximumRestartAttempts else {
            logger.error("Microphone restart gave up after \(Self.maximumRestartAttempts, privacy: .public) attempts")
            lock.lock()
            if epoch == restartEpoch {
                isRestarting = false
            }
            lock.unlock()
            return
        }

        // The device is often still settling right after the change.
        let delay = min(0.5 * pow(2, Double(attempt)), 4)
        restartQueue.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.performRestart(attempt: nextAttempt, epoch: epoch)
        }
    }

    private func shouldProcessTapBuffer(generation: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return isRunning && captureGeneration == generation
    }

    private static func copyPCMBuffer(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else {
            return nil
        }
        copy.frameLength = buffer.frameLength

        let source = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        let destination = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        guard source.count == destination.count else { return nil }

        for index in source.indices {
            guard let sourceData = source[index].mData,
                  let destinationData = destination[index].mData else {
                continue
            }
            memcpy(destinationData, sourceData, Int(source[index].mDataByteSize))
            destination[index].mDataByteSize = source[index].mDataByteSize
        }

        return copy
    }

    private func setInputDevice(uid: String) throws {
        try AudioDeviceLookup.applyInputDevice(uid: uid, to: engine)
    }

    private func handleInput(buffer: AVAudioPCMBuffer, time: AVAudioTime) {
        lock.lock()
        let converter = self.converter
        let foldFormat = self.foldFormat
        let outputFormat = self.outputFormat
        lock.unlock()

        guard let converter, let outputFormat,
              let outputBuffer = Self.convert(buffer, fold: foldFormat, converter: converter, output: outputFormat) else {
            return
        }

        lock.lock()
        let currentVolume = volume
        var currentLimiter = limiter
        lock.unlock()

        Self.applyVolume(currentVolume, to: outputBuffer, limiter: &currentLimiter)

        lock.lock()
        limiter = currentLimiter
        lock.unlock()

        guard let sampleBuffer = makeSampleBuffer(from: outputBuffer, at: time) else { return }
        AudioLevelMonitor.shared.recordMicrophone(sampleBuffer)

        lock.lock()
        lastSampleUptime = ProcessInfo.processInfo.systemUptime
        // Real audio clears the watchdog's give-up budget, so an intermittent
        // device keeps earning recovery attempts for as long as it recovers.
        stallRecoveryAttempts = 0
        hasReportedStallGiveUp = false
        let h = handler
        lock.unlock()
        h?(sampleBuffer)
    }

    /// Scales an interleaved Float32 buffer by the mic volume and keeps it
    /// within full scale. Volume goes first: inputs folded at full level, or
    /// a mic boosted past 100%, can peak past full scale, and limiting before
    /// the volume slider would leave a turned-down mic squashed instead of
    /// simply quieter.
    static func applyVolume(_ volume: Double, to buffer: AVAudioPCMBuffer, limiter: inout PeakLimiter) {
        let channelCount = Int(buffer.format.channelCount)
        let sampleRate = buffer.format.sampleRate
        let abl = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        for audioBuffer in abl {
            guard let data = audioBuffer.mData else { continue }
            let floatCount = Int(audioBuffer.mDataByteSize) / MemoryLayout<Float>.size
            let samples = UnsafeMutableBufferPointer(
                start: data.assumingMemoryBound(to: Float.self),
                count: floatCount
            )
            limiter.process(
                samples,
                channelCount: channelCount,
                gain: Float(volume),
                sampleRate: sampleRate
            )
            // The limiter already holds everything under full scale; this
            // only catches a non-finite sample from a misbehaving device.
            for index in samples.indices where !(abs(samples[index]) <= 1) {
                samples[index] = samples[index].isNaN ? 0 : (samples[index] < 0 ? -1 : 1)
            }
        }
    }

    private func makeSampleBuffer(from pcmBuffer: AVAudioPCMBuffer, at audioTime: AVAudioTime) -> CMSampleBuffer? {
        lock.lock()
        let formatDescription = outputFormatDescription
        lock.unlock()
        guard let formatDescription else { return nil }
        guard audioTime.isHostTimeValid else { return nil }

        let sampleRate = pcmBuffer.format.sampleRate
        let frameCount = CMItemCount(pcmBuffer.frameLength)
        let hostPTS = CMClockMakeHostTimeFromSystemUnits(audioTime.hostTime)

        lock.lock()
        let stamp = timeline.stamp(
            hostTime: hostPTS,
            frameCount: Int64(frameCount),
            sampleRate: sampleRate
        )
        lock.unlock()

        if let drift = stamp.reanchoredBySeconds {
            logger.info("Microphone timeline re-anchored across a \(drift, privacy: .public)s discontinuity")
        }
        let pts = stamp.presentationTime

        let abl = UnsafeMutableAudioBufferListPointer(pcmBuffer.mutableAudioBufferList)
        guard abl.count == 1, let dataPtr = abl[0].mData else { return nil }
        let totalBytes = Int(abl[0].mDataByteSize)

        var blockBuffer: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: totalBytes,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: totalBytes,
            flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr, let blockBuffer else { return nil }

        status = CMBlockBufferReplaceDataBytes(
            with: dataPtr,
            blockBuffer: blockBuffer,
            offsetIntoDestination: 0,
            dataLength: totalBytes
        )
        guard status == noErr else { return nil }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(sampleRate)),
            presentationTimeStamp: pts,
            decodeTimeStamp: .invalid
        )

        var sampleBuffer: CMSampleBuffer?
        status = CMSampleBufferCreate(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: formatDescription,
            sampleCount: frameCount,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &sampleBuffer
        )
        guard status == noErr else { return nil }
        return sampleBuffer
    }
}

private final class AudioConversionInputState: @unchecked Sendable {
    // @unchecked: only used inside one synchronous AVAudioConverter.convert call.
    var didReturnInput = false
}
