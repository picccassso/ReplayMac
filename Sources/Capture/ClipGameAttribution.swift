import Foundation

/// Resolved game or application attribution attached to a saved clip.
public struct ClipGameBinding: Equatable, Hashable, Sendable {
    public let gameName: String
    public let bundleIdentifier: String?

    public init(gameName: String, bundleIdentifier: String? = nil) {
        self.gameName = gameName
        self.bundleIdentifier = bundleIdentifier
    }
}

/// Lightweight, AppKit-free description of an application captured in the focus
/// timeline or queried from the live workspace.
public struct ClipAttributionAppSnapshot: Equatable, Sendable {
    public let bundleIdentifier: String?
    public let appName: String
    public let category: String?
    public let windowTitle: String?
    public let isGeForceNOWStreamer: Bool

    public init(
        bundleIdentifier: String?,
        appName: String,
        category: String? = nil,
        windowTitle: String? = nil,
        isGeForceNOWStreamer: Bool = false
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.category = category
        self.windowTitle = windowTitle
        self.isGeForceNOWStreamer = isGeForceNOWStreamer
    }
}

/// Pure parsing helpers for detecting active NVIDIA GeForce NOW streams and
/// extracting the game title from native or browser window titles.
public enum CloudGameTitleParser {
    public static let geforceNOWLauncherBundleID = "com.nvidia.gfnpc.mall"
    public static let geforceNOWStreamerBundleID = "com.nvidia.gfnpc.mall.streamer"

    private static let browserBundleIDs: Set<String> = [
        "com.google.Chrome",
        "com.google.Chrome.canary",
        "com.google.Chrome.beta",
        "com.apple.Safari",
        "com.apple.SafariTechnologyPreview",
        "org.mozilla.firefox",
        "com.microsoft.edgemac",
        "company.thebrowser.Browser",
        "com.brave.Browser",
        "com.operasoftware.Opera",
        "com.vivaldi.Vivaldi",
        "com.kagi.kagimacOS",
        "app.zen-browser.zen"
    ]

    private static let browserSuffixes: [String] = [
        " - google chrome",
        " — google chrome",
        " - chrome",
        " — mozilla firefox",
        " - mozilla firefox",
        " — firefox",
        " - firefox",
        " - microsoft edge",
        " — microsoft edge",
        " – safari",
        " - safari",
        " — safari",
        " - brave",
        " — brave",
        " - arc",
        " — arc",
        " - opera",
        " — opera",
        " - vivaldi",
        " — vivaldi",
        " — orion",
        " - orion",
        " — zen browser",
        " - zen browser",
        " - private browsing",
        " — private browsing",
        " (incognito)",
        " - incognito",
        " — incognito",
        " - inprivate",
        " [inprivate]"
    ]

    private static let geforceNOWMarkers: [String] = [
        " on geforce now",
        " - geforce now",
        " – geforce now",
        " — geforce now",
        " | geforce now"
    ]

    private static let genericLobbyTitles: Set<String> = [
        "",
        "geforce now",
        "geforcenow",
        "nvidia geforce now",
        "play geforce now",
        "geforce now cloud gaming",
        "home"
    ]

    public static func isGeForceNOWBundleOrProcess(bundleIdentifier: String?, appName: String?) -> Bool {
        if let bundleIdentifier, bundleIdentifier.lowercased().hasPrefix("com.nvidia.gfnpc.") {
            return true
        }
        if let appName {
            let lowered = appName.lowercased()
            if lowered.contains("geforcenow") || lowered.contains("geforce now") {
                return true
            }
        }
        return false
    }

    public static func isGeForceNOWStreamer(bundleIdentifier: String?, appName: String?) -> Bool {
        if let bundleIdentifier, bundleIdentifier.lowercased() == geforceNOWStreamerBundleID {
            return true
        }
        if let appName, appName.lowercased().contains("geforcenowstreamer") {
            return true
        }
        return false
    }

    public static func isWebBrowser(bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return browserBundleIDs.contains(bundleIdentifier)
    }

    /// Attempts to extract a game title from a GeForce NOW native window or
    /// browser tab title.
    ///
    /// - Returns:
    ///   - `ClipGameBinding(gameName: extracted, bundleIdentifier: nil)` when
    ///     a specific game title is present (so Chrome or GFN icons aren't
    ///     stamped on the game and native/cloud clips merge by name).
    ///   - `ClipGameBinding(gameName: "GeForce NOW", bundleIdentifier: geforceNOWLauncherBundleID)`
    ///     when the GFN streamer is active with a generic or empty title.
    ///   - `nil` when only the GFN lobby is open or the window is unrelated.
    public static func parseGeForceNOWBinding(
        bundleIdentifier: String?,
        appName: String?,
        windowTitle: String?,
        isStreamerRunning: Bool = false
    ) -> ClipGameBinding? {
        let isGFN = isGeForceNOWBundleOrProcess(bundleIdentifier: bundleIdentifier, appName: appName)
        let isStreamer = isGeForceNOWStreamer(bundleIdentifier: bundleIdentifier, appName: appName)
        let isBrowser = isWebBrowser(bundleIdentifier: bundleIdentifier)
        let titleMentionsGFN = windowTitle?.localizedCaseInsensitiveContains("geforce now") == true

        guard isGFN || isStreamer || isBrowser || titleMentionsGFN else {
            return nil
        }

        if let extracted = extractGameTitle(from: windowTitle) {
            return ClipGameBinding(gameName: extracted, bundleIdentifier: nil)
        }

        if isStreamer || (isGFN && isStreamerRunning) {
            return ClipGameBinding(
                gameName: "GeForce NOW",
                bundleIdentifier: geforceNOWLauncherBundleID
            )
        }

        return nil
    }

    static func extractGameTitle(from rawTitle: String?) -> String? {
        guard var title = rawTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else {
            return nil
        }

        // Strip trailing browser/private-browsing suffixes repeatedly so
        // titles like "Cyberpunk 2077 on GeForce NOW - Google Chrome - Incognito"
        // normalize cleanly.
        var stripped = true
        while stripped {
            stripped = false
            let lowered = title.lowercased()
            for suffix in browserSuffixes {
                if lowered.hasSuffix(suffix) {
                    title = String(title.dropLast(suffix.count))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    stripped = true
                    break
                }
            }
        }

        let lowered = title.lowercased()
        for marker in geforceNOWMarkers {
            if lowered.hasSuffix(marker) {
                let candidate = String(title.dropLast(marker.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "-–—|:")))
                let candidateLower = candidate.lowercased()
                if !genericLobbyTitles.contains(candidateLower) {
                    return candidate
                }
                return nil
            }
        }

        return nil
    }
}

/// Bounded rolling timeline of foreground app activations used to attribute
/// saved clips to the game actually played during the clip window instead of
/// whichever app happened to be frontmost at save time (e.g. Chrome or Discord).
public struct ClipAttributionTimeline: Sendable {
    public struct FocusEvent: Equatable, Sendable {
        public let timestamp: Date
        public let snapshot: ClipAttributionAppSnapshot

        public init(timestamp: Date, snapshot: ClipAttributionAppSnapshot) {
            self.timestamp = timestamp
            self.snapshot = snapshot
        }
    }

    private static let maxHistorySeconds: TimeInterval = 35 * 60
    private static let maxEventCount = 256
    private static let gameGraceWindowSeconds: TimeInterval = 60
    private static let minWindowSeconds: TimeInterval = 15
    private static let maxWindowSeconds: TimeInterval = 1800

    public private(set) var events: [FocusEvent] = []

    public init(events: [FocusEvent] = []) {
        self.events = events
    }

    public mutating func recordActivation(_ snapshot: ClipAttributionAppSnapshot, at timestamp: Date = Date()) {
        // Avoid duplicating identical back-to-back snapshots unless the window
        // title changed (e.g. starting a GeForce NOW game in an open browser).
        if let last = events.last,
           last.snapshot == snapshot,
           timestamp.timeIntervalSince(last.timestamp) < 1.0 {
            return
        }
        events.append(FocusEvent(timestamp: timestamp, snapshot: snapshot))
        prune(relativeTo: timestamp)
    }

    public mutating func removeAll() {
        events.removeAll()
    }

    private mutating func prune(relativeTo now: Date) {
        let cutoff = now.addingTimeInterval(-Self.maxHistorySeconds)
        // Retain at most one event strictly prior to the cutoff so interval
        // overlap at the window start remains accurate.
        if let firstInWindow = events.firstIndex(where: { $0.timestamp >= cutoff }) {
            let keepFrom = max(0, firstInWindow - 1)
            if keepFrom > 0 {
                events.removeFirst(keepFrom)
            }
        } else if events.count > 1 {
            events = Array(events.suffix(1))
        }
        if events.count > Self.maxEventCount {
            events.removeFirst(events.count - Self.maxEventCount)
        }
    }

    public func resolveBinding(
        endingAt now: Date,
        duration: TimeInterval,
        mode: ClipGameBindingMode,
        ownBundleID: String?,
        capturedApp: ClipAttributionAppSnapshot?,
        currentFrontmost: ClipAttributionAppSnapshot?,
        runningApps: [ClipAttributionAppSnapshot],
        manualBundleIDs: Set<String>,
        excludedBundleIDs: Set<String>
    ) -> ClipGameBinding? {
        guard mode != .off else { return nil }

        let isGFNStreamerRunning = runningApps.contains {
            $0.isGeForceNOWStreamer || CloudGameTitleParser.isGeForceNOWStreamer(
                bundleIdentifier: $0.bundleIdentifier,
                appName: $0.appName
            )
        }

        func isIgnored(_ snapshot: ClipAttributionAppSnapshot) -> Bool {
            if let bundleID = snapshot.bundleIdentifier, !bundleID.isEmpty {
                if let ownBundleID, bundleID == ownBundleID {
                    return true
                }
                if excludedBundleIDs.contains(bundleID) {
                    return true
                }
                if GameAppClassifier.defaultIgnoredSystemBundleIDs.contains(bundleID) {
                    return true
                }
            }
            if (snapshot.isGeForceNOWStreamer || CloudGameTitleParser.isGeForceNOWStreamer(
                bundleIdentifier: snapshot.bundleIdentifier,
                appName: snapshot.appName
            )), excludedBundleIDs.contains(CloudGameTitleParser.geforceNOWLauncherBundleID) {
                return true
            }
            return false
        }

        func resolveGame(for snapshot: ClipAttributionAppSnapshot) -> ClipGameBinding? {
            guard !isIgnored(snapshot) else { return nil }

            if let gfnBinding = CloudGameTitleParser.parseGeForceNOWBinding(
                bundleIdentifier: snapshot.bundleIdentifier,
                appName: snapshot.appName,
                windowTitle: snapshot.windowTitle,
                isStreamerRunning: isGFNStreamerRunning
            ) {
                return gfnBinding
            }

            if GameAppClassifier.isGame(
                bundleIdentifier: snapshot.bundleIdentifier,
                category: snapshot.category,
                manualBundleIDs: manualBundleIDs,
                excludedBundleIDs: excludedBundleIDs
            ) {
                let cleanName = snapshot.appName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleanName.isEmpty else { return nil }
                return ClipGameBinding(gameName: cleanName, bundleIdentifier: snapshot.bundleIdentifier)
            }

            return nil
        }

        func resolveAppFallback(for snapshot: ClipAttributionAppSnapshot) -> ClipGameBinding? {
            guard !isIgnored(snapshot) else { return nil }
            let cleanName = snapshot.appName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanName.isEmpty else { return nil }
            return ClipGameBinding(gameName: cleanName, bundleIdentifier: snapshot.bundleIdentifier)
        }

        // 1. Single-app Video Capture takes priority over unrelated background focus.
        if let capturedApp {
            if let game = resolveGame(for: capturedApp) {
                return game
            }
            if mode == .gamesAndApps, let fallback = resolveAppFallback(for: capturedApp) {
                return fallback
            }
        }

        let clampedDuration = min(max(duration.isFinite ? duration : Self.minWindowSeconds, Self.minWindowSeconds), Self.maxWindowSeconds)
        let windowStart = now.addingTimeInterval(-clampedDuration)
        let graceStart = now.addingTimeInterval(-max(clampedDuration, Self.gameGraceWindowSeconds))

        let effectiveEvents = buildEffectiveEvents(endingAt: now, currentFrontmost: currentFrontmost)

        // 2. Dominant recognized game overlapping the clip window.
        if let dominantGame = dominantBinding(
            in: effectiveEvents,
            windowStart: windowStart,
            windowEnd: now,
            resolver: resolveGame
        ) {
            return dominantGame
        }

        // 3. Grace window: most recent game active within the last 60s before saving
        // (handles short clips saved shortly after alt-tabbing to Chrome/Discord).
        if let graceGame = mostRecentBinding(
            in: effectiveEvents,
            windowStart: graceStart,
            windowEnd: now,
            resolver: resolveGame
        ) {
            return graceGame
        }

        // 4. Multi-monitor running-game fallback: prefer the running game seen
        // most recently in the timeline, otherwise the first matching running app.
        if let runningGame = fallbackRunningGame(
            runningApps: runningApps,
            events: effectiveEvents,
            resolver: resolveGame
        ) {
            return runningGame
        }

        // 5. Non-game fallback (only in "Games & apps" mode).
        guard mode == .gamesAndApps else { return nil }

        if let dominantApp = dominantBinding(
            in: effectiveEvents,
            windowStart: windowStart,
            windowEnd: now,
            resolver: resolveAppFallback
        ) {
            return dominantApp
        }

        if let currentFrontmost, let fallback = resolveAppFallback(for: currentFrontmost) {
            return fallback
        }

        return nil
    }

    private func buildEffectiveEvents(
        endingAt now: Date,
        currentFrontmost: ClipAttributionAppSnapshot?
    ) -> [FocusEvent] {
        var result = events.filter { $0.timestamp <= now }.sorted { $0.timestamp < $1.timestamp }
        if let currentFrontmost {
            if let last = result.last {
                if last.snapshot.bundleIdentifier == currentFrontmost.bundleIdentifier
                    && last.snapshot.appName == currentFrontmost.appName {
                    // Preserve start timestamp while refreshing the latest window title
                    // (e.g. a GeForce NOW game launched inside an already-focused browser).
                    if currentFrontmost.windowTitle != nil && currentFrontmost.windowTitle != last.snapshot.windowTitle {
                        result[result.count - 1] = FocusEvent(timestamp: last.timestamp, snapshot: currentFrontmost)
                    }
                } else {
                    result.append(FocusEvent(timestamp: now, snapshot: currentFrontmost))
                }
            } else {
                result.append(FocusEvent(timestamp: now, snapshot: currentFrontmost))
            }
        }
        return result
    }

    private struct BindingScore {
        let binding: ClipGameBinding
        var totalSeconds: TimeInterval
        var lastActive: Date
    }

    private func dominantBinding(
        in events: [FocusEvent],
        windowStart: Date,
        windowEnd: Date,
        resolver: (ClipAttributionAppSnapshot) -> ClipGameBinding?
    ) -> ClipGameBinding? {
        guard !events.isEmpty else { return nil }

        var scores: [String: BindingScore] = [:]
        for index in events.indices {
            let event = events[index]
            let nextTimestamp = index + 1 < events.count ? events[index + 1].timestamp : windowEnd
            let intervalStart = max(event.timestamp, windowStart)
            let intervalEnd = min(nextTimestamp, windowEnd)
            let overlap = intervalEnd.timeIntervalSince(intervalStart)
            guard overlap > 0, let binding = resolver(event.snapshot) else { continue }

            let key = binding.gameName.lowercased()
            if var existing = scores[key] {
                existing.totalSeconds += overlap
                if intervalEnd >= existing.lastActive {
                    existing.lastActive = intervalEnd
                }
                let updatedBinding = (existing.binding.bundleIdentifier == nil && binding.bundleIdentifier != nil)
                    ? binding
                    : existing.binding
                scores[key] = BindingScore(
                    binding: updatedBinding,
                    totalSeconds: existing.totalSeconds,
                    lastActive: existing.lastActive
                )
            } else {
                scores[key] = BindingScore(
                    binding: binding,
                    totalSeconds: overlap,
                    lastActive: intervalEnd
                )
            }
        }

        return scores.values.max { lhs, rhs in
            if abs(lhs.totalSeconds - rhs.totalSeconds) > 0.001 {
                return lhs.totalSeconds < rhs.totalSeconds
            }
            return lhs.lastActive < rhs.lastActive
        }?.binding
    }

    private func mostRecentBinding(
        in events: [FocusEvent],
        windowStart: Date,
        windowEnd: Date,
        resolver: (ClipAttributionAppSnapshot) -> ClipGameBinding?
    ) -> ClipGameBinding? {
        for index in events.indices.reversed() {
            let event = events[index]
            let nextTimestamp = index + 1 < events.count ? events[index + 1].timestamp : windowEnd
            guard nextTimestamp >= windowStart, event.timestamp <= windowEnd else { continue }
            if let binding = resolver(event.snapshot) {
                return binding
            }
        }
        return nil
    }

    private func fallbackRunningGame(
        runningApps: [ClipAttributionAppSnapshot],
        events: [FocusEvent],
        resolver: (ClipAttributionAppSnapshot) -> ClipGameBinding?
    ) -> ClipGameBinding? {
        var candidates: [(binding: ClipGameBinding, lastSeen: Date?)] = []
        var seen = Set<String>()

        for app in runningApps {
            guard let binding = resolver(app) else { continue }
            let key = binding.gameName.lowercased()
            guard seen.insert(key).inserted else { continue }

            let lastSeen = events.last(where: { event in
                if let bundleID = binding.bundleIdentifier, event.snapshot.bundleIdentifier == bundleID {
                    return true
                }
                return event.snapshot.appName.caseInsensitiveCompare(binding.gameName) == .orderedSame
            })?.timestamp
            candidates.append((binding, lastSeen))
        }

        guard !candidates.isEmpty else { return nil }

        // Prefer the most recently focused running game; fall back to first discovered.
        let withHistory = candidates.compactMap { entry -> (ClipGameBinding, Date)? in
            guard let date = entry.lastSeen else { return nil }
            return (entry.binding, date)
        }
        if let latest = withHistory.max(by: { $0.1 < $1.1 }) {
            return latest.0
        }
        return candidates[0].binding
    }
}
