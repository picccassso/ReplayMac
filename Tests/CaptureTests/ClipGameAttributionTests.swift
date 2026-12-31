import XCTest
@testable import Capture

final class ClipGameAttributionTests: XCTestCase {
    private let baseDate = Date(timeIntervalSince1970: 1_760_000_000)

    // MARK: - Curated Game Classification

    func testKnownGameBundleIDsMatchWithoutCategory() {
        XCTAssertTrue(
            GameAppClassifier.isGame(
                bundleIdentifier: "com.larian.bg3",
                category: nil,
                manualBundleIDs: []
            )
        )
        XCTAssertTrue(
            GameAppClassifier.isGame(
                bundleIdentifier: "com.cdprojektred.cyberpunk2077",
                category: nil,
                manualBundleIDs: []
            )
        )
    }

    func testKnownGameBundlePrefixesMatchWithoutCategory() {
        XCTAssertTrue(
            GameAppClassifier.isGame(
                bundleIdentifier: "com.steampowered.game.1091500",
                category: nil,
                manualBundleIDs: []
            )
        )
        XCTAssertTrue(
            GameAppClassifier.isGame(
                bundleIdentifier: "com.feralinteractive.tombraider",
                category: nil,
                manualBundleIDs: []
            )
        )
        XCTAssertTrue(
            GameAppClassifier.isGame(
                bundleIdentifier: "steam_app_570",
                category: nil,
                manualBundleIDs: []
            )
        )
    }

    func testExclusionOverridesCuratedGameBundleIDAndPrefix() {
        XCTAssertFalse(
            GameAppClassifier.isGame(
                bundleIdentifier: "com.roblox.RobloxPlayer",
                category: nil,
                manualBundleIDs: [],
                excludedBundleIDs: ["com.roblox.RobloxPlayer"]
            )
        )
        XCTAssertFalse(
            GameAppClassifier.isGame(
                bundleIdentifier: "com.feralinteractive.launcher",
                category: nil,
                manualBundleIDs: [],
                excludedBundleIDs: ["com.feralinteractive.launcher"]
            )
        )
    }

    // MARK: - GeForce NOW Window Title Parsing

    func testNativeGeForceNOWTitleExtractsGameWithoutLauncherBundleID() {
        let binding = CloudGameTitleParser.parseGeForceNOWBinding(
            bundleIdentifier: CloudGameTitleParser.geforceNOWStreamerBundleID,
            appName: "GeForceNOWStreamer",
            windowTitle: "Cyberpunk 2077 on GeForce NOW",
            isStreamerRunning: true
        )
        XCTAssertEqual(binding, ClipGameBinding(gameName: "Cyberpunk 2077", bundleIdentifier: nil))
    }

    func testBrowserGeForceNOWTitleVariantsExtractGameName() {
        let cases: [(bundleID: String, appName: String, title: String, expected: String)] = [
            ("com.google.Chrome", "Google Chrome", "Cyberpunk 2077 on GeForce NOW - Google Chrome", "Cyberpunk 2077"),
            ("org.mozilla.firefox", "Firefox", "Baldur's Gate 3 on GeForce NOW — Mozilla Firefox", "Baldur's Gate 3"),
            ("com.apple.Safari", "Safari", "Starfield - GeForce NOW – Safari", "Starfield"),
            ("com.microsoft.edgemac", "Microsoft Edge", "Fortnite on GeForce NOW - Microsoft Edge", "Fortnite"),
            ("company.thebrowser.Browser", "Arc", "Apex Legends | GeForce NOW - Arc", "Apex Legends"),
            ("com.brave.Browser", "Brave", "Hades II on GeForce NOW - Brave - Incognito", "Hades II")
        ]

        for testCase in cases {
            let binding = CloudGameTitleParser.parseGeForceNOWBinding(
                bundleIdentifier: testCase.bundleID,
                appName: testCase.appName,
                windowTitle: testCase.title
            )
            XCTAssertEqual(
                binding,
                ClipGameBinding(gameName: testCase.expected, bundleIdentifier: nil),
                "Failed for \(testCase.title)"
            )
        }
    }

    func testGeForceNOWLobbyTitlesAreIgnoredWhenNotStreaming() {
        let lobbyTitles = ["", "GeForce NOW", "GeForceNOW", "NVIDIA GeForce NOW", "Play GeForce NOW", "Home"]
        for title in lobbyTitles {
            XCTAssertNil(
                CloudGameTitleParser.parseGeForceNOWBinding(
                    bundleIdentifier: CloudGameTitleParser.geforceNOWLauncherBundleID,
                    appName: "GeForce NOW",
                    windowTitle: title,
                    isStreamerRunning: false
                ),
                "Expected nil for lobby title '\(title)'"
            )
        }
    }

    func testGeForceNOWStreamerFallsBackToGeForceNOWOnGenericTitle() {
        let streamerGeneric = CloudGameTitleParser.parseGeForceNOWBinding(
            bundleIdentifier: CloudGameTitleParser.geforceNOWStreamerBundleID,
            appName: "GeForceNOWStreamer",
            windowTitle: "GeForceNOW",
            isStreamerRunning: true
        )
        XCTAssertEqual(
            streamerGeneric,
            ClipGameBinding(gameName: "GeForce NOW", bundleIdentifier: CloudGameTitleParser.geforceNOWLauncherBundleID)
        )

        let launcherWithActiveStreamer = CloudGameTitleParser.parseGeForceNOWBinding(
            bundleIdentifier: CloudGameTitleParser.geforceNOWLauncherBundleID,
            appName: "GeForce NOW",
            windowTitle: nil,
            isStreamerRunning: true
        )
        XCTAssertEqual(
            launcherWithActiveStreamer,
            ClipGameBinding(gameName: "GeForce NOW", bundleIdentifier: CloudGameTitleParser.geforceNOWLauncherBundleID)
        )
    }

    // MARK: - Attribution Timeline Resolution

    func testDominantGameWinsOverAltTabToChromeAndDiscord() {
        let game = ClipAttributionAppSnapshot(bundleIdentifier: "com.larian.bg3", appName: "Baldur's Gate 3")
        let chrome = ClipAttributionAppSnapshot(bundleIdentifier: "com.google.Chrome", appName: "Google Chrome", windowTitle: "YouTube - Google Chrome")
        let discord = ClipAttributionAppSnapshot(bundleIdentifier: "com.hnc.Discord", appName: "Discord")

        var timeline = ClipAttributionTimeline()
        timeline.recordActivation(game, at: baseDate)
        timeline.recordActivation(chrome, at: baseDate.addingTimeInterval(22))
        timeline.recordActivation(discord, at: baseDate.addingTimeInterval(27))

        let binding = timeline.resolveBinding(
            endingAt: baseDate.addingTimeInterval(30),
            duration: 30,
            mode: .gamesOnly,
            ownBundleID: "com.replaymac.app",
            capturedApp: nil,
            currentFrontmost: discord,
            runningApps: [game, chrome, discord],
            manualBundleIDs: [],
            excludedBundleIDs: []
        )

        XCTAssertEqual(binding, ClipGameBinding(gameName: "Baldur's Gate 3", bundleIdentifier: "com.larian.bg3"))
    }

    func testGraceWindowRecoversGameOnShortClipAfterAltTab() {
        let game = ClipAttributionAppSnapshot(bundleIdentifier: "com.teamcherry.hollowknight", appName: "Hollow Knight")
        let chrome = ClipAttributionAppSnapshot(bundleIdentifier: "com.google.Chrome", appName: "Google Chrome")

        var timeline = ClipAttributionTimeline()
        timeline.recordActivation(game, at: baseDate)
        timeline.recordActivation(chrome, at: baseDate.addingTimeInterval(10))

        // Saving a 15s clip at t=40s: Chrome covers the entire [25s, 40s] clip window,
        // but Hollow Knight was active 30s ago (within the 60s grace window).
        let binding = timeline.resolveBinding(
            endingAt: baseDate.addingTimeInterval(40),
            duration: 15,
            mode: .gamesOnly,
            ownBundleID: "com.replaymac.app",
            capturedApp: nil,
            currentFrontmost: chrome,
            runningApps: [chrome],
            manualBundleIDs: [],
            excludedBundleIDs: []
        )

        XCTAssertEqual(binding, ClipGameBinding(gameName: "Hollow Knight", bundleIdentifier: "com.teamcherry.hollowknight"))
    }

    func testMultiMonitorRunningGameFallbackWhenChromeFocusedLongerThanGrace() {
        let game = ClipAttributionAppSnapshot(bundleIdentifier: "com.factorio", appName: "Factorio")
        let chrome = ClipAttributionAppSnapshot(bundleIdentifier: "com.google.Chrome", appName: "Google Chrome")

        var timeline = ClipAttributionTimeline()
        timeline.recordActivation(chrome, at: baseDate)

        // Two minutes later Chrome is still frontmost, but Factorio is running on monitor 2.
        let binding = timeline.resolveBinding(
            endingAt: baseDate.addingTimeInterval(120),
            duration: 30,
            mode: .gamesOnly,
            ownBundleID: "com.replaymac.app",
            capturedApp: nil,
            currentFrontmost: chrome,
            runningApps: [chrome, game],
            manualBundleIDs: [],
            excludedBundleIDs: []
        )

        XCTAssertEqual(binding, ClipGameBinding(gameName: "Factorio", bundleIdentifier: "com.factorio"))
    }

    func testSingleAppCaptureTakesPriority() {
        let bgGame = ClipAttributionAppSnapshot(bundleIdentifier: "com.larian.bg3", appName: "Baldur's Gate 3")
        let capturedGame = ClipAttributionAppSnapshot(bundleIdentifier: "com.supergiantgames.hades", appName: "Hades")
        let capturedEditor = ClipAttributionAppSnapshot(bundleIdentifier: "com.apple.FinalCut", appName: "Final Cut Pro")

        var timeline = ClipAttributionTimeline()
        timeline.recordActivation(bgGame, at: baseDate)

        let gameBinding = timeline.resolveBinding(
            endingAt: baseDate.addingTimeInterval(30),
            duration: 30,
            mode: .gamesOnly,
            ownBundleID: "com.replaymac.app",
            capturedApp: capturedGame,
            currentFrontmost: bgGame,
            runningApps: [bgGame, capturedGame],
            manualBundleIDs: [],
            excludedBundleIDs: []
        )
        XCTAssertEqual(gameBinding, ClipGameBinding(gameName: "Hades", bundleIdentifier: "com.supergiantgames.hades"))

        let appBinding = timeline.resolveBinding(
            endingAt: baseDate.addingTimeInterval(30),
            duration: 30,
            mode: .gamesAndApps,
            ownBundleID: "com.replaymac.app",
            capturedApp: capturedEditor,
            currentFrontmost: bgGame,
            runningApps: [bgGame, capturedEditor],
            manualBundleIDs: [],
            excludedBundleIDs: []
        )
        XCTAssertEqual(appBinding, ClipGameBinding(gameName: "Final Cut Pro", bundleIdentifier: "com.apple.FinalCut"))
    }

    func testBindingModesGamesOnlyVsGamesAndAppsVsOff() {
        let chrome = ClipAttributionAppSnapshot(bundleIdentifier: "com.google.Chrome", appName: "Google Chrome")
        let systemOverlay = ClipAttributionAppSnapshot(bundleIdentifier: "com.apple.Spotlight", appName: "Spotlight")
        let ownApp = ClipAttributionAppSnapshot(bundleIdentifier: "com.replaymac.app", appName: "ReplayMac")

        var timeline = ClipAttributionTimeline()
        timeline.recordActivation(chrome, at: baseDate)
        timeline.recordActivation(systemOverlay, at: baseDate.addingTimeInterval(15))
        timeline.recordActivation(ownApp, at: baseDate.addingTimeInterval(25))

        // gamesOnly ignores Chrome, Spotlight, and ReplayMac.
        XCTAssertNil(
            timeline.resolveBinding(
                endingAt: baseDate.addingTimeInterval(30),
                duration: 30,
                mode: .gamesOnly,
                ownBundleID: "com.replaymac.app",
                capturedApp: nil,
                currentFrontmost: ownApp,
                runningApps: [chrome, systemOverlay, ownApp],
                manualBundleIDs: [],
                excludedBundleIDs: []
            )
        )

        // gamesAndApps falls back to Chrome while ignoring Spotlight and ReplayMac.
        XCTAssertEqual(
            timeline.resolveBinding(
                endingAt: baseDate.addingTimeInterval(30),
                duration: 30,
                mode: .gamesAndApps,
                ownBundleID: "com.replaymac.app",
                capturedApp: nil,
                currentFrontmost: ownApp,
                runningApps: [chrome, systemOverlay, ownApp],
                manualBundleIDs: [],
                excludedBundleIDs: []
            ),
            ClipGameBinding(gameName: "Google Chrome", bundleIdentifier: "com.google.Chrome")
        )

        // off never auto-binds even when a game is active.
        let game = ClipAttributionAppSnapshot(bundleIdentifier: "com.larian.bg3", appName: "Baldur's Gate 3")
        timeline.recordActivation(game, at: baseDate.addingTimeInterval(28))
        XCTAssertNil(
            timeline.resolveBinding(
                endingAt: baseDate.addingTimeInterval(30),
                duration: 30,
                mode: .off,
                ownBundleID: "com.replaymac.app",
                capturedApp: nil,
                currentFrontmost: game,
                runningApps: [game],
                manualBundleIDs: [],
                excludedBundleIDs: []
            )
        )
    }

    func testGeForceNOWExclusionSuppressesStreamer() {
        let streamer = ClipAttributionAppSnapshot(
            bundleIdentifier: CloudGameTitleParser.geforceNOWStreamerBundleID,
            appName: "GeForceNOWStreamer",
            windowTitle: "Cyberpunk 2077 on GeForce NOW",
            isGeForceNOWStreamer: true
        )
        var timeline = ClipAttributionTimeline()
        timeline.recordActivation(streamer, at: baseDate)

        XCTAssertNil(
            timeline.resolveBinding(
                endingAt: baseDate.addingTimeInterval(30),
                duration: 30,
                mode: .gamesOnly,
                ownBundleID: "com.replaymac.app",
                capturedApp: nil,
                currentFrontmost: streamer,
                runningApps: [streamer],
                manualBundleIDs: [],
                excludedBundleIDs: [CloudGameTitleParser.geforceNOWLauncherBundleID]
            )
        )
    }
}
