import AppKit
import Localization
import Save

struct ClipRow: Identifiable {
    let info: ClipInfo
    let thumbnail: NSImage?
    var userMetadata: ClipUserMetadata

    let id: String
    let fileName: String
    let fileNameWithoutExtension: String
    let durationLabel: String
    let sizeLabel: String
    let resolutionLabel: String?
    let dateLabel: String
    let gridSubtitleLabel: String

    init(info: ClipInfo, thumbnail: NSImage?, userMetadata: ClipUserMetadata) {
        self.info = info
        self.thumbnail = thumbnail
        self.userMetadata = userMetadata
        self.id = info.fileURL.path
        self.fileName = info.fileURL.lastPathComponent
        self.fileNameWithoutExtension = info.fileURL.deletingPathExtension().lastPathComponent
        if info.duration.isFinite, info.duration > 0 {
            let total = Int(info.duration.rounded(.down))
            self.durationLabel = String(format: "%02d:%02d", total / 60, total % 60)
        } else {
            self.durationLabel = "--:--"
        }
        let sizeLabel = ByteCountFormatter.string(fromByteCount: info.fileSize, countStyle: .file)
        self.sizeLabel = sizeLabel
        if let resolution = info.resolution, resolution.width > 0, resolution.height > 0 {
            self.resolutionLabel = "\(Int(resolution.width.rounded()))×\(Int(resolution.height.rounded()))"
        } else {
            self.resolutionLabel = nil
        }
        self.dateLabel = DateFormatter.clipLibraryDate.string(from: info.creationDate)
        self.gridSubtitleLabel = "\(DateFormatter.clipGridDate.string(from: info.creationDate)) · \(sizeLabel)"
    }

    var displayTitle: String {
        userMetadata.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? fileNameWithoutExtension
            : userMetadata.displayName
    }
    var gameLabel: String? {
        userMetadata.normalizedGameName
    }
    var tagsLabel: String {
        userMetadata.tags.isEmpty
            ? String(localized: "No tags", bundle: .localization)
            : userMetadata.tags.joined(separator: ", ")
    }
    var searchText: String {
        var parts = [displayTitle, fileName, userMetadata.notes]
        if let game = userMetadata.normalizedGameName {
            parts.append(game)
        }
        parts.append(contentsOf: userMetadata.tags)
        return parts.joined(separator: " ")
    }
}

@MainActor
final class ClipLibraryViewModel: ObservableObject {
    @Published var rows: [ClipRow] = []
    @Published var storageSummary = ClipLibraryStorageSummary(clipCount: 0, totalBytes: 0, oldestClipDate: nil)
    var isProtected: (URL) -> Bool = { _ in false }
    private var reloadGeneration = UUID()
    private var loadedDirectory: URL?
    private let outputDirectory: () -> URL?

    /// How long the window may stay hidden before its thumbnails are dropped,
    /// so closing and reopening it in passing does not regenerate them.
    static let defaultThumbnailReleaseDelay: Duration = .seconds(30)

    private let thumbnailReleaseDelay: Duration
    private var thumbnailReleaseTask: Task<Void, Never>?

    /// False once the window has been hidden long enough for its thumbnails
    /// to be released. Each one is a decoded bitmap of close to a megabyte and
    /// there is one per clip in the folder, which adds up to hundreds of
    /// megabytes held for a window nobody is looking at while a game runs.
    private(set) var keepsThumbnails = true

    init(
        outputDirectory: @escaping () -> URL? = { AppSettings.outputDirectoryURL },
        thumbnailReleaseDelay: Duration = ClipLibraryViewModel.defaultThumbnailReleaseDelay
    ) {
        self.outputDirectory = outputDirectory
        self.thumbnailReleaseDelay = thumbnailReleaseDelay
    }
    private var metadataByPath: [String: ClipUserMetadata] = [:]

    /// Enriched info + thumbnail for a clip, keyed by ``cacheKey(for:)``.
    /// Lets repeated reloads (which fire on every save and on Refresh) skip
    /// re-reading AV assets and regenerating thumbnails for unchanged files.
    private struct CachedClip {
        let info: ClipInfo
        let thumbnail: NSImage?
        /// False for an entry whose thumbnail was never generated or has been
        /// released; a failed generation still counts as loaded, so a clip
        /// with no decodable frame is not retried on every reload.
        let thumbnailLoaded: Bool
    }
    private var clipCache: [String: CachedClip] = [:]

    /// Tells the library whether its window is on screen. Hiding it releases
    /// the thumbnails after `thumbnailReleaseDelay`; showing it again brings
    /// them back. Clip details (duration, size, tags) stay loaded throughout.
    func setWindowVisible(_ visible: Bool) {
        thumbnailReleaseTask?.cancel()
        thumbnailReleaseTask = nil

        if visible {
            guard !keepsThumbnails else { return }
            keepsThumbnails = true
            Task { await reload() }
            return
        }

        guard keepsThumbnails else { return }
        let delay = thumbnailReleaseDelay
        thumbnailReleaseTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.releaseThumbnails()
        }
    }

    private func releaseThumbnails() {
        thumbnailReleaseTask = nil
        keepsThumbnails = false
        clipCache = clipCache.mapValues { CachedClip(info: $0.info, thumbnail: nil, thumbnailLoaded: false) }
        guard rows.contains(where: { $0.thumbnail != nil }) else { return }
        rows = rows.map { ClipRow(info: $0.info, thumbnail: nil, userMetadata: $0.userMetadata) }
    }

    func reload() async {
        let generation = UUID()
        reloadGeneration = generation
        let scannedDirectory = self.outputDirectory()
        if scannedDirectory != loadedDirectory {
            rows = []
            metadataByPath = [:]
            clipCache = [:]
            loadedDirectory = scannedDirectory
            updateStorageSummary()
        }
        OutputDirectoryAccess.ensureAccessIfNeeded()
        guard let outputDirectory = self.outputDirectory() else {
            rows = []
            metadataByPath = [:]
            clipCache = [:]
            updateStorageSummary()
            return
        }

        let base = ClipMetadata.scanClips(in: outputDirectory)
        metadataByPath = ClipLibraryMetadataStore.load(in: outputDirectory)

        let cache = clipCache
        // While the window is hidden only clip details are loaded; thumbnails
        // wait until it is shown again.
        let wantsThumbnails = keepsThumbnails
        let misses = base.filter { info in
            guard let cached = cache[Self.cacheKey(for: info)] else { return true }
            return wantsThumbnails && !cached.thumbnailLoaded
        }

        // Enrich + generate pre-decoded thumbnails for new/changed clips in parallel.
        let computed: [(key: String, info: ClipInfo, thumbnail: PredecodedThumbnailBox)] = await withTaskGroup(
            of: (key: String, info: ClipInfo, thumbnail: PredecodedThumbnailBox).self
        ) { group in
            for info in misses {
                let key = Self.cacheKey(for: info)
                // Details already read for this file are reused; only the
                // thumbnail is missing.
                let knownInfo = cache[key]?.info
                group.addTask {
                    let enriched: ClipInfo
                    if let knownInfo {
                        enriched = knownInfo
                    } else {
                        enriched = await ClipMetadata.enrichClipInfo(info)
                    }
                    let thumbnail = wantsThumbnails
                        ? await Self.predecodedThumbnail(for: enriched.fileURL)
                        : PredecodedThumbnailBox(image: nil)
                    return (key: key, info: enriched, thumbnail: thumbnail)
                }
            }

            var collected: [(key: String, info: ClipInfo, thumbnail: PredecodedThumbnailBox)] = []
            for await result in group {
                collected.append(result)
            }
            return collected
        }

        if Task.isCancelled || reloadGeneration != generation || self.outputDirectory() != scannedDirectory { return }

        // Rebuild the cache to current files only (reusing hits, prunes stale).
        // Hits come from the live cache, not the snapshot taken before the
        // wait: thumbnails released in the meantime must stay released.
        let storesThumbnails = wantsThumbnails && keepsThumbnails
        var refreshedCache: [String: CachedClip] = [:]
        for info in base {
            let key = Self.cacheKey(for: info)
            if let hit = clipCache[key] {
                refreshedCache[key] = hit
            }
        }
        for entry in computed {
            refreshedCache[entry.key] = CachedClip(
                info: entry.info,
                thumbnail: storesThumbnails
                    ? entry.thumbnail.image.map {
                        NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height))
                    }
                    : nil,
                thumbnailLoaded: storesThumbnails
            )
        }
        clipCache = refreshedCache

        rows = base.compactMap { info in
            guard let cached = refreshedCache[Self.cacheKey(for: info)] else { return nil }
            let key = ClipLibraryMetadataStore.key(for: cached.info.fileURL)
            return ClipRow(info: cached.info, thumbnail: cached.thumbnail, userMetadata: metadataByPath[key] ?? .empty)
        }
        pruneMissingMetadata()
        updateStorageSummary()
    }

    /// Identifies a clip's cached render by path, size, and creation date so a
    /// moved, replaced, or re-encoded file misses the cache and regenerates.
    private static func cacheKey(for info: ClipInfo) -> String {
        "\(info.fileURL.path)|\(info.fileSize)|\(info.creationDate.timeIntervalSince1970)"
    }

    func delete(_ row: ClipRow) async {
        guard !isProtected(row.info.fileURL) else { return }
        do {
            try FileManager.default.trashItem(at: row.info.fileURL, resultingItemURL: nil)
            rows.removeAll(where: { $0.id == row.id })
            metadataByPath.removeValue(forKey: ClipLibraryMetadataStore.key(for: row.info.fileURL))
            persistMetadata()
            updateStorageSummary()
        } catch {
            ClipLibraryMetadataStore.logger.error("Failed to delete clip: \(String(describing: error), privacy: .public)")
        }
    }

    func delete(_ rowsToDelete: [ClipRow]) async {
        let rowsToDelete = rowsToDelete.filter { !isProtected($0.info.fileURL) }
        let ids = Set(rowsToDelete.map(\.id))
        for row in rowsToDelete {
            do {
                try FileManager.default.trashItem(at: row.info.fileURL, resultingItemURL: nil)
                metadataByPath.removeValue(forKey: ClipLibraryMetadataStore.key(for: row.info.fileURL))
            } catch {
                ClipLibraryMetadataStore.logger.error("Failed to delete clip: \(String(describing: error), privacy: .public)")
            }
        }
        rows.removeAll { ids.contains($0.id) }
        persistMetadata()
        updateStorageSummary()
    }

    func setFavorite(_ targetRows: [ClipRow], to isFavorite: Bool) {
        for row in targetRows {
            var metadata = row.userMetadata
            metadata.isFavorite = isFavorite
            applyMetadataInPlace(metadata, for: row)
        }
        persistMetadata()
    }

    func addTag(_ tag: String, to targetRows: [ClipRow]) {
        let clean = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        for row in targetRows {
            var metadata = row.userMetadata
            if !metadata.tags.contains(where: { $0.caseInsensitiveCompare(clean) == .orderedSame }) {
                metadata.tags.append(clean)
            }
            applyMetadataInPlace(metadata, for: row)
        }
        persistMetadata()
    }

    func setGame(name: String?, bundleID: String?, for targetRows: [ClipRow]) {
        let cleanName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = (cleanName?.isEmpty == false) ? cleanName : nil
        let resolvedBundleID: String? = resolvedName != nil
            ? (bundleID?.isEmpty == false ? bundleID : nil)
            : nil

        for row in targetRows {
            var metadata = row.userMetadata
            metadata.gameName = resolvedName
            metadata.gameBundleID = resolvedBundleID
            applyMetadataInPlace(metadata, for: row)
        }
        persistMetadata()
    }

    /// Updates a clip's metadata in the cache and live rows without writing to
    /// disk, so batch operations can persist once at the end.
    private func applyMetadataInPlace(_ metadata: ClipUserMetadata, for row: ClipRow) {
        metadataByPath[ClipLibraryMetadataStore.key(for: row.info.fileURL)] = metadata
        if let index = rows.firstIndex(where: { $0.id == row.id }) {
            rows[index].userMetadata = metadata
        }
    }

    func updateMetadata(for row: ClipRow, metadata: ClipUserMetadata) {
        let key = ClipLibraryMetadataStore.key(for: row.info.fileURL)
        metadataByPath[key] = metadata
        if let index = rows.firstIndex(where: { $0.id == row.id }) {
            rows[index].userMetadata = metadata
        }
        persistMetadata()
    }

    func toggleFavorite(_ row: ClipRow) {
        var metadata = row.userMetadata
        metadata.isFavorite.toggle()
        updateMetadata(for: row, metadata: metadata)
    }

    func rename(_ row: ClipRow, to requestedName: String, metadata: ClipUserMetadata) -> String? {
        guard !isProtected(row.info.fileURL) else { return nil }
        let cleanName = sanitizedFileBaseName(requestedName)
        guard !cleanName.isEmpty else { return nil }

        let oldURL = row.info.fileURL
        if cleanName == oldURL.deletingPathExtension().lastPathComponent {
            updateMetadata(for: row, metadata: metadata)
            return row.id
        }

        let newURL = uniqueURL(
            directory: oldURL.deletingLastPathComponent(),
            baseName: cleanName,
            extensionName: oldURL.pathExtension
        )

        guard oldURL.standardizedFileURL != newURL.standardizedFileURL else {
            updateMetadata(for: row, metadata: metadata)
            return row.id
        }

        do {
            try FileManager.default.moveItem(at: oldURL, to: newURL)
            let oldKey = ClipLibraryMetadataStore.key(for: oldURL)
            metadataByPath.removeValue(forKey: oldKey)
            metadataByPath[ClipLibraryMetadataStore.key(for: newURL)] = metadata
            persistMetadata()
            Task { await reload() }
            return newURL.path(percentEncoded: false)
        } catch {
            ClipLibraryMetadataStore.logger.error("Failed to rename clip: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    func cleanup(_ action: ClipCleanupAction) async {
        let now = Date()
        let candidates: [ClipRow]
        switch action {
        case .nonFavoritesOlderThanDays(let days):
            let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: now) ?? now
            candidates = rows.filter { !$0.userMetadata.isFavorite && $0.info.creationDate < cutoff }
        case .allNonFavorites:
            candidates = rows.filter { !$0.userMetadata.isFavorite }
        }

        for row in candidates where !isProtected(row.info.fileURL) {
            do {
                try FileManager.default.trashItem(at: row.info.fileURL, resultingItemURL: nil)
                metadataByPath.removeValue(forKey: ClipLibraryMetadataStore.key(for: row.info.fileURL))
            } catch {
                // The clip is still in the library, so its tags and notes stay too.
                ClipLibraryMetadataStore.logger.error("Failed to trash clip during cleanup: \(String(describing: error), privacy: .public)")
            }
        }

        persistMetadata()
        await reload()
    }

    var availableGames: [(name: String, bundleID: String?)] {
        var displayByKey: [String: String] = [:]
        var bundleIDByKey: [String: String] = [:]
        for row in rows {
            guard let gameName = row.userMetadata.normalizedGameName else { continue }
            let key = gameName.lowercased()
            if displayByKey[key] == nil {
                displayByKey[key] = gameName
            }
            if bundleIDByKey[key] == nil,
               let bundleID = row.userMetadata.gameBundleID,
               !bundleID.isEmpty {
                bundleIDByKey[key] = bundleID
            }
        }
        return displayByKey
            .map { (name: $0.value, bundleID: bundleIDByKey[$0.key]) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var availableTags: [String] {
        var displayByKey: [String: String] = [:]
        for row in rows {
            for rawTag in row.userMetadata.tags {
                let clean = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty else { continue }
                let key = clean.lowercased()
                if displayByKey[key] == nil {
                    displayByKey[key] = clean
                }
            }
        }
        return displayByKey.values.sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
    }

    private func updateStorageSummary() {
        storageSummary = ClipLibraryStorageSummary(
            clipCount: rows.count,
            totalBytes: rows.reduce(0) { $0 + $1.info.fileSize },
            oldestClipDate: rows.map(\.info.creationDate).min()
        )
    }

    private func pruneMissingMetadata() {
        let liveKeys = Set(rows.map { ClipLibraryMetadataStore.key(for: $0.info.fileURL) })
        metadataByPath = metadataByPath.filter { liveKeys.contains($0.key) }
        persistMetadata()
    }

    private func persistMetadata() {
        OutputDirectoryAccess.ensureAccessIfNeeded()
        guard let outputDirectory = loadedDirectory, outputDirectory == self.outputDirectory() else { return }
        ClipLibraryMetadataStore.save(metadataByPath, in: outputDirectory)
    }

    private func sanitizedFileBaseName(_ requestedName: String) -> String {
        let illegal = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        return requestedName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: illegal)
            .joined(separator: "-")
    }

    private func uniqueURL(directory: URL, baseName: String, extensionName: String) -> URL {
        var candidate = directory.appendingPathComponent(baseName).appendingPathExtension(extensionName)
        var counter = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(baseName)_\(counter)").appendingPathExtension(extensionName)
            counter += 1
        }
        return candidate
    }
}

private extension DateFormatter {
    static let clipLibraryDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    static let clipGridDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMMdhm")
        return formatter
    }()
}
