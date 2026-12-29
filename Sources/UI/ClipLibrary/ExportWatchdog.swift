// @preconcurrency: kept from ClipLibraryView.swift, where this code used to
// live, so Swift 6.1 (GitHub's macos-latest runners) checks it the same way.
@preconcurrency import AVFoundation
import Localization

enum TrimExportError: LocalizedError {
    case cannotCreateSession
    case cannotBuildComposition
    case exportFailed
    case stalled

    var errorDescription: String? {
        switch self {
        case .cannotCreateSession:
            return String(localized: "Unable to create a trim export session.", bundle: .localization)
        case .cannotBuildComposition:
            return String(localized: "Unable to prepare the selected audio track for export.", bundle: .localization)
        case .exportFailed:
            return String(localized: "Trim export did not complete.", bundle: .localization)
        case .stalled:
            return String(localized: "The export stopped making progress and was cancelled. Please try again.", bundle: .localization)
        }
    }
}

/// Carries an export session to the stall watchdog, which deliberately runs
/// off the main actor so it still fires if the main actor is starved.
private final class ExportSessionBox: @unchecked Sendable {
    // @unchecked: the watchdog only reads `progress` and calls `cancelExport()`, which AVFoundation allows from any thread.
    let session: AVAssetExportSession
    init(_ session: AVAssetExportSession) { self.session = session }
}

enum ExportWatchdog {
    /// Seconds of zero progress before an export is treated as wedged.
    static let stallTimeout = 90

    /// Runs an export, cancelling it if `progress` stops advancing entirely.
    ///
    /// Without this a stuck export leaves the sheet spinning forever with no
    /// way out but force-quitting. Progress-based rather than a flat deadline,
    /// so a slow-but-advancing export of a long clip is never killed. The
    /// watchdog is detached on purpose: a main-actor watchdog cannot fire in
    /// exactly the situation it exists to catch.
    @MainActor
    static func runExport(
        _ session: AVAssetExportSession,
        to outputURL: URL,
        as fileType: AVFileType
    ) async throws {
        let box = ExportSessionBox(session)
        let watchdog = Task.detached(priority: .utility) {
            var lastProgress: Float = -1
            var stalledSeconds = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                if Task.isCancelled { return }
                let progress = box.session.progress
                if progress > lastProgress {
                    lastProgress = progress
                    stalledSeconds = 0
                } else {
                    stalledSeconds += 2
                    if stalledSeconds >= stallTimeout {
                        box.session.cancelExport()
                        return
                    }
                }
            }
        }
        defer { watchdog.cancel() }

        try await session.export(to: outputURL, as: fileType)
    }
}
