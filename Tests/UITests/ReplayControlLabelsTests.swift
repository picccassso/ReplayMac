import Defaults
import Localization
import XCTest
@testable import UI

private func L(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: .localization)
}

final class ReplayControlLabelsTests: XCTestCase {
    @MainActor
    func testAudioLabelsCoverDisabledMutedAndActive() {
        XCTAssertEqual(ReplayControlLabels.microphone(isEnabled: false, isMuted: false).title, L("Enable & Unmute Microphone"))
        XCTAssertEqual(ReplayControlLabels.microphone(isEnabled: true, isMuted: true).symbol, "mic.slash.fill")
        XCTAssertEqual(ReplayControlLabels.microphone(isEnabled: true, isMuted: false).title, L("Mute Microphone"))
        XCTAssertEqual(ReplayControlLabels.systemAudio(isEnabled: false, isMuted: true).title, L("Enable & Unmute System Audio"))
        XCTAssertEqual(ReplayControlLabels.systemAudio(isEnabled: true, isMuted: true).title, L("Unmute System Audio"))
        XCTAssertEqual(ReplayControlLabels.systemAudio(isEnabled: true, isMuted: false).symbol, "speaker.wave.2.fill")
    }

    @MainActor
    func testAppAudioMuteLabelsAndMenuTitles() {
        XCTAssertEqual(
            ReplayControlLabels.appAudioMute(isSystemAudioEnabled: false, isPerAppMode: false, mutedCount: 2).title,
            L("Mute App Audio")
        )
        XCTAssertEqual(
            ReplayControlLabels.appAudioMute(isSystemAudioEnabled: true, isPerAppMode: true, mutedCount: 2).title,
            L("Selected App Audio")
        )
        XCTAssertEqual(
            ReplayControlLabels.appAudioMute(isSystemAudioEnabled: true, isPerAppMode: false, mutedCount: 0).title,
            L("Mute App Audio")
        )
        XCTAssertEqual(
            ReplayControlLabels.appAudioMute(isSystemAudioEnabled: true, isPerAppMode: false, mutedCount: 1).title,
            L("1 App Muted")
        )
        XCTAssertEqual(
            ReplayControlLabels.appAudioMute(isSystemAudioEnabled: true, isPerAppMode: false, mutedCount: 3).title,
            L("\(3) Apps Muted")
        )

        XCTAssertEqual(ReplayControlLabels.mutedAppsMenuTitle(mutedCount: 0), L("Mute App Audio"))
        XCTAssertEqual(ReplayControlLabels.mutedAppsMenuTitle(mutedCount: 1), L("Mute App Audio (1 Muted)"))
        XCTAssertEqual(ReplayControlLabels.mutedAppsMenuTitle(mutedCount: 4), L("Mute App Audio (\(4) Muted)"))
    }

    func testAppSettingsMuteAndUnmuteAudioApps() {
        let original = Defaults[.mutedAudioAppBundleIDs]
        defer { Defaults[.mutedAudioAppBundleIDs] = original }

        Defaults[.mutedAudioAppBundleIDs] = []
        XCTAssertFalse(AppSettings.isAppAudioMuted("com.spotify.client"))

        AppSettings.muteAudioApp("com.spotify.client")
        XCTAssertTrue(AppSettings.isAppAudioMuted("com.spotify.client"))
        XCTAssertTrue(AppSettings.isAppAudioMuted("COM.SPOTIFY.CLIENT"))
        XCTAssertEqual(AppSettings.mutedAudioAppBundleIDs, ["com.spotify.client"])

        // Duplicate mutes should be ignored.
        AppSettings.muteAudioApp("com.spotify.client")
        XCTAssertEqual(AppSettings.mutedAudioAppBundleIDs.count, 1)

        AppSettings.toggleAudioAppMute("com.hnc.Discord")
        XCTAssertEqual(AppSettings.mutedAudioAppBundleIDs, ["com.spotify.client", "com.hnc.Discord"])

        AppSettings.toggleAudioAppMute("com.spotify.client")
        XCTAssertFalse(AppSettings.isAppAudioMuted("com.spotify.client"))
        XCTAssertEqual(AppSettings.mutedAudioAppBundleIDs, ["com.hnc.Discord"])

        AppSettings.unmuteAllAudioApps()
        XCTAssertTrue(AppSettings.mutedAudioAppBundleIDs.isEmpty)
    }

    @MainActor
    func testCameraOverlayLabels() {
        XCTAssertEqual(ReplayControlLabels.camera(isEnabled: false).title, L("Show Camera Overlay"))
        XCTAssertEqual(ReplayControlLabels.camera(isEnabled: false).symbol, "video.fill")
        XCTAssertEqual(ReplayControlLabels.camera(isEnabled: true).title, L("Hide Camera Overlay"))
        XCTAssertEqual(ReplayControlLabels.camera(isEnabled: true).symbol, "video.slash.fill")
    }

    @MainActor
    func testToggleAndSaveTitles() {
        XCTAssertEqual(ReplayControlLabels.replayBuffer(isRecording: false).title, L("Start Replay Buffer"))
        XCTAssertEqual(ReplayControlLabels.replayBuffer(isRecording: true).title, L("Stop Replay Buffer"))
        XCTAssertEqual(ReplayControlLabels.session(isRecording: true).title, L("Stop & Save Session"))
        XCTAssertEqual(ReplayControlLabels.saveReplay(seconds: 300).title, L("Save Last \(300) Seconds"))
        XCTAssertEqual(ReplayControlLabels.saveExtendedReplay(seconds: 600).title, L("Save Last \("10:00")"))
    }

    @MainActor
    func testBufferLinesReportFillingReadyAndStopped() {
        XCTAssertEqual(
            ReplayControlLabels.quickReplayLine(bufferedSeconds: 12.8, capSeconds: 30, memory: "1 MB", isRecording: true),
            "\(L("Quick replay: \("00:12") / \("00:30") · \("1 MB")")) (\(L("filling…")))")
        // Headroom beyond the replay window is never reported.
        XCTAssertEqual(
            ReplayControlLabels.quickReplayLine(bufferedSeconds: 34, capSeconds: 30, memory: "1 MB", isRecording: true),
            "\(L("Quick replay: \("00:30") / \("00:30") · \("1 MB")")) (\(L("ready")))")
        XCTAssertEqual(
            ReplayControlLabels.quickReplayLine(bufferedSeconds: 0, capSeconds: 30, memory: "Zero KB", isRecording: false),
            L("Quick replay: \("00:00") / \("00:30") · \("Zero KB")"))
        XCTAssertEqual(
            ReplayControlLabels.extendedReplayLine(elapsedSeconds: 900, capSeconds: 600, isRecording: true),
            "\(L("Extended replay: \("10:00") / \("10:00")")) (\(L("ready")))")
        XCTAssertTrue(ReplayControlLabels.isSessionOnlyCapture(isRecording: false, isSessionRecording: true))
        XCTAssertFalse(ReplayControlLabels.isSessionOnlyCapture(isRecording: true, isSessionRecording: true))
    }

    @MainActor
    func testLiveStatusLineFormatting() {
        XCTAssertNil(
            ReplayControlLabels.liveStatusLine(
                isRecording: false,
                isSessionRecording: false,
                recordingDuration: "00:00",
                sessionDuration: "00:00",
                displayName: "Studio Display",
                isFallbackDisplay: false
            )
        )
        XCTAssertEqual(
            ReplayControlLabels.liveStatusLine(
                isRecording: true,
                isSessionRecording: false,
                recordingDuration: "01:23",
                sessionDuration: "00:00",
                displayName: nil,
                isFallbackDisplay: false
            ),
            "\(L("Recording")) · 01:23"
        )
        XCTAssertEqual(
            ReplayControlLabels.liveStatusLine(
                isRecording: true,
                isSessionRecording: false,
                recordingDuration: "01:23",
                sessionDuration: "00:00",
                displayName: "",
                isFallbackDisplay: true
            ),
            "\(L("Recording")) · 01:23"
        )
        XCTAssertEqual(
            ReplayControlLabels.liveStatusLine(
                isRecording: true,
                isSessionRecording: false,
                recordingDuration: "01:23",
                sessionDuration: "00:00",
                displayName: "Studio Display",
                isFallbackDisplay: true
            ),
            "\(L("Recording")) · 01:23 · \(L("\("Studio Display") (Fallback)"))"
        )
        XCTAssertEqual(
            ReplayControlLabels.liveStatusLine(
                isRecording: false,
                isSessionRecording: true,
                recordingDuration: "00:00",
                sessionDuration: "00:45",
                displayName: "Studio Display",
                isFallbackDisplay: false
            ),
            "\(L("Session")) · 00:45 · Studio Display"
        )
        XCTAssertEqual(
            ReplayControlLabels.liveStatusLine(
                isRecording: true,
                isSessionRecording: true,
                recordingDuration: "01:23",
                sessionDuration: "00:45",
                displayName: "Studio Display",
                isFallbackDisplay: false
            ),
            "\(L("Session \("00:45")")) · \(L("Buffer \("01:23")")) · Studio Display"
        )
    }

    @MainActor
    func testCompactBufferLineFormatting() {
        XCTAssertEqual(
            ReplayControlLabels.compactBufferLine(
                bufferedSeconds: 0,
                capSeconds: 30,
                memory: "Zero KB",
                isRecording: false
            ),
            L("Buffer \("00:00/00:30") · \("Zero KB")")
        )
        XCTAssertEqual(
            ReplayControlLabels.compactBufferLine(
                bufferedSeconds: 12.8,
                capSeconds: 30,
                memory: "1 MB",
                isRecording: true
            ),
            "\(L("Buffer \("00:12/00:30") · \("1 MB")")) (\(L("filling…")))"
        )
        XCTAssertEqual(
            ReplayControlLabels.compactBufferLine(
                bufferedSeconds: 34,
                capSeconds: 30,
                memory: "1 MB",
                isRecording: true
            ),
            "\(L("Buffer \("00:30/00:30") · \("1 MB")")) (\(L("ready")))"
        )
        XCTAssertEqual(
            ReplayControlLabels.compactBufferLine(
                bufferedSeconds: 0,
                capSeconds: 30,
                memory: "Zero KB",
                isRecording: false,
                extendedEnabled: true,
                extendedElapsedSeconds: 0,
                extendedCapSeconds: 600
            ),
            L("Buffer \("00:00/00:30") · \("Zero KB") · Ext \("00:00/10:00")")
        )
        XCTAssertEqual(
            ReplayControlLabels.compactBufferLine(
                bufferedSeconds: 12,
                capSeconds: 30,
                memory: "1 MB",
                isRecording: true,
                extendedEnabled: true,
                extendedElapsedSeconds: 12,
                extendedCapSeconds: 600
            ),
            "\(L("Buffer \("00:12/00:30") · \("1 MB") · Ext \("00:12/10:00")")) (\(L("filling…")))"
        )
        XCTAssertEqual(
            ReplayControlLabels.compactBufferLine(
                bufferedSeconds: 30,
                capSeconds: 30,
                memory: "1 MB",
                isRecording: true,
                extendedEnabled: true,
                extendedElapsedSeconds: 135,
                extendedCapSeconds: 600
            ),
            "\(L("Buffer \("00:30/00:30") · \("1 MB") · Ext \("02:15/10:00")")) (\(L("filling…")))"
        )
        XCTAssertEqual(
            ReplayControlLabels.compactBufferLine(
                bufferedSeconds: 30,
                capSeconds: 30,
                memory: "1 MB",
                isRecording: true,
                extendedEnabled: true,
                extendedElapsedSeconds: 900,
                extendedCapSeconds: 600
            ),
            "\(L("Buffer \("00:30/00:30") · \("1 MB") · Ext \("10:00/10:00")")) (\(L("ready")))"
        )
    }

    @MainActor
    func testAudioAndCameraMenuLabelsAndSymbols() {
        let simpleIdle = ReplayControlLabels.audioAndCameraMenu(
            includesCamera: false,
            isMicrophoneMuted: false,
            isSystemAudioMuted: false,
            mutedAppCount: 0,
            isCameraOverlayEnabled: false
        )
        XCTAssertEqual(simpleIdle.title, L("Audio"))
        XCTAssertEqual(simpleIdle.symbol, "speaker.wave.2.fill")

        let fullIdle = ReplayControlLabels.audioAndCameraMenu(
            includesCamera: true,
            isMicrophoneMuted: false,
            isSystemAudioMuted: false,
            mutedAppCount: 0,
            isCameraOverlayEnabled: false
        )
        XCTAssertEqual(fullIdle.title, L("Audio & Camera"))
        XCTAssertEqual(fullIdle.symbol, "speaker.wave.2.fill")

        let micMuted = ReplayControlLabels.audioAndCameraMenu(
            includesCamera: true,
            isMicrophoneMuted: true,
            isSystemAudioMuted: false,
            mutedAppCount: 0,
            isCameraOverlayEnabled: false
        )
        XCTAssertEqual(micMuted.title, "\(L("Audio & Camera")) (\(L("Mic Muted")))")
        XCTAssertEqual(micMuted.symbol, "mic.slash.fill")

        let twoAppsMuted = ReplayControlLabels.audioAndCameraMenu(
            includesCamera: true,
            isMicrophoneMuted: false,
            isSystemAudioMuted: false,
            mutedAppCount: 2,
            isCameraOverlayEnabled: false
        )
        XCTAssertEqual(twoAppsMuted.title, "\(L("Audio & Camera")) (\(L("\(2) Apps Muted")))")
        XCTAssertEqual(twoAppsMuted.symbol, "speaker.slash.circle.fill")

        let oneAppAudioOnly = ReplayControlLabels.audioAndCameraMenu(
            includesCamera: false,
            isMicrophoneMuted: false,
            isSystemAudioMuted: false,
            mutedAppCount: 1,
            isCameraOverlayEnabled: true
        )
        XCTAssertEqual(oneAppAudioOnly.title, "\(L("Audio")) (\(L("1 App Muted")))")
        XCTAssertEqual(oneAppAudioOnly.symbol, "speaker.slash.circle.fill")

        let systemOverridesApps = ReplayControlLabels.audioAndCameraMenu(
            includesCamera: true,
            isMicrophoneMuted: false,
            isSystemAudioMuted: true,
            mutedAppCount: 3,
            isCameraOverlayEnabled: false
        )
        XCTAssertEqual(systemOverridesApps.title, "\(L("Audio & Camera")) (\(L("System Muted")))")
        XCTAssertEqual(systemOverridesApps.symbol, "speaker.slash.fill")

        let bothMutedWithCamera = ReplayControlLabels.audioAndCameraMenu(
            includesCamera: true,
            isMicrophoneMuted: true,
            isSystemAudioMuted: true,
            mutedAppCount: 3,
            isCameraOverlayEnabled: true
        )
        XCTAssertEqual(bothMutedWithCamera.title, "\(L("Audio & Camera")) (\(L("Muted")), \(L("Camera On")))")
        XCTAssertEqual(bothMutedWithCamera.symbol, "speaker.slash.fill")
        XCTAssertEqual(
            bothMutedWithCamera.accessibilityDescription,
            "\(L("Microphone and system audio muted")), \(L("Camera overlay on"))"
        )

        let micOff = ReplayControlLabels.audioAndCameraMenu(
            includesCamera: false,
            isMicrophoneEnabled: false,
            isMicrophoneMuted: true,
            isSystemAudioEnabled: true,
            isSystemAudioMuted: false,
            mutedAppCount: 0,
            isCameraOverlayEnabled: false
        )
        XCTAssertEqual(micOff.title, "\(L("Audio")) (\(L("Mic Off")))")
        XCTAssertEqual(micOff.symbol, "mic.slash")

        let systemOff = ReplayControlLabels.audioAndCameraMenu(
            includesCamera: true,
            isMicrophoneEnabled: true,
            isMicrophoneMuted: false,
            isSystemAudioEnabled: false,
            isSystemAudioMuted: true,
            mutedAppCount: 2,
            isCameraOverlayEnabled: false
        )
        XCTAssertEqual(systemOff.title, "\(L("Audio & Camera")) (\(L("System Off")))")
        XCTAssertEqual(systemOff.symbol, "speaker.slash")

        let allAudioOffWithCamera = ReplayControlLabels.audioAndCameraMenu(
            includesCamera: true,
            isMicrophoneEnabled: false,
            isMicrophoneMuted: false,
            isSystemAudioEnabled: false,
            isSystemAudioMuted: false,
            mutedAppCount: 2,
            isCameraOverlayEnabled: true
        )
        XCTAssertEqual(allAudioOffWithCamera.title, "\(L("Audio & Camera")) (\(L("Audio Off")), \(L("Camera On")))")
        XCTAssertEqual(allAudioOffWithCamera.symbol, "speaker.slash")
    }

    @MainActor
    func testTruncatedFilenamePreservesShortAndMiddleTruncatesLongNames() {
        XCTAssertEqual(ReplayControlLabels.truncatedFilename("TestClip.mp4"), "TestClip.mp4")

        let longName = "ReplayCap_MyVeryLongGameRecordingTitle_2026-12-22_21-55-00.mp4"
        let truncated = ReplayControlLabels.truncatedFilename(longName, maxLength: 46)
        XCTAssertEqual(truncated.count, 46)
        XCTAssertTrue(truncated.contains("…"))
        XCTAssertTrue(truncated.hasPrefix("ReplayCap_"))
        XCTAssertTrue(truncated.hasSuffix(".mp4"))
    }
}
