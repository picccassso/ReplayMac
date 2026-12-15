import Foundation
@preconcurrency import AVFoundation
@preconcurrency import CoreMedia
import CoreVideo
import CryptoKit
import VideoToolbox
import os.log

private let transcodeLogger = Logger(subsystem: "com.replaycap", category: "CompanionMediaTranscoder")

/// Inspection summary for deciding whether a clip needs a companion-compatible
/// 1080p SDR H.264 proxy before streaming to Android / Fire OS devices.
struct CompanionMediaProfile: Equatable, Sendable {
    let width: Int
    let height: Int
    let codecType: FourCharCode
    let isHDR: Bool
    let isFullRange: Bool
    let nominalFrameRate: Double

    static let maxLongEdge = 1920
    static let maxShortEdge = 1080
    static let maxFrameRate: Double = 60

    init(
        width: Int,
        height: Int,
        codecType: FourCharCode,
        isHDR: Bool,
        isFullRange: Bool,
        nominalFrameRate: Double = 30
    ) {
        self.width = width
        self.height = height
        self.codecType = codecType
        self.isHDR = isHDR
        self.isFullRange = isFullRange
        self.nominalFrameRate = nominalFrameRate
    }

    var needsTranscode: Bool {
        if codecType != kCMVideoCodecType_H264 {
            return true
        }
        if isHDR || isFullRange {
            return true
        }
        if nominalFrameRate.isFinite && nominalFrameRate > Self.maxFrameRate + 0.5 {
            return true
        }
        let longEdge = max(width, height)
        let shortEdge = min(width, height)
        return longEdge > Self.maxLongEdge || shortEdge > Self.maxShortEdge
    }

    var targetDimensions: (width: Int, height: Int) {
        Self.scaledDimensions(width: width, height: height)
    }

    /// Fits `(width, height)` inside 1920×1080 (or 1080×1920 for portrait)
    /// without upscaling, rounding both dimensions to even integers >= 2.
    static func scaledDimensions(
        width: Int,
        height: Int,
        maxLongEdge: Int = maxLongEdge,
        maxShortEdge: Int = maxShortEdge
    ) -> (width: Int, height: Int) {
        guard width > 0, height > 0 else { return (1280, 720) }
        let isLandscape = width >= height
        let maxW = Double(isLandscape ? maxLongEdge : maxShortEdge)
        let maxH = Double(isLandscape ? maxShortEdge : maxLongEdge)
        let scale = min(1.0, min(maxW / Double(width), maxH / Double(height)))
        let scaledW = max(2, (Int((Double(width) * scale).rounded()) / 2) * 2)
        let scaledH = max(2, (Int((Double(height) * scale).rounded()) / 2) * 2)
        return (scaledW, scaledH)
    }
}

/// Prepares and caches 1080p SDR H.264 (High@L4.1 for ≤30 fps, High@L4.2 for
/// >30–60 fps, BT.709 Video Range) proxies for clips that exceed common
/// mobile/tablet hardware decoder limits (e.g., 1440p/4K HEVC Level 5.0+,
/// 120 fps captures, 10-bit HDR, or Full-Range video).
///
/// Clips that are already H.264 SDR Video-Range ≤ 1080p60 are returned directly
/// without transcoding. Unreadable or non-video files also fall back to the
/// original URL so tests and edge cases degrade gracefully.
actor CompanionMediaTranscoder {
    private static let cacheVersion = "h264_1080p_sdr_v2"
    private static let maxCachedFiles = 20
    private static let targetBitrate = 8_000_000
    private static let maxOutputFrameRate = 60
    /// Minimum spacing between kept video frames when capping bursts above 60 fps.
    /// Leaves 2 ms of jitter headroom below 1/60 s (16.67 ms) so native 60 fps clips
    /// are not decimated while 120 fps captures (8.33 ms) cleanly halve to 60 fps.
    private static let minVideoFrameInterval: Double = (1.0 / Double(maxOutputFrameRate)) - 0.002

    /// H.264 Level 4.1 caps 1080p at ~30.1 fps (245,760 MB/s), causing VideoToolbox
    /// to reject >30 fps 1080p encodes with kVTParameterErr (-12902). Use Level 4.2
    /// (522,240 MB/s, up to 1080p64) whenever expected frame rate exceeds 30 fps.
    static func h264ProfileLevel(forFrameRate frameRate: Int) -> String {
        frameRate > 30
            ? (kVTProfileLevel_H264_High_4_2 as String)
            : AVVideoProfileLevelH264High41
    }

    private let cacheDirectory: URL
    private var inFlight: [String: Task<URL, Never>] = [:]

    init(cacheDirectory: URL? = nil) {
        if let cacheDirectory {
            self.cacheDirectory = cacheDirectory
        } else {
            self.cacheDirectory = FileManager.default.temporaryDirectory
                .appendingPathComponent("ReplayMacCompanionMediaCache", isDirectory: true)
        }
    }

    /// Returns a URL safe to stream to mobile/tablet companion clients.
    /// Falls back to `sourceURL` if the clip is already compatible or if
    /// inspection/transcoding fails.
    func prepareCompatibleMedia(for sourceURL: URL) async -> URL {
        guard let profile = await Self.inspectVideoProfile(of: sourceURL) else {
            return sourceURL
        }
        guard profile.needsTranscode else {
            return sourceURL
        }

        let cacheKey = Self.cacheKey(for: sourceURL)
        let cachedURL = cacheDirectory.appendingPathComponent("\(cacheKey).mp4")
        if FileManager.default.fileExists(atPath: cachedURL.path) {
            return cachedURL
        }

        if let existing = inFlight[cacheKey] {
            return await existing.value
        }

        let targetSize = profile.targetDimensions
        let cacheDir = self.cacheDirectory
        let task = Task<URL, Never> {
            do {
                try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
                let tmpURL = cacheDir.appendingPathComponent("\(cacheKey)-\(UUID().uuidString).tmp.mp4")
                defer { try? FileManager.default.removeItem(at: tmpURL) }

                let startedAt = Date()
                try await Self.transcodeToCompatibleH264(
                    sourceURL: sourceURL,
                    outputURL: tmpURL,
                    targetWidth: targetSize.width,
                    targetHeight: targetSize.height
                )

                if FileManager.default.fileExists(atPath: cachedURL.path) {
                    try? FileManager.default.removeItem(at: cachedURL)
                }
                try FileManager.default.moveItem(at: tmpURL, to: cachedURL)
                Self.pruneCache(in: cacheDir, maxFiles: Self.maxCachedFiles)

                let elapsed = Date().timeIntervalSince(startedAt)
                transcodeLogger.info(
                    "Prepared companion H.264 proxy for \(sourceURL.lastPathComponent, privacy: .public) (\(profile.width)x\(profile.height) -> \(targetSize.width)x\(targetSize.height)) in \(String(format: "%.2f", elapsed), privacy: .public)s"
                )
                return cachedURL
            } catch {
                transcodeLogger.error(
                    "Companion compatibility transcode failed for \(sourceURL.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public); falling back to original"
                )
                return sourceURL
            }
        }

        inFlight[cacheKey] = task
        let result = await task.value
        inFlight[cacheKey] = nil
        return result
    }

    func clearCache() {
        inFlight.values.forEach { $0.cancel() }
        inFlight.removeAll()
        try? FileManager.default.removeItem(at: cacheDirectory)
    }

    // MARK: - Inspection

    static func inspectVideoProfile(of url: URL) async -> CompanionMediaProfile? {
        let asset = AVURLAsset(url: url)
        guard let videoTracks = try? await asset.loadTracks(withMediaType: .video),
              let videoTrack = videoTracks.first else {
            return nil
        }
        guard let naturalSize = try? await videoTrack.load(.naturalSize),
              let transform = try? await videoTrack.load(.preferredTransform),
              let formatDescriptions = try? await videoTrack.load(.formatDescriptions),
              let desc = formatDescriptions.first else {
            return nil
        }

        let transformed = naturalSize.applying(transform)
        let width = Int(abs(transformed.width).rounded())
        let height = Int(abs(transformed.height).rounded())
        let codecType = CMFormatDescriptionGetMediaSubType(desc)
        let characteristics = (try? await videoTrack.load(.mediaCharacteristics)) ?? []
        let isHDR = characteristics.contains(.containsHDRVideo)
        let isFullRange = (CMFormatDescriptionGetExtension(
            desc,
            extensionKey: kCMFormatDescriptionExtension_FullRangeVideo
        ) as? Bool) ?? false
        let nominalFrameRate = Double((try? await videoTrack.load(.nominalFrameRate)) ?? 0)

        return CompanionMediaProfile(
            width: width,
            height: height,
            codecType: codecType,
            isHDR: isHDR,
            isFullRange: isFullRange,
            nominalFrameRate: nominalFrameRate
        )
    }

    // MARK: - Transcode

    private enum TranscodeError: LocalizedError {
        case noVideoTrack
        case cannotAddReaderOutput(String)
        case cannotAddWriterInput(String)
        case cannotStartReading(Error?)
        case cannotStartWriting(Error?)
        case appendFailed(String, Error?)
        case finishFailed(Error?)

        var errorDescription: String? {
            switch self {
            case .noVideoTrack: return "No video track in clip."
            case .cannotAddReaderOutput(let label): return "Cannot add reader output for \(label)."
            case .cannotAddWriterInput(let label): return "Cannot add writer input for \(label)."
            case .cannotStartReading(let err): return "Cannot start reading: \(Self.describe(err))"
            case .cannotStartWriting(let err): return "Cannot start writing: \(Self.describe(err))"
            case .appendFailed(let label, let err): return "Append failed for \(label): \(Self.describe(err))"
            case .finishFailed(let err): return "Finish writing failed: \(Self.describe(err))"
            }
        }

        private static func describe(_ error: Error?) -> String {
            guard let error else { return "unknown" }
            let nsError = error as NSError
            var parts = ["\(nsError.localizedDescription) [\(nsError.domain):\(nsError.code)]"]
            if let reason = nsError.localizedFailureReason, !reason.isEmpty {
                parts.append(reason)
            }
            if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
                parts.append("underlying=\(underlying.domain):\(underlying.code)")
            }
            return parts.joined(separator: " | ")
        }
    }

    private struct Pipe: @unchecked Sendable {
        let label: String
        let output: AVAssetReaderOutput
        let input: AVAssetWriterInput
        let minFrameInterval: Double?
    }

    private final class WriterBox: @unchecked Sendable {
        let writer: AVAssetWriter
        init(_ writer: AVAssetWriter) { self.writer = writer }
    }

    private static func transcodeToCompatibleH264(
        sourceURL: URL,
        outputURL: URL,
        targetWidth: Int,
        targetHeight: Int
    ) async throws {
        let asset = AVURLAsset(url: sourceURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let videoTrack = videoTracks.first else {
            throw TranscodeError.noVideoTrack
        }
        let audioTracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        let preferredTransform = (try? await videoTrack.load(.preferredTransform)) ?? .identity
        let nominalFrameRate = (try? await videoTrack.load(.nominalFrameRate)) ?? 30
        let frameRate = nominalFrameRate.isFinite && nominalFrameRate > 0
            ? min(Self.maxOutputFrameRate, max(1, Int(nominalFrameRate.rounded())))
            : 30
        let profileLevel = Self.h264ProfileLevel(forFrameRate: frameRate)

        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true

        // Decode into 8-bit SDR BT.709 Video Range (converts both 10-bit HDR
        // and 8-bit Full Range into universally decodable 8-bit Video Range).
        let readerVideoSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ]
        let videoOutput = AVAssetReaderTrackOutput(
            track: videoTrack,
            outputSettings: readerVideoSettings
        )
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else {
            throw TranscodeError.cannotAddReaderOutput("video")
        }
        reader.add(videoOutput)

        var compressionProperties: [String: Any] = [
            AVVideoAverageBitRateKey: targetBitrate,
            AVVideoProfileLevelKey: profileLevel,
            AVVideoAllowFrameReorderingKey: false,
            AVVideoExpectedSourceFrameRateKey: frameRate,
            AVVideoMaxKeyFrameIntervalKey: frameRate * 2,
            kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality as String: true
        ]
        let colorProperties: [String: Any] = [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
        ]

        // If the source track carries a rotation transform, keep the encoded
        // dimensions in pre-transform orientation and preserve `transform` on
        // the writer input so AVAssetWriter scales cleanly without stretching.
        let naturalSize = (try? await videoTrack.load(.naturalSize)) ?? CGSize(width: targetWidth, height: targetHeight)
        let rotated90 = abs(preferredTransform.b) > 0.5 && abs(preferredTransform.c) > 0.5
        let encodeWidth = rotated90 ? targetHeight : targetWidth
        let encodeHeight = rotated90 ? targetWidth : targetHeight
        let finalEncodeWidth = encodeWidth > 0 ? encodeWidth : max(2, (Int(naturalSize.width) / 2) * 2)
        let finalEncodeHeight = encodeHeight > 0 ? encodeHeight : max(2, (Int(naturalSize.height) / 2) * 2)

        var writerVideoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: finalEncodeWidth,
            AVVideoHeightKey: finalEncodeHeight,
            AVVideoScalingModeKey: AVVideoScalingModeResizeAspectFill,
            AVVideoCompressionPropertiesKey: compressionProperties,
            AVVideoColorPropertiesKey: colorProperties
        ]
        if !writer.canApply(outputSettings: writerVideoSettings, forMediaType: .video) {
            compressionProperties.removeValue(
                forKey: kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality as String
            )
            writerVideoSettings[AVVideoCompressionPropertiesKey] = compressionProperties
            guard writer.canApply(outputSettings: writerVideoSettings, forMediaType: .video) else {
                throw TranscodeError.cannotAddWriterInput("video")
            }
        }

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: writerVideoSettings)
        videoInput.expectsMediaDataInRealTime = false
        videoInput.transform = preferredTransform
        guard writer.canAdd(videoInput) else {
            throw TranscodeError.cannotAddWriterInput("video")
        }
        writer.add(videoInput)

        var pipes = [
            Pipe(
                label: "video",
                output: videoOutput,
                input: videoInput,
                minFrameInterval: Self.minVideoFrameInterval
            )
        ]
        for (index, audioTrack) in audioTracks.enumerated() {
            let label = "audio-\(index)"
            let (audioOutput, audioInput) = await makeAudioPipe(for: audioTrack, reader: reader, writer: writer)
            guard reader.canAdd(audioOutput) else {
                throw TranscodeError.cannotAddReaderOutput(label)
            }
            reader.add(audioOutput)
            guard writer.canAdd(audioInput) else {
                throw TranscodeError.cannotAddWriterInput(label)
            }
            writer.add(audioInput)
            pipes.append(Pipe(label: label, output: audioOutput, input: audioInput, minFrameInterval: nil))
        }

        guard reader.startReading() else {
            throw TranscodeError.cannotStartReading(reader.error)
        }
        guard writer.startWriting() else {
            reader.cancelReading()
            throw TranscodeError.cannotStartWriting(writer.error)
        }
        writer.startSession(atSourceTime: .zero)

        let writerBox = WriterBox(writer)
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                for pipe in pipes {
                    group.addTask {
                        try await drain(pipe, writerBox: writerBox)
                    }
                }
                try await group.waitForAll()
            }
        } catch {
            reader.cancelReading()
            writer.cancelWriting()
            throw error
        }

        if reader.status == .failed {
            writer.cancelWriting()
            throw TranscodeError.cannotStartReading(reader.error)
        }
        if reader.status == .cancelled {
            writer.cancelWriting()
            throw CancellationError()
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            writerBox.writer.finishWriting {
                if writerBox.writer.status == .completed {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: TranscodeError.finishFailed(writerBox.writer.error))
                }
            }
        }
    }

    private static func makeAudioPipe(
        for track: AVAssetTrack,
        reader: AVAssetReader,
        writer: AVAssetWriter
    ) async -> (AVAssetReaderTrackOutput, AVAssetWriterInput) {
        let formatDescriptions = (try? await track.load(.formatDescriptions)) ?? []
        if formatDescriptions.count == 1,
           CMFormatDescriptionGetMediaSubType(formatDescriptions[0]) == kAudioFormatMPEG4AAC {
            let passthroughOutput = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            passthroughOutput.alwaysCopiesSampleData = false
            let passthroughInput = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: nil,
                sourceFormatHint: formatDescriptions[0]
            )
            passthroughInput.expectsMediaDataInRealTime = false
            if reader.canAdd(passthroughOutput), writer.canAdd(passthroughInput) {
                return (passthroughOutput, passthroughInput)
            }
        }

        let pcmSettings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let aacSettings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 192_000
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: pcmSettings)
        output.alwaysCopiesSampleData = false
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: aacSettings)
        input.expectsMediaDataInRealTime = false
        return (output, input)
    }

    private static func drain(_ pipe: Pipe, writerBox: WriterBox) async throws {
        let queue = DispatchQueue(label: "com.replaycap.companion.transcode.\(pipe.label)", qos: .userInitiated)
        let state = DrainState()

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            pipe.input.requestMediaDataWhenReady(on: queue) {
                while !state.isFinished && pipe.input.isReadyForMoreMediaData {
                    if writerBox.writer.status == .failed {
                        if state.markFinished() {
                            pipe.input.markAsFinished()
                            continuation.resume(throwing: TranscodeError.appendFailed(pipe.label, writerBox.writer.error))
                        }
                        return
                    }
                    if writerBox.writer.status == .cancelled {
                        if state.markFinished() {
                            pipe.input.markAsFinished()
                            continuation.resume(throwing: CancellationError())
                        }
                        return
                    }
                    guard let sampleBuffer = pipe.output.copyNextSampleBuffer() else {
                        if state.markFinished() {
                            pipe.input.markAsFinished()
                            continuation.resume()
                        }
                        return
                    }
                    if let minInterval = pipe.minFrameInterval {
                        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                        if pts.isNumeric {
                            let seconds = pts.seconds
                            if let lastPTS = state.lastKeptPTS, (seconds - lastPTS) < minInterval {
                                continue
                            }
                            state.lastKeptPTS = seconds
                        }
                    }
                    if !pipe.input.append(sampleBuffer) {
                        if state.markFinished() {
                            pipe.input.markAsFinished()
                            continuation.resume(throwing: TranscodeError.appendFailed(pipe.label, writerBox.writer.error))
                        }
                        return
                    }
                }
            }
        }
    }

    private final class DrainState: @unchecked Sendable {
        private let lock = NSLock()
        private var _isFinished = false
        var lastKeptPTS: Double?

        var isFinished: Bool {
            lock.lock()
            defer { lock.unlock() }
            return _isFinished
        }

        func markFinished() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if _isFinished { return false }
            _isFinished = true
            return true
        }
    }

    // MARK: - Cache Helpers

    private static func cacheKey(for url: URL) -> String {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let raw = "\(cacheVersion)|\(url.standardizedFileURL.path)|\(size)|\(mtime)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func pruneCache(in directory: URL, maxFiles: Int) {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        let mp4s = urls.filter { $0.pathExtension == "mp4" && !$0.lastPathComponent.contains(".tmp.") }
        guard mp4s.count > maxFiles else { return }

        let sorted = mp4s.sorted { lhs, rhs in
            let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return lDate > rDate
        }
        for stale in sorted.dropFirst(maxFiles) {
            try? FileManager.default.removeItem(at: stale)
        }
    }
}
