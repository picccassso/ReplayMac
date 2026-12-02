import Branding
import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import Save

final class ScreenshotSaverTests: XCTestCase {
    func testSavePNGWritesValidLosslessImageAndHandlesCollisions() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent("NestedScreenshots", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir.deletingLastPathComponent()) }

        let image = try makeTestImage(width: 16, height: 12)

        let first = try ScreenshotSaver.savePNG(image, to: tempDir, baseName: "ReplayMac_2026-12-02_10-55-00")
        XCTAssertEqual(first.url.lastPathComponent, "ReplayMac_2026-12-02_10-55-00.png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.url.path))
        XCTAssertFalse(first.pngData.isEmpty)

        // Verify the saved file decodes as a valid 16x12 PNG
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(first.url as CFURL, nil))
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(decoded.width, 16)
        XCTAssertEqual(decoded.height, 12)

        // Saving again with the same base name should append _1
        let second = try ScreenshotSaver.savePNG(image, to: tempDir, baseName: "ReplayMac_2026-12-02_10-55-00")
        XCTAssertEqual(second.url.lastPathComponent, "ReplayMac_2026-12-02_10-55-00_1.png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.url.path))
    }

    func testDefaultScreenshotsDirectoryUsesPicturesAndAppName() {
        let expected = UserHome.picturesDirectory.appendingPathComponent(AppBranding.name, isDirectory: true)
        XCTAssertEqual(ClipMetadata.defaultScreenshotsDirectory, expected)
    }

    private func makeTestImage(width: Int, height: Int) throws -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ))
        context.setFillColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1.0)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }
}
