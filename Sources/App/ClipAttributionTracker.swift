import AppKit
import Capture
import CoreGraphics
import Foundation
import UI

/// Passively tracks foreground app activations and active GeForce NOW window
/// titles so saved clips can be bound to the game played during the clip
/// window rather than whichever app was frontmost at save time.
@MainActor
final class ClipAttributionTracker: NSObject {
    private let workspace = NSWorkspace.shared
    private var timeline = ClipAttributionTimeline()
    private var categoryCache: [String: String] = [:]
    private var isRunning = false

    func start() {
        guard !isRunning else { return }
        isRunning = true

        let center = workspace.notificationCenter
        center.addObserver(
            self,
            selector: #selector(applicationDidActivate(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(applicationDidLaunch(_:)),
            name: NSWorkspace.didLaunchApplicationNotification,
            object: nil
        )

        if let frontmost = workspace.frontmostApplication,
           let snapshot = makeSnapshot(for: frontmost, windowTitlesByPID: nil, includeWindowTitle: true) {
            timeline.recordActivation(snapshot)
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        workspace.notificationCenter.removeObserver(self)
    }

    /// Resolves the best game (or app, when in "Games & apps" mode) to bind to
    /// a clip covering the last `duration` seconds.
    func resolveBinding(
        forDuration duration: TimeInterval,
        capturedAppBundleID: String?,
        now: Date = Date()
    ) -> ClipGameBinding? {
        let mode = AppSettings.clipGameBindingMode
        guard mode != .off else { return nil }

        let windowTitles = currentOnScreenWindowTitlesByPID()
        let liveApps = workspace.runningApplications

        let runningSnapshots = liveApps.compactMap { app -> ClipAttributionAppSnapshot? in
            let isStreamer = CloudGameTitleParser.isGeForceNOWStreamer(
                bundleIdentifier: app.bundleIdentifier,
                appName: app.localizedName ?? app.executableURL?.lastPathComponent
            )
            guard app.activationPolicy == .regular || isStreamer else { return nil }
            return makeSnapshot(for: app, windowTitlesByPID: windowTitles, includeWindowTitle: true)
        }

        let currentFrontmost = workspace.frontmostApplication.flatMap {
            makeSnapshot(for: $0, windowTitlesByPID: windowTitles, includeWindowTitle: true)
        }

        let capturedSnapshot: ClipAttributionAppSnapshot?
        if let capturedAppBundleID, !capturedAppBundleID.isEmpty {
            if let running = liveApps.first(where: { $0.bundleIdentifier == capturedAppBundleID }) {
                capturedSnapshot = makeSnapshot(for: running, windowTitlesByPID: windowTitles, includeWindowTitle: true)
            } else {
                capturedSnapshot = ClipAttributionAppSnapshot(
                    bundleIdentifier: capturedAppBundleID,
                    appName: AppSettings.appDisplayName(for: capturedAppBundleID),
                    category: nil,
                    windowTitle: nil
                )
            }
        } else {
            capturedSnapshot = nil
        }

        return timeline.resolveBinding(
            endingAt: now,
            duration: duration,
            mode: mode,
            ownBundleID: Bundle.main.bundleIdentifier,
            capturedApp: capturedSnapshot,
            currentFrontmost: currentFrontmost,
            runningApps: runningSnapshots,
            manualBundleIDs: Set(AppSettings.autoRecordGameBundleIDs),
            excludedBundleIDs: Set(AppSettings.autoRecordExcludedBundleIDs)
        )
    }

    // MARK: - Workspace observers

    @objc private func applicationDidActivate(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
            return
        }
        guard let snapshot = makeSnapshot(for: app, windowTitlesByPID: nil, includeWindowTitle: true) else {
            return
        }
        timeline.recordActivation(snapshot)
    }

    @objc private func applicationDidLaunch(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
            return
        }
        let processName = app.localizedName ?? app.executableURL?.lastPathComponent
        guard CloudGameTitleParser.isGeForceNOWStreamer(
            bundleIdentifier: app.bundleIdentifier,
            appName: processName
        ) else {
            return
        }
        if let snapshot = makeSnapshot(for: app, windowTitlesByPID: nil, includeWindowTitle: true) {
            timeline.recordActivation(snapshot)
        }
    }

    // MARK: - Helpers

    private func makeSnapshot(
        for app: NSRunningApplication,
        windowTitlesByPID: [pid_t: String]?,
        includeWindowTitle: Bool
    ) -> ClipAttributionAppSnapshot? {
        if app.bundleIdentifier == Bundle.main.bundleIdentifier {
            return nil
        }

        let bundleID = app.bundleIdentifier
        let rawName = app.localizedName
            ?? app.executableURL?.lastPathComponent
            ?? app.bundleURL?.deletingPathExtension().lastPathComponent
            ?? bundleID
            ?? ""
        let isStreamer = CloudGameTitleParser.isGeForceNOWStreamer(
            bundleIdentifier: bundleID,
            appName: rawName
        )
        guard app.activationPolicy == .regular || isStreamer else {
            return nil
        }

        var windowTitle: String?
        if includeWindowTitle {
            let shouldInspectWindow = isStreamer
                || CloudGameTitleParser.isGeForceNOWBundleOrProcess(bundleIdentifier: bundleID, appName: rawName)
                || CloudGameTitleParser.isWebBrowser(bundleIdentifier: bundleID)
            if shouldInspectWindow {
                if let windowTitlesByPID {
                    windowTitle = windowTitlesByPID[app.processIdentifier]
                } else {
                    windowTitle = currentOnScreenWindowTitlesByPID()[app.processIdentifier]
                }
            }
        }

        return ClipAttributionAppSnapshot(
            bundleIdentifier: bundleID,
            appName: rawName,
            category: declaredCategory(of: app),
            windowTitle: windowTitle,
            isGeForceNOWStreamer: isStreamer
        )
    }

    private func declaredCategory(of app: NSRunningApplication) -> String? {
        guard let bundleURL = app.bundleURL else { return nil }
        let path = bundleURL.path
        if let cached = categoryCache[path] {
            return cached.isEmpty ? nil : cached
        }
        let category = Bundle(url: bundleURL)?
            .object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String
        categoryCache[path] = category ?? ""
        return category
    }

    /// Reads top on-screen normal-layer window titles via CoreGraphics.
    /// Covered by ReplayMac's existing Screen Recording permission and safe
    /// under the Mac App Store sandbox; degrades silently to empty if unavailable.
    private func currentOnScreenWindowTitlesByPID() -> [pid_t: String] {
        guard let windowList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return [:]
        }

        var titlesByPID: [pid_t: String] = [:]
        for info in windowList {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0 else {
                continue
            }
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t,
                  titlesByPID[ownerPID] == nil else {
                continue
            }
            guard let rawName = info[kCGWindowName as String] as? String else {
                continue
            }
            let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                titlesByPID[ownerPID] = trimmed
            }
        }
        return titlesByPID
    }
}
