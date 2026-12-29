import ImageIO
import Localization
import UniformTypeIdentifiers
import XCTest
@testable import UI

@MainActor
final class ClipThumbnailTests: XCTestCase {
    func testCardSitsInBottomLeftOfVisibleFrame() {
        let visible = CGRect(x: 1440, y: 80, width: 1920, height: 1000)
        let frame = ClipThumbnailPanelController.frame(for: CGSize(width: 260, height: 160), in: visible)

        XCTAssertEqual(frame.origin, CGPoint(x: 1440 + ClipThumbnailPanelController.screenInset,
                                             y: 80 + ClipThumbnailPanelController.screenInset))
        XCTAssertEqual(frame.size, CGSize(width: 260, height: 160))
        XCTAssertTrue(visible.contains(frame))
    }

    func testAutoHideDelayKeepsCardUntilDismissedForZero() {
        XCTAssertEqual(ClipThumbnailPanelController.autoHideDelay(seconds: 6), .seconds(6))
        XCTAssertEqual(ClipThumbnailPanelController.autoHideDelay(seconds: 4), .seconds(4))
        XCTAssertNil(ClipThumbnailPanelController.autoHideDelay(seconds: 0))
    }

    func testDurationSliderMapsLastStopToUntilDismissed() {
        typealias Panel = ClipThumbnailPanelController
        XCTAssertEqual(Panel.storedSeconds(forSliderValue: 1), 1)
        XCTAssertEqual(Panel.storedSeconds(forSliderValue: 10), 10)
        XCTAssertEqual(Panel.storedSeconds(forSliderValue: Panel.sliderRange.upperBound), 0)

        XCTAssertEqual(Panel.sliderValue(forStoredSeconds: 6), 6)
        XCTAssertEqual(Panel.sliderValue(forStoredSeconds: 0), Panel.sliderRange.upperBound)
        XCTAssertEqual(Panel.sliderValue(forStoredSeconds: 30), 10)

        XCTAssertEqual(Panel.durationLabel(forStoredSeconds: 1), String(localized: "1 second", bundle: .localization))
        XCTAssertEqual(Panel.durationLabel(forStoredSeconds: 6), String(localized: "\(6) seconds", bundle: .localization))
        XCTAssertEqual(Panel.durationLabel(forStoredSeconds: 0), String(localized: "Until dismissed", bundle: .localization))
    }

    func testResolveLastClipReturnsRecordedClipWithoutTouchingPasteboard() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let clip = tempDir.appendingPathComponent("Clip.mp4")
        try Data("clip".utf8).write(to: clip)

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("unchanged", forType: .string)

        let controller = StatusItemController()
        controller.setLastClip(clip)

        XCTAssertEqual(controller.resolveLastClipURL()?.standardizedFileURL, clip.standardizedFileURL)
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "unchanged")
    }

    func testSavedClipCardModelDistinguishesVideoAndGIFAndLoadsGIFPoster() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mp4URL = tempDir.appendingPathComponent("clip_Trimmed.mp4")
        XCTAssertFalse(SavedClipCardModel.isGIF(mp4URL))

        let gifURL = tempDir.appendingPathComponent("clip_Trimmed.GIF")
        XCTAssertTrue(SavedClipCardModel.isGIF(gifURL))
        try writeMinimalGIF(to: gifURL)

        let model = SavedClipCardModel()
        model.load(mp4URL)
        XCTAssertFalse(model.isGIF)
        XCTAssertTrue(model.canTrim)

        model.load(gifURL)
        XCTAssertTrue(model.isGIF)
        XCTAssertFalse(model.canTrim)
        XCTAssertEqual(model.badgeText, "GIF")
        XCTAssertNil(model.duration)

        let deadline = ContinuousClock().now.advanced(by: .seconds(2))
        while model.poster == nil && ContinuousClock().now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotNil(model.poster)
        XCTAssertNil(model.duration)

        model.reset()
        XCTAssertFalse(model.isGIF)
        XCTAssertFalse(model.canTrim)
        XCTAssertNil(model.badgeText)
        XCTAssertNil(model.poster)
    }

    private func writeMinimalGIF(to url: URL) throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(
            data: nil,
            width: 4,
            height: 4,
            bitsPerComponent: 8,
            bytesPerRow: 16,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            XCTFail("Could not create graphics context")
            return
        }
        context.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        guard let cgImage = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, 1, nil) else {
            XCTFail("Could not create GIF destination")
            return
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }
}
