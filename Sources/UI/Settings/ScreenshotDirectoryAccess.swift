import AppKit
import Defaults
import Foundation
import Localization
import os

public extension Defaults.Keys {
    static let screenshotDirectoryBookmark = Key<Data?>("screenshotDirectoryBookmark", default: nil)
}

/// Keeps sandbox access to a user-chosen screenshots folder across launches.
///
/// Mirrors ``OutputDirectoryAccess``: App Store builds start with no proposed
/// screenshots folder and require the user to choose one via the standard
/// folder picker. Scoped access stays open for the app's lifetime so the
/// global screenshot hotkey can write at any moment.
@MainActor
public enum ScreenshotDirectoryAccess {
    private static let logger = Logger(subsystem: "com.replaycap", category: "ScreenshotDirectoryAccess")
    private static var scopedURL: URL?

    public static var hasPendingBookmark: Bool {
        scopedURL == nil && Defaults[.screenshotDirectoryBookmark] != nil
    }

    public static func adopt(_ url: URL) {
        let bookmark: Data?
        do {
            bookmark = try url.bookmarkData(
                options: .withSecurityScope,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        } catch {
            bookmark = nil
            logger.error("Failed to create bookmark for \(url.path): \(String(describing: error), privacy: .public)")
        }

        endScopedAccess()
        Defaults[.screenshotDirectoryBookmark] = bookmark
        if url.startAccessingSecurityScopedResource() {
            scopedURL = url
        }
    }

    @discardableResult
    public static func ensureAccessIfNeeded() -> Bool {
        if scopedURL != nil {
            return true
        }
        guard Defaults[.screenshotDirectoryBookmark] != nil else {
            return false
        }
        return restore()
    }

    public static func promptUserToChoose() -> String? {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Choose Screenshots Folder", bundle: .localization)
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        if let initialDirectory = initialPanelDirectoryURL(
            storedPath: Defaults[.screenshotDirectoryPath]
        ) {
            panel.directoryURL = initialDirectory
        }

        guard panel.runModal() == .OK, let selectedURL = panel.url else {
            return nil
        }

        let path = selectedURL.standardizedFileURL.path(percentEncoded: false)
        Defaults[.screenshotDirectoryPath] = path
        Defaults[.didPromptForScreenshotDirectory] = true
        UserDefaults.standard.set(path, forKey: "screenshotDirectoryPath")
        UserDefaults.standard.synchronize()
        adopt(selectedURL)
        return path
    }

    nonisolated static func initialPanelDirectoryURL(
        storedPath: String,
        fileManager: FileManager = .default
    ) -> URL? {
        guard let storedURL = AppSettings.screenshotDirectoryURL(for: storedPath) else {
            return nil
        }

        var isDirectory: ObjCBool = false
        if fileManager.fileExists(
            atPath: storedURL.path(percentEncoded: false),
            isDirectory: &isDirectory
        ), isDirectory.boolValue {
            return storedURL
        }
        return storedURL.deletingLastPathComponent()
    }

    nonisolated static func shouldPreserveUnresolvedBookmark(
        storedPath: String,
        volumesRootURL: URL = URL(filePath: "/Volumes", directoryHint: .isDirectory),
        fileManager: FileManager = .default
    ) -> Bool {
        guard let storedURL = AppSettings.screenshotDirectoryURL(for: storedPath) else {
            return false
        }
        return SavePreflight.unmountedExternalVolumeName(
            for: storedURL,
            volumesRootURL: volumesRootURL,
            fileManager: fileManager
        ) != nil
    }

    @discardableResult
    public static func restore() -> Bool {
        guard let data = Defaults[.screenshotDirectoryBookmark] else { return false }

        var isStale = false
        let url: URL
        do {
            url = try URL(
                resolvingBookmarkData: data,
                options: .withSecurityScope,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
        } catch {
            if shouldPreserveUnresolvedBookmark(storedPath: Defaults[.screenshotDirectoryPath]) {
                logger.info("External volume for \(Defaults[.screenshotDirectoryPath]) is unmounted; keeping bookmark for later retry")
                return false
            }
            logger.error("Dropping unresolvable screenshot bookmark: \(String(describing: error), privacy: .public)")
            Defaults[.screenshotDirectoryBookmark] = nil
            Defaults.reset(.screenshotDirectoryPath)
            return false
        }

        endScopedAccess()
        guard url.startAccessingSecurityScopedResource() else {
            logger.error("Security-scoped access could not be restored for \(url.path)")
            Defaults[.screenshotDirectoryBookmark] = nil
            Defaults.reset(.screenshotDirectoryPath)
            return false
        }
        scopedURL = url

        if isStale {
            do {
                Defaults[.screenshotDirectoryBookmark] = try url.bookmarkData(
                    options: .withSecurityScope,
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                )
            } catch {
                logger.error("Failed to refresh stale screenshot folder bookmark: \(String(describing: error), privacy: .public)")
            }
        }

        let resolvedPath = url.standardizedFileURL.path(percentEncoded: false)
        if Defaults[.screenshotDirectoryPath] != resolvedPath {
            Defaults[.screenshotDirectoryPath] = resolvedPath
        }
        return true
    }

    private static func endScopedAccess() {
        scopedURL?.stopAccessingSecurityScopedResource()
        scopedURL = nil
    }
}
