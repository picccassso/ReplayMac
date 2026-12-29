import Foundation
import Localization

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
        ReplayControlLabel(
            title: String(localized: "Save Last \(seconds) Seconds", bundle: .localization),
            symbol: "arrow.down.circle.fill",
            accessibilityDescription: String(localized: "Save replay", bundle: .localization)
        )
    }

    public static func saveExtendedReplay(seconds: Int) -> ReplayControlLabel {
        let formatted = MenuBarState.formattedDuration(TimeInterval(seconds))
        return ReplayControlLabel(
            title: String(localized: "Save Last \(formatted)", bundle: .localization),
            symbol: "clock.arrow.circlepath",
            accessibilityDescription: String(localized: "Save extended replay", bundle: .localization)
        )
    }

    public static func takeScreenshot() -> ReplayControlLabel {
        ReplayControlLabel(
            title: String(localized: "Take Screenshot", bundle: .localization),
            symbol: "camera.viewfinder",
            accessibilityDescription: String(localized: "Take screenshot", bundle: .localization)
        )
    }

    public static func session(isRecording: Bool) -> ReplayControlLabel {
        isRecording
            ? ReplayControlLabel(
                title: String(localized: "Stop & Save Session", bundle: .localization),
                symbol: "stop.circle.fill",
                accessibilityDescription: String(localized: "Session recording active", bundle: .localization)
            )
            : ReplayControlLabel(
                title: String(localized: "Start Session Recording", bundle: .localization),
                symbol: "record.circle",
                accessibilityDescription: String(localized: "Session recording stopped", bundle: .localization)
            )
    }

    public static func replayBuffer(isRecording: Bool) -> ReplayControlLabel {
        isRecording
            ? ReplayControlLabel(
                title: String(localized: "Stop Replay Buffer", bundle: .localization),
                symbol: "pause.circle.fill",
                accessibilityDescription: String(localized: "Replay buffer running", bundle: .localization)
            )
            : ReplayControlLabel(
                title: String(localized: "Start Replay Buffer", bundle: .localization),
                symbol: "play.circle.fill",
                accessibilityDescription: String(localized: "Replay buffer stopped", bundle: .localization)
            )
    }

    public static func microphone(isEnabled: Bool, isMuted: Bool) -> ReplayControlLabel {
        if !isEnabled {
            return ReplayControlLabel(
                title: String(localized: "Enable & Unmute Microphone", bundle: .localization),
                symbol: "mic.slash",
                accessibilityDescription: String(localized: "Microphone disabled", bundle: .localization)
            )
        }
        return isMuted
            ? ReplayControlLabel(
                title: String(localized: "Unmute Microphone", bundle: .localization),
                symbol: "mic.slash.fill",
                accessibilityDescription: String(localized: "Microphone muted", bundle: .localization)
            )
            : ReplayControlLabel(
                title: String(localized: "Mute Microphone", bundle: .localization),
                symbol: "mic.fill",
                accessibilityDescription: String(localized: "Microphone active", bundle: .localization)
            )
    }

    public static func camera(isEnabled: Bool) -> ReplayControlLabel {
        isEnabled
            ? ReplayControlLabel(
                title: String(localized: "Hide Camera Overlay", bundle: .localization),
                symbol: "video.slash.fill",
                accessibilityDescription: String(localized: "Camera overlay enabled", bundle: .localization)
            )
            : ReplayControlLabel(
                title: String(localized: "Show Camera Overlay", bundle: .localization),
                symbol: "video.fill",
                accessibilityDescription: String(localized: "Camera overlay disabled", bundle: .localization)
            )
    }

    public static func systemAudio(isEnabled: Bool, isMuted: Bool) -> ReplayControlLabel {
        if !isEnabled {
            return ReplayControlLabel(
                title: String(localized: "Enable & Unmute System Audio", bundle: .localization),
                symbol: "speaker.slash",
                accessibilityDescription: String(localized: "System audio disabled", bundle: .localization)
            )
        }
        return isMuted
            ? ReplayControlLabel(
                title: String(localized: "Unmute System Audio", bundle: .localization),
                symbol: "speaker.slash.fill",
                accessibilityDescription: String(localized: "System audio muted", bundle: .localization)
            )
            : ReplayControlLabel(
                title: String(localized: "Mute System Audio", bundle: .localization),
                symbol: "speaker.wave.2.fill",
                accessibilityDescription: String(localized: "System audio active", bundle: .localization)
            )
    }

    public static func appAudioMute(
        isSystemAudioEnabled: Bool,
        isPerAppMode: Bool,
        mutedCount: Int
    ) -> ReplayControlLabel {
        if !isSystemAudioEnabled {
            return ReplayControlLabel(
                title: String(localized: "Mute App Audio", bundle: .localization),
                symbol: "speaker.slash",
                accessibilityDescription: String(localized: "System audio disabled", bundle: .localization)
            )
        }
        if isPerAppMode {
            return ReplayControlLabel(
                title: String(localized: "Selected App Audio", bundle: .localization),
                symbol: "app.badge.checkmark.fill",
                accessibilityDescription: String(localized: "Selected app audio mode active", bundle: .localization)
            )
        }
        if mutedCount == 1 {
            return ReplayControlLabel(
                title: String(localized: "1 App Muted", bundle: .localization),
                symbol: "speaker.slash.circle.fill",
                accessibilityDescription: String(localized: "1 application muted", bundle: .localization)
            )
        }
        if mutedCount > 1 {
            return ReplayControlLabel(
                title: String(localized: "\(mutedCount) Apps Muted", bundle: .localization),
                symbol: "speaker.slash.circle.fill",
                accessibilityDescription: String(localized: "\(mutedCount) applications muted", bundle: .localization)
            )
        }
        return ReplayControlLabel(
            title: String(localized: "Mute App Audio", bundle: .localization),
            symbol: "speaker.wave.2.bubble.fill",
            accessibilityDescription: String(localized: "Mute application audio", bundle: .localization)
        )
    }

    public static func mutedAppsMenuTitle(mutedCount: Int) -> String {
        guard mutedCount > 0 else { return String(localized: "Mute App Audio", bundle: .localization) }
        return mutedCount == 1
            ? String(localized: "Mute App Audio (1 Muted)", bundle: .localization)
            : String(localized: "Mute App Audio (\(mutedCount) Muted)", bundle: .localization)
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
        let baseTitle = includesCamera
            ? String(localized: "Audio & Camera", bundle: .localization)
            : String(localized: "Audio", bundle: .localization)
        let effectiveMicMuted = isMicrophoneEnabled && isMicrophoneMuted
        let effectiveSysMuted = isSystemAudioEnabled && isSystemAudioMuted
        let effectiveMutedApps = isSystemAudioEnabled ? mutedAppCount : 0

        var details: [String] = []
        var accessibleDetails: [String] = []
        if !isMicrophoneEnabled && !isSystemAudioEnabled {
            details.append(String(localized: "Audio Off", bundle: .localization))
            accessibleDetails.append(String(localized: "Microphone and system audio disabled", bundle: .localization))
        } else if effectiveMicMuted && effectiveSysMuted {
            details.append(String(localized: "Muted", bundle: .localization))
            accessibleDetails.append(String(localized: "Microphone and system audio muted", bundle: .localization))
        } else {
            if !isMicrophoneEnabled {
                details.append(String(localized: "Mic Off", bundle: .localization))
                accessibleDetails.append(String(localized: "Microphone disabled", bundle: .localization))
            } else if effectiveMicMuted {
                details.append(String(localized: "Mic Muted", bundle: .localization))
                accessibleDetails.append(String(localized: "Microphone muted", bundle: .localization))
            }

            if !isSystemAudioEnabled {
                details.append(String(localized: "System Off", bundle: .localization))
                accessibleDetails.append(String(localized: "System audio disabled", bundle: .localization))
            } else if effectiveSysMuted {
                details.append(String(localized: "System Muted", bundle: .localization))
                accessibleDetails.append(String(localized: "System audio muted", bundle: .localization))
            } else if effectiveMutedApps == 1 {
                details.append(String(localized: "1 App Muted", bundle: .localization))
                accessibleDetails.append(String(localized: "1 application muted", bundle: .localization))
            } else if effectiveMutedApps > 1 {
                details.append(String(localized: "\(effectiveMutedApps) Apps Muted", bundle: .localization))
                accessibleDetails.append(String(localized: "\(effectiveMutedApps) applications muted", bundle: .localization))
            }
        }
        if includesCamera && isCameraOverlayEnabled {
            details.append(String(localized: "Camera On", bundle: .localization))
            accessibleDetails.append(String(localized: "Camera overlay on", bundle: .localization))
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
            parts.append(String(localized: "Session \(sessionDuration)", bundle: .localization))
            parts.append(String(localized: "Buffer \(recordingDuration)", bundle: .localization))
        } else if isSessionRecording {
            parts.append(String(localized: "Session", bundle: .localization))
            parts.append(sessionDuration)
        } else {
            parts.append(String(localized: "Recording", bundle: .localization))
            parts.append(recordingDuration)
        }
        if let displayName, !displayName.isEmpty {
            if isFallbackDisplay {
                parts.append(String(localized: "\(displayName) (Fallback)", bundle: .localization))
            } else {
                parts.append(displayName)
            }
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
            var line = String(localized: "Buffer \(quickRange) · \(memory) · Ext \(extRange)", bundle: .localization)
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
        var line = String(localized: "Buffer \(quickRange) · \(memory)", bundle: .localization)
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
        return available < TimeInterval(capSeconds)
            ? String(localized: "filling…", bundle: .localization)
            : String(localized: "ready", bundle: .localization)
    }

    public static func quickReplayLine(bufferedSeconds: TimeInterval, capSeconds: Int,
                                       memory: String, isRecording: Bool) -> String {
        let available = quickReplayAvailable(bufferedSeconds: bufferedSeconds, capSeconds: capSeconds)
        let availableText = MenuBarState.formattedDuration(available)
        let capText = MenuBarState.formattedDuration(TimeInterval(capSeconds))
        var line = String(localized: "Quick replay: \(availableText) / \(capText) · \(memory)", bundle: .localization)
        if let suffix = fillSuffix(isRecording: isRecording, available: available, capSeconds: capSeconds) {
            line += " (\(suffix))"
        }
        return line
    }

    public static func extendedReplayLine(elapsedSeconds: TimeInterval, capSeconds: Int,
                                          isRecording: Bool) -> String {
        let available = min(elapsedSeconds, TimeInterval(capSeconds))
        let availableText = MenuBarState.formattedDuration(available)
        let capText = MenuBarState.formattedDuration(TimeInterval(capSeconds))
        var line = String(localized: "Extended replay: \(availableText) / \(capText)", bundle: .localization)
        if let suffix = fillSuffix(isRecording: isRecording, available: available, capSeconds: capSeconds) {
            line += " (\(suffix))"
        }
        return line
    }
}
