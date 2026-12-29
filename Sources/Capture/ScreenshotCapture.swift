@preconcurrency import ScreenCaptureKit
import CoreGraphics
import Foundation
import Localization

public enum ScreenshotCaptureError: Error, LocalizedError, Sendable {
    case permissionDenied
    case noDisplaysAvailable
    case captureFailed(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return String(localized: "Screen recording permission is required to take screenshots. Enable it in System Settings > Privacy & Security > Screen Recording.", bundle: .localization)
        case .noDisplaysAvailable:
            return String(localized: "No displays are available to capture.", bundle: .localization)
        case .captureFailed(let message):
            return message
        }
    }
}

public enum ScreenshotCapture {
    /// Computes native Retina pixel dimensions for a display screenshot from the
    /// filter's content rect and backing scale factor.
    public static func pixelDimensions(
        contentRect: CGRect,
        pointPixelScale: Double,
        displayWidth: Int,
        displayHeight: Int
    ) -> (width: Int, height: Int) {
        let safeScale = max(pointPixelScale, 1.0)
        let baseWidth = contentRect.width > 0 ? Double(contentRect.width) : Double(max(displayWidth, 1))
        let baseHeight = contentRect.height > 0 ? Double(contentRect.height) : Double(max(displayHeight, 1))
        let width = max(Int((baseWidth * safeScale).rounded()), 1)
        let height = max(Int((baseHeight * safeScale).rounded()), 1)
        return (width, height)
    }

    /// Resolves the target `SCDisplay` for `targetDisplayID`, falling back to
    /// the main display and finally the first available display.
    static func resolveDisplay(
        targetDisplayID: CGDirectDisplayID?,
        in displays: [SCDisplay],
        mainDisplayID: CGDirectDisplayID = CGMainDisplayID()
    ) -> SCDisplay? {
        if let targetDisplayID,
           let matched = displays.first(where: { $0.displayID == targetDisplayID }) {
            return matched
        }
        if let main = displays.first(where: { $0.displayID == mainDisplayID }) {
            return main
        }
        return displays.first
    }

    /// Captures a single full-resolution screenshot of the requested display
    /// using ScreenCaptureKit's `SCScreenshotManager`. Works even when no
    /// recording stream or replay buffer is active.
    public static func captureDisplay(
        _ targetDisplayID: CGDirectDisplayID?,
        showsCursor: Bool,
        interactivePermission: Bool = true
    ) async throws -> CGImage {
        let content: SCShareableContent
        do {
            content = try await CapturePermissions().requestAccess(interactive: interactivePermission)
        } catch CapturePermissionError.denied {
            throw ScreenshotCaptureError.permissionDenied
        } catch CapturePermissionError.noDisplaysAvailable {
            throw ScreenshotCaptureError.noDisplaysAvailable
        } catch {
            throw ScreenshotCaptureError.captureFailed(error.localizedDescription)
        }

        guard let display = resolveDisplay(targetDisplayID: targetDisplayID, in: content.displays) else {
            throw ScreenshotCaptureError.noDisplaysAvailable
        }

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let dimensions = pixelDimensions(
            contentRect: filter.contentRect,
            pointPixelScale: Double(filter.pointPixelScale),
            displayWidth: Int(display.width),
            displayHeight: Int(display.height)
        )

        let config = SCStreamConfiguration()
        config.width = dimensions.width
        config.height = dimensions.height
        config.showsCursor = showsCursor
        config.captureResolution = .best

        do {
            return try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: config
            )
        } catch {
            throw ScreenshotCaptureError.captureFailed(error.localizedDescription)
        }
    }
}
