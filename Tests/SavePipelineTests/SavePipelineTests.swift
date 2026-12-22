import XCTest
import AVFoundation
import CoreMedia
@testable import Save
@testable import RingBuffer

final class SavePipelineTests: XCTestCase {

    // MARK: - ClipMetadata Tests

    func testDefaultOutputDirectory() {
        let dir = ClipMetadata.defaultOutputDirectory
        XCTAssertTrue(dir.path.contains("Movies/ReplayCap"))
    }

    func testCreateOutputDirectoryIfNeeded() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempDir.path))

        try ClipMetadata.createOutputDirectoryIfNeeded(tempDir)
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempDir.path))

        try? FileManager.default.removeItem(at: tempDir)
    }

    func testGenerateUniqueFileURL() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let url1 = try ClipMetadata.generateUniqueFileURL(in: tempDir)
        XCTAssertTrue(url1.lastPathComponent.hasPrefix("ReplayCap_"))
        XCTAssertTrue(url1.pathExtension == "mp4")

        try Data().write(to: url1)
        let url2 = try ClipMetadata.generateUniqueFileURL(in: tempDir)
        XCTAssertNotEqual(url1, url2)
        XCTAssertTrue(url2.lastPathComponent.contains("_1"))
    }

    func testScanClips() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let url = tempDir.appendingPathComponent("test.mp4")
        try Data([0x00, 0x00]).write(to: url)

        let clips = ClipMetadata.scanClips(in: tempDir)
        XCTAssertEqual(clips.count, 1)
        XCTAssertEqual(clips.first?.fileURL.lastPathComponent, "test.mp4")
    }

    func testScanClipsInMissingDirectoryReturnsEmpty() {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        XCTAssertTrue(ClipMetadata.scanClips(in: missing).isEmpty)
    }

    func testMakeMetadataItems() {
        let items = ClipMetadata.makeMetadataItems()
        XCTAssertEqual(items.count, 2)

        let values = items.compactMap { $0.stringValue }
        XCTAssertTrue(values.contains("ReplayCap"))
        // ISO8601 date string contains 'T' separator
        XCTAssertTrue(values.contains { $0.contains("T") })
    }

    // MARK: - ClipSaver Tests

    func testSaveClipThrowsNoSamples() async {
        let ringBuffer = VideoRingBuffer()
        let saver = ClipSaver(videoRingBuffer: ringBuffer)
        let outputDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)

        do {
            _ = try await saver.saveClip(lastSeconds: 30, outputDirectory: outputDir)
            XCTFail("Expected noSamples error")
        } catch ClipSaveError.noSamples {
            // expected
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testTimelineOffsetAnchorsToVideoStartWhenAudioStartsEarlier() {
        let timescale: CMTimeScale = 600
        let videoStart = CMTime(seconds: 10.0, preferredTimescale: timescale)
        let systemAudioStart = CMTime(seconds: 9.0, preferredTimescale: timescale)
        let micAudioStart = CMTime(seconds: 9.4, preferredTimescale: timescale)

        let offset = ClipSaver.timelineOffset(
            videoStartPTS: videoStart,
            systemAudioStartPTS: systemAudioStart,
            micAudioStartPTS: micAudioStart
        )

        XCTAssertEqual(offset.seconds, videoStart.seconds, accuracy: 0.0001)
    }

    func testTimelineOffsetFallsBackToAudioWhenVideoIsInvalid() {
        let timescale: CMTimeScale = 600
        let invalidVideoStart = CMTime.invalid
        let systemAudioStart = CMTime(seconds: 4.2, preferredTimescale: timescale)
        let micAudioStart = CMTime(seconds: 4.7, preferredTimescale: timescale)

        let offset = ClipSaver.timelineOffset(
            videoStartPTS: invalidVideoStart,
            systemAudioStartPTS: systemAudioStart,
            micAudioStartPTS: micAudioStart
        )

        XCTAssertEqual(offset.seconds, systemAudioStart.seconds, accuracy: 0.0001)
    }

    func testAudioExtractionRangeAlignsToVideoStartAndEnd() {
        let timescale: CMTimeScale = 600
        let videoStart = CMTime(seconds: 18.5, preferredTimescale: timescale)
        let videoEnd = CMTime(seconds: 50.0, preferredTimescale: timescale)

        let range = ClipSaver.audioExtractionRange(videoStartPTS: videoStart, videoEndPTS: videoEnd)

        XCTAssertEqual(range.startPTS, 18.5, accuracy: 0.0001)
        XCTAssertEqual(range.endPTS, 50.0, accuracy: 0.0001)
    }

    func testAudioExtractionRangePreventsLeadingMutedGapWhenVideoSnapsToKeyframe() throws {
        // Suppose replay window requested is 30s and video ends at 50.0s.
        // Due to keyframe snapping (GOP ~2s), video starts at 18.5s rather than 20.0s.
        let timescale: CMTimeScale = 600
        let videoStart = CMTime(seconds: 18.5, preferredTimescale: timescale)
        let videoEnd = CMTime(seconds: 50.0, preferredTimescale: timescale)

        let audioBuffer = AudioRingBuffer(timeCap: 35.0, memoryCap: 50_000_000)
        // Add audio samples from 18.0s to 50.0s every 0.5s
        for second in stride(from: 18.0, through: 50.0, by: 0.5) {
            let sample = try makePCMSampleBuffer(
                samples: [0.1, 0.1],
                channels: 2,
                startFrame: Int64(second * 48_000)
            )
            audioBuffer.append(sample)
        }

        // Aligning audio to videoStartPTS (18.5s)
        let range = ClipSaver.audioExtractionRange(videoStartPTS: videoStart, videoEndPTS: videoEnd)
        let extractedAudio = audioBuffer.samples(between: range.startPTS, and: range.endPTS)

        guard let firstAudio = extractedAudio.first else {
            XCTFail("Expected extracted audio samples")
            return
        }

        let firstAudioPTS = CMSampleBufferGetPresentationTimeStamp(firstAudio)
        XCTAssertEqual(firstAudioPTS.seconds, 18.5, accuracy: 0.0001)

        // Retiming with timelineOffset anchored to videoStart
        let offset = ClipSaver.timelineOffset(
            videoStartPTS: videoStart,
            systemAudioStartPTS: firstAudioPTS,
            micAudioStartPTS: nil
        )
        let retimedAudioStartPTS = CMTimeSubtract(firstAudioPTS, offset)

        // Retimed audio must start at 0.0s alongside video, not with a 1.5s muted lead-in
        XCTAssertEqual(retimedAudioStartPTS.seconds, 0.0, accuracy: 0.0001)
    }

    func testAudioTrackMixerCombinesOverlappingTracks() throws {
        let system = try makePCMSampleBuffer(
            samples: [0.25, 0.25, 0.25, 0.25],
            channels: 2,
            startFrame: 0
        )
        let mic = try makePCMSampleBuffer(
            samples: [0.5, 0.5],
            channels: 1,
            startFrame: 0
        )

        let merged = try AudioTrackMixer.merge(systemAudioSamples: [system], micAudioSamples: [mic])

        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(CMSampleBufferGetNumSamples(merged[0]), 2)
        XCTAssertEqual(channelCount(for: merged[0]), 2)
        XCTAssertEqual(floatSamples(in: merged[0]), [0.75, 0.75, 0.75, 0.75])
    }

    func testAudioTrackMixerPreservesMicOffset() throws {
        let system = try makePCMSampleBuffer(
            samples: [0.25, 0.25, 0.25, 0.25],
            channels: 2,
            startFrame: 0
        )
        let mic = try makePCMSampleBuffer(
            samples: [0.5],
            channels: 1,
            startFrame: 1
        )

        let merged = try AudioTrackMixer.merge(systemAudioSamples: [system], micAudioSamples: [mic])

        XCTAssertEqual(floatSamples(in: merged[0]), [0.25, 0.25, 0.75, 0.75])
    }

    func testAudioTrackMixerInterleavesPlanarSystemAudio() throws {
        let system = try makePCMSampleBuffer(
            // Two planar frames: left [0.1, 0.2], right [0.3, 0.4].
            samples: [0.1, 0.2, 0.3, 0.4],
            channels: 2,
            startFrame: 0,
            nonInterleaved: true
        )
        let mic = try makePCMSampleBuffer(
            samples: [0, 0],
            channels: 1,
            startFrame: 0
        )

        let merged = try AudioTrackMixer.merge(systemAudioSamples: [system], micAudioSamples: [mic])

        XCTAssertEqual(floatSamples(in: merged[0]), [0.1, 0.3, 0.2, 0.4])
    }

    func testAudioTrackMixerPadsLeadInSilenceWhenAllChunksStartAfterZero() throws {
        // Both system and mic start at frame 2 (delay after timeline zero)
        let system = try makePCMSampleBuffer(
            samples: [0.3, 0.3],
            channels: 2,
            startFrame: 2
        )
        let mic = try makePCMSampleBuffer(
            samples: [0.2],
            channels: 1,
            startFrame: 2
        )

        let merged = try AudioTrackMixer.merge(systemAudioSamples: [system], micAudioSamples: [mic])

        XCTAssertFalse(merged.isEmpty)
        // First buffer must start at frame 0 (t = 0.0s)
        let firstPTS = CMSampleBufferGetPresentationTimeStamp(merged[0])
        XCTAssertEqual(firstPTS.seconds, 0.0, accuracy: 0.0001)

        // Frames 0 and 1 must be silence [0, 0, 0, 0], and frame 2 should be mixed [0.5, 0.5]
        let samples = floatSamples(in: merged[0])
        XCTAssertEqual(samples.count, 6) // 3 frames * 2 channels
        XCTAssertEqual(samples[0], 0.0, accuracy: 0.0001) // frame 0 left
        XCTAssertEqual(samples[1], 0.0, accuracy: 0.0001) // frame 0 right
        XCTAssertEqual(samples[2], 0.0, accuracy: 0.0001) // frame 1 left
        XCTAssertEqual(samples[3], 0.0, accuracy: 0.0001) // frame 1 right
        XCTAssertEqual(samples[4], 0.5, accuracy: 0.0001) // frame 2 left
        XCTAssertEqual(samples[5], 0.5, accuracy: 0.0001) // frame 2 right
    }

    func testAudioTrackMixerHandlesUnderallocatedNonInterleavedSilenceBuffer() throws {
        // Simulates a non-interleaved stereo buffer whose blockBuffer was sized using
        // planar mBytesPerFrame (4 bytes) instead of channels * 4 bytes (8 bytes).
        let frameCount = 4
        let channels = 2
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 48_000,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4,
            mFramesPerPacket: 1,
            mBytesPerFrame: 4,
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 32,
            mReserved: 0
        )
        var formatDescription: CMAudioFormatDescription?
        XCTAssertEqual(
            CMAudioFormatDescriptionCreate(
                allocator: kCFAllocatorDefault,
                asbd: &asbd,
                layoutSize: 0,
                layout: nil,
                magicCookieSize: 0,
                magicCookie: nil,
                extensions: nil,
                formatDescriptionOut: &formatDescription
            ),
            noErr
        )
        let shortByteCount = frameCount * Int(asbd.mBytesPerFrame) // 16 bytes instead of 32
        var blockBuffer: CMBlockBuffer?
        XCTAssertEqual(
            CMBlockBufferCreateWithMemoryBlock(
                allocator: kCFAllocatorDefault,
                memoryBlock: nil,
                blockLength: shortByteCount,
                blockAllocator: kCFAllocatorDefault,
                customBlockSource: nil,
                offsetToData: 0,
                dataLength: shortByteCount,
                flags: kCMBlockBufferAssureMemoryNowFlag,
                blockBufferOut: &blockBuffer
            ),
            noErr
        )
        XCTAssertEqual(CMBlockBufferFillDataBytes(with: 0, blockBuffer: blockBuffer!, offsetIntoDestination: 0, dataLength: shortByteCount), noErr)
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 48_000),
            presentationTimeStamp: .zero,
            decodeTimeStamp: .invalid
        )
        var systemSilence: CMSampleBuffer?
        XCTAssertEqual(
            CMSampleBufferCreateReady(
                allocator: kCFAllocatorDefault,
                dataBuffer: blockBuffer,
                formatDescription: formatDescription,
                sampleCount: frameCount,
                sampleTimingEntryCount: 1,
                sampleTimingArray: &timing,
                sampleSizeEntryCount: 0,
                sampleSizeArray: nil,
                sampleBufferOut: &systemSilence
            ),
            noErr
        )

        let mic = try makePCMSampleBuffer(
            samples: [0.25, 0.25, 0.25, 0.25],
            channels: 1,
            startFrame: 0
        )

        let merged = try AudioTrackMixer.merge(
            systemAudioSamples: [systemSilence!],
            micAudioSamples: [mic]
        )
        XCTAssertEqual(merged.count, 1)
    }

    /// A four-channel source comes out as stereo, each input at full level.
    func testAudioTrackMixerFoldsWideSourcesToStereo() throws {
        let frames = 4
        var samples: [Float] = []
        for _ in 0..<frames { samples += [0.4, 0.2, 0.4, 0.2] }
        let wide = try makePCMSampleBuffer(samples: samples, channels: 4, startFrame: 0)

        let merged = try AudioTrackMixer.merge(systemAudioSamples: [], micAudioSamples: [wide])
        let output = try XCTUnwrap(merged.first)
        XCTAssertEqual(channelCount(for: output), 2)
        let values = floatSamples(in: output)
        XCTAssertEqual(values.count, frames * 2)
        // Each output channel sums two sources at full level.
        XCTAssertEqual(values[0], 0.8, accuracy: 0.0001)
        XCTAssertEqual(values[1], 0.4, accuracy: 0.0001)
    }

    /// Host-clock stamps land microseconds off the previous buffer's end.
    /// The mixed track must stay one continuous tone, with no summed or
    /// missing samples where buffers meet.
    func testAudioTrackMixerJoinsJitteredBuffersSeamlessly() throws {
        let frames = 1_024
        var buffers: [CMSampleBuffer] = []
        var phase = 0.0
        for index in 0..<200 {
            var samples: [Float] = []
            for _ in 0..<frames {
                let value = Float(sin(phase) * 0.5)
                samples += [value, value]
                phase += 2 * Double.pi * 1_000 / 48_000
            }
            // Alternate a few microseconds early and late, as host stamps do.
            let jitter = index % 2 == 0 ? -3e-6 : 2e-6
            let seconds = Double(index * frames) / 48_000 + 0.45 / 48_000 + jitter
            buffers.append(try makePCMSampleBuffer(
                samples: samples,
                channels: 2,
                startTime: CMTime(seconds: seconds, preferredTimescale: 1_000_000_000)
            ))
        }

        let merged = try AudioTrackMixer.merge(systemAudioSamples: buffers, micAudioSamples: [])
        let mono = merged.flatMap { floatSamples(in: $0) }.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
        // A 1 kHz tone at 48 kHz moves at most 0.5 * 2π/48 ≈ 0.066 per sample.
        var discontinuities = 0
        for index in 1..<mono.count where abs(mono[index] - mono[index - 1]) > 0.08 {
            discontinuities += 1
        }
        XCTAssertEqual(discontinuities, 0)
    }

    /// A short buffer snapped forward can pass a neighbour that started within
    /// the tolerance; that neighbour must still be mixed in full.
    func testAudioTrackMixerKeepsChunksInOrderAfterSnapping() throws {
        let first = try makePCMSampleBuffer(samples: [Float](repeating: 0.1, count: 1_024 * 2), channels: 2, startFrame: 1_034)
        let short = try makePCMSampleBuffer(samples: [Float](repeating: 0.1, count: 200 * 2), channels: 2, startFrame: 2_034)
        let third = try makePCMSampleBuffer(samples: [Float](repeating: 0.3, count: 1_024 * 2), channels: 2, startFrame: 2_040)

        let merged = try AudioTrackMixer.merge(systemAudioSamples: [first, short, third], micAudioSamples: [])
        let mono = merged.flatMap { floatSamples(in: $0) }.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
        // Frames 2040-2047 sit under both `short` (snapped to 2058...) and
        // `third`; at least `third` must be there.
        for frame in 2_040..<2_048 {
            XCTAssertGreaterThanOrEqual(mono[frame], 0.3 - 0.0001, "frame \(frame)")
        }
    }

    /// Snapping must not let a slow clock difference build up: a source
    /// running 100 ppm fast stays within the tolerance of its own timestamps.
    func testAudioTrackMixerSnappingDoesNotAccumulateDrift() throws {
        let frames = 1_024
        var buffers: [CMSampleBuffer] = []
        for index in 0..<2_000 {
            let marker: Float = index == 1_999 ? 1 : 0.1
            let samples = [Float](repeating: marker, count: frames * 2)
            let seconds = Double(index * frames) / 48_000 * 1.0001
            buffers.append(try makePCMSampleBuffer(
                samples: samples,
                channels: 2,
                startTime: CMTime(seconds: seconds, preferredTimescale: 1_000_000_000)
            ))
        }
        let merged = try AudioTrackMixer.merge(systemAudioSamples: buffers, micAudioSamples: [])
        var markerFrame: Int?
        var frameOffset = 0
        for sampleBuffer in merged {
            let samples = floatSamples(in: sampleBuffer)
            let stereoFrames = samples.count / 2
            samples.withUnsafeBufferPointer { buf in
                guard let base = buf.baseAddress else { return }
                for frame in 0..<stereoFrames {
                    if base[frame * 2] > 0.5 {
                        markerFrame = frameOffset + frame
                        return
                    }
                }
            }
            if markerFrame != nil { break }
            frameOffset += stereoFrames
        }
        let foundMarkerFrame = try XCTUnwrap(markerFrame)
        let expected = Double(1_999 * frames) * 1.0001
        XCTAssertEqual(Double(foundMarkerFrame), expected, accuracy: AudioTrackMixer.continuityToleranceFrames(sampleRate: 48_000) + 1)
    }

    private func makePCMSampleBuffer(
        samples: [Float],
        channels: Int,
        startTime: CMTime
    ) throws -> CMSampleBuffer {
        let buffer = try makePCMSampleBuffer(samples: samples, channels: channels, startFrame: 0)
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 48_000),
            presentationTimeStamp: startTime,
            decodeTimeStamp: .invalid
        )
        var retimed: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: buffer,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleBufferOut: &retimed
        ), noErr)
        return try XCTUnwrap(retimed)
    }

    private func makePCMSampleBuffer(
        samples: [Float],
        channels: Int,
        startFrame: Int64,
        sampleRate: Int32 = 48_000,
        nonInterleaved: Bool = false
    ) throws -> CMSampleBuffer {
        let bytesPerFrame = nonInterleaved
            ? MemoryLayout<Float>.size
            : channels * MemoryLayout<Float>.size
        var asbd = AudioStreamBasicDescription(
            mSampleRate: Float64(sampleRate),
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat
                | kAudioFormatFlagIsPacked
                | (nonInterleaved ? kAudioFormatFlagIsNonInterleaved : 0),
            mBytesPerPacket: UInt32(bytesPerFrame),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(bytesPerFrame),
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: UInt32(MemoryLayout<Float>.size * 8),
            mReserved: 0
        )

        var formatDescription: CMAudioFormatDescription?
        XCTAssertEqual(CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &formatDescription
        ), noErr)
        guard let formatDescription else {
            throw AudioTrackMixError.unsupportedFormat
        }

        let byteCount = samples.count * MemoryLayout<Float>.size
        var blockBuffer: CMBlockBuffer?
        XCTAssertEqual(CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: byteCount,
            flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &blockBuffer
        ), noErr)
        guard let blockBuffer else {
            throw AudioTrackMixError.cannotCreateBlockBuffer(-1)
        }

        let copyStatus = samples.withUnsafeBytes { rawBuffer in
            CMBlockBufferReplaceDataBytes(
                with: rawBuffer.baseAddress!,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: byteCount
            )
        }
        XCTAssertEqual(copyStatus, noErr)

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(sampleRate)),
            presentationTimeStamp: CMTime(value: startFrame, timescale: CMTimeScale(sampleRate)),
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        let createStatus = CMSampleBufferCreate(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: formatDescription,
            sampleCount: CMItemCount(samples.count / channels),
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &sampleBuffer
        )
        XCTAssertEqual(createStatus, noErr)
        guard let sampleBuffer else {
            throw AudioTrackMixError.cannotCreateSampleBuffer(createStatus)
        }
        return sampleBuffer
    }

    private func channelCount(for sampleBuffer: CMSampleBuffer) -> Int {
        guard let formatDescription = sampleBuffer.formatDescription,
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription) else {
            return 0
        }
        return Int(asbd.pointee.mChannelsPerFrame)
    }

    private func floatSamples(in sampleBuffer: CMSampleBuffer) -> [Float] {
        guard let dataBuffer = sampleBuffer.dataBuffer else { return [] }
        let byteCount = CMBlockBufferGetDataLength(dataBuffer)
        let floatCount = byteCount / MemoryLayout<Float>.size
        var floats = [Float](repeating: 0, count: floatCount)
        let status = floats.withUnsafeMutableBytes { rawBuffer in
            CMBlockBufferCopyDataBytes(
                dataBuffer,
                atOffset: 0,
                dataLength: floatCount * MemoryLayout<Float>.size,
                destination: rawBuffer.baseAddress!
            )
        }
        guard status == noErr else { return [] }
        return floats
    }
}
