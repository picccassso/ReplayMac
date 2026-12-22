import Accelerate
import Foundation
import Testing
@preconcurrency import AVFoundation
@preconcurrency import CoreMedia
@preconcurrency import CoreVideo
@testable import Encode
@testable import RingBuffer
@testable import Save
@testable import UI

/// Regression cover for clips that opened on 10-20 seconds of silence and then
/// "started" their audio late.
///
/// ScreenCaptureKit sends no complete frames while the screen is still, so the
/// video buffer stopped advancing while audio kept arriving. A save measured
/// its window back from the last video frame, reached further back than the
/// audio buffer held, and padded the difference with silence.
@Suite("StillScreenAudioSyncTests")
struct StillScreenAudioSyncTests {
    private static let sampleRate = 48_000.0
    private static let start = 1_000.0
    /// A saved clip runs one frame past its window; allow for that and AAC framing.
    private static let lengthTolerance = 0.1

    // 440 Hz at 48 kHz repeats exactly every 1,200 samples.
    private static let tonePeriod = 1_200
    private static let toneTable: [Float] = (0..<tonePeriod).map { i in
        Float(sin(2 * Double.pi * 440 * Double(i) / sampleRate) * 0.5)
    }
    private static let stereoFormatCache = StereoFormatCache()

    private static func runBlocking<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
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

    private static func withOutputDirectory<T>(_ body: (URL) async throws -> T) async throws -> T {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("StillScreenAudioSyncTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        return try await body(dir)
    }

    /// 30 s of motion, then 30 s of still screen, then a 30 s save: the clip
    /// must cover the still stretch right up to the save, with sound from its
    /// first moment to its last.
    @Test func testClipSavedAfterStillScreenHasAudioFromTheStart() async throws {
        try await Self.withOutputDirectory { outputDirectory in
            let timeCap = 30 + AppSettings.ringBufferHeadroomSeconds
            let videoBuffer = VideoRingBuffer(timeCap: timeCap)
            let audioBuffer = AudioRingBuffer(timeCap: timeCap, memoryCap: 200_000_000)

            try await Self.runBlocking {
                let clock = SimulatedClock(Self.time(ms: 0))
                let encoder = VideoEncoder(idleRefreshEnabled: false, clock: { clock.now })
                encoder.outputHandler = { videoBuffer.append(encodedSample: $0) }
                try encoder.start(width: 64, height: 64, fps: 30, codec: .h264, bitrate: 1_000_000)

                let frameFactory = try FrameFactory()

                // Motion: a new frame every 1/30 s.
                var frameIndex = 0
                var ms = 0
                while ms < 30_000 {
                    clock.now = Self.time(ms: ms)
                    encoder.encode(sampleBuffer: try frameFactory.makeFrame(seed: frameIndex, at: Self.time(ms: ms)))
                    frameIndex += 1
                    ms += 33
                }
                // Still screen: no frames at all, only the idle clock ticking, as the
                // encoder's timer would.
                while ms <= 60_000 {
                    clock.now = Self.time(ms: ms)
                    encoder.refreshIfIdle(now: Self.time(ms: ms))
                    ms += 100
                }
                encoder.stop()

                // Audio arrives the whole time, still screen or not.
                var frame: Int64 = 0
                let endFrame = Int64(60 * Self.sampleRate)
                while frame < endFrame {
                    audioBuffer.append(try Self.makeToneSample(startFrame: frame, frameCount: 1_024))
                    frame += 1_024
                }
            }

            let newestVideo = try #require(videoBuffer.samples(last: 0.001).last)
            #expect(
                abs(CMSampleBufferGetPresentationTimeStamp(newestVideo).seconds - (Self.start + 60))
                    <= IdleFrameRefreshPolicy.idleInterval.seconds + 0.11,
                "The video buffer has to keep pace with the clock while the screen is still"
            )

            let saveTime = Self.time(ms: 60_000)
            let saver = ClipSaver(videoRingBuffer: videoBuffer, systemAudioRingBuffer: audioBuffer, clock: { saveTime })
            let url = try await saver.saveClip(lastSeconds: 30, outputDirectory: outputDirectory)
            let savedReport = await saver.lastSyncReport
            #expect(savedReport?.anchoredToClock == true)

            let asset = AVURLAsset(url: url)
            let duration = try await asset.load(.duration).seconds
            #expect(abs(duration - 30) <= Self.lengthTolerance)

            let audible = try await Self.audibleRange(of: asset)
            #expect(audible.first < 0.25, "Clip opens on \(audible.first)s of silence")
            #expect(audible.last > duration - 0.5, "Clip loses its audio at \(audible.last)s of \(duration)s")
        }
    }

    /// Video has to start on a keyframe, up to a GOP before the window. The
    /// lead-in is written for decoding but must not play: a 30 s save is 30 s.
    @Test func testClipPlaysExactlyTheRequestedLength() async throws {
        try await Self.withOutputDirectory { outputDirectory in
            let videoBuffer = VideoRingBuffer(timeCap: 30 + AppSettings.ringBufferHeadroomSeconds)
            let audioBuffer = AudioRingBuffer(timeCap: 30 + AppSettings.ringBufferHeadroomSeconds, memoryCap: 200_000_000)

            try await Self.runBlocking {
                let clock = SimulatedClock(Self.time(ms: 0))
                let encoder = VideoEncoder(idleRefreshEnabled: false, clock: { clock.now })
                encoder.outputHandler = { videoBuffer.append(encodedSample: $0) }
                try encoder.start(width: 64, height: 64, fps: 30, codec: .h264, bitrate: 1_000_000)

                let frameFactory = try FrameFactory()

                // 41.3 s of motion, so the 30 s window starts mid-GOP.
                var frameIndex = 0
                var ms = 0
                while ms <= 41_300 {
                    clock.now = Self.time(ms: ms)
                    encoder.encode(sampleBuffer: try frameFactory.makeFrame(seed: frameIndex, at: Self.time(ms: ms)))
                    frameIndex += 1
                    ms += 33
                }
                encoder.stop()

                var frame: Int64 = 0
                while frame < Int64(41.3 * Self.sampleRate) {
                    audioBuffer.append(try Self.makeToneSample(startFrame: frame, frameCount: 1_024))
                    frame += 1_024
                }
            }

            let snapped = videoBuffer.samples(last: 30)
            let snappedLength = CMSampleBufferGetPresentationTimeStamp(snapped.last!).seconds
                - CMSampleBufferGetPresentationTimeStamp(snapped.first!).seconds
            #expect(snappedLength > 30.2, "Window should start mid-GOP for this test to mean anything")

            let saveTime = Self.time(ms: 41_300)
            let saver = ClipSaver(videoRingBuffer: videoBuffer, systemAudioRingBuffer: audioBuffer, clock: { saveTime })
            let url = try await saver.saveClip(lastSeconds: 30, outputDirectory: outputDirectory)
            let asset = AVURLAsset(url: url)

            let duration = try await asset.load(.duration).seconds
            #expect(abs(duration - 30) <= Self.lengthTolerance)
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            let videoTrack = try #require(videoTracks.first)
            let videoDuration = try await videoTrack.load(.timeRange).duration.seconds
            #expect(abs(videoDuration - 30) <= Self.lengthTolerance)

            let audible = try await Self.audibleRange(of: asset)
            #expect(audible.first < 0.25)

            // The first presented frame sits after the keyframe and must still decode.
            let generator = AVAssetImageGenerator(asset: asset)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 10)
            _ = try await generator.image(at: .zero)
        }
    }

    @Test func testPresentationStartSkipsTheKeyframeLeadIn() {
        let start = CMTime(value: 10_000, timescale: 1_000)
        #expect(abs(ClipSaver.presentationStart(videoStartPTS: start, windowStart: CMTime(value: 11_500, timescale: 1_000)).seconds - 1.5) <= 0.001)
        // Buffer starts after the window: play from the first frame.
        #expect(ClipSaver.presentationStart(videoStartPTS: start, windowStart: CMTime(value: 9_000, timescale: 1_000)) == .zero)
        #expect(ClipSaver.presentationStart(videoStartPTS: .invalid, windowStart: start) == .zero)
    }

    /// A save starts on the keyframe at or before its window; the audio buffers'
    /// headroom is what keeps sound under that lead-in.
    @Test func testRingBufferHeadroomCoversWorstCaseKeyframeSpacing() {
        #expect(AppSettings.ringBufferHeadroomSeconds > IdleFrameRefreshPolicy.worstCaseKeyframeSpacing)
    }

    // MARK: - Helpers

    private static func time(ms: Int) -> CMTime {
        CMTime(value: Int64(start * 1_000) + Int64(ms), timescale: 1_000)
    }

    private final class FrameFactory {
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
                throw TestFailure("pixel buffer pool")
            }
            pool = created
        }

        func makeFrame(seed: Int, at pts: CMTime) throws -> CMSampleBuffer {
            var pixelBuffer: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBuffer) == kCVReturnSuccess,
                  let pixelBuffer else {
                throw TestFailure("pixel buffer")
            }
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
                memset(base, Int32(seed % 256), CVPixelBufferGetDataSize(pixelBuffer))
            }
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

            let format: CMVideoFormatDescription
            if let existing = cachedFormat {
                format = existing
            } else {
                var created: CMVideoFormatDescription?
                CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescriptionOut: &created)
                guard let created else { throw TestFailure("video format") }
                cachedFormat = created
                format = created
            }

            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: pts, decodeTimeStamp: .invalid)
            var sample: CMSampleBuffer?
            guard CMSampleBufferCreateReadyWithImageBuffer(
                allocator: kCFAllocatorDefault,
                imageBuffer: pixelBuffer,
                formatDescription: format,
                sampleTiming: &timing,
                sampleBufferOut: &sample
            ) == noErr, let sample else {
                throw TestFailure("video sample")
            }
            return sample
        }
    }

    /// 440 Hz stereo Float32 tone on the host-clock timeline the capture uses.
    private static func makeToneSample(startFrame: Int64, frameCount: Int) throws -> CMSampleBuffer {
        let channels = 2
        var samples = [Float](repeating: 0, count: frameCount * channels)
        let period = tonePeriod
        var tIdx = Int(startFrame % Int64(period))
        samples.withUnsafeMutableBufferPointer { dstBuf in
            toneTable.withUnsafeBufferPointer { tblBuf in
                guard let dst = dstBuf.baseAddress,
                      let tbl = tblBuf.baseAddress else { return }
                for index in 0..<frameCount {
                    let value = tbl[tIdx]
                    let out = index * 2
                    dst[out] = value
                    dst[out + 1] = value
                    tIdx += 1
                    if tIdx == period { tIdx = 0 }
                }
            }
        }

        let format = try stereoFormatCache.format()

        let byteCount = samples.count * 4
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
            dataLength: byteCount, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        ) == noErr, let block else {
            throw TestFailure("audio block")
        }
        _ = samples.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: byteCount)
        }

        let startTime = CMTimeAdd(
            CMTime(value: Int64(start * 1_000), timescale: 1_000),
            CMTime(value: startFrame, timescale: CMTimeScale(sampleRate))
        )
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(sampleRate)),
            presentationTimeStamp: startTime,
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreate(
            allocator: kCFAllocatorDefault, dataBuffer: block, dataReady: true,
            makeDataReadyCallback: nil, refcon: nil, formatDescription: format,
            sampleCount: CMItemCount(frameCount), sampleTimingEntryCount: 1,
            sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil,
            sampleBufferOut: &sample
        ) == noErr, let sample else {
            throw TestFailure("audio sample")
        }
        return sample
    }

    /// First and last moment, in clip seconds, where the decoded audio is audible.
    private static func audibleRange(of asset: AVURLAsset) async throws -> (first: Double, last: Double) {
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw TestFailure("clip has no audio track")
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVNumberOfChannelsKey: 1,
            AVSampleRateKey: sampleRate
        ])
        reader.add(output)
        guard reader.startReading() else {
            throw TestFailure("reader: \(String(describing: reader.error))")
        }

        let readerBox = UncheckedBox((reader, output))
        return try await Self.runBlocking {
            let (_, output) = readerBox.value
            var first: Double?
            var last = 0.0
            var floats: [Float] = []
            while let sample = output.copyNextSampleBuffer() {
                guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
                let startSeconds = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                let length = CMBlockBufferGetDataLength(block)
                let count = length / 4
                if floats.count < count {
                    floats = [Float](repeating: 0, count: count)
                }
                _ = floats.withUnsafeMutableBytes {
                    CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!)
                }
                floats.withUnsafeBufferPointer { buf in
                    guard let base = buf.baseAddress, count > 0 else { return }
                    var peak: Float = 0
                    vDSP_maxmgv(base, 1, &peak, vDSP_Length(count))
                    guard peak > 0.05 else { return }

                    if first == nil {
                        for index in 0..<count where abs(base[index]) > 0.05 {
                            first = startSeconds + Double(index) / sampleRate
                            break
                        }
                    }
                    for index in stride(from: count - 1, through: 0, by: -1) where abs(base[index]) > 0.05 {
                        last = startSeconds + Double(index) / sampleRate
                        break
                    }
                }
            }
            guard let first else { throw TestFailure("clip is silent") }
            return (first, last)
        }
    }

    private final class StereoFormatCache: @unchecked Sendable {
        private let lock = NSLock()
        private var cached: CMAudioFormatDescription?

        func format() throws -> CMAudioFormatDescription {
            lock.lock()
            if let existing = cached {
                lock.unlock()
                return existing
            }
            lock.unlock()

            let channels = 2
            var asbd = AudioStreamBasicDescription(
                mSampleRate: sampleRate,
                mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                mBytesPerPacket: UInt32(channels * 4),
                mFramesPerPacket: 1,
                mBytesPerFrame: UInt32(channels * 4),
                mChannelsPerFrame: UInt32(channels),
                mBitsPerChannel: 32,
                mReserved: 0
            )
            var created: CMAudioFormatDescription?
            guard CMAudioFormatDescriptionCreate(
                allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil,
                magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &created
            ) == noErr, let created else {
                throw TestFailure("audio format")
            }

            lock.lock()
            cached = created
            lock.unlock()
            return created
        }
    }

    private final class SimulatedClock: @unchecked Sendable {
        // @unchecked: only touched under `lock`.
        private let lock = NSLock()
        private var _now: CMTime
        init(_ now: CMTime) { _now = now }
        var now: CMTime {
            get { lock.lock(); defer { lock.unlock() }; return _now }
            set { lock.lock(); _now = newValue; lock.unlock() }
        }
    }

    private final class UncheckedBox<T>: @unchecked Sendable {
        let value: T
        init(_ value: T) { self.value = value }
    }

    private struct TestFailure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }
}
