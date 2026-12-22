import Accelerate
import Foundation
@preconcurrency import AVFoundation
@preconcurrency import CoreMedia

enum AudioTrackMixError: Error {
    case noAudioSamples
    case unsupportedFormat
    case cannotCreateFormatDescription(OSStatus)
    case cannotCreateBlockBuffer(OSStatus)
    case cannotCopyAudioData(OSStatus)
    case cannotCreateSampleBuffer(OSStatus)
}

enum AudioTrackMixer {
    /// Capture stamps each buffer with the host clock, so consecutive buffers
    /// land a few microseconds early or late of where the previous one ended.
    /// Placed literally that rounds into one-sample overlaps (summed) and
    /// one-sample holes, which click. A buffer starting within this tolerance
    /// of the previous end is placed right after it. The error this allows
    /// cannot build up: once a buffer's own time is further off than the
    /// tolerance, it is placed at its own time again.
    static let continuityToleranceSeconds = 0.002

    static func continuityToleranceFrames(sampleRate: Int32) -> Double {
        (continuityToleranceSeconds * Double(sampleRate)).rounded()
    }

    /// Mixes the tracks onto one continuous timeline from zero (the first
    /// video frame) to `timelineEnd`, or to the last sample when it is nil.
    /// Regions no track covers come out as silence, and samples past
    /// `timelineEnd` are cut.
    static func merge(
        systemAudioSamples: [CMSampleBuffer],
        micAudioSamples: [CMSampleBuffer],
        timelineEnd: CMTime? = nil
    ) throws -> [CMSampleBuffer] {
        guard !systemAudioSamples.isEmpty || !micAudioSamples.isEmpty else {
            throw AudioTrackMixError.noAudioSamples
        }

        let systemTrack = try PCMTrack(samples: systemAudioSamples)
        let micTrack = try PCMTrack(samples: micAudioSamples)
        guard let sampleRate = systemTrack.sampleRate ?? micTrack.sampleRate else {
            throw AudioTrackMixError.unsupportedFormat
        }

        if let systemRate = systemTrack.sampleRate, systemRate != sampleRate {
            throw AudioTrackMixError.unsupportedFormat
        }
        if let micRate = micTrack.sampleRate, micRate != sampleRate {
            throw AudioTrackMixError.unsupportedFormat
        }

        // Mono or stereo out, whatever comes in: the clip's AAC track is never
        // wider, and wider sources are folded down in `mix`.
        let outputChannels = min(max(systemTrack.channelCount, micTrack.channelCount, 1), 2)
        let formatDescription = try makeFormatDescription(sampleRate: sampleRate, channels: outputChannels)
        let chunks = (systemTrack.chunks + micTrack.chunks)
        guard let firstFrame = chunks.map(\.startFrame).min(),
              let lastChunkFrame = chunks.map(\.endFrame).max(),
              lastChunkFrame > firstFrame else {
            throw AudioTrackMixError.noAudioSamples
        }
        var lastFrame = lastChunkFrame
        if let timelineEnd, timelineEnd.isNumeric {
            lastFrame = Int64((timelineEnd.seconds * Double(sampleRate)).rounded())
        }
        guard lastFrame > min(firstFrame, 0) else {
            throw AudioTrackMixError.noAudioSamples
        }

        let maxFramesPerBuffer = 2_048
        var outputBuffers: [CMSampleBuffer] = []
        // Anchor mixed audio to timeline zero (or firstFrame if earlier).
        // If the first audio chunk starts after video start (frame 0),
        // starting at 0 pads the lead-in with silence so the audio track in the MP4
        // always begins synchronously with video at t = 0, preventing muted lead-ins.
        var currentFrame = min(firstFrame, 0)
        var systemIndex = 0
        var micIndex = 0

        while currentFrame < lastFrame {
            let frameCount = min(maxFramesPerBuffer, Int(lastFrame - currentFrame))
            var mixed = [Float](repeating: 0, count: frameCount * outputChannels)

            mix(
                track: systemTrack,
                cursor: &systemIndex,
                output: &mixed,
                outputStartFrame: currentFrame,
                outputFrameCount: frameCount,
                outputChannels: outputChannels
            )
            mix(
                track: micTrack,
                cursor: &micIndex,
                output: &mixed,
                outputStartFrame: currentFrame,
                outputFrameCount: frameCount,
                outputChannels: outputChannels
            )

            var low: Float = -1
            var high: Float = 1
            let sampleCount = vDSP_Length(mixed.count)
            mixed.withUnsafeMutableBufferPointer { buffer in
                guard let base = buffer.baseAddress else { return }
                vDSP_vclip(base, 1, &low, &high, base, 1, sampleCount)
            }

            outputBuffers.append(
                try makeSampleBuffer(
                    samples: mixed,
                    frameCount: frameCount,
                    sampleRate: sampleRate,
                    startFrame: currentFrame,
                    formatDescription: formatDescription
                )
            )
            currentFrame += Int64(frameCount)
        }

        return outputBuffers
    }

    private static func mix(
        track: PCMTrack,
        cursor: inout Int,
        output: inout [Float],
        outputStartFrame: Int64,
        outputFrameCount: Int,
        outputChannels: Int
    ) {
        guard !track.chunks.isEmpty else { return }

        let outputEndFrame = outputStartFrame + Int64(outputFrameCount)
        while cursor < track.chunks.count, track.chunks[cursor].endFrame <= outputStartFrame {
            cursor += 1
        }

        var index = cursor
        while index < track.chunks.count {
            let chunk = track.chunks[index]
            guard chunk.startFrame < outputEndFrame else { break }

            let overlapStart = max(outputStartFrame, chunk.startFrame)
            let overlapEnd = min(outputEndFrame, chunk.endFrame)
            if overlapEnd > overlapStart {
                let frameCount = Int(overlapEnd - overlapStart)
                let sourceOffset = Int(overlapStart - chunk.startFrame)
                let outputOffset = Int(overlapStart - outputStartFrame)

                if chunk.channels == outputChannels {
                    let count = frameCount * outputChannels
                    let srcStart = sourceOffset * outputChannels
                    let dstStart = outputOffset * outputChannels
                    chunk.samples.withUnsafeBufferPointer { srcBuf in
                        output.withUnsafeMutableBufferPointer { dstBuf in
                            guard let srcBase = srcBuf.baseAddress,
                                  let dstBase = dstBuf.baseAddress else { return }
                            vDSP_vadd(
                                dstBase + dstStart, 1,
                                srcBase + srcStart, 1,
                                dstBase + dstStart, 1,
                                vDSP_Length(count)
                            )
                        }
                    }
                } else if chunk.channels > outputChannels {
                    // Fold extra channels onto the outputs in turn at full
                    // level (one live input among silent ones must not be
                    // turned down); the mix is clamped below.
                    let srcChannels = chunk.channels
                    chunk.samples.withUnsafeBufferPointer { srcBuf in
                        output.withUnsafeMutableBufferPointer { dstBuf in
                            guard let srcBase = srcBuf.baseAddress,
                                  let dstBase = dstBuf.baseAddress else { return }
                            for frame in 0..<frameCount {
                                let sourceBase = (sourceOffset + frame) * srcChannels
                                let outputBase = (outputOffset + frame) * outputChannels
                                for sourceChannel in 0..<srcChannels {
                                    dstBase[outputBase + (sourceChannel % outputChannels)] +=
                                        srcBase[sourceBase + sourceChannel]
                                }
                            }
                        }
                    }
                } else {
                    let srcChannels = chunk.channels
                    chunk.samples.withUnsafeBufferPointer { srcBuf in
                        output.withUnsafeMutableBufferPointer { dstBuf in
                            guard let srcBase = srcBuf.baseAddress,
                                  let dstBase = dstBuf.baseAddress else { return }
                            if srcChannels == 1, outputChannels == 2 {
                                for frame in 0..<frameCount {
                                    let sample = srcBase[sourceOffset + frame]
                                    let outIdx = (outputOffset + frame) * 2
                                    dstBase[outIdx] += sample
                                    dstBase[outIdx + 1] += sample
                                }
                            } else {
                                for frame in 0..<frameCount {
                                    let sourceFrame = sourceOffset + frame
                                    let outputFrame = outputOffset + frame
                                    for channel in 0..<outputChannels {
                                        let sourceChannel = srcChannels == 1
                                            ? 0
                                            : min(channel, srcChannels - 1)
                                        dstBase[(outputFrame * outputChannels) + channel] +=
                                            srcBase[(sourceFrame * srcChannels) + sourceChannel]
                                    }
                                }
                            }
                        }
                    }
                }
            }

            index += 1
        }
    }

    private static func makeFormatDescription(sampleRate: Int32, channels: Int) throws -> CMAudioFormatDescription {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: Float64(sampleRate),
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(channels * MemoryLayout<Float>.size),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(channels * MemoryLayout<Float>.size),
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: UInt32(MemoryLayout<Float>.size * 8),
            mReserved: 0
        )

        var formatDescription: CMAudioFormatDescription?
        let status = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &formatDescription
        )
        guard status == noErr, let formatDescription else {
            throw AudioTrackMixError.cannotCreateFormatDescription(status)
        }
        return formatDescription
    }

    private static func makeSampleBuffer(
        samples: [Float],
        frameCount: Int,
        sampleRate: Int32,
        startFrame: Int64,
        formatDescription: CMAudioFormatDescription
    ) throws -> CMSampleBuffer {
        let byteCount = samples.count * MemoryLayout<Float>.size
        var blockBuffer: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: byteCount,
            flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr, let blockBuffer else {
            throw AudioTrackMixError.cannotCreateBlockBuffer(status)
        }

        status = samples.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else {
                return OSStatus(kCMBlockBufferBadPointerParameterErr)
            }
            return CMBlockBufferReplaceDataBytes(
                with: baseAddress,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: byteCount
            )
        }
        guard status == noErr else {
            throw AudioTrackMixError.cannotCopyAudioData(status)
        }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(sampleRate)),
            presentationTimeStamp: CMTime(value: startFrame, timescale: CMTimeScale(sampleRate)),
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
            sampleCount: CMItemCount(frameCount),
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &sampleBuffer
        )
        guard status == noErr, let sampleBuffer else {
            throw AudioTrackMixError.cannotCreateSampleBuffer(status)
        }
        return sampleBuffer
    }
}

private struct PCMTrack {
    let chunks: [PCMChunk]
    let sampleRate: Int32?
    let channelCount: Int

    init(samples: [CMSampleBuffer]) throws {
        guard !samples.isEmpty else {
            chunks = []
            sampleRate = nil
            channelCount = 0
            return
        }

        var sampleRate: Int32?
        var maxChannelCount = 0
        var chunks: [PCMChunk] = []

        for sample in samples {
            guard let formatDescription = sample.formatDescription,
                  let asbdPointer = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription) else {
                throw AudioTrackMixError.unsupportedFormat
            }
            let asbd = asbdPointer.pointee
            let channels = Int(asbd.mChannelsPerFrame)
            let currentSampleRate = Int32(asbd.mSampleRate.rounded())
            let isNonInterleaved = asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
            guard channels > 0,
                  currentSampleRate > 0,
                  asbd.mFormatID == kAudioFormatLinearPCM,
                  asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0,
                  asbd.mFormatFlags & kAudioFormatFlagIsPacked != 0,
                  asbd.mBitsPerChannel == 32 else {
                throw AudioTrackMixError.unsupportedFormat
            }

            if let sampleRate, sampleRate != currentSampleRate {
                throw AudioTrackMixError.unsupportedFormat
            }
            sampleRate = currentSampleRate
            maxChannelCount = max(maxChannelCount, channels)

            guard let dataBuffer = sample.dataBuffer else {
                throw AudioTrackMixError.unsupportedFormat
            }

            let frameCount = CMSampleBufferGetNumSamples(sample)
            let byteCount = frameCount * channels * MemoryLayout<Float>.size
            let availableBytes = CMBlockBufferGetDataLength(dataBuffer)
            let copyByteCount = min(byteCount, availableBytes)
            guard byteCount > 0, copyByteCount > 0 else { continue }

            var storedFloats = [Float](repeating: 0, count: frameCount * channels)
            let status = storedFloats.withUnsafeMutableBytes { buffer in
                guard let baseAddress = buffer.baseAddress else {
                    return OSStatus(kCMBlockBufferBadPointerParameterErr)
                }
                return CMBlockBufferCopyDataBytes(
                    dataBuffer,
                    atOffset: 0,
                    dataLength: copyByteCount,
                    destination: baseAddress
                )
            }
            guard status == noErr else {
                throw AudioTrackMixError.cannotCopyAudioData(status)
            }
            let floats: [Float]
            if isNonInterleaved, channels > 1 {
                // ScreenCaptureKit commonly delivers stereo as planar Float32:
                // every frame for channel 0, followed by every frame for channel 1.
                // The mixer consumes interleaved samples, so convert explicitly.
                // Treating planar bytes as interleaved makes each channel advance
                // at twice the intended rate, producing the high-pitched audio
                // that prompted this conversion path.
                floats = Self.interleave(
                    storedFloats,
                    frameCount: frameCount,
                    channelCount: channels
                )
            } else {
                floats = storedFloats
            }

            let pts = CMSampleBufferGetPresentationTimeStamp(sample)
            guard pts.isValid else { continue }
            let startFrame = Int64((pts.seconds * Double(currentSampleRate)).rounded())
            chunks.append(
                PCMChunk(
                    startFrame: startFrame,
                    frameCount: frameCount,
                    channels: channels,
                    samples: floats
                )
            )
        }

        self.chunks = Self.snapToContinuousRuns(chunks.sorted { $0.startFrame < $1.startFrame }, sampleRate: sampleRate)
        self.sampleRate = sampleRate
        channelCount = maxChannelCount
    }

    private static func snapToContinuousRuns(_ chunks: [PCMChunk], sampleRate: Int32?) -> [PCMChunk] {
        guard let sampleRate, sampleRate > 0, chunks.count > 1 else { return chunks }
        let tolerance = Int64(AudioTrackMixer.continuityToleranceFrames(sampleRate: sampleRate))
        var snapped: [PCMChunk] = []
        snapped.reserveCapacity(chunks.count)
        for chunk in chunks {
            if let previous = snapped.last,
               chunk.startFrame != previous.endFrame,
               abs(chunk.startFrame - previous.endFrame) <= tolerance {
                snapped.append(PCMChunk(
                    startFrame: previous.endFrame,
                    frameCount: chunk.frameCount,
                    channels: chunk.channels,
                    samples: chunk.samples
                ))
            } else {
                snapped.append(chunk)
            }
        }
        // Moving a chunk forward can carry it past a neighbour that started
        // within the tolerance; `mix` walks chunks in start order and stops at
        // the first one past its window, so keep them sorted.
        return snapped.sorted { $0.startFrame < $1.startFrame }
    }

    private static func interleave(
        _ planarSamples: [Float],
        frameCount: Int,
        channelCount: Int
    ) -> [Float] {
        var interleaved = [Float](repeating: 0, count: planarSamples.count)
        planarSamples.withUnsafeBufferPointer { srcBuf in
            interleaved.withUnsafeMutableBufferPointer { dstBuf in
                guard let srcBase = srcBuf.baseAddress,
                      let dstBase = dstBuf.baseAddress else { return }
                for channel in 0..<channelCount {
                    let planeStart = channel * frameCount
                    for frame in 0..<frameCount {
                        dstBase[(frame * channelCount) + channel] = srcBase[planeStart + frame]
                    }
                }
            }
        }
        return interleaved
    }
}

private struct PCMChunk {
    let startFrame: Int64
    let frameCount: Int
    let channels: Int
    let samples: [Float]

    var endFrame: Int64 {
        startFrame + Int64(frameCount)
    }
}
