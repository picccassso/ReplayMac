import Foundation
@preconcurrency import AVFoundation
@preconcurrency import CoreMedia
import CoreVideo
import CryptoKit
import UniformTypeIdentifiers
import VideoToolbox
import os.log

private let hlsLogger = Logger(subsystem: "com.replaycap", category: "CompanionHLSStreamer")

/// Thread-safe state for an active or cached segmented fMP4 HLS stream.
/// Segments are written completely to disk before being published to the
/// dynamic `.m3u8` playlist, allowing playback to start as soon as the first
/// segment (~1s) is encoded while the rest of the clip finishes in the background.
final class CompanionHLSStreamSession: @unchecked Sendable {
    struct Segment: Codable, Equatable, Sendable {
        let filename: String
        let duration: Double
    }

    struct Manifest: Codable, Equatable, Sendable {
        let segments: [Segment]
    }

    let directoryURL: URL
    private let startedAsVOD: Bool
    private let lock = NSLock()
    private var hasInitSegment: Bool
    private var segments: [Segment]
    private var isComplete: Bool
    private var failureError: String?
    private var readyContinuations: [CheckedContinuation<Bool, Never>] = []

    /// Creates a new live (in-progress) HLS session backed by `directoryURL`.
    init(directoryURL: URL) {
        self.directoryURL = directoryURL
        self.startedAsVOD = false
        self.hasInitSegment = false
        self.segments = []
        self.isComplete = false
    }

    /// Creates a pre-completed VOD session loaded from disk cache.
    init(directoryURL: URL, cachedSegments: [Segment]) {
        self.directoryURL = directoryURL
        self.startedAsVOD = true
        self.hasInitSegment = true
        self.segments = cachedSegments
        self.isComplete = true
    }

    var segmentCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return segments.count
    }

    var completed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isComplete
    }

    var failed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return failureError != nil
    }

    func waitUntilPlayable() async -> Bool {
        await withCheckedContinuation { continuation in
            lock.lock()
            if hasInitSegment && !segments.isEmpty {
                lock.unlock()
                continuation.resume(returning: true)
                return
            }
            if failureError != nil || isComplete {
                lock.unlock()
                continuation.resume(returning: false)
                return
            }
            readyContinuations.append(continuation)
            lock.unlock()
        }
    }

    func recordInitSegment(_ data: Data) throws {
        let initURL = directoryURL.appendingPathComponent("init.mp4")
        try data.write(to: initURL, options: .atomic)

        lock.lock()
        hasInitSegment = true
        let shouldWake = !segments.isEmpty
        let continuations = shouldWake ? drainContinuationsLocked() : []
        lock.unlock()

        for continuation in continuations {
            continuation.resume(returning: true)
        }
    }

    func recordMediaSegment(_ data: Data, duration: Double) throws {
        let safeDuration = (duration.isFinite && duration > 0.05) ? duration : 1.0

        lock.lock()
        let nextIndex = segments.count
        lock.unlock()

        let filename = "seg_\(nextIndex).m4s"
        let segmentURL = directoryURL.appendingPathComponent(filename)
        try data.write(to: segmentURL, options: .atomic)

        lock.lock()
        segments.append(Segment(filename: filename, duration: safeDuration))
        let shouldWake = hasInitSegment && segments.count == 1
        let continuations = shouldWake ? drainContinuationsLocked() : []
        lock.unlock()

        for continuation in continuations {
            continuation.resume(returning: true)
        }
    }

    func markComplete() {
        lock.lock()
        let snapshotSegments = segments
        let playable = hasInitSegment && !snapshotSegments.isEmpty
        isComplete = true
        let continuations = drainContinuationsLocked()
        lock.unlock()

        if playable {
            let manifest = Manifest(segments: snapshotSegments)
            if let data = try? JSONEncoder().encode(manifest) {
                let manifestURL = directoryURL.appendingPathComponent("manifest.json")
                try? data.write(to: manifestURL, options: .atomic)
            }
        }

        for continuation in continuations {
            continuation.resume(returning: playable)
        }
    }

    func markFailed(_ message: String) {
        lock.lock()
        failureError = message
        let continuations = drainContinuationsLocked()
        lock.unlock()

        for continuation in continuations {
            continuation.resume(returning: false)
        }
    }

    private func drainContinuationsLocked() -> [CheckedContinuation<Bool, Never>] {
        let pending = readyContinuations
        readyContinuations.removeAll()
        return pending
    }

    /// Resolves a published segment or initialization file within this session.
    /// Rejects any unpublished or out-of-directory resource names.
    func fileURL(forResource resource: String) -> URL? {
        guard !resource.isEmpty,
              !resource.contains("/"),
              !resource.contains("..") else {
            return nil
        }

        lock.lock()
        let allowed: Bool
        if resource == "init.mp4" {
            allowed = hasInitSegment
        } else {
            allowed = segments.contains { $0.filename == resource }
        }
        lock.unlock()

        guard allowed else { return nil }
        return directoryURL.appendingPathComponent(resource)
    }

    /// Renders a valid RFC 8216 HLS v7 fMP4 playlist embedding `token` on each
    /// segment URI so AVPlayer and ExoPlayer authenticate every request natively.
    func renderPlaylist(token: String) -> (data: Data, isComplete: Bool) {
        lock.lock()
        let snapshotInit = hasInitSegment
        let snapshotSegments = segments
        let snapshotComplete = isComplete
        lock.unlock()

        let maxSegDuration = snapshotSegments.map(\.duration).max() ?? 1.0
        // Keep TARGETDURATION stable across EVENT playlist refreshes (RFC 8216 §4.3.3.1).
        // With 1s keyframes, segments are ~1s; 4s absorbs occasional static/idle frames.
        let targetDuration: Int
        if startedAsVOD {
            targetDuration = max(1, Int(ceil(maxSegDuration)))
        } else {
            targetDuration = max(4, Int(ceil(maxSegDuration)))
        }

        let playlistType = startedAsVOD ? "VOD" : "EVENT"
        var lines: [String] = [
            "#EXTM3U",
            "#EXT-X-VERSION:7",
            "#EXT-X-PLAYLIST-TYPE:\(playlistType)",
            "#EXT-X-TARGETDURATION:\(targetDuration)",
            "#EXT-X-MEDIA-SEQUENCE:0",
            "#EXT-X-INDEPENDENT-SEGMENTS"
        ]

        if snapshotInit {
            lines.append("#EXT-X-MAP:URI=\"init.mp4?token=\(token)\"")
        }

        for segment in snapshotSegments {
            lines.append(String(format: "#EXTINF:%.6f,", segment.duration))
            lines.append("\(segment.filename)?token=\(token)")
        }

        if snapshotComplete {
            lines.append("#EXT-X-ENDLIST")
        }

        lines.append("")
        return (Data(lines.joined(separator: "\n").utf8), snapshotComplete)
    }
}

/// Result of preparing a clip for low-latency companion streaming.
enum CompanionStreamPreparation: Sendable {
    case hls(CompanionHLSStreamSession)
    case directFile(URL)
    case fallbackToMP4
}

/// Streams clips to mobile/tablet companions using lightweight 720p30 SDR H.264
/// (~4 Mbps) progressive fMP4 HLS so playback begins after the first ~1s segment
/// instead of blocking until the entire clip finishes transcoding.
actor CompanionHLSStreamer {
    private static let cacheVersion = "hls_h264_720p30_sdr_v1"
    private static let maxCachedStreams = 15

    static let maxLongEdge = 1280
    static let maxShortEdge = 720
    static let maxOutputFrameRate = 30
    static let targetBitrate = 4_000_000
    static let directStreamMaxBitrate: Double = 6_000_000
    static let segmentIntervalSeconds: Double = 1.0
    private static let minVideoFrameInterval: Double = (1.0 / Double(maxOutputFrameRate)) - 0.002

    private let cacheDirectory: URL
    private var activeSessions: [String: CompanionHLSStreamSession] = [:]
    private var activeTasks: [String: Task<Void, Never>] = [:]

    init(cacheDirectory: URL? = nil) {
        if let cacheDirectory {
            self.cacheDirectory = cacheDirectory
        } else {
            self.cacheDirectory = FileManager.default.temporaryDirectory
                .appendingPathComponent("ReplayMacCompanionHLSCache", isDirectory: true)
        }
    }

    /// Returns whether a clip is already lightweight enough to stream directly
    /// as MP4 without HLS preview transcoding (<= 720p30 H.264 SDR Video-Range
    /// and reasonable bitrate).
    static func canStreamDirectly(profile: CompanionMediaProfile, fileSizeBytes: Int64?, durationSeconds: Double?) -> Bool {
        guard profile.codecType == kCMVideoCodecType_H264,
              !profile.isHDR,
              !profile.isFullRange else {
            return false
        }
        if profile.nominalFrameRate.isFinite && profile.nominalFrameRate > Double(maxOutputFrameRate) + 0.5 {
            return false
        }
        let longEdge = max(profile.width, profile.height)
        let shortEdge = min(profile.width, profile.height)
        guard longEdge <= maxLongEdge && shortEdge <= maxShortEdge else {
            return false
        }
        if let fileSizeBytes, let durationSeconds, durationSeconds > 1.0 {
            let avgBitrate = (Double(fileSizeBytes) * 8.0) / durationSeconds
            if avgBitrate > directStreamMaxBitrate {
                return false
            }
        }
        return true
    }

    /// Starts (or joins) progressive HLS transcoding for `sourceURL` and returns
    /// as soon as the first playable segment is on disk, or immediately on cache hit.
    func prepareStream(for sourceURL: URL) async -> CompanionStreamPreparation {
        guard let profile = await CompanionMediaTranscoder.inspectVideoProfile(of: sourceURL) else {
            return .directFile(sourceURL)
        }

        let fileSize = (try? FileManager.default.attributesOfItem(atPath: sourceURL.path)[.size] as? NSNumber)?.int64Value
        let duration = await Self.inspectDuration(of: sourceURL)
        if Self.canStreamDirectly(profile: profile, fileSizeBytes: fileSize, durationSeconds: duration) {
            return .directFile(sourceURL)
        }

        let session = startOrReuseSession(for: sourceURL, profile: profile, priority: .userInitiated)
        let playable = await session.waitUntilPlayable()
        if playable {
            return .hls(session)
        }
        return .fallbackToMP4
    }

    /// Begins preparing the 720p HLS preview cache in the background without
    /// waiting for completion. Safe to call repeatedly; deduplicates per clip.
    func prewarm(for sourceURL: URL) async {
        guard let profile = await CompanionMediaTranscoder.inspectVideoProfile(of: sourceURL) else {
            return
        }
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: sourceURL.path)[.size] as? NSNumber)?.int64Value
        let duration = await Self.inspectDuration(of: sourceURL)
        guard !Self.canStreamDirectly(profile: profile, fileSizeBytes: fileSize, durationSeconds: duration) else {
            return
        }
        _ = startOrReuseSession(for: sourceURL, profile: profile, priority: .utility)
    }

    func clearCache() {
        activeTasks.values.forEach { $0.cancel() }
        activeTasks.removeAll()
        activeSessions.removeAll()
        try? FileManager.default.removeItem(at: cacheDirectory)
    }

    // MARK: - Session Lifecycle

    private func startOrReuseSession(
        for sourceURL: URL,
        profile: CompanionMediaProfile,
        priority: TaskPriority
    ) -> CompanionHLSStreamSession {
        let key = Self.cacheKey(for: sourceURL)
        if let existing = activeSessions[key], !existing.failed {
            return existing
        }

        let sessionDir = cacheDirectory.appendingPathComponent(key, isDirectory: true)
        if let cached = Self.loadCachedSession(in: sessionDir) {
            activeSessions[key] = cached
            return cached
        }

        // Remove any stale partial directory before starting a fresh transcode.
        try? FileManager.default.removeItem(at: sessionDir)
        let session = CompanionHLSStreamSession(directoryURL: sessionDir)
        activeSessions[key] = session

        let targetSize = CompanionMediaProfile.scaledDimensions(
            width: profile.width,
            height: profile.height,
            maxLongEdge: Self.maxLongEdge,
            maxShortEdge: Self.maxShortEdge
        )
        let cacheDir = self.cacheDirectory

        let task = Task(priority: priority) { [weak self] in
            let startedAt = Date()
            do {
                try FileManager.default.createDirectory(at: sessionDir, withIntermediateDirectories: true)
                try await Self.transcodeToHLS(
                    sourceURL: sourceURL,
                    session: session,
                    targetWidth: targetSize.width,
                    targetHeight: targetSize.height
                )
                session.markComplete()
                Self.pruneCache(in: cacheDir, excludingDirectoryName: key, maxStreams: Self.maxCachedStreams)

                let elapsed = Date().timeIntervalSince(startedAt)
                hlsLogger.info(
                    "Finished companion HLS stream for \(sourceURL.lastPathComponent, privacy: .public) (\(profile.width)x\(profile.height) -> \(targetSize.width)x\(targetSize.height), \(session.segmentCount) segments) in \(String(format: "%.2f", elapsed), privacy: .public)s"
                )
            } catch {
                session.markFailed(error.localizedDescription)
                try? FileManager.default.removeItem(at: sessionDir)
                hlsLogger.error(
                    "Companion HLS transcode failed for \(sourceURL.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)"
                )
                await self?.dropFailedSession(key: key, session: session)
            }
            await self?.finishTask(key: key)
        }
        activeTasks[key] = task
        return session
    }

    private func dropFailedSession(key: String, session: CompanionHLSStreamSession) {
        if activeSessions[key] === session {
            activeSessions[key] = nil
        }
    }

    private func finishTask(key: String) {
        activeTasks[key] = nil
    }

    // MARK: - Segmented fMP4 HLS Transcode

    private enum HLSTranscodeError: LocalizedError {
        case noVideoTrack
        case cannotAddReaderOutput(String)
        case cannotAddWriterInput(String)
        case cannotStartReading(Error?)
        case cannotStartWriting(Error?)
        case appendFailed(String, Error?)
        case finishFailed(Error?)
        case segmentWriteFailed(Error)

        var errorDescription: String? {
            switch self {
            case .noVideoTrack: return "No video track in clip."
            case .cannotAddReaderOutput(let label): return "Cannot add reader output for \(label)."
            case .cannotAddWriterInput(let label): return "Cannot add writer input for \(label)."
            case .cannotStartReading(let err): return "Cannot start reading: \(Self.describe(err))"
            case .cannotStartWriting(let err): return "Cannot start writing: \(Self.describe(err))"
            case .appendFailed(let label, let err): return "Append failed for \(label): \(Self.describe(err))"
            case .finishFailed(let err): return "Finish writing failed: \(Self.describe(err))"
            case .segmentWriteFailed(let err): return "Segment write failed: \(Self.describe(err))"
            }
        }

        private static func describe(_ error: Error?) -> String {
            guard let error else { return "unknown" }
            let nsError = error as NSError
            var parts = ["\(nsError.localizedDescription) [\(nsError.domain):\(nsError.code)]"]
            if let debug = nsError.userInfo[NSDebugDescriptionErrorKey] as? String, !debug.isEmpty {
                parts.append(debug)
            } else if let reason = nsError.localizedFailureReason, !reason.isEmpty {
                parts.append(reason)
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

    private final class SegmentDelegate: NSObject, AVAssetWriterDelegate, @unchecked Sendable {
        private let session: CompanionHLSStreamSession
        private let lock = NSLock()
        private var _writeError: Error?

        var writeError: Error? {
            lock.lock()
            defer { lock.unlock() }
            return _writeError
        }

        init(session: CompanionHLSStreamSession) {
            self.session = session
        }

        func assetWriter(
            _ writer: AVAssetWriter,
            didOutputSegmentData segmentData: Data,
            segmentType: AVAssetSegmentType,
            segmentReport: AVAssetSegmentReport?
        ) {
            do {
                switch segmentType {
                case .initialization:
                    try session.recordInitSegment(segmentData)
                case .separable:
                    let duration = Self.extractDuration(from: segmentReport)
                    try session.recordMediaSegment(segmentData, duration: duration)
                @unknown default:
                    break
                }
            } catch {
                lock.lock()
                if _writeError == nil {
                    _writeError = error
                }
                lock.unlock()
            }
        }

        private static func extractDuration(from report: AVAssetSegmentReport?) -> Double {
            guard let report else { return CompanionHLSStreamer.segmentIntervalSeconds }
            if let videoTrack = report.trackReports.first(where: { $0.mediaType == .video }),
               videoTrack.duration.isNumeric, videoTrack.duration.seconds > 0.05 {
                return videoTrack.duration.seconds
            }
            if let anyTrack = report.trackReports.first(where: { $0.duration.isNumeric && $0.duration.seconds > 0.05 }) {
                return anyTrack.duration.seconds
            }
            return CompanionHLSStreamer.segmentIntervalSeconds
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

    private static func transcodeToHLS(
        sourceURL: URL,
        session: CompanionHLSStreamSession,
        targetWidth: Int,
        targetHeight: Int
    ) async throws {
        let asset = AVURLAsset(url: sourceURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let videoTrack = videoTracks.first else {
            throw HLSTranscodeError.noVideoTrack
        }
        let audioTracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        let preferredTransform = (try? await videoTrack.load(.preferredTransform)) ?? .identity
        let nominalFrameRate = (try? await videoTrack.load(.nominalFrameRate)) ?? 30
        let frameRate = nominalFrameRate.isFinite && nominalFrameRate > 0
            ? min(Self.maxOutputFrameRate, max(1, Int(nominalFrameRate.rounded())))
            : 30

        let reader = try AVAssetReader(asset: asset)
        let writer = AVAssetWriter(contentType: UTType.mpeg4Movie)
        writer.outputFileTypeProfile = .mpeg4AppleHLS
        writer.preferredOutputSegmentInterval = CMTime(seconds: Self.segmentIntervalSeconds, preferredTimescale: 600)
        writer.initialSegmentStartTime = .zero

        let segmentDelegate = SegmentDelegate(session: session)
        writer.delegate = segmentDelegate

        let readerVideoSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ]
        let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: readerVideoSettings)
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else {
            throw HLSTranscodeError.cannotAddReaderOutput("video")
        }
        reader.add(videoOutput)

        var compressionProperties: [String: Any] = [
            AVVideoAverageBitRateKey: Self.targetBitrate,
            AVVideoProfileLevelKey: AVVideoProfileLevelH264High41,
            AVVideoAllowFrameReorderingKey: false,
            AVVideoExpectedSourceFrameRateKey: frameRate,
            AVVideoMaxKeyFrameIntervalKey: frameRate,
            AVVideoMaxKeyFrameIntervalDurationKey: Self.segmentIntervalSeconds,
            kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality as String: true
        ]
        let colorProperties: [String: Any] = [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
        ]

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
                throw HLSTranscodeError.cannotAddWriterInput("video")
            }
        }

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: writerVideoSettings)
        videoInput.expectsMediaDataInRealTime = false
        videoInput.transform = preferredTransform
        guard writer.canAdd(videoInput) else {
            throw HLSTranscodeError.cannotAddWriterInput("video")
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

        if !audioTracks.isEmpty {
            if let (audioOutput, audioInput) = await makeAudioPipe(for: audioTracks, reader: reader, writer: writer) {
                reader.add(audioOutput)
                writer.add(audioInput)
                pipes.append(Pipe(label: "audio", output: audioOutput, input: audioInput, minFrameInterval: nil))
            }
        }

        guard reader.startReading() else {
            throw HLSTranscodeError.cannotStartReading(reader.error)
        }
        guard writer.startWriting() else {
            reader.cancelReading()
            throw HLSTranscodeError.cannotStartWriting(writer.error)
        }
        writer.startSession(atSourceTime: .zero)

        let writerBox = WriterBox(writer)
        // Keep a strong reference to `segmentDelegate` for the entire writing lifecycle.
        defer { _ = segmentDelegate }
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

        if let writeError = segmentDelegate.writeError {
            reader.cancelReading()
            writer.cancelWriting()
            throw HLSTranscodeError.segmentWriteFailed(writeError)
        }
        if reader.status == .failed {
            writer.cancelWriting()
            throw HLSTranscodeError.cannotStartReading(reader.error)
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
                    continuation.resume(throwing: HLSTranscodeError.finishFailed(writerBox.writer.error))
                }
            }
        }

        if let writeError = segmentDelegate.writeError {
            throw HLSTranscodeError.segmentWriteFailed(writeError)
        }
    }

    /// Decodes (and mixes if multiple tracks, e.g., system audio + mic) into a
    /// single stereo AAC track for `.mpeg4AppleHLS`.
    /// Note: `AVAssetWriter` with `.mpeg4AppleHLS` rejects mixing encoded video
    /// with passthrough audio (`AVFoundationErrorDomain -11875`), so audio must
    /// always be encoded alongside video.
    private static func makeAudioPipe(
        for tracks: [AVAssetTrack],
        reader: AVAssetReader,
        writer: AVAssetWriter
    ) async -> (AVAssetReaderOutput, AVAssetWriterInput)? {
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
            AVEncoderBitRateKey: 128_000
        ]

        let output: AVAssetReaderOutput
        if tracks.count > 1 {
            output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: pcmSettings)
        } else if let first = tracks.first {
            output = AVAssetReaderTrackOutput(track: first, outputSettings: pcmSettings)
        } else {
            return nil
        }
        output.alwaysCopiesSampleData = false

        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: aacSettings)
        input.expectsMediaDataInRealTime = false
        guard reader.canAdd(output), writer.canAdd(input) else {
            return nil
        }
        return (output, input)
    }

    private static func drain(_ pipe: Pipe, writerBox: WriterBox) async throws {
        let queue = DispatchQueue(label: "com.replaycap.companion.hls.\(pipe.label)", qos: .userInitiated)
        let state = DrainState()

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            pipe.input.requestMediaDataWhenReady(on: queue) {
                while !state.isFinished && pipe.input.isReadyForMoreMediaData {
                    if writerBox.writer.status == .failed {
                        if state.markFinished() {
                            pipe.input.markAsFinished()
                            continuation.resume(throwing: HLSTranscodeError.appendFailed(pipe.label, writerBox.writer.error))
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
                            continuation.resume(throwing: HLSTranscodeError.appendFailed(pipe.label, writerBox.writer.error))
                        }
                        return
                    }
                }
            }
        }
    }

    // MARK: - Helpers & Cache

    private static func inspectDuration(of url: URL) async -> Double? {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration),
              duration.isNumeric,
              duration.seconds > 0 else {
            return nil
        }
        return duration.seconds
    }

    private static func cacheKey(for url: URL) -> String {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let raw = "\(cacheVersion)|\(url.standardizedFileURL.path)|\(size)|\(mtime)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func loadCachedSession(in directory: URL) -> CompanionHLSStreamSession? {
        let manifestURL = directory.appendingPathComponent("manifest.json")
        let initURL = directory.appendingPathComponent("init.mp4")
        guard FileManager.default.fileExists(atPath: manifestURL.path),
              FileManager.default.fileExists(atPath: initURL.path),
              let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(CompanionHLSStreamSession.Manifest.self, from: data),
              !manifest.segments.isEmpty else {
            return nil
        }
        for segment in manifest.segments {
            let segURL = directory.appendingPathComponent(segment.filename)
            guard FileManager.default.fileExists(atPath: segURL.path) else {
                return nil
            }
        }
        // Touch directory modification date for LRU cache retention.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: directory.path)
        return CompanionHLSStreamSession(directoryURL: directory, cachedSegments: manifest.segments)
    }

    private static func pruneCache(in directory: URL, excludingDirectoryName: String, maxStreams: Int) {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        let dirs = urls.filter { url in
            (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
        guard dirs.count > maxStreams else { return }

        let sorted = dirs.sorted { lhs, rhs in
            let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return lDate > rDate
        }
        for stale in sorted.dropFirst(maxStreams) where stale.lastPathComponent != excludingDirectoryName {
            try? FileManager.default.removeItem(at: stale)
        }
    }
}
