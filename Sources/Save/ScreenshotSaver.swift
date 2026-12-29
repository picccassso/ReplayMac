import CoreGraphics
import Foundation
import ImageIO
import Localization
import UniformTypeIdentifiers

public enum ScreenshotSaverError: Error, LocalizedError, Sendable {
    case encodingFailed
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return String(localized: "Could not encode screenshot as PNG.", bundle: .localization)
        case .writeFailed(let message):
            return String(localized: "Could not write screenshot: \(message)", bundle: .localization)
        }
    }
}

public struct SavedScreenshot: Sendable {
    public let url: URL
    public let pngData: Data

    public init(url: URL, pngData: Data) {
        self.url = url
        self.pngData = pngData
    }
}

public enum ScreenshotSaver {
    /// Encodes a `CGImage` into lossless PNG data while preserving its color space.
    public static func encodePNG(_ image: CGImage) throws -> Data {
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw ScreenshotSaverError.encodingFailed
        }

        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw ScreenshotSaverError.encodingFailed
        }

        return mutableData as Data
    }

    /// Encodes `image` as PNG and writes it atomically to a unique `.png` file
    /// inside `directory`, creating the directory if needed.
    public static func savePNG(
        _ image: CGImage,
        to directory: URL,
        baseName: String? = nil
    ) throws -> SavedScreenshot {
        let fileURL: URL
        do {
            fileURL = try ClipMetadata.generateUniqueFileURL(
                in: directory,
                baseName: baseName,
                fileExtension: "png"
            )
        } catch {
            throw ScreenshotSaverError.writeFailed(error.localizedDescription)
        }

        let pngData = try encodePNG(image)
        do {
            try pngData.write(to: fileURL, options: .atomic)
        } catch {
            throw ScreenshotSaverError.writeFailed(error.localizedDescription)
        }

        return SavedScreenshot(url: fileURL, pngData: pngData)
    }
}
