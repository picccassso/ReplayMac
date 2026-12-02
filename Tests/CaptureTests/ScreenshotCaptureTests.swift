import CoreGraphics
import XCTest
@testable import Capture

final class ScreenshotCaptureTests: XCTestCase {
    func testPixelDimensionsScalesRetinaContentRect() {
        let dims = ScreenshotCapture.pixelDimensions(
            contentRect: CGRect(x: 0, y: 0, width: 1728, height: 1117),
            pointPixelScale: 2.0,
            displayWidth: 1728,
            displayHeight: 1117
        )

        XCTAssertEqual(dims.width, 3456)
        XCTAssertEqual(dims.height, 2234)
    }

    func testPixelDimensionsFallsBackToDisplaySizeWhenContentRectEmpty() {
        let dims = ScreenshotCapture.pixelDimensions(
            contentRect: .zero,
            pointPixelScale: 2.0,
            displayWidth: 1920,
            displayHeight: 1080
        )

        XCTAssertEqual(dims.width, 3840)
        XCTAssertEqual(dims.height, 2160)
    }

    func testPixelDimensionsClampsScaleToAtLeastOne() {
        let dims = ScreenshotCapture.pixelDimensions(
            contentRect: CGRect(x: 0, y: 0, width: 1440, height: 900),
            pointPixelScale: 0.0,
            displayWidth: 1440,
            displayHeight: 900
        )

        XCTAssertEqual(dims.width, 1440)
        XCTAssertEqual(dims.height, 900)
    }
}
