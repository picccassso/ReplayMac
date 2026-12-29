import Foundation
import Localization

public enum SettingsTab: String, CaseIterable, Hashable {
    case general
    case appearance
    case video
    case audio
    case profiles
    case hotkeys
    case companion
    case advanced
}

enum SystemAudioMode: String, CaseIterable, Identifiable {
    case off
    case allApps
    case selectedApp

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off:
            return String(localized: "Off", bundle: .localization)
        case .allApps:
            return String(localized: "All apps", bundle: .localization)
        case .selectedApp:
            return String(localized: "Selected app only", bundle: .localization)
        }
    }
}

struct DisplayOption: Identifiable, Hashable {
    let id: String
    let name: String
    let width: Int
    let height: Int
    let pointPixelScale: Double
    let pixelWidth: Int
    let pixelHeight: Int
    /// False for a saved selection whose display isn't attached right now. The option is
    /// still listed so the stored choice survives until the display comes back.
    var isConnected: Bool = true

    var retinaWidth: Int {
        AppSettings.retinaPixelDimension(
            for: width,
            pointPixelScale: pointPixelScale,
            maxPixelDimension: pixelWidth
        )
    }

    var retinaHeight: Int {
        AppSettings.retinaPixelDimension(
            for: height,
            pointPixelScale: pointPixelScale,
            maxPixelDimension: pixelHeight
        )
    }

    var hasRetinaOutput: Bool {
        retinaWidth > width || retinaHeight > height
    }
}

struct MicrophoneOption: Identifiable, Hashable {
    let id: String
    let name: String
}

public struct CameraOption: Identifiable, Hashable {
    public let id: String
    public let name: String
    public let isContinuityCamera: Bool
}

public struct AudioApplicationOption: Identifiable, Hashable, Sendable {
    public let bundleID: String
    public let name: String

    public var id: String { bundleID }

    public init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }
}

public struct CaptureProfile: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var createdAt: Date
    public var updatedAt: Date

    public var captureHDR: Bool? = false
    public var videoCodecRawValue: String
    public var captureModeRawValue: String
    public var captureDisplayID: String
    public var captureDisplayID2: String
    public var captureDisplayPriorities: [String]? = []
    public var dualCaptureSaveModeRawValue: String
    public var captureResolutionRawValue: String
    public var customCaptureWidth: Int
    public var customCaptureHeight: Int
    public var frameRate: Int
    public var bitrateMbps: Double
    public var qualityPresetRawValue: String

    public var captureSystemAudio: Bool
    public var captureMicrophone: Bool
    public var mergeAudioTracks: Bool? = true
    public var microphoneID: String
    public var excludeOwnAppAudio: Bool
    public var perAppAudioEnabled: Bool
    public var perAppAudioBundleID: String
    public var mutedAudioAppBundleIDs: [String]? = []
    public var systemAudioVolume: Double
    public var microphoneVolume: Double

    public var memoryCapMB: Double
    public var queueDepth: Int
    public var longBufferEnabled: Bool
    public var longBufferDurationMinutes: Int
    /// Camera overlay fields are optional so profiles saved before the camera
    /// overlay existed still decode; nil means "not captured by this profile".
    public var cameraOverlayEnabled: Bool? = nil
    public var cameraDeviceID: String? = nil
    public var cameraPosition: String? = nil
    public var cameraSize: String? = nil
    public var cameraBorderEnabled: Bool? = nil
    public var cameraResolution: String? = nil
    public var videoCaptureFilterModeRawValue: String? = nil
    public var hideMenuBarInRecording: Bool? = nil
    public var hideFloatingUtilityApps: Bool? = nil
    public var hiddenVideoAppBundleIDs: [String]? = nil
    public var selectedVideoAppBundleID: String? = nil
    public var themeSnapshot: ProfileThemeSnapshot? = nil

    public var summary: String {
        let fpsLabel = "\(frameRate) fps"
        let audioLabel: String
        if !captureSystemAudio {
            audioLabel = String(localized: "No system audio", bundle: .localization)
        } else if perAppAudioEnabled {
            audioLabel = String(localized: "Selected app audio", bundle: .localization)
        } else if let muted = mutedAudioAppBundleIDs, !muted.isEmpty {
            audioLabel = String(localized: "All app audio (\(muted.count) muted)", bundle: .localization)
        } else {
            audioLabel = String(localized: "All app audio", bundle: .localization)
        }
        let micLabel = captureMicrophone
            ? String(localized: "Mic on", bundle: .localization)
            : String(localized: "Mic off", bundle: .localization)
        let mergeLabel = (mergeAudioTracks ?? true)
            ? String(localized: "Merged audio", bundle: .localization)
            : String(localized: "Separate audio", bundle: .localization)
        var parts = [fpsLabel, "\(Int(bitrateMbps)) Mbps", audioLabel, micLabel, mergeLabel]
        if let themeSnapshot {
            let atmosphere = (ThemeAtmosphere(rawValue: themeSnapshot.atmosphereRawValue) ?? .native).title
            parts.append(String(localized: "\(atmosphere) theme", bundle: .localization))
        }
        return parts.joined(separator: " · ")
    }
}
