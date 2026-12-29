import Cocoa
import Defaults
import Localization
import XCTest
@testable import UI

private func localized(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: .localization)
}

@MainActor
final class StatusItemControllerTests: XCTestCase {
    private struct SavedDefaults {
        let enabledFeatureModules = Defaults[.enabledFeatureModules]
        let bufferDurationSeconds = Defaults[.bufferDurationSeconds]
        let longBufferEnabled = Defaults[.longBufferEnabled]
        let longBufferDurationMinutes = Defaults[.longBufferDurationMinutes]
        let captureMicrophone = Defaults[.captureMicrophone]
        let captureSystemAudio = Defaults[.captureSystemAudio]
        let perAppAudioEnabled = Defaults[.perAppAudioEnabled]
        let mutedAudioAppBundleIDs = Defaults[.mutedAudioAppBundleIDs]
        let cameraOverlayEnabled = Defaults[.cameraOverlayEnabled]

        func restore() {
            Defaults[.enabledFeatureModules] = enabledFeatureModules
            Defaults[.bufferDurationSeconds] = bufferDurationSeconds
            Defaults[.longBufferEnabled] = longBufferEnabled
            Defaults[.longBufferDurationMinutes] = longBufferDurationMinutes
            Defaults[.captureMicrophone] = captureMicrophone
            Defaults[.captureSystemAudio] = captureSystemAudio
            Defaults[.perAppAudioEnabled] = perAppAudioEnabled
            Defaults[.mutedAudioAppBundleIDs] = mutedAudioAppBundleIDs
            Defaults[.cameraOverlayEnabled] = cameraOverlayEnabled
        }
    }

    private func assertCleanSeparators(in menu: NSMenu, file: StaticString = #filePath, line: UInt = #line) {
        let visibleItems = menu.items.filter { !$0.isHidden }
        XCTAssertFalse(visibleItems.first?.isSeparatorItem ?? false, "Leading separator found", file: file, line: line)
        XCTAssertFalse(visibleItems.last?.isSeparatorItem ?? false, "Trailing separator found", file: file, line: line)
        for pair in zip(visibleItems, visibleItems.dropFirst()) {
            XCTAssertFalse(
                pair.0.isSeparatorItem && pair.1.isSeparatorItem,
                "Consecutive separators found",
                file: file,
                line: line
            )
        }
    }

    private func assertSeparatorBefore(title: String, in menu: NSMenu, file: StaticString = #filePath, line: UInt = #line) {
        let visibleItems = menu.items.filter { !$0.isHidden }
        guard let index = visibleItems.firstIndex(where: { $0.title == title }) else {
            XCTFail("Missing visible item '\(title)'", file: file, line: line)
            return
        }
        XCTAssertGreaterThan(index, 0, "Expected separator before '\(title)'", file: file, line: line)
        XCTAssertTrue(visibleItems[index - 1].isSeparatorItem, "Expected separator directly before '\(title)'", file: file, line: line)
    }

    func testSimpleModeMenuStructureAndCleanSeparators() {
        let saved = SavedDefaults()
        defer { saved.restore() }

        Defaults[.enabledFeatureModules] = ExperiencePreset.simple.modules
        Defaults[.bufferDurationSeconds] = 30
        Defaults[.longBufferEnabled] = false
        Defaults[.captureMicrophone] = true
        Defaults[.captureSystemAudio] = true
        Defaults[.perAppAudioEnabled] = false
        Defaults[.mutedAudioAppBundleIDs] = []
        Defaults[.cameraOverlayEnabled] = false

        let state = MenuBarState()
        let controller = StatusItemController()
        let menu = controller.makeMenuForTesting(state: state)

        assertCleanSeparators(in: menu)
        assertSeparatorBefore(title: localized("Settings…"), in: menu)

        let visibleItems = menu.items.filter { !$0.isHidden }
        let setHotkeyTitle = localized("Set Save Hotkey…")
        let visibleTitles = visibleItems.filter { !$0.isSeparatorItem && $0.title != setHotkeyTitle }.map(\.title)
        XCTAssertEqual(
            Array(visibleTitles.prefix(3)),
            [
                localized("Save Last \(30) Seconds"),
                localized("Take Screenshot"),
                localized("Start Replay Buffer")
            ]
        )
        XCTAssertFalse(visibleTitles.contains(localized("Start Session Recording")))
        XCTAssertFalse(visibleTitles.contains(localized("Last Clip")))
        XCTAssertTrue(visibleTitles.contains(localized("Clip Library")))
        let openTitles = Set([localized("Open \("ReplayCap")"), localized("Open \("ReplayMac")")])
        let quitTitles = Set([localized("Quit \("ReplayCap")"), localized("Quit \("ReplayMac")")])
        XCTAssertTrue(visibleTitles.contains(where: { openTitles.contains($0) }))
        XCTAssertTrue(visibleTitles.contains(where: { quitTitles.contains($0) }))

        let audioItem = visibleItems.first(where: { $0.title == localized("Audio") })
        XCTAssertNotNil(audioItem)
        XCTAssertNil(visibleItems.first(where: { $0.title.hasPrefix(localized("Audio & Camera")) }))
        if let audioSubmenu = audioItem?.submenu {
            assertCleanSeparators(in: audioSubmenu)
            let subTitles = audioSubmenu.items.filter { !$0.isHidden && !$0.isSeparatorItem }.map(\.title)
            XCTAssertEqual(
                subTitles,
                [localized("Mute Microphone"), localized("Mute System Audio"), localized("Audio Settings…")]
            )
        } else {
            XCTFail("Expected Audio submenu")
        }

        let disabledLines = visibleItems.filter { !$0.isSeparatorItem && !$0.isEnabled && $0.action == nil && $0.submenu == nil }.map(\.title)
        let zeroBytes = ByteCountFormatter.string(fromByteCount: 0, countStyle: .file)
        XCTAssertEqual(disabledLines, [localized("Buffer \("00:00/00:30") · \(zeroBytes)")])

        if let quitIndex = visibleItems.firstIndex(where: { quitTitles.contains($0.title) }) {
            XCTAssertGreaterThan(quitIndex, 0)
            XCTAssertTrue(visibleItems[quitIndex - 1].isSeparatorItem)
        } else {
            XCTFail("Expected Quit item")
        }
    }

    func testFullModeMenuStructureWithSessionExtendedAndActiveStates() {
        let saved = SavedDefaults()
        defer { saved.restore() }

        Defaults[.enabledFeatureModules] = ExperiencePreset.full.modules
        Defaults[.bufferDurationSeconds] = 30
        Defaults[.longBufferEnabled] = true
        Defaults[.longBufferDurationMinutes] = 5
        Defaults[.captureMicrophone] = true
        Defaults[.captureSystemAudio] = true
        Defaults[.perAppAudioEnabled] = false
        Defaults[.mutedAudioAppBundleIDs] = ["com.spotify.client", "com.hnc.Discord"]
        Defaults[.cameraOverlayEnabled] = true

        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        let state = MenuBarState()
        state.setRecording(true, at: start)
        state.setSessionRecording(true, at: start.addingTimeInterval(38))
        state.setExtendedBufferRecording(true, at: start)
        state.updateMonitoringMetrics(bufferedSeconds: 30, at: start.addingTimeInterval(83))
        state.setBufferMemoryBytes(1_000_000)
        state.setCapturedDisplay(name: "Studio Display", isFallback: true)
        state.setAudioMuteState(isMicrophoneMuted: true, isSystemAudioMuted: false)

        let controller = StatusItemController()
        let menu = controller.makeMenuForTesting(state: state)

        assertCleanSeparators(in: menu)
        assertSeparatorBefore(title: localized("Settings…"), in: menu)

        let visibleItems = menu.items.filter { !$0.isHidden }
        let setHotkeyTitle = localized("Set Save Hotkey…")
        let visibleTitles = visibleItems.filter { !$0.isSeparatorItem && $0.title != setHotkeyTitle }.map(\.title)
        XCTAssertEqual(
            Array(visibleTitles.prefix(5)),
            [
                localized("Save Last \(30) Seconds"),
                localized("Save Last \("05:00")"),
                localized("Take Screenshot"),
                localized("Stop & Save Session"),
                localized("Stop Replay Buffer")
            ]
        )

        let expectedAudioCameraTitle = "\(localized("Audio & Camera")) (\(localized("Mic Muted")), \(localized("\(2) Apps Muted")), \(localized("Camera On")))"
        let audioCameraItem = visibleItems.first(where: { $0.title == expectedAudioCameraTitle })
        XCTAssertNotNil(audioCameraItem)
        XCTAssertNotNil(audioCameraItem?.image)
        if let audioSubmenu = audioCameraItem?.submenu {
            assertCleanSeparators(in: audioSubmenu)
            let subTitles = audioSubmenu.items.filter { !$0.isHidden && !$0.isSeparatorItem }.map(\.title)
            let muteAppsTitle = localized("Mute App Audio (\(2) Muted)")
            let audioSettingsTitle = localized("Audio Settings…")
            XCTAssertEqual(
                subTitles,
                [
                    localized("Unmute Microphone"),
                    localized("Mute System Audio"),
                    localized("Hide Camera Overlay"),
                    muteAppsTitle,
                    audioSettingsTitle
                ]
            )
            let muteAppsSubmenu = audioSubmenu.items.first(where: { $0.title == muteAppsTitle })?.submenu
            XCTAssertNotNil(muteAppsSubmenu)
            XCTAssertFalse(muteAppsSubmenu?.items.contains(where: { $0.title == audioSettingsTitle }) ?? true)
        } else {
            XCTFail("Expected Audio & Camera submenu")
        }

        let disabledLines = visibleItems.filter { !$0.isSeparatorItem && !$0.isEnabled && $0.action == nil && $0.submenu == nil }.map(\.title)
        XCTAssertEqual(disabledLines.count, 2)
        XCTAssertEqual(
            disabledLines.first,
            "\(localized("Session \("00:45")")) · \(localized("Buffer \("01:23")")) · \(localized("\("Studio Display") (Fallback)"))"
        )
        let oneMB = ByteCountFormatter.string(fromByteCount: 1_000_000, countStyle: .file)
        let expectedCompact = "\(localized("Buffer \("00:30/00:30") · \(oneMB) · Ext \("01:23/05:00")")) (\(localized("filling…")))"
        XCTAssertEqual(disabledLines.last, expectedCompact)
    }

    func testSessionOnlyCaptureHidesBufferSummaryAndKeepsCleanSeparators() {
        let saved = SavedDefaults()
        defer { saved.restore() }

        Defaults[.enabledFeatureModules] = ExperiencePreset.balanced.modules
        Defaults[.longBufferEnabled] = false

        let start = Date(timeIntervalSinceReferenceDate: 2_000)
        let state = MenuBarState()
        state.setSessionRecording(true, at: start)
        state.updateRecordingElapsed(at: start.addingTimeInterval(12))
        state.setCapturedDisplay(name: "Built-in Display", isFallback: false)

        let controller = StatusItemController()
        let menu = controller.makeMenuForTesting(state: state)

        assertCleanSeparators(in: menu)
        assertSeparatorBefore(title: localized("Settings…"), in: menu)

        let disabledLines = menu.items.filter { !$0.isHidden && !$0.isSeparatorItem && !$0.isEnabled && $0.action == nil && $0.submenu == nil }.map(\.title)
        XCTAssertEqual(disabledLines, ["\(localized("Session")) · 00:12 · Built-in Display"])
    }

    func testLastClipSubmenuShowsFilenameAndHidesWhenFileDisappears() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let clipURL = tempDir.appendingPathComponent("TestClip.mp4")
        try Data("clip".utf8).write(to: clipURL)

        let state = MenuBarState()
        let controller = StatusItemController()
        let menu = controller.makeMenuForTesting(state: state)

        let lastClipTitle = localized("Last Clip")
        XCTAssertTrue(menu.items.first(where: { $0.title == lastClipTitle })?.isHidden ?? false)

        controller.setLastClip(clipURL)
        let lastClipItem = menu.items.first(where: { $0.title == lastClipTitle })
        XCTAssertNotNil(lastClipItem)
        XCTAssertFalse(lastClipItem?.isHidden ?? true)
        if let submenu = lastClipItem?.submenu {
            assertCleanSeparators(in: submenu)
            let visible = submenu.items.filter { !$0.isHidden }
            XCTAssertEqual(visible.count, 5)
            XCTAssertEqual(visible[0].title, "TestClip.mp4")
            XCTAssertFalse(visible[0].isEnabled)
            XCTAssertTrue(visible[1].isSeparatorItem)
            XCTAssertEqual(visible[2].title, localized("Copy Clip"))
            XCTAssertEqual(visible[3].title, localized("Open Clip"))
            XCTAssertEqual(visible[4].title, localized("Reveal in Finder"))
        } else {
            XCTFail("Expected Last Clip submenu")
        }

        try FileManager.default.removeItem(at: clipURL)
        controller.menuWillOpen(menu)
        XCTAssertTrue(menu.items.first(where: { $0.title == lastClipTitle })?.isHidden ?? false)
        assertCleanSeparators(in: menu)
    }

    func testHotkeyHintActionInvokesHotkeysCallbackAndFallsBackToSettings() {
        let state = MenuBarState()
        let controller = StatusItemController()
        let menu = controller.makeMenuForTesting(state: state)

        guard let hotkeyItem = menu.items.first(where: { $0.title == localized("Set Save Hotkey…") }) else {
            XCTFail("Expected clickable Set Save Hotkey… menu item")
            return
        }
        XCTAssertTrue(hotkeyItem.isEnabled)
        guard let action = hotkeyItem.action, let target = hotkeyItem.target as? NSObject else {
            XCTFail("Expected target and action on Set Save Hotkey… item")
            return
        }

        let hotkeysExpectation = expectation(description: "onOpenHotkeys invoked")
        controller.onOpenHotkeys = { hotkeysExpectation.fulfill() }
        controller.onOpenSettings = { XCTFail("Should prefer onOpenHotkeys over onOpenSettings") }
        XCTAssertTrue(NSApplication.shared.sendAction(action, to: target, from: hotkeyItem))
        wait(for: [hotkeysExpectation], timeout: 1.0)

        let settingsExpectation = expectation(description: "onOpenSettings fallback invoked")
        controller.onOpenHotkeys = nil
        controller.onOpenSettings = { settingsExpectation.fulfill() }
        XCTAssertTrue(NSApplication.shared.sendAction(action, to: target, from: hotkeyItem))
        wait(for: [settingsExpectation], timeout: 1.0)
    }

    func testLongLastClipFilenameIsMiddleTruncatedWithFullTooltip() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let longFilename = "ReplayCap_MyVeryLongGameRecordingTitle_2026-12-22_21-55-00.mp4"
        let clipURL = tempDir.appendingPathComponent(longFilename)
        try Data("clip".utf8).write(to: clipURL)

        let controller = StatusItemController()
        let menu = controller.makeMenuForTesting(state: MenuBarState())
        controller.setLastClip(clipURL)

        guard let header = menu.items.first(where: { $0.title == localized("Last Clip") })?.submenu?.items.first else {
            XCTFail("Expected Last Clip header item")
            return
        }
        XCTAssertEqual(header.title.count, 46)
        XCTAssertTrue(header.title.contains("…"))
        XCTAssertTrue(header.title.hasSuffix(".mp4"))
        XCTAssertEqual(header.toolTip, longFilename)
    }

    func testLiveStatusCapsBufferDurationIndependentlyAndShowsDisabledAudioState() {
        let saved = SavedDefaults()
        defer { saved.restore() }

        Defaults[.enabledFeatureModules] = ExperiencePreset.full.modules
        Defaults[.bufferDurationSeconds] = 30
        Defaults[.longBufferEnabled] = false
        Defaults[.captureMicrophone] = false
        Defaults[.captureSystemAudio] = false
        Defaults[.cameraOverlayEnabled] = false

        let start = Date(timeIntervalSinceReferenceDate: 3_000)
        let state = MenuBarState()
        state.setRecording(true, at: start)
        state.setSessionRecording(true, at: start.addingTimeInterval(50))
        state.updateMonitoringMetrics(bufferedSeconds: 35, at: start.addingTimeInterval(95))
        state.setCapturedDisplay(name: "Studio Display", isFallback: false)
        // Stale mute flags must not override disabled capture settings in the menu title.
        state.setAudioMuteState(isMicrophoneMuted: true, isSystemAudioMuted: true)

        let controller = StatusItemController()
        let menu = controller.makeMenuForTesting(state: state)

        let visibleItems = menu.items.filter { !$0.isHidden }
        let disabledLines = visibleItems.filter { !$0.isSeparatorItem && !$0.isEnabled && $0.action == nil && $0.submenu == nil }.map(\.title)
        // Buffer duration caps at 00:30 (matching MenuBarState.displayedRecordingSeconds),
        // while Session stays uncapped at 00:45 instead of both showing 00:45.
        XCTAssertEqual(disabledLines.first, "\(localized("Session \("00:45")")) · \(localized("Buffer \("00:30")")) · Studio Display")

        let audioCameraItem = visibleItems.first(where: { $0.title == "\(localized("Audio & Camera")) (\(localized("Audio Off")))" })
        XCTAssertNotNil(audioCameraItem)
        XCTAssertNotNil(audioCameraItem?.image)
    }
}
