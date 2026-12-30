import XCTest
@preconcurrency import AVFoundation
@preconcurrency import CoreMedia
import CoreVideo
import VideoToolbox
@testable import CompanionServer

final class CompanionMediaTranscoderTests: XCTestCase {
    func testProfileTranscodeDecisions() {
        let compat1080H264 = CompanionMediaProfile(
            width: 1920,
            height: 1080,
            codecType: kCMVideoCodecType_H264,
            isHDR: false,
            isFullRange: false
        )
        XCTAssertFalse(compat1080H264.needsTranscode)

        let hevc1440 = CompanionMediaProfile(
            width: 2560,
            height: 1440,
            codecType: kCMVideoCodecType_HEVC,
            isHDR: false,
            isFullRange: true
        )
        XCTAssertTrue(hevc1440.needsTranscode)
        XCTAssertEqual(hevc1440.targetDimensions.width, 1920)
        XCTAssertEqual(hevc1440.targetDimensions.height, 1080)

        let h2641080FullRange = CompanionMediaProfile(
            width: 1920,
            height: 1080,
            codecType: kCMVideoCodecType_H264,
            isHDR: false,
            isFullRange: true
        )
        XCTAssertTrue(h2641080FullRange.needsTranscode)

        let h2641080At60 = CompanionMediaProfile(
            width: 1920,
            height: 1080,
            codecType: kCMVideoCodecType_H264,
            isHDR: false,
            isFullRange: false,
            nominalFrameRate: 60
        )
        XCTAssertFalse(h2641080At60.needsTranscode)

        let h2641080At120 = CompanionMediaProfile(
            width: 1920,
            height: 1080,
            codecType: kCMVideoCodecType_H264,
            isHDR: false,
            isFullRange: false,
            nominalFrameRate: 120
        )
        XCTAssertTrue(h2641080At120.needsTranscode)

        XCTAssertEqual(CompanionMediaTranscoder.h264ProfileLevel(forFrameRate: 30), AVVideoProfileLevelH264High41)
        XCTAssertEqual(CompanionMediaTranscoder.h264ProfileLevel(forFrameRate: 41), kVTProfileLevel_H264_High_4_2 as String)
        XCTAssertEqual(CompanionMediaTranscoder.h264ProfileLevel(forFrameRate: 60), kVTProfileLevel_H264_High_4_2 as String)

        let ultrawide = CompanionMediaProfile.scaledDimensions(width: 3440, height: 1440)
        XCTAssertEqual(ultrawide.width, 1920)
        XCTAssertEqual(ultrawide.height, 804)
        XCTAssertEqual(ultrawide.width % 2, 0)
        XCTAssertEqual(ultrawide.height % 2, 0)

        let portrait = CompanionMediaProfile.scaledDimensions(width: 1440, height: 2560)
        XCTAssertEqual(portrait.width, 1080)
        XCTAssertEqual(portrait.height, 1920)

        let small720 = CompanionMediaProfile.scaledDimensions(width: 1280, height: 720)
        XCTAssertEqual(small720.width, 1280)
        XCTAssertEqual(small720.height, 720)
    }

    func testTranscodes1440pHEVCTo1080pH264VideoRangeAndCachesResult() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CompanionTranscoderTest-\(UUID().uuidString)", isDirectory: true)
        let cacheDir = tempDir.appendingPathComponent("cache", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sourceURL = tempDir.appendingPathComponent("clip_1440p_hevc.mp4")
        try await Self.writeSyntheticMP4(
            to: sourceURL,
            width: 2560,
            height: 1440,
            codec: .hevc,
            pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        )

        let rawSourceProfile = await CompanionMediaTranscoder.inspectVideoProfile(of: sourceURL)
        let sourceProfile = try XCTUnwrap(rawSourceProfile)
        XCTAssertEqual(sourceProfile.width, 2560)
        XCTAssertEqual(sourceProfile.height, 1440)
        XCTAssertEqual(sourceProfile.codecType, kCMVideoCodecType_HEVC)
        XCTAssertTrue(sourceProfile.needsTranscode)

        let transcoder = CompanionMediaTranscoder(cacheDirectory: cacheDir)
        let outputURL = await transcoder.prepareCompatibleMedia(for: sourceURL)
        XCTAssertNotEqual(outputURL, sourceURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.path))

        let rawOutputProfile = await CompanionMediaTranscoder.inspectVideoProfile(of: outputURL)
        let outputProfile = try XCTUnwrap(rawOutputProfile)
        XCTAssertEqual(outputProfile.width, 1920)
        XCTAssertEqual(outputProfile.height, 1080)
        XCTAssertEqual(outputProfile.codecType, kCMVideoCodecType_H264)
        XCTAssertFalse(outputProfile.isHDR)
        XCTAssertFalse(outputProfile.isFullRange)
        XCTAssertFalse(outputProfile.needsTranscode)

        // Second call should hit the disk cache and return the exact same file.
        let cachedURL = await transcoder.prepareCompatibleMedia(for: sourceURL)
        XCTAssertEqual(cachedURL, outputURL)

        // An already-compatible 1080p H.264 clip should be returned untouched.
        let directURL = await transcoder.prepareCompatibleMedia(for: outputURL)
        XCTAssertEqual(directURL, outputURL)
    }

    func testTranscodes1440pHighFrameRateHEVCTo1080p60H264() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CompanionTranscoderHighFPSTest-\(UUID().uuidString)", isDirectory: true)
        let cacheDir = tempDir.appendingPathComponent("cache", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 120 fps 1440p Full-Range HEVC (matches high-refresh Mac captures that
        // previously failed under H.264 High@L4.1 with kVTParameterErr -12902).
        let sourceURL = tempDir.appendingPathComponent("clip_1440p_120fps_hevc.mp4")
        try await Self.writeSyntheticMP4(
            to: sourceURL,
            width: 2560,
            height: 1440,
            codec: .hevc,
            pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            fps: 120,
            frameCount: 24
        )

        let transcoder = CompanionMediaTranscoder(cacheDirectory: cacheDir)
        let outputURL = await transcoder.prepareCompatibleMedia(for: sourceURL)
        XCTAssertNotEqual(outputURL, sourceURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.path))

        let rawOutputProfile = await CompanionMediaTranscoder.inspectVideoProfile(of: outputURL)
        let outputProfile = try XCTUnwrap(rawOutputProfile)
        XCTAssertEqual(outputProfile.width, 1920)
        XCTAssertEqual(outputProfile.height, 1080)
        XCTAssertEqual(outputProfile.codecType, kCMVideoCodecType_H264)
        XCTAssertFalse(outputProfile.isHDR)
        XCTAssertFalse(outputProfile.isFullRange)
        XCTAssertLessThanOrEqual(outputProfile.nominalFrameRate, 60.5)
        XCTAssertFalse(outputProfile.needsTranscode)
    }

    func testProgressiveHLSStreams1440pHEVCAndCachesVODPlaylist() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CompanionHLSTest-\(UUID().uuidString)", isDirectory: true)
        let cacheDir = tempDir.appendingPathComponent("hls-cache", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sourceURL = tempDir.appendingPathComponent("clip_1440p_60fps_hevc.mp4")
        try await Self.writeSyntheticMP4(
            to: sourceURL,
            width: 2560,
            height: 1440,
            codec: .hevc,
            pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            fps: 60,
            frameCount: 90,
            includeAACAudio: true
        )

        let streamer = CompanionHLSStreamer(cacheDirectory: cacheDir)
        let prep = await streamer.prepareStream(for: sourceURL)
        guard case .hls(let session) = prep else {
            XCTFail("Expected progressive HLS session for 1440p HEVC clip")
            return
        }

        // First segment must already be playable as soon as prepareStream returns.
        XCTAssertGreaterThanOrEqual(session.segmentCount, 1)
        let initURL = try XCTUnwrap(session.fileURL(forResource: "init.mp4"))
        let firstSegURL = try XCTUnwrap(session.fileURL(forResource: "seg_0.m4s"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: initURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: firstSegURL.path))
        XCTAssertNil(session.fileURL(forResource: "../secret.txt"))

        // Wait for background transcode to complete.
        let deadline = Date().addingTimeInterval(15)
        while !session.completed && Date() < deadline {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertTrue(session.completed)
        XCTAssertFalse(session.failed)

        let (playlistData, isComplete) = session.renderPlaylist(token: "tok123")
        XCTAssertTrue(isComplete)
        let playlist = try XCTUnwrap(String(data: playlistData, encoding: .utf8))
        XCTAssertTrue(playlist.contains("#EXTM3U"))
        XCTAssertTrue(playlist.contains("#EXT-X-VERSION:7"))
        XCTAssertTrue(playlist.contains("#EXT-X-MAP:URI=\"init.mp4?token=tok123\""))
        XCTAssertTrue(playlist.contains("seg_0.m4s?token=tok123"))
        XCTAssertTrue(playlist.contains("#EXT-X-ENDLIST"))

        // A fresh streamer pointing at the same cache directory must hit disk cache as VOD.
        let cachedStreamer = CompanionHLSStreamer(cacheDirectory: cacheDir)
        let cachedPrep = await cachedStreamer.prepareStream(for: sourceURL)
        guard case .hls(let cachedSession) = cachedPrep else {
            XCTFail("Expected disk-cached HLS session")
            return
        }
        let (cachedData, cachedComplete) = cachedSession.renderPlaylist(token: "tok456")
        XCTAssertTrue(cachedComplete)
        let cachedPlaylist = try XCTUnwrap(String(data: cachedData, encoding: .utf8))
        XCTAssertTrue(cachedPlaylist.contains("#EXT-X-PLAYLIST-TYPE:VOD"))
        XCTAssertTrue(cachedPlaylist.contains("#EXT-X-ENDLIST"))
    }

    func testDirectStreamDecisionForLightweight720pH264() {
        let light720 = CompanionMediaProfile(
            width: 1280,
            height: 720,
            codecType: kCMVideoCodecType_H264,
            isHDR: false,
            isFullRange: false,
            nominalFrameRate: 30
        )
        XCTAssertTrue(CompanionHLSStreamer.canStreamDirectly(
            profile: light720,
            fileSizeBytes: 5_000_000,
            durationSeconds: 10
        ))
        // High-bitrate 720p still benefits from 4 Mbps HLS preview.
        XCTAssertFalse(CompanionHLSStreamer.canStreamDirectly(
            profile: light720,
            fileSizeBytes: 20_000_000,
            durationSeconds: 10
        ))
        let heavy1080 = CompanionMediaProfile(
            width: 1920,
            height: 1080,
            codecType: kCMVideoCodecType_H264,
            isHDR: false,
            isFullRange: false,
            nominalFrameRate: 60
        )
        XCTAssertFalse(CompanionHLSStreamer.canStreamDirectly(
            profile: heavy1080,
            fileSizeBytes: 5_000_000,
            durationSeconds: 10
        ))
    }

    private static func writeSyntheticMP4(
        to url: URL,
        width: Int,
        height: Int,
        codec: AVVideoCodecType,
        pixelFormat: OSType,
        fps: Int32 = 30,
        frameCount: Int = 6,
        includeAACAudio: Bool = false
    ) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height
            ]
        )
        writer.add(input)

        var audioInput: AVAssetWriterInput?
        if includeAACAudio {
            let aInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 128_000
            ])
            aInput.expectsMediaDataInRealTime = false
            writer.add(aInput)
            audioInput = aInput
        }

        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        for frameIndex in 0..<frameCount {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            var pixelBuffer: CVPixelBuffer?
            let status = CVPixelBufferCreate(
                kCFAllocatorDefault,
                width,
                height,
                pixelFormat,
                nil,
                &pixelBuffer
            )
            XCTAssertEqual(status, kCVReturnSuccess)
            let buffer = try XCTUnwrap(pixelBuffer)
            let pts = CMTime(value: CMTimeValue(frameIndex), timescale: fps)
            XCTAssertTrue(adaptor.append(buffer, withPresentationTime: pts))
        }
        input.markAsFinished()

        if let audioInput {
            let totalDuration = Double(frameCount) / Double(fps)
            let totalSamples = max(1024, Int((totalDuration * 48_000).rounded()))
            let chunkFrames = 1024
            var asbd = AudioStreamBasicDescription(
                mSampleRate: 48_000,
                mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
                mBytesPerPacket: 4,
                mFramesPerPacket: 1,
                mBytesPerFrame: 4,
                mChannelsPerFrame: 2,
                mBitsPerChannel: 16,
                mReserved: 0
            )
            var formatDesc: CMAudioFormatDescription?
            CMAudioFormatDescriptionCreate(
                allocator: kCFAllocatorDefault,
                asbd: &asbd,
                layoutSize: 0,
                layout: nil,
                magicCookieSize: 0,
                magicCookie: nil,
                extensions: nil,
                formatDescriptionOut: &formatDesc
            )
            let audioFormat = try XCTUnwrap(formatDesc)
            var written = 0
            while written < totalSamples {
                while !audioInput.isReadyForMoreMediaData {
                    try await Task.sleep(nanoseconds: 5_000_000)
                }
                let frames = min(chunkFrames, totalSamples - written)
                let byteCount = frames * 4
                var blockBuffer: CMBlockBuffer?
                CMBlockBufferCreateWithMemoryBlock(
                    allocator: kCFAllocatorDefault,
                    memoryBlock: nil,
                    blockLength: byteCount,
                    blockAllocator: kCFAllocatorDefault,
                    customBlockSource: nil,
                    offsetToData: 0,
                    dataLength: byteCount,
                    flags: 0,
                    blockBufferOut: &blockBuffer
                )
                let block = try XCTUnwrap(blockBuffer)
                CMBlockBufferFillDataBytes(with: 0, blockBuffer: block, offsetIntoDestination: 0, dataLength: byteCount)
                var sampleBuffer: CMSampleBuffer?
                let pts = CMTime(value: CMTimeValue(written), timescale: 48_000)
                CMAudioSampleBufferCreateReadyWithPacketDescriptions(
                    allocator: kCFAllocatorDefault,
                    dataBuffer: block,
                    formatDescription: audioFormat,
                    sampleCount: frames,
                    presentationTimeStamp: pts,
                    packetDescriptions: nil,
                    sampleBufferOut: &sampleBuffer
                )
                let sb = try XCTUnwrap(sampleBuffer)
                XCTAssertTrue(audioInput.append(sb))
                written += frames
            }
            audioInput.markAsFinished()
        }

        await withCheckedContinuation { continuation in
            writer.finishWriting {
                continuation.resume()
            }
        }
        XCTAssertEqual(writer.status, .completed, "Writer failed: \(writer.error?.localizedDescription ?? "unknown")")
    }
}
