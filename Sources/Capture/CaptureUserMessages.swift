import Branding
import Foundation
import Localization

public struct CaptureUserMessage: Sendable {
    public let title: String
    public let body: String

    public init(title: String, body: String) {
        self.title = title
        self.body = body
    }
}

public extension CaptureInterruption {
    var userMessage: CaptureUserMessage? {
        switch self {
        case .systemStopped:
            return CaptureUserMessage(
                title: String(localized: "Recording Paused", bundle: .localization),
                body: String(localized: "macOS interrupted screen capture. \(AppBranding.name) will resume when your session is active.", bundle: .localization)
            )
        case .permissionRevoked:
            return CaptureUserMessage(
                title: String(localized: "Screen Recording Disabled", bundle: .localization),
                body: String(localized: "\(AppBranding.name) no longer has Screen Recording permission. Enable it in System Settings → Privacy & Security → Screen Recording.", bundle: .localization)
            )
        case .displayDisconnected:
            return CaptureUserMessage(
                title: String(localized: "Display Disconnected", bundle: .localization),
                body: String(localized: "The selected display was disconnected. Recording has stopped.", bundle: .localization)
            )
        case .stopped(let reason):
            return CaptureUserMessage(
                title: String(localized: "Recording Stopped", bundle: .localization),
                body: reason
            )
        }
    }
}

public extension CapturePermissionError {
    var userMessage: CaptureUserMessage {
        switch self {
        case .denied:
            return CaptureUserMessage(
                title: String(localized: "Screen Recording Permission Required", bundle: .localization),
                body: String(localized: "Enable \(AppBranding.name) in System Settings → Privacy & Security → Screen Recording, then choose Start Replay Buffer from the menu bar.", bundle: .localization)
            )
        case .noDisplaysAvailable:
            return CaptureUserMessage(
                title: String(localized: "No Displays Available", bundle: .localization),
                body: String(localized: "\(AppBranding.name) could not find a display to capture.", bundle: .localization)
            )
        case .pickerFailed(let error):
            return CaptureUserMessage(
                title: String(localized: "Screen Recording Setup Failed", bundle: .localization),
                body: error.localizedDescription
            )
        }
    }
}

public extension CaptureError {
    var userMessage: CaptureUserMessage {
        switch self {
        case .noDisplay:
            return CaptureUserMessage(
                title: String(localized: "No Display Selected", bundle: .localization),
                body: String(localized: "Choose a display in Settings → Video, then start recording again.", bundle: .localization)
            )
        case .notEnoughDisplays:
            return CaptureUserMessage(
                title: String(localized: "Dual Display Unavailable", bundle: .localization),
                body: String(localized: "Dual capture requires at least two connected displays.", bundle: .localization)
            )
        case .sameDisplay:
            return CaptureUserMessage(
                title: String(localized: "Duplicate Display Selection", bundle: .localization),
                body: String(localized: "Display 1 and Display 2 must be different monitors.", bundle: .localization)
            )
        }
    }
}

public enum CaptureStartErrorMapper {
    public static func userMessage(for error: Error) -> CaptureUserMessage {
        if let permissionError = error as? CapturePermissionError {
            return permissionError.userMessage
        }
        if let captureError = error as? CaptureError {
            return captureError.userMessage
        }

        let description = error.localizedDescription
        if description.localizedCaseInsensitiveContains("permission")
            || description.localizedCaseInsensitiveContains("denied") {
            return CapturePermissionError.denied.userMessage
        }

        return CaptureUserMessage(
            title: String(localized: "Recording Failed to Start", bundle: .localization),
            body: description
        )
    }
}
