import Accelerate
import Foundation
import Testing
import XCTest
@preconcurrency import AVFoundation
@preconcurrency import CoreMedia
@preconcurrency import CoreVideo
@testable import Audio
@testable import Encode
@testable import RingBuffer
@testable import Save
@testable import UI

/// End-to-end audio/video sync checks.
///
/// Each scenario drives the real encoder, ring buffers, system audio capture
/// and clip saver on a simulated host clock, with markers placed at the same
/// instant in both tracks: a white video frame and a loud audio click. The
/// saved file is decoded and every click must land on its flash. Faults that
/// once broke sync (still screens, encoder drops, audio dropouts, paused
/// capture, short buffers) are injected one scenario at a time, so a new
/// timing bug anywhere in the pipeline shows up here as markers drifting
/// apart, silence where there should be sound, or a clip of the wrong length.
@Suite("AVSyncHarnessTests")
struct AVSyncHarnessTests {
    @Test func testSteadyMotionStaysInSync() async throws {
        var scenario = AVSyncHarness.Scenario(duration: 16, saveAt: 16, replaySeconds: 10)
        scenario.markers = [8, 11, 14]
        try await AVSyncHarness.run(scenario)
    }

    /// No frames at all while the screen is still: the encoder's repeats keep
    /// the buffer on the clock, so the clip still ends at the save.
    @Test func testStillScreenStaysInSync() async throws {
        var scenario = AVSyncHarness.Scenario(duration: 18, saveAt: 18, replaySeconds: 10)
        scenario.stillRanges = [10...18]
        scenario.markers = [8.5, 9.5]
        try await AVSyncHarness.run(scenario)
    }

    /// A real-time encoder drops frames under load. Each drop used to shift
    /// every later frame one frame earlier (issue #16).
    @Test func testEncoderDropsStayInSync() async throws {
        var scenario = AVSyncHarness.Scenario(duration: 18, saveAt: 18, replaySeconds: 10)
        scenario.dropsFrame = { index in index % 5 == 1 || index % 5 == 3 }
        scenario.markers = [10, 13, 16]
        try await AVSyncHarness.run(scenario)
    }

    /// System audio stalls for longer than capture papers over with silence.
    @Test func testSystemAudioDropoutStaysInSyncWhenMerged() async throws {
        var scenario = AVSyncHarness.Scenario(duration: 22, saveAt: 22, replaySeconds: 16)
        scenario.systemAudioDropouts = [9...17]
        scenario.microphone = true
        scenario.markers = [7.5, 18.5, 20.5]
        try await AVSyncHarness.run(scenario)
    }

    @Test func testSystemAudioDropoutStaysInSyncInSeparateTracks() async throws {
        var scenario = AVSyncHarness.Scenario(duration: 22, saveAt: 22, replaySeconds: 16)
        scenario.systemAudioDropouts = [9...17]
        scenario.microphone = true
        scenario.mergeAudioTracks = false
        scenario.markers = [7.5, 18.5, 20.5]
        try await AVSyncHarness.run(scenario)
    }

    /// The buffer holds less than the requested window: save what there is.
    @Test func testShortBufferStaysInSync() async throws {
        var scenario = AVSyncHarness.Scenario(duration: 6, saveAt: 6, replaySeconds: 15)
        scenario.markers = [2, 4]
        scenario.expectedLength = 6
        try await AVSyncHarness.run(scenario)
    }

    /// Capture paused (no frames, no repeats, no audio) well before the save:
    /// the clip falls back to the last footage recorded.
    @Test func testSaveAfterCapturePausedUsesLastFootage() async throws {
        var scenario = AVSyncHarness.Scenario(duration: 14, saveAt: 34, replaySeconds: 10)
        scenario.markers = [7, 11]
        scenario.expectedAnchoredToClock = false
        try await AVSyncHarness.run(scenario)
    }

    @Test func testSaveWindowEndsAtTheClockWhileCaptureIsLive() {
        let now = CMTime(value: 100_000, timescale: 1_000)
        let live = ClipSaver.saveWindow(now: now, newestVideoEnd: CMTime(value: 99_700, timescale: 1_000), lastSeconds: 30)
        #expect(live.anchoredToClock)
        #expect(abs(live.end.seconds - 100) <= 0.0001)
        #expect(abs(live.start.seconds - 70) <= 0.0001)

        let stale = ClipSaver.saveWindow(now: now, newestVideoEnd: CMTime(value: 90_000, timescale: 1_000), lastSeconds: 30)
        #expect(!stale.anchoredToClock)
        #expect(abs(stale.end.seconds - 90) <= 0.0001)
        #expect(abs(stale.start.seconds - 60) <= 0.0001)
    }

    /// Memory pressure trims every buffer mid-session. Video can only trim
    /// whole keyframe groups and keeps more than it was asked to; audio must
    /// keep the same history, or a save right after opens on silence.
    @Test func testMemoryPressureTrimKeepsAudioUnderAllVideo() async throws {
        var scenario = AVSyncHarness.Scenario(duration: 20, saveAt: 20, replaySeconds: 15)
        scenario.trim = (at: 14.05, toSeconds: 5)
        scenario.markers = [16, 18]
        scenario.microphone = true
        scenario.checksLength = false
        try await AVSyncHarness.run(scenario)
    }

    /// A 4-input interface used to crash the clip writer (AAC with more than
    /// two channels and no layout). It is folded down to stereo now.
    @Test func testFourChannelMicStaysInSyncInSeparateTracks() async throws {
        var scenario = AVSyncHarness.Scenario(duration: 16, saveAt: 16, replaySeconds: 10)
        scenario.microphone = true
        scenario.micChannels = 4
        scenario.mergeAudioTracks = false
        scenario.markers = [8, 11, 14]
        try await AVSyncHarness.run(scenario)
    }

    @Test func testFourChannelMicStaysInSyncWhenMerged() async throws {
        var scenario = AVSyncHarness.Scenario(duration: 16, saveAt: 16, replaySeconds: 10)
        scenario.microphone = true
        scenario.micChannels = 4
        scenario.markers = [8, 11, 14]
        try await AVSyncHarness.run(scenario)
    }

    /// Both displays' samples are taken before either file is written, so
    /// display 2 losing frames during display 1's write changes nothing.
    @Test func testDualDisplaySaveTakesBothDisplaysBeforeWriting() async throws {
        try await AVSyncHarness.withOutputDirectory { outputDirectory in
            let buffers: [VideoRingBuffer] = try await AVSyncHarness.runBlocking {
                let frameFactory = try AVSyncHarness.FrameFactory()
                var created: [VideoRingBuffer] = []
                for seed in 0..<2 {
                    let clock = AVSyncHarness.SimulatedClock(AVSyncHarness.hostTime(0))
                    let buffer = VideoRingBuffer(timeCap: 13)
                    let encoder = VideoEncoder(idleRefreshEnabled: false, clock: { clock.now })
                    encoder.outputHandler = { buffer.append(encodedSample: $0) }
                    try encoder.start(width: 64, height: 64, fps: 30, codec: .h264, bitrate: 1_000_000)
                    for index in 0..<(16 * 30) {
                        let t = Double(index) * AVSyncHarness.frameInterval
                        clock.now = AVSyncHarness.hostTime(t)
                        encoder.encode(sampleBuffer: try frameFactory.makeFrame(level: 40 + (index + seed) % 110, at: AVSyncHarness.hostTime(t)))
                    }
                    encoder.stop()
                    created.append(buffer)
                }
                return created
            }

            let saveTime = AVSyncHarness.hostTime(16)
            let saver = ClipSaver(
                videoRingBuffer: buffers[0],
                dualDisplay1VideoRingBuffer: buffers[0],
                dualDisplay2VideoRingBuffer: buffers[1],
                clock: { saveTime }
            )
            let display2 = buffers[1]
            await saver.setAfterDualSelection { display2.clear() }
            let urls = try await saver.saveDualDisplayClips(lastSeconds: 10, outputDirectory: outputDirectory)
            #expect(urls.count == 2)
            for url in urls {
                let length = try await AVURLAsset(url: url).load(.duration).seconds
                #expect(abs(length - 10) <= 0.1, "\(url.lastPathComponent)")
            }
        }
    }
}

/// Kept as an XCTestCase so it runs outside the parallel Swift Testing video-encoder
/// swarm; `LongBufferRecorder` uses a real-time writer that asserts zero backpressure drops.
final class ExtendedReplayAVSyncTests: XCTestCase {
    private var outputDirectory: URL!

    override func setUpWithError() throws {
        outputDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExtendedReplayAVSyncTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: outputDirectory)
    }

    /// Extended replay writes audio straight into segment files; a system
    /// audio dropout longer than capture fills used to close up there and
    /// pull everything after it early.
    func testExtendedReplaySystemAudioDropoutStaysInSync() async throws {
        let duration = 20.0
        let markers = [3.0, 16.0, 18.5]
        let dropout = 6.0...14.0
        let clock = AVSyncHarness.SimulatedClock(AVSyncHarness.hostTime(0))
        let frameFactory = try AVSyncHarness.FrameFactory()

        let encoded = AVSyncHarness.EncodedFrames()
        let encoder = VideoEncoder(idleRefreshEnabled: false, clock: { clock.now })
        encoder.outputHandler = { encoded.append($0) }
        try encoder.start(width: 64, height: 64, fps: 30, codec: .h264, bitrate: 1_000_000)
        for index in 0..<Int(duration * 30) {
            let t = Double(index) * AVSyncHarness.frameInterval
            clock.now = AVSyncHarness.hostTime(t)
            let isMarker = markers.contains { t >= $0 && t < $0 + AVSyncHarness.frameInterval }
            encoder.encode(sampleBuffer: try frameFactory.makeFrame(level: isMarker ? 255 : 40 + (index * 7) % 110, at: AVSyncHarness.hostTime(t)))
        }
        encoder.stop()

        // Audio as SystemAudioCapture delivers it: up to 5 s of the dropout
        // filled with silence, the rest left as a hole.
        let audio = AVSyncHarness.AudioSamples()
        let systemCapture = SystemAudioCapture()
        systemCapture.setHandler { audio.append($0) }
        var audioFrame: Int64 = 0
        while Double(audioFrame) / AVSyncHarness.sampleRate < duration {
            let t = Double(audioFrame) / AVSyncHarness.sampleRate
            let sample = try AVSyncHarness.makeAudio(startFrame: audioFrame, clicks: markers)
            if !dropout.contains(t) {
                systemCapture.process(sampleBuffer: sample)
            }
            audioFrame += Int64(AVSyncHarness.chunkFrames)
        }

        let recorder = LongBufferRecorder()
        await recorder.configure(enabled: true, maxDurationSeconds: 120, outputDirectory: outputDirectory)
        // Interleave by time, as the append pump would.
        var videoQueue = encoded.all[...]
        var audioQueue = audio.all[...]
        while !videoQueue.isEmpty || !audioQueue.isEmpty {
            let videoTime = videoQueue.first.map { CMSampleBufferGetPresentationTimeStamp($0).seconds } ?? .infinity
            let audioTime = audioQueue.first.map { CMSampleBufferGetPresentationTimeStamp($0).seconds } ?? .infinity
            if videoTime <= audioTime {
                await recorder.appendVideo(LongBufferSample(videoQueue.removeFirst()))
            } else {
                await recorder.appendSystemAudio(LongBufferSample(audioQueue.removeFirst()))
                // The segment writer is real-time and drops what it is not
                // ready for; give it a moment, as live capture would.
                try await Task.sleep(nanoseconds: 500_000)
            }
        }
        let dropped = await recorder.droppedSystemAudioSamples
        XCTAssertEqual(dropped, 0, "writer backpressure dropped audio; the scenario would not mean anything")
        let url = try await recorder.saveClip(lastSeconds: duration, outputDirectory: outputDirectory, mergeAudioTracks: true)
        await recorder.stop(deleteSegments: true)

        let asset = AVURLAsset(url: url)
        let flashes = try await AVSyncHarness.whiteFrameTimes(of: asset)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let audioTrack = try XCTUnwrap(audioTracks.first)
        let analysis = try await AVSyncHarness.analyseAudio(of: asset, track: audioTrack)
        XCTAssertEqual(flashes.count, markers.count, "flashes \(flashes)")
        XCTAssertEqual(analysis.clicks.count, markers.count, "clicks \(analysis.clicks)")
        for (flash, click) in zip(flashes, analysis.clicks) {
            XCTAssertEqual(click, flash, accuracy: AVSyncHarness.frameInterval + 0.02, "click at \(click)s vs flash at \(flash)s")
        }
    }
}

// MARK: - Shared Harness Helpers

private enum AVSyncHarness {
    struct Scenario: Sendable {
        var duration: Double
        var saveAt: Double
        var replaySeconds: Double
        var markers: [Double] = []
        var stillRanges: [ClosedRange<Double>] = []
        var systemAudioDropouts: [ClosedRange<Double>] = []
        var dropsFrame: @Sendable (Int) -> Bool = { _ in false }
        var microphone = false
        var micChannels = 2
        var mergeAudioTracks = true
        var expectedLength: Double?
        var checksLength = true
        var expectedAnchoredToClock = true
        var trim: (at: Double, toSeconds: Double)?

        init(duration: Double, saveAt: Double, replaySeconds: Double) {
            self.duration = duration
            self.saveAt = saveAt
            self.replaySeconds = replaySeconds
        }

        func isStill(_ t: Double) -> Bool { stillRanges.contains { $0.contains(t) } }
        func isSystemAudioOut(_ t: Double) -> Bool { systemAudioDropouts.contains { $0.contains(t) } }
        func isMarker(_ t: Double, within: Double) -> Bool { markers.contains { t >= $0 && t < $0 + within } }
    }

    static let base = 1_000.0
    static let frameInterval = 1.0 / 30
    static let sampleRate = 48_000.0
    static let chunkFrames = 1_024
    static let clickSeconds = 0.05
    static let baselineAmplitude: Float = 0.05
    static let clickAmplitude: Float = 0.8

    // 440 Hz at 48 kHz has an exact period of 1,200 samples (440/48000 = 11/1200).
    // 1,000 Hz at 48 kHz has an exact period of 48 samples (1000/48000 = 1/48).
    private static let baselinePeriod = 1_200
    private static let clickPeriod = 48
    private static let baselineTable: [Float] = (0..<baselinePeriod).map { i in
        baselineAmplitude * Float(sin(2 * Double.pi * 440 * Double(i) / sampleRate))
    }
    private static let clickTable: [Float] = (0..<clickPeriod).map { i in
        clickAmplitude * Float(sin(2 * Double.pi * 1_000 * Double(i) / sampleRate))
    }

    private static let audioFormatCache = AudioFormatCache()

    static func runBlocking<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    continuation.resume(returning: try work())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    static func withOutputDirectory<T>(_ body: (URL) async throws -> T) async throws -> T {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AVSyncHarnessTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        return try await body(dir)
    }

    static func run(_ scenario: Scenario, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        try await withOutputDirectory { outputDirectory in
            let timeCap = scenario.replaySeconds + AppSettings.ringBufferHeadroomSeconds
            let videoBuffer = VideoRingBuffer(timeCap: timeCap)
            let systemBuffer = AudioRingBuffer(timeCap: timeCap, memoryCap: 500_000_000)
            let micBuffer = AudioRingBuffer(timeCap: timeCap, memoryCap: 500_000_000)
            systemBuffer.retainHistory(coveredBy: [videoBuffer])
            micBuffer.retainHistory(coveredBy: [videoBuffer])

            try await runBlocking {
                let systemCapture = SystemAudioCapture()
                systemCapture.setHandler { systemBuffer.append($0) }

                let clock = SimulatedClock(hostTime(0))
                let encoder = VideoEncoder(idleRefreshEnabled: false, clock: { clock.now })
                encoder.outputHandler = { videoBuffer.append(encodedSample: $0) }
                let droppedTimes = DroppedTimes()
                encoder.simulatesDroppedFrame = { droppedTimes.contains($0) }
                try encoder.start(width: 64, height: 64, fps: 30, codec: .h264, bitrate: 1_000_000)

                let frameFactory = try FrameFactory()

                // Drive video, the encoder's idle clock and both audio sources in
                // time order, as capture would deliver them.
                var frameIndex = 0
                var nextFrame = 0.0
                var nextTick = 0.0
                var audioFrame: Int64 = 0
                var pendingTrim = scenario.trim
                while true {
                    let nextAudio = Double(audioFrame) / sampleRate
                    let t = min(nextFrame, nextTick, nextAudio)
                    if t >= scenario.duration { break }
                    clock.now = hostTime(t)

                    if let trim = pendingTrim, t >= trim.at {
                        videoBuffer.trimToDuration(maxSeconds: trim.toSeconds)
                        systemBuffer.trimToDuration(maxSeconds: trim.toSeconds)
                        micBuffer.trimToDuration(maxSeconds: trim.toSeconds)
                        pendingTrim = nil
                    }

                    if t == nextAudio {
                        let systemOut = scenario.isSystemAudioOut(t)
                        if !systemOut {
                            let system = try makeAudio(startFrame: audioFrame, clicks: scenario.markers)
                            systemCapture.process(sampleBuffer: system)
                        }
                        if scenario.microphone {
                            micBuffer.append(try makeAudio(startFrame: audioFrame, clicks: scenario.markers, channels: scenario.micChannels))
                        }
                        audioFrame += Int64(chunkFrames)
                    } else if t == nextFrame {
                        if !scenario.isStill(t) {
                            let isMarker = scenario.isMarker(t, within: frameInterval)
                            let pts = hostTime(t)
                            if !isMarker && scenario.dropsFrame(frameIndex) {
                                droppedTimes.insert(pts)
                            }
                            let level = isMarker ? 255 : 40 + (frameIndex * 7) % 110
                            encoder.encode(sampleBuffer: try frameFactory.makeFrame(level: level, at: pts))
                        }
                        frameIndex += 1
                        nextFrame = Double(frameIndex) * frameInterval
                    } else {
                        encoder.refreshIfIdle(now: hostTime(t))
                        nextTick += 0.1
                    }
                }
                encoder.stop()
            }

            let saveTime = hostTime(scenario.saveAt)
            let saver = ClipSaver(
                videoRingBuffer: videoBuffer,
                systemAudioRingBuffer: systemBuffer,
                micRingBuffer: scenario.microphone ? micBuffer : nil,
                clock: { saveTime }
            )
            let url = try await saver.saveClip(
                lastSeconds: scenario.replaySeconds,
                outputDirectory: outputDirectory,
                mergeAudioTracks: scenario.mergeAudioTracks
            )
            let savedReport = await saver.lastSyncReport
            let report = try #require(savedReport, sourceLocation: sourceLocation)
            #expect(report.anchoredToClock == scenario.expectedAnchoredToClock, "anchoredToClock", sourceLocation: sourceLocation)

            let asset = AVURLAsset(url: url)
            let length = try await asset.load(.duration).seconds
            let lastFootage = min(scenario.saveAt, scenario.duration)
            if scenario.checksLength {
                let expectedLength = scenario.expectedLength ?? scenario.replaySeconds
                #expect(abs(length - expectedLength) <= 0.1, "clip length \(length) vs \(expectedLength)", sourceLocation: sourceLocation)
            }

            // Clip time zero is this host time: the clip ends at the save, or at
            // the last footage when capture had paused.
            let clipStart = (scenario.expectedAnchoredToClock ? scenario.saveAt : lastFootage) - length

            let expectedMarkers = scenario.markers
                .map { $0 - clipStart }
                .filter { $0 >= 0 && $0 < length - clickSeconds }
            let flashes = try await whiteFrameTimes(of: asset)
            #expect(flashes.count == expectedMarkers.count, "flashes \(flashes) expected \(expectedMarkers)", sourceLocation: sourceLocation)
            for (expected, flash) in zip(expectedMarkers, flashes) {
                #expect(abs(flash - expected) <= frameInterval + 0.01, "flash position \(flash) vs \(expected)", sourceLocation: sourceLocation)
            }

            // Separate-track mode writes system audio, then mic; both carry clicks.
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            let expectedTrackCount = scenario.microphone && !scenario.mergeAudioTracks ? 2 : 1
            #expect(audioTracks.count == expectedTrackCount, "audio tracks", sourceLocation: sourceLocation)
            for (trackIndex, track) in audioTracks.enumerated() {
                let isSystemOnly = !scenario.mergeAudioTracks && trackIndex == 0 || !scenario.microphone
                let analysis = try await analyseAudio(of: asset, track: track)
                #expect(analysis.clicks.count == expectedMarkers.count, "track \(trackIndex) clicks \(analysis.clicks) expected \(expectedMarkers)", sourceLocation: sourceLocation)
                for (flash, click) in zip(flashes, analysis.clicks) {
                    #expect(abs(click - flash) <= frameInterval + 0.02, "track \(trackIndex) click at \(click)s vs flash at \(flash)s", sourceLocation: sourceLocation)
                }

                // Sound from the first moment to the last, apart from where this
                // track's only source really was silent.
                let silences = analysis.silences.filter { silence in
                    let mid = clipStart + (silence.lowerBound + silence.upperBound) / 2
                    let dropoutAudible = isSystemOnly && scenario.isSystemAudioOut(mid)
                    return !dropoutAudible && mid <= lastFootage
                }
                #expect(silences.isEmpty, "track \(trackIndex) unexpected silence \(silences)", sourceLocation: sourceLocation)
            }
        }
    }

    // MARK: - Media

    static func hostTime(_ t: Double) -> CMTime {
        CMTime(value: Int64(((base + t) * 1_000_000).rounded()), timescale: 1_000_000)
    }

    final class FrameFactory {
        private let pool: CVPixelBufferPool
        private var cachedFormat: CMVideoFormatDescription?

        init() throws {
            let poolAttrs: [String: Any] = [
                kCVPixelBufferPoolMinimumBufferCountKey as String: 8
            ]
            let pixelAttrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 64,
                kCVPixelBufferHeightKey as String: 64,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:]
            ]
            var created: CVPixelBufferPool?
            guard CVPixelBufferPoolCreate(kCFAllocatorDefault, poolAttrs as CFDictionary, pixelAttrs as CFDictionary, &created) == kCVReturnSuccess,
                  let created else {
                throw HarnessError("pixel buffer pool")
            }
            pool = created
        }

        func makeFrame(level: Int, at pts: CMTime) throws -> CMSampleBuffer {
            var pixelBuffer: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBuffer) == kCVReturnSuccess,
                  let pixelBuffer else { throw HarnessError("pixel buffer") }
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            memset(CVPixelBufferGetBaseAddress(pixelBuffer), Int32(level), CVPixelBufferGetDataSize(pixelBuffer))
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

            let format: CMVideoFormatDescription
            if let existing = cachedFormat {
                format = existing
            } else {
                var created: CMVideoFormatDescription?
                CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescriptionOut: &created)
                guard let created else { throw HarnessError("video format") }
                cachedFormat = created
                format = created
            }

            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: pts, decodeTimeStamp: .invalid)
            var sample: CMSampleBuffer?
            guard CMSampleBufferCreateReadyWithImageBuffer(
                allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescription: format,
                sampleTiming: &timing, sampleBufferOut: &sample
            ) == noErr, let sample else { throw HarnessError("video sample") }
            return sample
        }
    }

    /// One chunk of PCM Float32 at 48 kHz: a quiet 440 Hz tone, with a loud
    /// 1 kHz click wherever a marker falls.
    static func makeAudio(startFrame: Int64, clicks: [Double], channels: Int = 2) throws -> CMSampleBuffer {
        let chunkStart = Double(startFrame) / sampleRate
        let chunkEnd = Double(startFrame + Int64(chunkFrames)) / sampleRate
        let overlapsClick = clicks.contains { chunkEnd > $0 && chunkStart < $0 + clickSeconds }

        var samples = [Float](repeating: 0, count: chunkFrames * channels)
        let baseStart = Int(startFrame % Int64(baselinePeriod))
        let clickStart = Int(startFrame % Int64(clickPeriod))
        let period = baselinePeriod
        let cPeriod = clickPeriod

        samples.withUnsafeMutableBufferPointer { dstBuf in
            baselineTable.withUnsafeBufferPointer { baseTbl in
                clickTable.withUnsafeBufferPointer { clickTbl in
                    guard let dst = dstBuf.baseAddress,
                          let basePtr = baseTbl.baseAddress,
                          let clickPtr = clickTbl.baseAddress else { return }
                    if !overlapsClick {
                        var bIdx = baseStart
                        if channels == 2 {
                            for index in 0..<chunkFrames {
                                let value = basePtr[bIdx]
                                let out = index * 2
                                dst[out] = value
                                dst[out + 1] = value
                                bIdx += 1
                                if bIdx == period { bIdx = 0 }
                            }
                        } else {
                            for index in 0..<chunkFrames {
                                let value = basePtr[bIdx]
                                let out = index * channels
                                for ch in 0..<channels {
                                    dst[out + ch] = value
                                }
                                bIdx += 1
                                if bIdx == period { bIdx = 0 }
                            }
                        }
                    } else {
                        var bIdx = baseStart
                        var cIdx = clickStart
                        for index in 0..<chunkFrames {
                            let t = Double(startFrame + Int64(index)) / sampleRate
                            let inClick = clicks.contains { t >= $0 && t < $0 + clickSeconds }
                            let value = inClick ? clickPtr[cIdx] : basePtr[bIdx]
                            let out = index * channels
                            for ch in 0..<channels {
                                dst[out + ch] = value
                            }
                            bIdx += 1
                            if bIdx == period { bIdx = 0 }
                            cIdx += 1
                            if cIdx == cPeriod { cIdx = 0 }
                        }
                    }
                }
            }
        }

        let format = try audioFormatCache.format(channels: channels)

        let byteCount = samples.count * 4
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
            dataLength: byteCount, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        ) == noErr, let block else { throw HarnessError("audio block") }
        _ = samples.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: byteCount)
        }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(sampleRate)),
            presentationTimeStamp: CMTimeAdd(
                CMTime(value: Int64(base * 1_000_000), timescale: 1_000_000),
                CMTime(value: startFrame, timescale: CMTimeScale(sampleRate))
            ),
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreate(
            allocator: kCFAllocatorDefault, dataBuffer: block, dataReady: true,
            makeDataReadyCallback: nil, refcon: nil, formatDescription: format,
            sampleCount: CMItemCount(chunkFrames), sampleTimingEntryCount: 1,
            sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil,
            sampleBufferOut: &sample
        ) == noErr, let sample else { throw HarnessError("audio sample") }
        return sample
    }

    /// Clip times of the first frame of each run of white frames.
    static func whiteFrameTimes(of asset: AVURLAsset) async throws -> [Double] {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw HarnessError("clip has no video")
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        reader.add(output)
        guard reader.startReading() else { throw HarnessError("video reader: \(String(describing: reader.error))") }

        let readerBox = UncheckedBox((reader, output))
        return try await runBlocking {
            let (_, output) = readerBox.value
            var times: [Double] = []
            var previousWasWhite = false
            while let sample = output.copyNextSampleBuffer() {
                guard let image = CMSampleBufferGetImageBuffer(sample) else { continue }
                CVPixelBufferLockBaseAddress(image, .readOnly)
                let bytes = CVPixelBufferGetBaseAddress(image)!.assumingMemoryBound(to: UInt8.self)
                let row = CVPixelBufferGetBytesPerRow(image)
                let centre = bytes[(CVPixelBufferGetHeight(image) / 2) * row + (CVPixelBufferGetWidth(image) / 2) * 4 + 1]
                CVPixelBufferUnlockBaseAddress(image, .readOnly)
                let isWhite = centre > 220
                if isWhite && !previousWasWhite {
                    times.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds)
                }
                previousWasWhite = isWhite
            }
            return times
        }
    }

    struct AudioAnalysis {
        var clicks: [Double] = []
        var silences: [ClosedRange<Double>] = []
    }

    /// Click onsets, and every stretch of 0.2 s or more without sound.
    static func analyseAudio(of asset: AVURLAsset, track: AVAssetTrack) async throws -> AudioAnalysis {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: Int(kAudioFormatLinearPCM), AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1, AVSampleRateKey: sampleRate
        ])
        reader.add(output)
        guard reader.startReading() else { throw HarnessError("audio reader: \(String(describing: reader.error))") }

        let readerBox = UncheckedBox((reader, output))
        let (initialAnalysis, lastSound) = try await runBlocking {
            let (_, output) = readerBox.value
            var analysis = AudioAnalysis()
            var lastLoud = -1.0
            var lastSound = 0.0
            let window = Int(sampleRate * 0.01)
            let soundThreshold = baselineAmplitude / 3
            var floats: [Float] = []

            while let sample = output.copyNextSampleBuffer() {
                guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
                let start = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                let length = CMBlockBufferGetDataLength(block)
                let count = length / 4
                if floats.count < count {
                    floats = [Float](repeating: 0, count: count)
                }
                _ = floats.withUnsafeMutableBytes {
                    CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!)
                }
                floats.withUnsafeBufferPointer { buf in
                    guard let base = buf.baseAddress else { return }
                    var index = 0
                    while index < count {
                        let end = min(index + window, count)
                        var peak: Float = 0
                        vDSP_maxmgv(base + index, 1, &peak, vDSP_Length(end - index))
                        let t = start + Double(index) / sampleRate
                        if peak > 0.4 {
                            if t - lastLoud > 0.2 { analysis.clicks.append(t) }
                            lastLoud = t
                        }
                        if peak > soundThreshold {
                            if t - lastSound >= 0.2 { analysis.silences.append(lastSound...t) }
                            lastSound = t
                        }
                        index = end
                    }
                }
            }
            return (analysis, lastSound)
        }
        var analysis = initialAnalysis
        let duration = try await asset.load(.duration).seconds
        if duration - lastSound >= 0.2 { analysis.silences.append(lastSound...duration) }
        return analysis
    }

    private final class AudioFormatCache: @unchecked Sendable {
        private let lock = NSLock()
        private var cache: [Int: CMAudioFormatDescription] = [:]

        func format(channels: Int) throws -> CMAudioFormatDescription {
            lock.lock()
            if let existing = cache[channels] {
                lock.unlock()
                return existing
            }
            lock.unlock()

            var asbd = AudioStreamBasicDescription(
                mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                mBytesPerPacket: UInt32(channels * 4), mFramesPerPacket: 1, mBytesPerFrame: UInt32(channels * 4),
                mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0
            )
            var created: CMAudioFormatDescription?
            guard CMAudioFormatDescriptionCreate(
                allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil,
                magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &created
            ) == noErr, let created else {
                throw HarnessError("audio format")
            }

            lock.lock()
            cache[channels] = created
            lock.unlock()
            return created
        }
    }

    final class SimulatedClock: @unchecked Sendable {
        // @unchecked: only touched under `lock`.
        private let lock = NSLock()
        private var _now: CMTime
        init(_ now: CMTime) { _now = now }
        var now: CMTime {
            get { lock.lock(); defer { lock.unlock() }; return _now }
            set { lock.lock(); _now = newValue; lock.unlock() }
        }
    }

    final class EncodedFrames: @unchecked Sendable {
        // @unchecked: only touched under `lock`.
        private let lock = NSLock()
        private var samples: [CMSampleBuffer] = []
        func append(_ sample: CMSampleBuffer) { lock.lock(); samples.append(sample); lock.unlock() }
        var all: [CMSampleBuffer] { lock.lock(); defer { lock.unlock() }; return samples }
    }

    typealias AudioSamples = EncodedFrames

    final class DroppedTimes: @unchecked Sendable {
        // @unchecked: only touched under `lock`.
        private let lock = NSLock()
        private var times = Set<Int64>()

        func insert(_ time: CMTime) {
            lock.lock()
            times.insert(Self.key(time))
            lock.unlock()
        }

        func contains(_ time: CMTime) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return times.contains(Self.key(time))
        }

        private static func key(_ time: CMTime) -> Int64 {
            Int64((time.seconds * 1_000_000).rounded())
        }
    }

    private final class UncheckedBox<T>: @unchecked Sendable {
        let value: T
        init(_ value: T) { self.value = value }
    }

    struct HarnessError: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }
}
