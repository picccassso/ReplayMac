import CoreGraphics
import Foundation
import ImageIO
import Localization
import UniformTypeIdentifiers
import XCTest
@testable import UI

@MainActor
final class ScreenshotSettingsTests: XCTestCase {
    func testDefaultScreenshotsDirectoryIsNeverPreset() {
        XCTAssertEqual(AppSettings.defaultScreenshotDirectoryPath, "")
    }

    func testScreenshotDirectoryPromptOnlyShowsForUpgradingExistingUsersWithoutAFolder() {
        // New users still in onboarding see the onboarding step, not the upgrade sheet.
        XCTAssertFalse(
            AppSettings.needsScreenshotDirectoryPrompt(
                hasCompletedOnboarding: false,
                didPrompt: false,
                screenshotDirectoryPath: ""
            )
        )

        // Existing users getting the update who haven't been prompted yet see the prompt.
        XCTAssertTrue(
            AppSettings.needsScreenshotDirectoryPrompt(
                hasCompletedOnboarding: true,
                didPrompt: false,
                screenshotDirectoryPath: ""
            )
        )

        // After saying "No Thanks", don't prompt again automatically.
        XCTAssertFalse(
            AppSettings.needsScreenshotDirectoryPrompt(
                hasCompletedOnboarding: true,
                didPrompt: true,
                screenshotDirectoryPath: ""
            )
        )

        // Already configured users don't need the prompt.
        XCTAssertFalse(
            AppSettings.needsScreenshotDirectoryPrompt(
                hasCompletedOnboarding: true,
                didPrompt: false,
                screenshotDirectoryPath: "/Users/test/Pictures/ReplayMac"
            )
        )
    }

    func testEmptyScreenshotPathReturnsNilAndNoInitialPanelDirectory() {
        XCTAssertNil(AppSettings.screenshotDirectoryURL(for: ""))
        XCTAssertNil(AppSettings.screenshotDirectoryURL(for: "   "))
        XCTAssertNil(ScreenshotDirectoryAccess.initialPanelDirectoryURL(storedPath: ""))
    }

    func testPreservesUnresolvedScreenshotBookmarkOnlyWhenVolumeUnmounted() throws {
        let sandboxRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let fakeVolumesRoot = sandboxRoot.appendingPathComponent("Volumes", isDirectory: true)
        let mountedDrive = fakeVolumesRoot.appendingPathComponent("MountedSSD", isDirectory: true)
        try FileManager.default.createDirectory(at: mountedDrive, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandboxRoot) }

        let unmountedPath = fakeVolumesRoot
            .appendingPathComponent("UnpluggedSSD/Screenshots", isDirectory: true)
            .path(percentEncoded: false)
        XCTAssertTrue(
            ScreenshotDirectoryAccess.shouldPreserveUnresolvedBookmark(
                storedPath: unmountedPath,
                volumesRootURL: fakeVolumesRoot
            )
        )

        let deletedFolderOnMountedDrive = mountedDrive
            .appendingPathComponent("DeletedScreenshots", isDirectory: true)
            .path(percentEncoded: false)
        XCTAssertFalse(
            ScreenshotDirectoryAccess.shouldPreserveUnresolvedBookmark(
                storedPath: deletedFolderOnMountedDrive,
                volumesRootURL: fakeVolumesRoot
            )
        )
    }

    func testReplayControlLabelForTakeScreenshot() {
        let label = ReplayControlLabels.takeScreenshot()
        XCTAssertEqual(label.title, String(localized: "Take Screenshot", bundle: .localization))
        XCTAssertEqual(label.symbol, "camera.viewfinder")
    }

    func testSavedClipCardModelRecognizesPNGScreenshotAndLoadsPoster() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let pngURL = tempDir.appendingPathComponent("ReplayMac_2026-12-02_10-55-00.png")
        try writeMinimalPNG(to: pngURL)

        let model = SavedClipCardModel()
        model.load(pngURL)
        XCTAssertTrue(model.isScreenshot)
        XCTAssertFalse(model.isGIF)
        XCTAssertFalse(model.canTrim)
        XCTAssertEqual(model.badgeText, "PNG")

        let deadline = ContinuousClock().now.advanced(by: .seconds(2))
        while model.poster == nil && ContinuousClock().now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotNil(model.poster)
        XCTAssertNil(model.duration)
    }

    func testRecentClipRecordsScreenshotAndLoadsImageThumbnail() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let pngURL = tempDir.appendingPathComponent("ReplayMac_2026-12-02_10-55-00.png")
        try writeMinimalPNG(to: pngURL)

        let suiteName = "ScreenshotSettingsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let state = MainWindowState(defaults: defaults)
        state.recordSavedClips([pngURL], kind: .screenshot)

        XCTAssertEqual(state.recentClips.count, 1)
        XCTAssertEqual(state.recentClips[0].kind, .screenshot)
        XCTAssertTrue(state.recentClips[0].kind.isScreenshot)
        XCTAssertEqual(state.recentClips[0].kind.title, String(localized: "Screenshot", bundle: .localization))

        let deadline = ContinuousClock().now.advanced(by: .seconds(2))
        while state.recentClips.first?.thumbnail == nil && ContinuousClock().now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotNil(state.recentClips.first?.thumbnail)
        XCTAssertNil(state.recentClips.first?.duration)
        XCTAssertNotNil(state.recentClips.first?.fileSize)
    }

    private func writeMinimalPNG(to url: URL) throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: 8,
            height: 8,
            bitsPerComponent: 8,
            bytesPerRow: 32,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ))
        context.setFillColor(red: 0.1, green: 0.8, blue: 0.5, alpha: 1.0)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let image = try XCTUnwrap(context.makeImage())
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }
}
