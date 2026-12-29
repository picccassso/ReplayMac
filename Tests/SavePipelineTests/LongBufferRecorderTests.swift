import XCTest
import AVFoundation
import CoreMedia
import CoreVideo
@testable import Save

final class LongBufferRecorderTests: XCTestCase {
    private enum TestError: Error {
        case simulatedFinishFailure
        case simulatedExportFailure
        case couldNotCreatePixelBuffer(OSStatus)
        case couldNotCreateSampleBuffer(OSStatus)
    }

    private actor ExportGate {
        private var didStart = false
        private var startWaiters: [CheckedContinuation<Void, Never>] = []
        private var releaseContinuation: CheckedContinuation<Void, Never>?

        func pauseExporter() async {
            await withCheckedContinuation { continuation in
                releaseContinuation = continuation
                didStart = true
                let waiters = startWaiters
                startWaiters.removeAll()
                waiters.forEach { $0.resume() }
            }
        }

        func waitUntilStarted() async {
            if didStart {
                return
            }
            await withCheckedContinuation { continuation in
                startWaiters.append(continuation)
            }
        }

        func release() {
            releaseContinuation?.resume()
            releaseContinuation = nil
        }
    }

    private actor ExportObservation {
        private(set) var stagedURLs: [URL] = []

        func record(_ urls: [URL]) {
            stagedURLs = urls
        }

        func snapshot() -> [URL] {
            stagedURLs
        }
    }

    private actor StartSignal {
        private var didStart = false
        private var waiters: [CheckedContinuation<Void, Never>] = []

        func markStarted() {
            didStart = true
            let continuations = waiters
            waiters.removeAll()
            continuations.forEach { $0.resume() }
        }

        func wait() async {
            if didStart {
                return
            }
            await withCheckedContinuation { continuation in
                waiters.append(continuation)
            }
        }
    }

    private actor ExportAttemptTracker {
        private var count = 0

        func next() -> Int {
            count += 1
            return count
        }
    }

    private actor FinishAttemptTracker {
        private(set) var writerIDs: [ObjectIdentifier] = []

        func record(_ writerID: ObjectIdentifier) -> Int {
            writerIDs.append(writerID)
            return writerIDs.count
        }

        func snapshot() -> [ObjectIdentifier] {
            writerIDs
        }
    }

    func testFinishFailureDoesNotPoisonNextSegment() async throws {
        let outputDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: outputDirectory) }

        let tracker = FinishAttemptTracker()
        let recorder = LongBufferRecorder(
            writerFinisher: { writerBox in
                let attempt = await tracker.record(ObjectIdentifier(writerBox.writer))
                writerBox.writer.cancelWriting()
                if attempt == 1 {
                    throw TestError.simulatedFinishFailure
                }
            },
            writerBuilder: { url, _, _ in
                let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
                return LongBufferWriterComponents(
                    writer: writer,
                    videoInput: nil,
                    systemAudioInput: nil,
                    micInput: nil
                )
            }
        )

        await recorder.configure(
            enabled: true,
            maxDurationSeconds: 300,
            outputDirectory: outputDirectory
        )

        let sample = try makeVideoSample()
        await recorder.appendVideo(sample)
        await recorder.stop()

        let segmentDirectory = outputDirectory
            .appendingPathComponent(".ReplayCapLongBuffer", isDirectory: true)
        let filesAfterFailure = try FileManager.default.contentsOfDirectory(
            at: segmentDirectory,
            includingPropertiesForKeys: nil
        )
        let partialSegments = filesAfterFailure.filter { $0.pathExtension == "mp4" }
        XCTAssertTrue(
            partialSegments.isEmpty,
            "A failed partial segment should be deleted; found \(partialSegments.map(\.lastPathComponent))"
        )

        // A new sample must create a new AVAssetWriter. Before the fix, the
        // failed writer remained installed and every later save retried it.
        await recorder.appendVideo(sample)
        await recorder.stop()

        let writerIDs = await tracker.snapshot()
        XCTAssertEqual(writerIDs.count, 2)
        XCTAssertNotEqual(writerIDs[0], writerIDs[1])

        await recorder.stop(deleteSegments: true)
    }

    func testExportUsesProtectedCopiesAndRejectsOverlappingSave() async throws {
        let outputDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: outputDirectory) }

        let gate = ExportGate()
        let observation = ExportObservation()
        let recorder = makeFileBackedRecorder { segments, _, outputDirectory, _, _, _ in
            await observation.record(segments.map(\.url))
            await gate.pauseExporter()
            let outputURL = outputDirectory.appendingPathComponent("SuccessfulExport.mp4")
            try Data("export".utf8).write(to: outputURL)
            return outputURL
        }
        await recorder.configure(
            enabled: true,
            maxDurationSeconds: 120,
            outputDirectory: outputDirectory
        )

        await recorder.appendVideo(try makeVideoSample(pts: 0))
        await recorder.appendVideo(try makeVideoSample(pts: 61))

        let saveTask = Task {
            try await recorder.saveClip(lastSeconds: 120, outputDirectory: outputDirectory)
        }
        await gate.waitUntilStarted()

        let sourceURLs = try segmentFiles(in: outputDirectory)
        let stagedURLs = await observation.snapshot()
        XCTAssertEqual(sourceURLs.count, 2)
        XCTAssertEqual(stagedURLs.count, 2)
        XCTAssertTrue(stagedURLs.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        XCTAssertTrue(Set(sourceURLs).isDisjoint(with: Set(stagedURLs)))
        XCTAssertEqual(Set(sourceURLs.map(\.lastPathComponent)), Set(stagedURLs.map {
            String($0.lastPathComponent.dropFirst(4))
        }))

        do {
            _ = try await recorder.saveClip(lastSeconds: 120, outputDirectory: outputDirectory)
            XCTFail("A second long-buffer export should be rejected while one is running")
        } catch let error as LongBufferRecorderError {
            XCTAssertEqual(error, .longBufferExportAlreadyInProgress)
            XCTAssertEqual(error.localizedDescription, LongBufferRecorderError.longBufferExportAlreadyInProgress.errorDescription)
        } catch {
            XCTFail("Unexpected overlapping-export error: \(error)")
        }

        // Force the selected source segments beyond the retention window, then
        // request full recorder cleanup. Both deletion paths must defer the
        // selected files until the in-flight export releases them.
        await recorder.appendVideo(try makeVideoSample(pts: 500))
        XCTAssertTrue(sourceURLs.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        await recorder.stop(deleteSegments: true)
        XCTAssertTrue(sourceURLs.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        await recorder.configure(
            enabled: false,
            maxDurationSeconds: 120,
            outputDirectory: outputDirectory
        )
        XCTAssertTrue(
            sourceURLs.allSatisfy { FileManager.default.fileExists(atPath: $0.path) },
            "Reconfiguration must not delete segments pinned by an active export"
        )

        await gate.release()
        let outputURL = try await saveTask.value
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.path))
        XCTAssertTrue(sourceURLs.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
        XCTAssertTrue(stagedURLs.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: outputDirectory.appendingPathComponent(".ReplayCapLongBufferExports").path
            )
        )
    }

    func testExportFailureCleansCopiesAndRestartsActiveWriter() async throws {
        let outputDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: outputDirectory) }

        let gate = ExportGate()
        let observation = ExportObservation()
        let attempts = ExportAttemptTracker()
        let recorder = makeFileBackedRecorder { segments, _, outputDirectory, _, _, _ in
            await observation.record(segments.map(\.url))
            if await attempts.next() == 1 {
                await gate.pauseExporter()
                throw TestError.simulatedExportFailure
            }
            let outputURL = outputDirectory.appendingPathComponent("RecoveredExport.mp4")
            try Data("recovered export".utf8).write(to: outputURL)
            return outputURL
        }
        await recorder.configure(
            enabled: true,
            maxDurationSeconds: 300,
            outputDirectory: outputDirectory
        )
        await recorder.appendVideo(try makeVideoSample(pts: 0))

        let saveTask = Task {
            try await recorder.saveClip(lastSeconds: 300, outputDirectory: outputDirectory)
        }
        await gate.waitUntilStarted()

        let stagedURLs = await observation.snapshot()
        XCTAssertEqual(stagedURLs.count, 1)
        XCTAssertTrue(stagedURLs.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })

        // Recording continues during export. This active segment must be reset
        // when the export fails so it cannot poison the next save.
        await recorder.appendVideo(try makeVideoSample(pts: 10))
        XCTAssertEqual(try segmentFiles(in: outputDirectory).count, 2)

        await gate.release()
        do {
            _ = try await saveTask.value
            XCTFail("The injected export failure should be returned")
        } catch TestError.simulatedExportFailure {
            // Expected.
        } catch {
            XCTFail("Unexpected export error: \(error)")
        }

        XCTAssertTrue(stagedURLs.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: outputDirectory.appendingPathComponent(".ReplayCapLongBufferExports").path
            )
        )
        XCTAssertEqual(
            try segmentFiles(in: outputDirectory).count,
            1,
            "The active partial segment should be removed while the completed source remains"
        )

        await recorder.appendVideo(try makeVideoSample(pts: 11))
        XCTAssertEqual(
            try segmentFiles(in: outputDirectory).count,
            2,
            "The next sample should immediately start a fresh writer"
        )
        let recoveredOutput = try await recorder.saveClip(
            lastSeconds: 300,
            outputDirectory: outputDirectory
        )
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: recoveredOutput.path),
            "A save following export recovery should succeed without restarting the app"
        )
        await recorder.stop(deleteSegments: true)
    }

    func testCancellationReleasesPinsAndDeletesPendingSegments() async throws {
        let outputDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: outputDirectory) }

        let signal = StartSignal()
        let recorder = makeFileBackedRecorder { _, _, _, _, _, _ in
            await signal.markStarted()
            try await Task.sleep(for: .seconds(60))
            throw TestError.simulatedExportFailure
        }
        await recorder.configure(
            enabled: true,
            maxDurationSeconds: 300,
            outputDirectory: outputDirectory
        )
        await recorder.appendVideo(try makeVideoSample(pts: 0))

        let saveTask = Task {
            try await recorder.saveClip(lastSeconds: 300, outputDirectory: outputDirectory)
        }
        await signal.wait()

        let sourceURLs = try segmentFiles(in: outputDirectory)
        XCTAssertEqual(sourceURLs.count, 1)
        await recorder.stop(deleteSegments: true)
        XCTAssertTrue(sourceURLs.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })

        saveTask.cancel()
        do {
            _ = try await saveTask.value
            XCTFail("The cancelled export should throw cancellation")
        } catch is CancellationError {
            // Expected.
        } catch {
            XCTFail("Unexpected cancellation error: \(error)")
        }

        XCTAssertTrue(
            sourceURLs.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) },
            "Deferred deletion should run when cancellation releases the final pin"
        )
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: outputDirectory.appendingPathComponent(".ReplayCapLongBufferExports").path
            )
        )
    }

    func testSessionStorageUsesSeparateDirectoryAndKeepsFullDuration() async throws {
        let outputDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: outputDirectory) }

        let recorder = makeFileBackedRecorder { segments, lastSeconds, outputDirectory, _, _, suffix in
            XCTAssertEqual(suffix, "Session")
            XCTAssertGreaterThanOrEqual(lastSeconds, 100)
            XCTAssertFalse(segments.isEmpty)
            let url = outputDirectory.appendingPathComponent("session-out.mp4")
            try Data("session".utf8).write(to: url)
            return url
        }

        await recorder.configure(
            enabled: true,
            maxDurationSeconds: .infinity,
            outputDirectory: outputDirectory,
            storage: .session
        )

        let early = try makeVideoSample(pts: 1)
        let late = try makeVideoSample(pts: 120)
        await recorder.appendVideo(early)
        await recorder.appendVideo(late)

        let saved = try await recorder.saveEntireRecording(outputDirectory: outputDirectory)
        XCTAssertEqual(saved.lastPathComponent, "session-out.mp4")

        let sessionDir = outputDirectory.appendingPathComponent(".ReplayCapSession", isDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sessionDir.path))
        let longBufferDir = outputDirectory.appendingPathComponent(".ReplayCapLongBuffer", isDirectory: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: longBufferDir.path))
    }

    /// Frames keep arriving from the capture pipeline while a session save runs.
    /// They must not start a new segment: that wrote files nobody would ever
    /// read and made the export share the video encoder with live capture for
    /// the whole save.
    func testSessionSaveStopsIngestBeforeExporting() async throws {
        let outputDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: outputDirectory) }

        let gate = ExportGate()
        let recorder = makeFileBackedRecorder { _, _, outputDirectory, _, _, _ in
            await gate.pauseExporter()
            let url = outputDirectory.appendingPathComponent("session.mp4")
            try Data("session".utf8).write(to: url)
            return url
        }
        await recorder.configure(
            enabled: true,
            maxDurationSeconds: .infinity,
            outputDirectory: outputDirectory,
            storage: .session
        )
        await recorder.appendVideo(try makeVideoSample(pts: 0))

        let saveTask = Task {
            try await recorder.saveEntireRecording(outputDirectory: outputDirectory)
        }
        await gate.waitUntilStarted()

        let segmentsDuringExport = try sessionSegmentFiles(in: outputDirectory).count
        await recorder.appendVideo(try makeVideoSample(pts: 61))
        await recorder.appendVideo(try makeVideoSample(pts: 122))
        XCTAssertEqual(
            try sessionSegmentFiles(in: outputDirectory).count,
            segmentsDuringExport,
            "Frames arriving during a session save must not start new segments"
        )
        let isEnabledDuringExport = await recorder.isRecordingEnabled()
        XCTAssertFalse(isEnabledDuringExport)

        await gate.release()
        _ = try await saveTask.value
    }

    /// P-frames reference a keyframe that no segment file holds, so a segment
    /// opened on one plays back black until the encoder's next keyframe — up to
    /// two seconds of blank video at the head of every saved recording.
    func testSegmentWaitsForAKeyframeBeforeOpening() async throws {
        let outputDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: outputDirectory) }

        let recorder = makeFileBackedRecorder { _, _, outputDirectory, _, _, _ in
            outputDirectory.appendingPathComponent("unused.mp4")
        }
        await recorder.configure(
            enabled: true,
            maxDurationSeconds: .infinity,
            outputDirectory: outputDirectory,
            storage: .session
        )

        await recorder.appendVideo(try makeVideoSample(pts: 0, isKeyframe: false))
        await recorder.appendVideo(try makeVideoSample(pts: 0.5, isKeyframe: false))
        XCTAssertEqual(
            try sessionSegmentFiles(in: outputDirectory).count,
            0,
            "No segment may open before a keyframe arrives"
        )

        await recorder.appendVideo(try makeVideoSample(pts: 1, isKeyframe: true))
        XCTAssertEqual(try sessionSegmentFiles(in: outputDirectory).count, 1)

        let duration = await recorder.recordedDurationSeconds()
        XCTAssertEqual(duration, 0, accuracy: 0.001, "The segment must start at the keyframe")
    }

    /// Waiting forever would be worse than the black frames: a stream that
    /// stopped producing keyframes would record nothing at all.
    func testSegmentOpensWithoutAKeyframeAfterTheWaitElapses() async throws {
        let outputDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: outputDirectory) }

        let recorder = makeFileBackedRecorder { _, _, outputDirectory, _, _, _ in
            outputDirectory.appendingPathComponent("unused.mp4")
        }
        await recorder.configure(
            enabled: true,
            maxDurationSeconds: .infinity,
            outputDirectory: outputDirectory,
            storage: .session
        )

        for pts in stride(from: 0.0, through: 2.5, by: 0.5) {
            await recorder.appendVideo(try makeVideoSample(pts: pts, isKeyframe: false))
        }
        XCTAssertEqual(try sessionSegmentFiles(in: outputDirectory).count, 0)

        await recorder.appendVideo(try makeVideoSample(pts: 3.5, isKeyframe: false))
        XCTAssertEqual(
            try sessionSegmentFiles(in: outputDirectory).count,
            1,
            "A stream with no keyframes must still record"
        )
    }

    /// The same gap appears at every segment boundary, once a minute, so a
    /// rollover has to land on a keyframe too. Segments run slightly long
    /// rather than cutting early, which would drop the frames in between.
    func testSegmentRolloverWaitsForAKeyframe() async throws {
        let outputDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: outputDirectory) }

        let recorder = makeFileBackedRecorder { _, _, outputDirectory, _, _, _ in
            outputDirectory.appendingPathComponent("unused.mp4")
        }
        await recorder.configure(
            enabled: true,
            maxDurationSeconds: .infinity,
            outputDirectory: outputDirectory,
            storage: .session
        )

        await recorder.appendVideo(try makeVideoSample(pts: 0, isKeyframe: true))
        await recorder.appendVideo(try makeVideoSample(pts: 61, isKeyframe: false))
        XCTAssertEqual(
            try sessionSegmentFiles(in: outputDirectory).count,
            1,
            "A rollover past the segment length must not cut on a P-frame"
        )

        await recorder.appendVideo(try makeVideoSample(pts: 61.5, isKeyframe: true))
        XCTAssertEqual(try sessionSegmentFiles(in: outputDirectory).count, 2)
    }

    func testConfigureRemovesOnlyOrphanedLegacyReplayMacSegments() async throws {
        let outputDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let segmentDirectory = outputDirectory
            .appendingPathComponent(".ReplayMacLongBuffer", isDirectory: true)
        try FileManager.default.createDirectory(at: segmentDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outputDirectory) }

        let orphan = segmentDirectory.appendingPathComponent("ReplayMac_LongBuffer_stale.mp4")
        let unrelated = segmentDirectory.appendingPathComponent("KeepMe.mp4")
        let similarlyNamedDirectory = segmentDirectory
            .appendingPathComponent("ReplayMac_LongBuffer_folder.mp4", isDirectory: true)
        try Data("orphan".utf8).write(to: orphan)
        try Data("user file".utf8).write(to: unrelated)
        try FileManager.default.createDirectory(at: similarlyNamedDirectory, withIntermediateDirectories: true)

        let recorder = makeFileBackedRecorder { _, _, outputDirectory, _, _, _ in
            outputDirectory.appendingPathComponent("unused.mp4")
        }
        await recorder.configure(
            enabled: true,
            maxDurationSeconds: 300,
            outputDirectory: outputDirectory
        )

        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: similarlyNamedDirectory.path))
    }

    /// Capture threads read this to decide whether a sample is worth queueing,
    /// so it has to follow the recorder being switched on and off.
    func testRecorderOnlyAcceptsSamplesWhileEnabled() async throws {
        let outputDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: outputDirectory) }

        let recorder = makeFileBackedRecorder { _, _, outputDirectory, _, _, _ in
            let url = outputDirectory.appendingPathComponent("out.mp4")
            try Data("out".utf8).write(to: url)
            return url
        }
        XCTAssertFalse(recorder.acceptsSamples)

        await recorder.configure(enabled: true, maxDurationSeconds: 300, outputDirectory: outputDirectory)
        XCTAssertTrue(recorder.acceptsSamples)

        await recorder.configure(enabled: false, maxDurationSeconds: 300, outputDirectory: outputDirectory)
        XCTAssertFalse(recorder.acceptsSamples)

        // A session save ends ingest on its own, without a reconfigure.
        await recorder.configure(enabled: true, maxDurationSeconds: .infinity, outputDirectory: outputDirectory, storage: .session)
        await recorder.appendVideo(try makeVideoSample(pts: 1))
        _ = try await recorder.saveEntireRecording(outputDirectory: outputDirectory)
        XCTAssertFalse(recorder.acceptsSamples)
    }

    /// The pump drops samples up front while every recorder is off, and must
    /// still deliver them the moment one is switched on.
    func testPumpFeedsARecorderOnlyOnceItIsSwitchedOn() async throws {
        let outputDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: outputDirectory) }

        let recorder = makeFileBackedRecorder { _, _, _, _, _, _ in throw TestError.simulatedExportFailure }
        let idleRecorder = makeFileBackedRecorder { _, _, _, _, _, _ in throw TestError.simulatedExportFailure }
        let pump = LongBufferAppendPump(recorders: [recorder, idleRecorder])

        pump.enqueueVideo(try makeVideoSample(pts: 1))
        XCTAssertEqual(pump.snapshot().pendingSamples, 0)
        XCTAssertTrue(try segmentFiles(in: outputDirectory).isEmpty)

        await recorder.configure(enabled: true, maxDurationSeconds: 300, outputDirectory: outputDirectory)
        pump.enqueueVideo(try makeVideoSample(pts: 2))

        // The pump hands samples to the recorder asynchronously.
        var segments: [URL] = []
        for _ in 0..<500 where segments.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
            segments = try segmentFiles(in: outputDirectory)
        }
        XCTAssertEqual(segments.count, 1, "The enabled recorder should have opened a segment for the queued frame")
        await recorder.stop(deleteSegments: true)
    }

    func testPumpDrainsBurstInOrderAndRecoversAfterReset() async throws {
        let outputDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: outputDirectory) }

        let recorder = makeFileBackedRecorder { _, _, _, _, _, _ in throw TestError.simulatedExportFailure }
        let pump = LongBufferAppendPump(recorder: recorder, maxPendingSamples: 64)
        await recorder.configure(enabled: true, maxDurationSeconds: 300, outputDirectory: outputDirectory)

        for index in 0..<25 {
            pump.enqueueVideo(try makeVideoSample(pts: Double(index + 1)))
        }

        // Wait for the persistent drain loop to process the entire burst.
        for _ in 0..<500 {
            let duration = await recorder.recordedDurationSeconds()
            if duration >= 24 && pump.snapshot().pendingSamples == 0 {
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        let recorded = await recorder.recordedDurationSeconds()
        XCTAssertGreaterThanOrEqual(recorded, 24)
        XCTAssertEqual(pump.snapshot().pendingSamples, 0)

        // Resetting clears state and leaves the pump ready for a fresh burst.
        pump.reset()
        XCTAssertEqual(pump.snapshot().pendingSamples, 0)
        XCTAssertEqual(pump.snapshot().droppedSamples, 0)

        pump.enqueueVideo(try makeVideoSample(pts: 50))
        for _ in 0..<500 {
            if await recorder.recordedDurationSeconds() >= 49 {
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        let afterReset = await recorder.recordedDurationSeconds()
        XCTAssertGreaterThanOrEqual(afterReset, 49)
        await recorder.stop(deleteSegments: true)
    }

    private func makeFileBackedRecorder(
        clipExporter: @escaping LongBufferRecorder.ClipExporter
    ) -> LongBufferRecorder {
        LongBufferRecorder(
            writerFinisher: { _ in },
            writerBuilder: { url, _, _ in
                let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
                try Data("segment".utf8).write(to: url)
                return LongBufferWriterComponents(
                    writer: writer,
                    videoInput: nil,
                    systemAudioInput: nil,
                    micInput: nil
                )
            },
            clipExporter: clipExporter
        )
    }

    private func sessionSegmentFiles(in outputDirectory: URL) throws -> [URL] {
        let segmentDirectory = outputDirectory
            .appendingPathComponent(".ReplayCapSession", isDirectory: true)
        guard FileManager.default.fileExists(atPath: segmentDirectory.path) else {
            return []
        }
        return try FileManager.default.contentsOfDirectory(
            at: segmentDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "mp4" }
    }

    private func segmentFiles(in outputDirectory: URL) throws -> [URL] {
        let segmentDirectory = outputDirectory
            .appendingPathComponent(".ReplayCapLongBuffer", isDirectory: true)
        guard FileManager.default.fileExists(atPath: segmentDirectory.path) else {
            return []
        }
        return try FileManager.default.contentsOfDirectory(
            at: segmentDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "mp4" }
    }

    private func makeVideoSample(
        pts: Double = 1.0 / 30.0,
        isKeyframe: Bool = true
    ) throws -> LongBufferSample {
        var pixelBuffer: CVPixelBuffer?
        let pixelStatus = CVPixelBufferCreate(
            kCFAllocatorDefault,
            64,
            64,
            kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
            &pixelBuffer
        )
        guard pixelStatus == kCVReturnSuccess, let pixelBuffer else {
            throw TestError.couldNotCreatePixelBuffer(pixelStatus)
        }

        var formatDescription: CMVideoFormatDescription?
        let formatStatus = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &formatDescription
        )
        guard formatStatus == noErr, let formatDescription else {
            throw TestError.couldNotCreateSampleBuffer(formatStatus)
        }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMTime(seconds: pts, preferredTimescale: 600),
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        let sampleStatus = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: formatDescription,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        )
        guard sampleStatus == noErr, let sampleBuffer else {
            throw TestError.couldNotCreateSampleBuffer(sampleStatus)
        }

        if !isKeyframe,
           let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true) {
            let attachment = Unmanaged<CFMutableDictionary>
                .fromOpaque(CFArrayGetValueAtIndex(attachments, 0))
                .takeUnretainedValue()
            CFDictionarySetValue(
                attachment,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }

        return LongBufferSample(sampleBuffer)
    }

    func testReconfiguringOutputDirectoryCleansPreviousSegmentsAndWritesToNewDirectory() async throws {
        let firstDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let secondDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: firstDirectory)
            try? FileManager.default.removeItem(at: secondDirectory)
        }

        let recorder = makeFileBackedRecorder { segments, _, outputDirectory, _, _, _ in
            let outputURL = outputDirectory.appendingPathComponent("Exported_\(segments.count).mp4")
            try Data("export".utf8).write(to: outputURL)
            return outputURL
        }

        await recorder.configure(
            enabled: true,
            maxDurationSeconds: 300,
            outputDirectory: firstDirectory
        )
        await recorder.appendVideo(try makeVideoSample(pts: 0))
        await recorder.appendVideo(try makeVideoSample(pts: 61))
        XCTAssertFalse(try segmentFiles(in: firstDirectory).isEmpty)

        // Switching to a new output directory (e.g., an external drive) while
        // enabled must clean up the old directory's segments and record new
        // segments in the new directory.
        await recorder.configure(
            enabled: true,
            maxDurationSeconds: 300,
            outputDirectory: secondDirectory
        )
        XCTAssertTrue(try segmentFiles(in: firstDirectory).isEmpty)

        await recorder.appendVideo(try makeVideoSample(pts: 122))
        await recorder.stop()
        XCTAssertEqual(try segmentFiles(in: secondDirectory).count, 1)

        await recorder.stop(deleteSegments: true)
    }
}
