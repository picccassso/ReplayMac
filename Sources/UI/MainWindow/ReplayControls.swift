import Foundation

/// The primary capture actions, shared by the menu bar menu and the Home page.
/// Each action defaults to a no-op so previews and tests need no wiring.
public struct ReplayControls {
    public var saveReplay: () -> Void
    public var saveExtendedReplay: () -> Void
    public var takeScreenshot: () -> Void
    public var toggleSession: () -> Void
    public var toggleBuffer: () -> Void
    public var toggleMicrophone: () -> Void
    public var toggleSystemAudio: () -> Void
    public var toggleCameraOverlay: () -> Void

    public init(saveReplay: @escaping () -> Void = {},
                saveExtendedReplay: @escaping () -> Void = {},
                takeScreenshot: @escaping () -> Void = {},
                toggleSession: @escaping () -> Void = {},
                toggleBuffer: @escaping () -> Void = {},
                toggleMicrophone: @escaping () -> Void = {},
                toggleSystemAudio: @escaping () -> Void = {},
                toggleCameraOverlay: @escaping () -> Void = {}) {
        self.saveReplay = saveReplay
        self.saveExtendedReplay = saveExtendedReplay
        self.takeScreenshot = takeScreenshot
        self.toggleSession = toggleSession
        self.toggleBuffer = toggleBuffer
        self.toggleMicrophone = toggleMicrophone
        self.toggleSystemAudio = toggleSystemAudio
        self.toggleCameraOverlay = toggleCameraOverlay
    }
}

public struct ReplayControlLabel: Equatable {
    public let title: String
    public let symbol: String
    public let accessibilityDescription: String
}

/// Wording and symbols shared by the menu bar menu and the Home page, so both
/// always describe the same state the same way.
@MainActor
public enum ReplayControlLabels {
    public static func saveReplay(seconds: Int) -> ReplayControlLabel {
        ReplayControlLabel(title: "Save Last \(seconds) Seconds", symbol: "arrow.down.circle.fill",
                           accessibilityDescription: "Save replay")
    }

    public static func saveExtendedReplay(seconds: Int) -> ReplayControlLabel {
        ReplayControlLabel(title: "Save Last \(MenuBarState.formattedDuration(TimeInterval(seconds)))",
                           symbol: "clock.arrow.circlepath", accessibilityDescription: "Save extended replay")
    }

    public static func takeScreenshot() -> ReplayControlLabel {
        ReplayControlLabel(title: "Take Screenshot", symbol: "camera.viewfinder",
                           accessibilityDescription: "Take screenshot")
    }

    public static func session(isRecording: Bool) -> ReplayControlLabel {
        isRecording
            ? ReplayControlLabel(title: "Stop & Save Session", symbol: "stop.circle.fill",
                                 accessibilityDescription: "Session recording active")
            : ReplayControlLabel(title: "Start Session Recording", symbol: "record.circle",
                                 accessibilityDescription: "Session recording stopped")
    }

    public static func replayBuffer(isRecording: Bool) -> ReplayControlLabel {
        isRecording
            ? ReplayControlLabel(title: "Stop Replay Buffer", symbol: "pause.circle.fill",
                                 accessibilityDescription: "Replay buffer running")
            : ReplayControlLabel(title: "Start Replay Buffer", symbol: "play.circle.fill",
                                 accessibilityDescription: "Replay buffer stopped")
    }

    public static func microphone(isEnabled: Bool, isMuted: Bool) -> ReplayControlLabel {
        if !isEnabled {
            return ReplayControlLabel(title: "Enable & Unmute Microphone", symbol: "mic.slash",
                                      accessibilityDescription: "Microphone disabled")
        }
        return isMuted
            ? ReplayControlLabel(title: "Unmute Microphone", symbol: "mic.slash.fill",
                                 accessibilityDescription: "Microphone muted")
            : ReplayControlLabel(title: "Mute Microphone", symbol: "mic.fill",
                                 accessibilityDescription: "Microphone active")
    }

    public static func camera(isEnabled: Bool) -> ReplayControlLabel {
        isEnabled
            ? ReplayControlLabel(title: "Hide Camera Overlay", symbol: "video.slash.fill",
                                 accessibilityDescription: "Camera overlay enabled")
            : ReplayControlLabel(title: "Show Camera Overlay", symbol: "video.fill",
                                 accessibilityDescription: "Camera overlay disabled")
    }

    public static func systemAudio(isEnabled: Bool, isMuted: Bool) -> ReplayControlLabel {
        if !isEnabled {
            return ReplayControlLabel(title: "Enable & Unmute System Audio", symbol: "speaker.slash",
                                      accessibilityDescription: "System audio disabled")
        }
        return isMuted
            ? ReplayControlLabel(title: "Unmute System Audio", symbol: "speaker.slash.fill",
                                 accessibilityDescription: "System audio muted")
            : ReplayControlLabel(title: "Mute System Audio", symbol: "speaker.wave.2.fill",
                                 accessibilityDescription: "System audio active")
    }

    public static func appAudioMute(
        isSystemAudioEnabled: Bool,
        isPerAppMode: Bool,
        mutedCount: Int
    ) -> ReplayControlLabel {
        if !isSystemAudioEnabled {
            return ReplayControlLabel(
                title: "Mute App Audio",
                symbol: "speaker.slash",
                accessibilityDescription: "System audio disabled"
            )
        }
        if isPerAppMode {
            return ReplayControlLabel(
                title: "Selected App Audio",
                symbol: "app.badge.checkmark.fill",
                accessibilityDescription: "Selected app audio mode active"
            )
        }
        if mutedCount == 1 {
            return ReplayControlLabel(
                title: "1 App Muted",
                symbol: "speaker.slash.circle.fill",
                accessibilityDescription: "1 application muted"
            )
        }
        if mutedCount > 1 {
            return ReplayControlLabel(
                title: "\(mutedCount) Apps Muted",
                symbol: "speaker.slash.circle.fill",
                accessibilityDescription: "\(mutedCount) applications muted"
            )
        }
        return ReplayControlLabel(
            title: "Mute App Audio",
            symbol: "speaker.wave.2.bubble.fill",
            accessibilityDescription: "Mute application audio"
        )
    }

    public static func mutedAppsMenuTitle(mutedCount: Int) -> String {
        guard mutedCount > 0 else { return "Mute App Audio" }
        return mutedCount == 1 ? "Mute App Audio (1 Muted)" : "Mute App Audio (\(mutedCount) Muted)"
    }

    public static func audioAndCameraMenu(
        includesCamera: Bool,
        isMicrophoneEnabled: Bool = true,
        isMicrophoneMuted: Bool,
        isSystemAudioEnabled: Bool = true,
        isSystemAudioMuted: Bool,
        mutedAppCount: Int,
        isCameraOverlayEnabled: Bool
    ) -> ReplayControlLabel {
        let baseTitle = includesCamera ? "Audio & Camera" : "Audio"
        let effectiveMicMuted = isMicrophoneEnabled && isMicrophoneMuted
        let effectiveSysMuted = isSystemAudioEnabled && isSystemAudioMuted
        let effectiveMutedApps = isSystemAudioEnabled ? mutedAppCount : 0

        var details: [String] = []
        var accessibleDetails: [String] = []
        if !isMicrophoneEnabled && !isSystemAudioEnabled {
            details.append("Audio Off")
            accessibleDetails.append("Microphone and system audio disabled")
        } else if effectiveMicMuted && effectiveSysMuted {
            details.append("Muted")
            accessibleDetails.append("Microphone and system audio muted")
        } else {
            if !isMicrophoneEnabled {
                details.append("Mic Off")
                accessibleDetails.append("Microphone disabled")
            } else if effectiveMicMuted {
                details.append("Mic Muted")
                accessibleDetails.append("Microphone muted")
            }

            if !isSystemAudioEnabled {
                details.append("System Off")
                accessibleDetails.append("System audio disabled")
            } else if effectiveSysMuted {
                details.append("System Muted")
                accessibleDetails.append("System audio muted")
            } else if effectiveMutedApps == 1 {
                details.append("1 App Muted")
                accessibleDetails.append("1 application muted")
            } else if effectiveMutedApps > 1 {
                details.append("\(effectiveMutedApps) Apps Muted")
                accessibleDetails.append("\(effectiveMutedApps) applications muted")
            }
        }
        if includesCamera && isCameraOverlayEnabled {
            details.append("Camera On")
            accessibleDetails.append("Camera overlay on")
        }

        let title = details.isEmpty ? baseTitle : "\(baseTitle) (\(details.joined(separator: ", ")))"
        let detailDescription = accessibleDetails.isEmpty ? baseTitle : accessibleDetails.joined(separator: ", ")

        if !isSystemAudioEnabled {
            return ReplayControlLabel(
                title: title,
                symbol: "speaker.slash",
                accessibilityDescription: detailDescription
            )
        }
        if effectiveSysMuted {
            return ReplayControlLabel(
                title: title,
                symbol: "speaker.slash.fill",
                accessibilityDescription: detailDescription
            )
        }
        if !isMicrophoneEnabled {
            return ReplayControlLabel(
                title: title,
                symbol: "mic.slash",
                accessibilityDescription: detailDescription
            )
        }
        if effectiveMicMuted {
            return ReplayControlLabel(
                title: title,
                symbol: "mic.slash.fill",
                accessibilityDescription: detailDescription
            )
        }
        if effectiveMutedApps > 0 {
            return ReplayControlLabel(
                title: title,
                symbol: "speaker.slash.circle.fill",
                accessibilityDescription: detailDescription
            )
        }
        return ReplayControlLabel(
            title: title,
            symbol: "speaker.wave.2.fill",
            accessibilityDescription: detailDescription
        )
    }

    public static func truncatedFilename(_ filename: String, maxLength: Int = 46) -> String {
        guard maxLength > 1, filename.count > maxLength else { return filename }
        let available = maxLength - 1
        let leadingCount = (available + 1) / 2
        let trailingCount = available - leadingCount
        return "\(filename.prefix(leadingCount))…\(filename.suffix(trailingCount))"
    }

    public static func liveStatusLine(
        isRecording: Bool,
        isSessionRecording: Bool,
        recordingDuration: String,
        sessionDuration: String,
        displayName: String?,
        isFallbackDisplay: Bool
    ) -> String? {
        guard isRecording || isSessionRecording else { return nil }
        var parts: [String] = []
        if isSessionRecording && isRecording {
            parts.append("Session \(sessionDuration)")
            parts.append("Buffer \(recordingDuration)")
        } else if isSessionRecording {
            parts.append("Session")
            parts.append(sessionDuration)
        } else {
            parts.append("Recording")
            parts.append(recordingDuration)
        }
        if let displayName, !displayName.isEmpty {
            let fallbackSuffix = isFallbackDisplay ? " (Fallback)" : ""
            parts.append("\(displayName)\(fallbackSuffix)")
        }
        return parts.joined(separator: " · ")
    }

    public static func compactBufferLine(
        bufferedSeconds: TimeInterval,
        capSeconds: Int,
        memory: String,
        isRecording: Bool,
        extendedEnabled: Bool = false,
        extendedElapsedSeconds: TimeInterval = 0,
        extendedCapSeconds: Int = 0
    ) -> String {
        let quickAvailable = quickReplayAvailable(bufferedSeconds: bufferedSeconds, capSeconds: capSeconds)
        let quickCap = TimeInterval(capSeconds)
        let quickRange = "\(MenuBarState.formattedDuration(quickAvailable))/\(MenuBarState.formattedDuration(quickCap))"
        if extendedEnabled {
            let extCap = TimeInterval(extendedCapSeconds)
            let extAvailable = min(max(0, extendedElapsedSeconds), extCap)
            let extRange = "\(MenuBarState.formattedDuration(extAvailable))/\(MenuBarState.formattedDuration(extCap))"
            var line = "Buffer \(quickRange) · \(memory) · Ext \(extRange)"
            let useQuickForStatus = quickAvailable < quickCap
            if let suffix = fillSuffix(
                isRecording: isRecording,
                available: useQuickForStatus ? quickAvailable : extAvailable,
                capSeconds: useQuickForStatus ? capSeconds : extendedCapSeconds
            ) {
                line += " (\(suffix))"
            }
            return line
        }
        var line = "Buffer \(quickRange) · \(memory)"
        if let suffix = fillSuffix(isRecording: isRecording, available: quickAvailable, capSeconds: capSeconds) {
            line += " (\(suffix))"
        }
        return line
    }

    /// A session recording that started capture on its own deliberately leaves
    /// the replay buffers empty, so reporting them would look like a fault.
    public static func isSessionOnlyCapture(isRecording: Bool, isSessionRecording: Bool) -> Bool {
        isSessionRecording && !isRecording
    }

    /// The buffer retains headroom beyond the replay window; never report more
    /// than the window the user can actually save.
    public static func quickReplayAvailable(bufferedSeconds: TimeInterval, capSeconds: Int) -> TimeInterval {
        min(bufferedSeconds, TimeInterval(capSeconds))
    }

    public static func fillSuffix(isRecording: Bool, available: TimeInterval, capSeconds: Int) -> String? {
        guard isRecording else { return nil }
        return available < TimeInterval(capSeconds) ? "filling…" : "ready"
    }

    public static func quickReplayLine(bufferedSeconds: TimeInterval, capSeconds: Int,
                                       memory: String, isRecording: Bool) -> String {
        let available = quickReplayAvailable(bufferedSeconds: bufferedSeconds, capSeconds: capSeconds)
        var line = "Quick replay: \(MenuBarState.formattedDuration(available)) / "
            + "\(MenuBarState.formattedDuration(TimeInterval(capSeconds))) · \(memory)"
        if let suffix = fillSuffix(isRecording: isRecording, available: available, capSeconds: capSeconds) {
            line += " (\(suffix))"
        }
        return line
    }

    public static func extendedReplayLine(elapsedSeconds: TimeInterval, capSeconds: Int,
                                          isRecording: Bool) -> String {
        let available = min(elapsedSeconds, TimeInterval(capSeconds))
        var line = "Extended replay: \(MenuBarState.formattedDuration(available)) / "
            + "\(MenuBarState.formattedDuration(TimeInterval(capSeconds)))"
        if let suffix = fillSuffix(isRecording: isRecording, available: available, capSeconds: capSeconds) {
            line += " (\(suffix))"
        }
        return line
    }
}
