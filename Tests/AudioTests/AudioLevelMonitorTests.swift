import XCTest
@preconcurrency import CoreMedia
@testable import Audio

final class AudioLevelMonitorTests: XCTestCase {
    private func makePCMSampleBuffer(samples: [Float], channels: Int = 2, sampleRate: Double = 48_000) throws -> CMSampleBuffer {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(channels * MemoryLayout<Float>.size),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(channels * MemoryLayout<Float>.size),
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 32,
            mReserved: 0
        )
        var format: CMAudioFormatDescription?
        XCTAssertEqual(
            CMAudioFormatDescriptionCreate(
                allocator: kCFAllocatorDefault,
                asbd: &asbd,
                layoutSize: 0,
                layout: nil,
                magicCookieSize: 0,
                magicCookie: nil,
                extensions: nil,
                formatDescriptionOut: &format
            ),
            noErr
        )

        let byteCount = samples.count * MemoryLayout<Float>.size
        var block: CMBlockBuffer?
        XCTAssertEqual(
            CMBlockBufferCreateWithMemoryBlock(
                allocator: kCFAllocatorDefault,
                memoryBlock: nil,
                blockLength: byteCount,
                blockAllocator: kCFAllocatorDefault,
                customBlockSource: nil,
                offsetToData: 0,
                dataLength: byteCount,
                flags: kCMBlockBufferAssureMemoryNowFlag,
                blockBufferOut: &block
            ),
            noErr
        )
        let unwrappedBlock = try XCTUnwrap(block)
        samples.withUnsafeBytes { bytes in
            XCTAssertEqual(
                CMBlockBufferReplaceDataBytes(
                    with: bytes.baseAddress!,
                    blockBuffer: unwrappedBlock,
                    offsetIntoDestination: 0,
                    dataLength: byteCount
                ),
                noErr
            )
        }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(sampleRate)),
            presentationTimeStamp: CMTime(value: 1, timescale: 1),
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        XCTAssertEqual(
            CMSampleBufferCreateReady(
                allocator: kCFAllocatorDefault,
                dataBuffer: unwrappedBlock,
                formatDescription: format,
                sampleCount: samples.count / channels,
                sampleTimingEntryCount: 1,
                sampleTimingArray: &timing,
                sampleSizeEntryCount: 0,
                sampleSizeArray: nil,
                sampleBufferOut: &sampleBuffer
            ),
            noErr
        )
        return try XCTUnwrap(sampleBuffer)
    }

    func testRootMeanSquareMatchesExactAmplitude() throws {
        let buffer = try makePCMSampleBuffer(samples: [Float](repeating: 0.5, count: 1_024))
        let rms = try XCTUnwrap(AudioLevelMonitor.rootMeanSquare(of: buffer))
        XCTAssertEqual(rms, 0.5, accuracy: 1e-5)
    }

    func testSampleBufferRecordingIsSkippedWithoutAnActiveReaderAndActivatesImmediatelyOnSnapshot() throws {
        let monitor = AudioLevelMonitor()
        let loud = try makePCMSampleBuffer(samples: [Float](repeating: 0.5, count: 1_024))

        // Before any UI meter or Companion subscriber has polled `snapshot()`,
        // incoming buffers skip RMS math entirely.
        monitor.recordSystemAudio(loud)
        monitor.recordMicrophone(loud)

        let firstRead = monitor.snapshot()
        XCTAssertEqual(firstRead.systemAudio, 0, accuracy: 1e-6)
        XCTAssertEqual(firstRead.microphone, 0, accuracy: 1e-6)

        // Now that a reader is active, the very next buffers compute and report levels.
        monitor.recordSystemAudio(loud)
        monitor.recordMicrophone(loud)

        let secondRead = monitor.snapshot()
        let expectedLevel = AudioLevelMonitor.normalizedLevel(forRootMeanSquare: 0.5)
        XCTAssertEqual(secondRead.systemAudio, expectedLevel, accuracy: 1e-4)
        XCTAssertEqual(secondRead.microphone, expectedLevel, accuracy: 1e-4)
    }
}
