import AppKit

/// Lightweight in-memory cache mapping application bundle identifiers to their
/// macOS app icons for Clip Library game headers, rows, and cards.
@MainActor
enum ClipGameIconCache {
    private static var cache: [String: NSImage] = [:]
    private static var missingBundleIDs = Set<String>()

    static func icon(forBundleID bundleID: String?) -> NSImage? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        if let cached = cache[bundleID] {
            return cached
        }
        if missingBundleIDs.contains(bundleID) {
            return nil
        }

        if let runningURL = NSWorkspace.shared.runningApplications
            .first(where: { $0.bundleIdentifier == bundleID })?.bundleURL {
            let image = NSWorkspace.shared.icon(forFile: runningURL.path)
            cache[bundleID] = image
            return image
        }

        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let image = NSWorkspace.shared.icon(forFile: appURL.path)
            cache[bundleID] = image
            return image
        }

        missingBundleIDs.insert(bundleID)
        return nil
    }
}
