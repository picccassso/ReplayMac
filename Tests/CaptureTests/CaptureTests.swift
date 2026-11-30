import XCTest
import ScreenCaptureKit
import CoreMedia
@testable import Capture

final class CaptureDelegateTests: XCTestCase {

    private func makeSampleBuffer(status: SCFrameStatus) -> CMSampleBuffer {
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 60),
            presentationTimeStamp: CMTime(seconds: 0, preferredTimescale: 60000),
            decodeTimeStamp: .invalid
        )

        var blockBuffer: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: 0,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: 0,
            flags: 0,
            blockBufferOut: &blockBuffer
        )

        var sampleBuffer: CMSampleBuffer?
        CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: nil,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &sampleBuffer
        )

        guard let buffer = sampleBuffer else {
            XCTFail("Failed to create sample buffer")
            return sampleBuffer!
        }

        // Attach SCFrameStatus metadata
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: true) {
            let dict = Unmanaged<CFMutableDictionary>
                .fromOpaque(CFArrayGetValueAtIndex(attachments, 0))
                .takeUnretainedValue()
            let key = SCStreamFrameInfo.status.rawValue as NSString
            let value = NSNumber(value: status.rawValue)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(key).toOpaque(),
                Unmanaged.passUnretained(value).toOpaque()
            )
        }

        return buffer
    }

    func testCompleteFrameStatusIsExtracted() {
        let delegate = CaptureDelegate()
        let buffer = makeSampleBuffer(status: .complete)
        XCTAssertEqual(delegate.frameStatus(of: buffer), .complete)
    }

    func testStartedFrameStatusIsExtracted() {
        let delegate = CaptureDelegate()
        let buffer = makeSampleBuffer(status: .started)
        XCTAssertEqual(delegate.frameStatus(of: buffer), .started)
    }

    func testBlankFrameStatusIsExtracted() {
        let delegate = CaptureDelegate()
        let buffer = makeSampleBuffer(status: .blank)
        XCTAssertEqual(delegate.frameStatus(of: buffer), .blank)
    }

    func testIdleFrameStatusIsExtracted() {
        let delegate = CaptureDelegate()
        let buffer = makeSampleBuffer(status: .idle)
        XCTAssertEqual(delegate.frameStatus(of: buffer), .idle)
    }

    func testMissingAttachmentsReturnsNil() {
        let delegate = CaptureDelegate()

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 60),
            presentationTimeStamp: CMTime(seconds: 0, preferredTimescale: 60000),
            decodeTimeStamp: .invalid
        )
        var blockBuffer: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil, blockLength: 0,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0, dataLength: 0,
            flags: 0, blockBufferOut: &blockBuffer
        )
        var sampleBuffer: CMSampleBuffer?
        CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: nil,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &sampleBuffer
        )

        guard let buffer = sampleBuffer else {
            XCTFail("Failed to create sample buffer")
            return
        }

        // Ensure no attachments are created
        XCTAssertNil(CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false))
        XCTAssertNil(delegate.frameStatus(of: buffer))
    }
}

final class CaptureHealthTests: XCTestCase {
    func testDetectsMissingVideoAfterStartupGracePeriod() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)

        XCTAssertTrue(CaptureHealth.isVideoStalled(
            isCaptureRunning: true,
            isSessionActive: true,
            monitoringStartedAt: start,
            lastVideoSampleDate: nil,
            now: start.addingTimeInterval(15),
            timeout: 15
        ))
    }

    func testStaticScreenAfterInitialVideoFrameDoesNotTriggerWatchdog() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)

        // ScreenCaptureKit stops emitting .screen callbacks when a display is
        // visually still; once an initial frame has arrived, long quiet periods
        // must never trigger capture recovery.
        XCTAssertFalse(CaptureHealth.isVideoStalled(
            isCaptureRunning: true,
            isSessionActive: true,
            monitoringStartedAt: start,
            lastVideoSampleDate: start.addingTimeInterval(0.05),
            now: start.addingTimeInterval(3_600),
            timeout: 15
        ))
    }

    func testEmptyIncludeFilterDoesNotTriggerStartupWatchdog() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)

        XCTAssertFalse(CaptureHealth.isVideoStalled(
            isCaptureRunning: true,
            isSessionActive: true,
            monitoringStartedAt: start,
            lastVideoSampleDate: nil,
            now: start.addingTimeInterval(60),
            expectsInitialVideoFrames: false,
            timeout: 15
        ))
    }

    func testCapturedDisplayOfflineDetection() {
        XCTAssertFalse(CaptureHealth.isCapturedDisplayOffline(
            isCaptureRunning: true,
            isSessionActive: true,
            capturedDisplayID: 2,
            onlineDisplayIDs: [1, 2]
        ))
        XCTAssertTrue(CaptureHealth.isCapturedDisplayOffline(
            isCaptureRunning: true,
            isSessionActive: true,
            capturedDisplayID: 2,
            onlineDisplayIDs: [1]
        ))
        // Empty display list during sleep/wake transition must not false-trigger.
        XCTAssertFalse(CaptureHealth.isCapturedDisplayOffline(
            isCaptureRunning: true,
            isSessionActive: true,
            capturedDisplayID: 2,
            onlineDisplayIDs: []
        ))
        XCTAssertFalse(CaptureHealth.isCapturedDisplayOffline(
            isCaptureRunning: true,
            isSessionActive: false,
            capturedDisplayID: 2,
            onlineDisplayIDs: [1]
        ))
    }

    func testInactiveSessionDoesNotTriggerWatchdog() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)

        XCTAssertFalse(CaptureHealth.isVideoStalled(
            isCaptureRunning: true,
            isSessionActive: false,
            monitoringStartedAt: start,
            lastVideoSampleDate: nil,
            now: start.addingTimeInterval(60),
            timeout: 15
        ))
    }

    func testDetectsStalledSystemAudio() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)

        XCTAssertTrue(CaptureHealth.isAudioStalled(
            isCaptureRunning: true,
            isCapturingAudio: true,
            isSessionActive: true,
            monitoringStartedAt: start,
            lastAudioSampleDate: start.addingTimeInterval(10),
            now: start.addingTimeInterval(45),
            timeout: 30
        ))
    }

    func testRecentAudioSampleKeepsAudioHealthy() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)

        XCTAssertFalse(CaptureHealth.isAudioStalled(
            isCaptureRunning: true,
            isCapturingAudio: true,
            isSessionActive: true,
            monitoringStartedAt: start,
            lastAudioSampleDate: start.addingTimeInterval(40),
            now: start.addingTimeInterval(45),
            timeout: 30
        ))
    }

    func testAudioWatchdogIgnoresCaptureWithAudioDisabled() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)

        XCTAssertFalse(CaptureHealth.isAudioStalled(
            isCaptureRunning: true,
            isCapturingAudio: false,
            isSessionActive: true,
            monitoringStartedAt: start,
            lastAudioSampleDate: nil,
            now: start.addingTimeInterval(600),
            timeout: 30
        ))
    }

    func testAudioWatchdogHonoursStartupGracePeriod() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)

        XCTAssertFalse(CaptureHealth.isAudioStalled(
            isCaptureRunning: true,
            isCapturingAudio: true,
            isSessionActive: true,
            monitoringStartedAt: start,
            lastAudioSampleDate: nil,
            now: start.addingTimeInterval(20),
            timeout: 30
        ))
    }

    func testRecoveryWaitsUntilSessionAndScreensAreActive() {
        XCTAssertFalse(CaptureRecoveryPolicy.shouldScheduleRecovery(
            automaticResumeEnabled: true,
            shouldResume: true,
            isSessionActive: false,
            areScreensAwake: true,
            isPreparingRecovery: false,
            hasScheduledRecovery: false
        ))
        XCTAssertFalse(CaptureRecoveryPolicy.shouldScheduleRecovery(
            automaticResumeEnabled: true,
            shouldResume: true,
            isSessionActive: true,
            areScreensAwake: false,
            isPreparingRecovery: false,
            hasScheduledRecovery: false
        ))
    }

    func testRecoverySchedulesAfterSessionReactivation() {
        XCTAssertTrue(CaptureRecoveryPolicy.shouldScheduleRecovery(
            automaticResumeEnabled: true,
            shouldResume: true,
            isSessionActive: true,
            areScreensAwake: true,
            isPreparingRecovery: false,
            hasScheduledRecovery: false
        ))
    }

    func testUnexpectedStopDuringSleepPreservesRecoveryIntent() {
        XCTAssertTrue(CaptureRecoveryPolicy.shouldPreserveTransitionStop(
            automaticResumeEnabled: true,
            shouldResume: true,
            isSessionActive: true,
            areScreensAwake: false,
            isPreparingRecovery: false
        ))
        XCTAssertTrue(CaptureRecoveryPolicy.shouldPreserveTransitionStop(
            automaticResumeEnabled: true,
            shouldResume: true,
            isSessionActive: true,
            areScreensAwake: true,
            isPreparingRecovery: true
        ))
    }

    func testActiveSessionDoesNotLookLikeTransitionStop() {
        XCTAssertFalse(CaptureRecoveryPolicy.shouldPreserveTransitionStop(
            automaticResumeEnabled: true,
            shouldResume: true,
            isSessionActive: true,
            areScreensAwake: true,
            isPreparingRecovery: false
        ))
        XCTAssertFalse(CaptureRecoveryPolicy.shouldPreserveTransitionStop(
            automaticResumeEnabled: false,
            shouldResume: true,
            isSessionActive: false,
            areScreensAwake: false,
            isPreparingRecovery: true
        ))
    }

    func testUnexpectedGenericStopRecoversEvenBeforeSleepNotification() {
        XCTAssertTrue(CaptureRecoveryPolicy.shouldRecoverUnexpectedStreamStop(
            automaticResumeEnabled: true,
            captureWasRunning: true
        ))
        XCTAssertFalse(CaptureRecoveryPolicy.shouldRecoverUnexpectedStreamStop(
            automaticResumeEnabled: false,
            captureWasRunning: true
        ))
        XCTAssertFalse(CaptureRecoveryPolicy.shouldRecoverUnexpectedStreamStop(
            automaticResumeEnabled: true,
            captureWasRunning: false
        ))
    }

    func testRecoveryRetryBackoffAllowsDisplaysTimeToReturn() {
        XCTAssertEqual(CaptureRecoveryPolicy.maximumAttempts, 5)
        XCTAssertEqual(CaptureRecoveryPolicy.retryDelay(completedAttempts: 0), 2)
        XCTAssertEqual(CaptureRecoveryPolicy.retryDelay(completedAttempts: 1), 4)
        XCTAssertEqual(CaptureRecoveryPolicy.retryDelay(completedAttempts: 2), 8)
        XCTAssertEqual(CaptureRecoveryPolicy.retryDelay(completedAttempts: 3), 10)
        XCTAssertEqual(CaptureRecoveryPolicy.retryDelay(completedAttempts: 4), 10)
    }

    func testRecoveryRequiresVideoFromCurrentRestartAndAllowsStaticScreen() {
        let restartStartedAt = Date(timeIntervalSinceReferenceDate: 2_000)

        // Initial frame arrived right after restart, then screen stayed still
        // through the 5s validation sleep -> still healthy.
        XCTAssertTrue(CaptureRecoveryPolicy.isStableRestart(
            isCaptureRunning: true,
            restartStartedAt: restartStartedAt,
            lastVideoSampleDate: restartStartedAt.addingTimeInterval(0.03)
        ))
        // No video frame ever arrived -> unhealthy.
        XCTAssertFalse(CaptureRecoveryPolicy.isStableRestart(
            isCaptureRunning: true,
            restartStartedAt: restartStartedAt,
            lastVideoSampleDate: nil
        ))
        // Capture stopped before validation completed -> unhealthy.
        XCTAssertFalse(CaptureRecoveryPolicy.isStableRestart(
            isCaptureRunning: false,
            restartStartedAt: restartStartedAt,
            lastVideoSampleDate: restartStartedAt.addingTimeInterval(1)
        ))
        // Stale frame from before this restart attempt -> unhealthy.
        XCTAssertFalse(CaptureRecoveryPolicy.isStableRestart(
            isCaptureRunning: true,
            restartStartedAt: restartStartedAt,
            lastVideoSampleDate: restartStartedAt.addingTimeInterval(-1)
        ))
        // Empty include-only filter waiting for an app to open -> healthy while running.
        XCTAssertTrue(CaptureRecoveryPolicy.isStableRestart(
            isCaptureRunning: true,
            restartStartedAt: restartStartedAt,
            lastVideoSampleDate: nil,
            expectsInitialVideoFrames: false
        ))
    }

    func testRecognizesSystemStoppedStreamError() {
        let error = NSError(
            domain: SCStreamErrorDomain,
            code: SCStreamError.Code.systemStoppedStream.rawValue
        )

        XCTAssertTrue(CaptureInterruptionClassifier.isSystemStoppedStream(error))
    }

    func testRecognizesWrappedSystemStoppedStreamError() {
        let underlying = NSError(
            domain: SCStreamErrorDomain,
            code: SCStreamError.Code.systemStoppedStream.rawValue
        )
        let wrapper = NSError(
            domain: NSCocoaErrorDomain,
            code: NSFileReadUnknownError,
            userInfo: [NSUnderlyingErrorKey: underlying]
        )

        XCTAssertTrue(CaptureInterruptionClassifier.isSystemStoppedStream(wrapper))
    }

    func testAttemptToStopAlreadyStoppedStreamIsNotSystemStopCause() {
        let error = NSError(
            domain: SCStreamErrorDomain,
            code: SCStreamError.Code.attemptToStopStreamState.rawValue
        )

        XCTAssertFalse(CaptureInterruptionClassifier.isSystemStoppedStream(error))
    }
}

final class GameAppClassifierTests: XCTestCase {
    func testParentGamesCategoryIsAGame() {
        XCTAssertTrue(GameAppClassifier.isGameCategory("public.app-category.games"))
    }

    func testGenreSubcategoriesAreGames() {
        XCTAssertTrue(GameAppClassifier.isGameCategory("public.app-category.action-games"))
        XCTAssertTrue(GameAppClassifier.isGameCategory("public.app-category.role-playing-games"))
        XCTAssertTrue(GameAppClassifier.isGameCategory("public.app-category.sports-games"))
    }

    func testNonGameCategoriesAreNotGames() {
        XCTAssertFalse(GameAppClassifier.isGameCategory("public.app-category.productivity"))
        XCTAssertFalse(GameAppClassifier.isGameCategory("public.app-category.developer-tools"))
    }

    func testMalformedOrMissingCategoryIsNotAGame() {
        XCTAssertFalse(GameAppClassifier.isGameCategory(nil))
        XCTAssertFalse(GameAppClassifier.isGameCategory(""))
        XCTAssertFalse(GameAppClassifier.isGameCategory("games"))
        // A stray "-games" suffix without the App Store prefix must not match.
        XCTAssertFalse(GameAppClassifier.isGameCategory("com.example.board-games"))
    }

    func testManualBundleIDOverridesUnknownCategory() {
        XCTAssertTrue(
            GameAppClassifier.isGame(
                bundleIdentifier: "com.valvesoftware.steam.game",
                category: nil,
                manualBundleIDs: ["com.valvesoftware.steam.game"]
            )
        )
    }

    func testNonListedNonGameCategoryIsNotAGame() {
        XCTAssertFalse(
            GameAppClassifier.isGame(
                bundleIdentifier: "com.apple.Safari",
                category: "public.app-category.productivity",
                manualBundleIDs: ["com.valvesoftware.steam.game"]
            )
        )
    }

    func testExcludedBundleIDOverridesGameCategory() {
        // Epic Games Launcher or launcher that declares games category is excluded
        XCTAssertFalse(
            GameAppClassifier.isGame(
                bundleIdentifier: "com.epicgames.EpicGamesLauncher",
                category: "public.app-category.games",
                manualBundleIDs: [],
                excludedBundleIDs: ["com.epicgames.EpicGamesLauncher"]
            )
        )
    }

    func testExcludedBundleIDOverridesManualList() {
        XCTAssertFalse(
            GameAppClassifier.isGame(
                bundleIdentifier: "com.valvesoftware.steam.game",
                category: nil,
                manualBundleIDs: ["com.valvesoftware.steam.game"],
                excludedBundleIDs: ["com.valvesoftware.steam.game"]
            )
        )
    }

    func testNonExcludedAppsStillMatchCategoriesAndManualList() {
        XCTAssertTrue(
            GameAppClassifier.isGame(
                bundleIdentifier: "com.valvesoftware.steam.game",
                category: nil,
                manualBundleIDs: ["com.valvesoftware.steam.game"],
                excludedBundleIDs: ["com.epicgames.EpicGamesLauncher"]
            )
        )
        XCTAssertTrue(
            GameAppClassifier.isGame(
                bundleIdentifier: "com.feralinteractive.game",
                category: "public.app-category.action-games",
                manualBundleIDs: [],
                excludedBundleIDs: ["com.epicgames.EpicGamesLauncher"]
            )
        )
    }

    func testDefaultExclusionPresetsAreValidAndContainEpicGamesLauncher() {
        XCTAssertFalse(GameAutoRecordPresets.defaultExclusionPresets.isEmpty)
        let epicPreset = GameAutoRecordPresets.defaultExclusionPresets.first { $0.name == "Epic Games Launcher" }
        XCTAssertNotNil(epicPreset)
        XCTAssertTrue(epicPreset?.bundleIDs.contains("com.epicgames.EpicGamesLauncher") == true)

        for preset in GameAutoRecordPresets.defaultExclusionPresets {
            XCTAssertFalse(preset.name.isEmpty)
            XCTAssertFalse(preset.bundleIDs.isEmpty)
            for bundleID in preset.bundleIDs {
                XCTAssertFalse(bundleID.isEmpty)
            }
        }
    }
}
