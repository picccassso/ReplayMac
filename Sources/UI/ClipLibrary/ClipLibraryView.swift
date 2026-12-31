import SwiftUI
import AppKit
import Capture
import Localization
import Save
import UniformTypeIdentifiers
import Defaults

public struct ClipLibraryView: View {
    @Default(.outputDirectoryPath) private var outputDirectoryPath
    @Default(.clipLibraryLayout) private var layout
    @Default(.clipLibraryGridCardWidth) var gridCardWidth
    @Default(.clipLibraryGroupMode) var groupMode
    @Default(.clipLibrarySortMode) var sortMode
    @Default(.clipLibrarySortDirection) var sortDirection
    @Default(.clipLibrarySortFavoritesFirst) var favoritesFirst
    @Default(.clipLibraryFavoritesOnly) var favoritesOnly
    @Default(.clipLibraryDateFilter) var dateFilter
    @Default(.clipLibrarySelectedTags) var selectedTags
    @Default(.clipLibrarySelectedGames) var selectedGames
    @Default(.clipLibraryDateFormat) var dateFormat
    @Default(.clipLibraryTableDensity) var tableDensity
    @Default(.clipLibraryVisibleColumns) var visibleColumns
    @Default(.clipLibraryGridSubtitleFields) var gridSubtitleFields
    @Default(.clipLibraryGridShowTagBadges) var gridShowTagBadges
    @Default(.clipLibraryGridShowDurationBadge) var gridShowDurationBadge
    @Default(.clipLibraryGridShowFavoriteBadge) var gridShowFavoriteBadge
    @Default(.clipLibraryGridShowGameLabel) var gridShowGameLabel

    @ObservedObject var state: ClipLibraryState
    @ObservedObject var model: ClipLibraryViewModel
    @ObservedObject var windowState: MainWindowState

    @State var gridWidth: CGFloat = 0
    /// Where shift-click and shift-arrow ranges start in the grid (item ID).
    @State var gridAnchorID: ClipSectionItem.ID?
    /// The card arrow keys move from (item ID).
    @State var gridCursorID: ClipSectionItem.ID?
    @FocusState var gridFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var panelAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : .smooth(duration: 0.26)
    }

    public init(windowState: MainWindowState) {
        self.windowState = windowState
        self.state = windowState.library
        self.model = windowState.library.model
    }

    public var body: some View {
        VStack(spacing: 0) {
            if !model.rows.isEmpty {
                librarySummaryHeader
                Divider()
            }
            if visibleRows.isEmpty {
                emptyStateView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if layout == .grid {
                gridView
            } else {
                tableView
            }
        }
        .floatingBottomBar { selectionPanel }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            await model.reload()
        }
        .onReceive(NotificationCenter.default.publisher(for: .replayCapLibraryShouldReload)) { _ in
            Task { await model.reload() }
        }
        .onChange(of: outputDirectoryPath) { _, _ in
            state.selection = []
            state.isDetailsExpanded = false
            state.metadataDraft = .empty
            state.renameDraft = ""
            Task { await model.reload() }
        }
        .onChange(of: windowState.page) { _, page in
            if page == .library { Task { await model.reload() } }
        }
        .onChange(of: model.rows.map(\.id)) { _, _ in pruneSelectionToExistingRows() }
        .onChange(of: state.selection) { _, selection in
            if selection.isEmpty {
                state.isDetailsExpanded = false
            }
            syncDraftFromSelection()
        }
        .onReceive(NotificationCenter.default.publisher(for: .replayCapClipSaved)) { _ in
            Task { await model.reload() }
        }
        .alert(String(localized: "Delete Clip?", bundle: .localization), isPresented: deleteAlertBinding, presenting: state.deleteCandidate) { row in
            Button(String(localized: "Delete", bundle: .localization), role: .destructive) {
                Task {
                    await model.delete(row)
                    state.selection.remove(row.id)
                    state.deleteCandidate = nil
                }
            }
            Button(String(localized: "Cancel", bundle: .localization), role: .cancel) {
                state.deleteCandidate = nil
            }
        } message: { row in
            Text("Move \(row.fileName) to Trash?", bundle: .localization)
        }
        .alert(String(localized: "Delete \(selectedRows.count) Clips?", bundle: .localization), isPresented: $state.bulkDeletePresented) {
            Button(String(localized: "Delete", bundle: .localization), role: .destructive) {
                let targets = selectedRows
                Task {
                    await model.delete(targets)
                    pruneSelectionToExistingRows()
                }
            }
            Button(String(localized: "Cancel", bundle: .localization), role: .cancel) {}
        } message: {
            Text("Move \(selectedRows.count) clips to Trash? Favorites are included.", bundle: .localization)
        }
        .alert(String(localized: "Set Custom Game Name", bundle: .localization), isPresented: customGameAlertBinding) {
            TextField(String(localized: "Game name", bundle: .localization), text: $state.customGameDraft)
            Button(String(localized: "Save", bundle: .localization)) {
                if let targets = state.customGameTargets {
                    model.setGame(name: state.customGameDraft, bundleID: nil, for: targets)
                    syncDraftFromSelection()
                }
                state.customGameTargets = nil
                state.customGameDraft = ""
            }
            Button(String(localized: "Cancel", bundle: .localization), role: .cancel) {
                state.customGameTargets = nil
                state.customGameDraft = ""
            }
        } message: {
            Text("Enter a game name to assign to the selected clip(s).", bundle: .localization)
        }
        .sheet(isPresented: previewSheetBinding) {
            if let previewURL = state.previewURL {
                ClipPreviewView(url: previewURL) {
                    state.previewURL = nil
                }
            }
        }
        .sheet(isPresented: $state.cleanupSheetPresented) {
            VStack(spacing: 0) {
                if !windowState.editors.isEmpty || windowState.exports.isBusy {
                    Text("Clips currently being edited or exported are kept.", bundle: .localization)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 16)
                }
                ClipCleanupView(summary: model.storageSummary) { action in
                    Task {
                        await model.cleanup(action)
                        pruneSelectionToExistingRows()
                        state.cleanupSheetPresented = false
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var selectionPanel: some View {
        Group {
            if state.selection.count > 1 {
                panel { batchBarView(for: selectedRows) }
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            } else if let row = singleSelectedRow {
                panel { bottomBarView(for: row) }
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(panelAnimation, value: state.selection.isEmpty)
        .animation(panelAnimation, value: state.selection.count > 1)
        .animation(panelAnimation, value: state.isDetailsExpanded)
    }

    /// Selection details float over the library as a compact glass bar. Its own
    /// buttons stay bordered, since glass controls on glass lose contrast.
    private func panel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: 820)
            .glassPanel()
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .buttonStyle(.bordered)
    }

    private var hasActiveFilters: Bool {
        favoritesOnly || dateFilter != .all || !selectedTags.isEmpty || !selectedGames.isEmpty
    }

    private var librarySummaryHeader: some View {
        let summary = model.storageSummary
        let clips = summary.clipCount == 1
            ? String(localized: "1 clip", bundle: .localization)
            : String(localized: "\(summary.clipCount) clips", bundle: .localization)
        let size = ByteCountFormatter.string(fromByteCount: summary.totalBytes, countStyle: .file)
        let matchingRows = visibleRows
        let sections = visibleSections
        let allCollapsed = !sections.isEmpty && sections.allSatisfy { state.isSectionCollapsed($0.id) }

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if hasActiveFilters || !state.searchText.isEmpty {
                    let filteredCount = matchingRows.count
                    let filteredBytes = matchingRows.reduce(Int64(0)) { $0 + $1.info.fileSize }
                    let filteredSize = ByteCountFormatter.string(fromByteCount: filteredBytes, countStyle: .file)
                    Image(systemName: !state.searchText.isEmpty ? "magnifyingglass" : "line.3.horizontal.decrease.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.accent)
                    Text("\(filteredCount) matching · \(filteredSize)", bundle: .localization)
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("(\(clips) · \(size) total)", bundle: .localization)
                        .foregroundStyle(AppTheme.textSecondary)
                } else {
                    Image(systemName: "film.stack")
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.accent)
                    Text("\(clips) · \(size)")
                        .foregroundStyle(AppTheme.textSecondary)
                }

                Spacer()

                if groupMode != .none, sections.count > 1 {
                    Button {
                        if allCollapsed {
                            state.expandAllSections()
                        } else {
                            state.collapseSections(sections.map(\.id))
                        }
                    } label: {
                        Label(
                            allCollapsed
                                ? String(localized: "Expand All", bundle: .localization)
                                : String(localized: "Collapse All", bundle: .localization),
                            systemImage: allCollapsed ? "chevron.down.square" : "chevron.right.square"
                        )
                        .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(AppTheme.textSecondary)
                    .help(
                        allCollapsed
                            ? String(localized: "Expand all sections", bundle: .localization)
                            : String(localized: "Collapse all sections", bundle: .localization)
                    )
                }

                if layout == .grid {
                    gridSizeSlider
                }
            }

            if hasActiveFilters {
                activeFilterChipsBar
            }
        }
        .font(.system(size: 11, weight: .medium, design: .rounded))
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(AppTheme.backgroundSecondary.opacity(0.35))
    }

    private var activeFilterChipsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if favoritesOnly {
                    filterChip(title: String(localized: "Favorites", bundle: .localization), systemImage: "star.fill", tint: .yellow) {
                        favoritesOnly = false
                    }
                }
                if dateFilter != .all {
                    filterChip(title: dateFilter.title, systemImage: "calendar", tint: AppTheme.accent) {
                        dateFilter = .all
                    }
                }
                ForEach(selectedGames, id: \.self) { game in
                    filterChip(title: game, systemImage: "gamecontroller.fill", tint: AppTheme.accent) {
                        selectedGames.removeAll { $0.caseInsensitiveCompare(game) == .orderedSame }
                    }
                }
                ForEach(selectedTags, id: \.self) { tag in
                    filterChip(title: tag, systemImage: "tag.fill", tint: AppTheme.accent) {
                        selectedTags.removeAll { $0.caseInsensitiveCompare(tag) == .orderedSame }
                    }
                }
                Button(String(localized: "Clear Filters", bundle: .localization)) {
                    ClipLibraryViewOptions.resetFilters()
                }
                .buttonStyle(.plain)
                .foregroundStyle(AppTheme.accent)
                .padding(.leading, 4)
            }
        }
    }

    private func filterChip(
        title: String,
        systemImage: String,
        tint: Color,
        onRemove: @escaping () -> Void
    ) -> some View {
        Button(action: onRemove) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .foregroundStyle(AppTheme.textPrimary)
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(AppTheme.textSecondary)
            }
            .font(.system(size: 10.5, weight: .medium, design: .rounded))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(AppTheme.accent.opacity(0.1), in: Capsule())
            .overlay(Capsule().stroke(AppTheme.accent.opacity(0.22), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .help(String(localized: "Remove \(title) filter", bundle: .localization))
    }

    @ViewBuilder
    private var emptyStateView: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [AppTheme.accent.opacity(0.15), AppTheme.accentSecondary.opacity(0.1)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 100, height: 100)

                Image(systemName: "film.stack")
                    .font(.system(size: 40, weight: .medium))
                    .foregroundStyle(AppTheme.accentGradient)
            }

            VStack(spacing: 6) {
                Text(
                    model.rows.isEmpty
                        ? String(localized: "No Clips Yet", bundle: .localization)
                        : String(localized: "No Matching Clips", bundle: .localization)
                )
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(AppTheme.textPrimary)

                Text(
                    model.rows.isEmpty
                        ? String(localized: "Saved clips will appear here.", bundle: .localization)
                        : String(localized: "Try another search or adjust your active filters.", bundle: .localization)
                )
                    .font(.system(size: 13, weight: .regular, design: .rounded))
                    .foregroundStyle(AppTheme.textSecondary)
            }

            if !model.rows.isEmpty && (hasActiveFilters || !state.searchText.isEmpty) {
                Button(String(localized: "Reset Filters", bundle: .localization)) {
                    state.searchText = ""
                    ClipLibraryViewOptions.resetFilters()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }


    @ViewBuilder
    func clipContextMenu(for targets: [ClipRow]) -> some View {
        if !targets.isEmpty {
            if let row = targets.first, targets.count == 1 {
                Button(String(localized: "Quick Preview", bundle: .localization)) { state.previewURL = row.info.fileURL }
                Button(String(localized: "Trim & Export…", bundle: .localization)) { openTrim(row.info.fileURL) }
                Button(String(localized: "Export as GIF…", bundle: .localization)) { exportWholeClipGIF(for: row) }
                    .disabled(windowState.exports.isBusy || !canExportGIF(row))
                Button(String(localized: "Edit Info…", bundle: .localization)) { editInfo(for: row) }
                Button(String(localized: "Copy File", bundle: .localization)) { copyFile(row.info.fileURL) }
            }
            Menu(String(localized: "Set Game…", bundle: .localization)) {
                setGameMenuContent(for: targets)
            }
            Button(String(localized: "Reveal in Finder", bundle: .localization)) {
                NSWorkspace.shared.activateFileViewerSelecting(targets.map(\.info.fileURL))
            }
            Divider()
            Button(
                targets.count == 1
                    ? String(localized: "Delete Clip", bundle: .localization)
                    : String(localized: "Delete \(targets.count) Clips", bundle: .localization),
                role: .destructive
            ) {
                requestDelete(targets)
            }
            .disabled(targets.contains { windowState.isProtected($0.info.fileURL) })
        }
    }


    /// Routes a delete request to the single- or bulk-confirmation alert.
    /// Selection is synced first so the bulk alert (which reads `selectedRows`)
    /// targets exactly what was right-clicked.
    func requestDelete(_ targets: [ClipRow]) {
        guard windowState.isLibraryFrontmost, !targets.isEmpty, !targets.contains(where: { windowState.isProtected($0.info.fileURL) }) else { return }
        if targets.count == 1 {
            state.deleteCandidate = targets[0]
        } else {
            state.selection = Set(targets.map(\.id))
            state.bulkDeletePresented = true
        }
    }

    func editInfo(for row: ClipRow) {
        selectOnly(row)
        state.isDetailsExpanded = true
    }

    private func bottomBarView(for row: ClipRow) -> some View {
        let isProtected = windowState.isProtected(row.info.fileURL)
        let isCopied = state.copiedFilePath == row.info.fileURL.path
        let hasMetadataBadge = !row.userMetadata.tags.isEmpty || !row.userMetadata.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let isExportingThisClip = windowState.exports.isBusy
            && windowState.exports.sourceURL == ExternalVideoOpenPolicy.canonicalURL(for: row.info.fileURL)

        return VStack(spacing: 10) {
            HStack(spacing: 8) {
                Button {
                    model.toggleFavorite(row)
                    syncDraftFromSelection()
                } label: {
                    Image(systemName: row.userMetadata.isFavorite ? "star.fill" : "star")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(row.userMetadata.isFavorite ? .yellow : AppTheme.textSecondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(
                    row.userMetadata.isFavorite
                        ? String(localized: "Remove favorite", bundle: .localization)
                        : String(localized: "Mark favorite", bundle: .localization)
                )
                .accessibilityLabel(
                    row.userMetadata.isFavorite
                        ? String(localized: "Remove favorite", bundle: .localization)
                        : String(localized: "Mark favorite", bundle: .localization)
                )

                HStack(spacing: 6) {
                    Text(row.displayTitle)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if !state.isDetailsExpanded, !row.userMetadata.tags.isEmpty {
                        Text(
                            row.userMetadata.tags.count == 1
                                ? String(localized: "1 tag", bundle: .localization)
                                : String(localized: "\(row.userMetadata.tags.count) tags", bundle: .localization)
                        )
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(AppTheme.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(AppTheme.accent.opacity(0.12), in: Capsule())
                            .fixedSize()
                    }

                    if isExportingThisClip {
                        HStack(spacing: 4) {
                            ProgressView().controlSize(.mini)
                            Text(
                                windowState.exports.title.isEmpty
                                    ? String(localized: "Exporting", bundle: .localization)
                                    : windowState.exports.title
                            )
                        }
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(AppTheme.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(AppTheme.accent.opacity(0.12), in: Capsule())
                        .fixedSize()
                    }
                }

                Spacer(minLength: 8)

                Button {
                    state.previewURL = row.info.fileURL
                } label: {
                    Label(String(localized: "Preview", bundle: .localization), systemImage: "play.fill")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.accent)
                .controlSize(.small)
                .help(String(localized: "Quick preview", bundle: .localization))

                Menu {
                    Button {
                        openTrim(row.info.fileURL)
                    } label: {
                        Label(String(localized: "Trim & Export…", bundle: .localization), systemImage: "scissors")
                    }
                    Button {
                        exportWholeClipGIF(for: row)
                    } label: {
                        Label(String(localized: "Export as GIF…", bundle: .localization), systemImage: "photo.stack")
                    }
                    .disabled(windowState.exports.isBusy || !canExportGIF(row))
                } label: {
                    Label(String(localized: "Trim", bundle: .localization), systemImage: "scissors")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                } primaryAction: {
                    openTrim(row.info.fileURL)
                }
                .controlSize(.small)
                .fixedSize()
                .help(String(localized: "Trim or crop the clip, choose an audio track, or export the whole clip as a GIF", bundle: .localization))

                Button {
                    copyFile(row.info.fileURL)
                } label: {
                    Label(
                        isCopied
                            ? String(localized: "Copied", bundle: .localization)
                            : String(localized: "Copy", bundle: .localization),
                        systemImage: isCopied ? "checkmark" : "doc.on.doc"
                    )
                        .labelStyle(.iconOnly)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                }
                .controlSize(.small)
                .help(
                    isCopied
                        ? String(localized: "Copied to clipboard", bundle: .localization)
                        : String(localized: "Copy file to clipboard", bundle: .localization)
                )
                .accessibilityLabel(
                    isCopied
                        ? String(localized: "Copied file", bundle: .localization)
                        : String(localized: "Copy file", bundle: .localization)
                )

                ShareLink(item: row.info.fileURL) {
                    Label(String(localized: "Share", bundle: .localization), systemImage: "square.and.arrow.up")
                        .labelStyle(.iconOnly)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                }
                .controlSize(.small)
                .help(String(localized: "Share clip", bundle: .localization))
                .accessibilityLabel(String(localized: "Share clip", bundle: .localization))

                Button {
                    state.isDetailsExpanded.toggle()
                } label: {
                    Label(String(localized: "Info", bundle: .localization), systemImage: state.isDetailsExpanded || hasMetadataBadge ? "info.circle.fill" : "info.circle")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                }
                .controlSize(.small)
                .tint(state.isDetailsExpanded ? AppTheme.accent : nil)
                .help(
                    state.isDetailsExpanded
                        ? String(localized: "Hide clip details", bundle: .localization)
                        : String(localized: "Rename clip or edit tags and notes", bundle: .localization)
                )

                Button(role: .destructive) {
                    requestDelete([row])
                } label: {
                    Label(String(localized: "Delete", bundle: .localization), systemImage: "trash")
                        .labelStyle(.iconOnly)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                }
                .controlSize(.small)
                .tint(AppTheme.danger)
                .disabled(isProtected)
                .help(String(localized: "Move this clip to Trash", bundle: .localization))
                .accessibilityLabel(String(localized: "Delete clip", bundle: .localization))

                Button {
                    state.selection = []
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(String(localized: "Clear selection", bundle: .localization))
                .accessibilityLabel(String(localized: "Clear selection", bundle: .localization))
            }

            if state.isDetailsExpanded {
                Divider()

                VStack(spacing: 8) {
                    HStack(spacing: 10) {
                        TextField(String(localized: "Display title", bundle: .localization), text: $state.metadataDraft.displayName)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { saveChanges(for: row) }

                        TextField(String(localized: "File name", bundle: .localization), text: $state.renameDraft)
                            .textFieldStyle(.roundedBorder)
                            .disabled(isProtected)
                            .onSubmit { saveChanges(for: row) }

                        Menu {
                            setGameMenuContent(for: [row])
                        } label: {
                            Label(
                                row.gameLabel ?? String(localized: "Game", bundle: .localization),
                                systemImage: row.gameLabel != nil ? "gamecontroller.fill" : "gamecontroller"
                            )
                            .lineLimit(1)
                        }
                        .controlSize(.small)
                        .fixedSize()
                        .help(String(localized: "Assign or clear game", bundle: .localization))
                    }

                    HStack(spacing: 10) {
                        TextField(String(localized: "Tags, comma separated", bundle: .localization), text: Binding(
                            get: { state.metadataDraft.tags.joined(separator: ", ") },
                            set: { state.metadataDraft.tags = Self.parseTags($0) }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { saveChanges(for: row) }

                        TextField(String(localized: "Notes", bundle: .localization), text: $state.metadataDraft.notes)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { saveChanges(for: row) }

                        Button(String(localized: "Save", bundle: .localization)) {
                            saveChanges(for: row)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AppTheme.accent)
                        .controlSize(.small)
                        .disabled(!hasUnsavedChanges(for: row))
                    }
                }
                .font(.system(size: 12, weight: .regular, design: .rounded))
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98, anchor: .bottom)))
            }
        }
    }

    private func batchBarView(for rows: [ClipRow]) -> some View {
        HStack(spacing: 8) {
            Text("\(rows.count) selected", bundle: .localization)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(AppTheme.textPrimary)
                .fixedSize()

            Button {
                model.setFavorite(rows, to: true)
            } label: {
                Label(String(localized: "Favorite", bundle: .localization), systemImage: "star.fill")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
            }
            .controlSize(.small)

            Button {
                model.setFavorite(rows, to: false)
            } label: {
                Label(String(localized: "Unfavorite", bundle: .localization), systemImage: "star.slash")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
            }
            .controlSize(.small)

            Menu {
                setGameMenuContent(for: rows)
            } label: {
                Label(String(localized: "Game", bundle: .localization), systemImage: "gamecontroller")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
            }
            .controlSize(.small)
            .fixedSize()

            ShareLink(items: rows.map(\.info.fileURL)) {
                Label(String(localized: "Share", bundle: .localization), systemImage: "square.and.arrow.up")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
            }
            .controlSize(.small)

            TextField(String(localized: "Add tag…", bundle: .localization), text: $state.bulkTagDraft)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, weight: .regular, design: .rounded))
                .frame(minWidth: 110, maxWidth: 180)
                .onSubmit { applyBulkTag(to: rows) }

            Button(String(localized: "Add", bundle: .localization)) {
                applyBulkTag(to: rows)
            }
            .controlSize(.small)
            .disabled(state.bulkTagDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            Spacer(minLength: 4)

            Button(role: .destructive) {
                requestDelete(rows)
            } label: {
                Label(String(localized: "Delete \(rows.count)", bundle: .localization), systemImage: "trash")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
            }
            .controlSize(.small)
            .tint(AppTheme.danger)
            .disabled(rows.contains { windowState.isProtected($0.info.fileURL) })

            Button {
                state.selection = []
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(String(localized: "Clear selection", bundle: .localization))
            .accessibilityLabel(String(localized: "Clear selection", bundle: .localization))
        }
    }

    private func applyBulkTag(to rows: [ClipRow]) {
        let tag = state.bulkTagDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty else { return }
        model.addTag(tag, to: rows)
        state.bulkTagDraft = ""
    }

    var selectedRows: [ClipRow] {
        model.rows.filter { state.selection.contains($0.id) }
    }

    var singleSelectedRow: ClipRow? {
        guard state.selection.count == 1 else { return nil }
        return model.rows.first(where: { state.selection.contains($0.id) })
    }

    private func pruneSelectionToExistingRows() {
        state.selection = state.selection.filter { id in model.rows.contains(where: { $0.id == id }) }
    }

    var queryOptions: ClipLibraryQueryOptions {
        ClipLibraryQueryOptions(
            groupMode: groupMode,
            sortMode: sortMode,
            sortDirection: sortDirection,
            favoritesFirst: favoritesFirst,
            favoritesOnly: favoritesOnly,
            dateFilter: dateFilter,
            selectedTags: selectedTags,
            selectedGames: selectedGames,
            searchText: state.searchText
        )
    }

    var gridDisplayOptions: ClipGridDisplayOptions {
        ClipGridDisplayOptions(
            showTagBadges: gridShowTagBadges,
            showDurationBadge: gridShowDurationBadge,
            showFavoriteBadge: gridShowFavoriteBadge,
            showGameLabel: gridShowGameLabel && groupMode != .game,
            subtitleFields: gridSubtitleFields,
            dateFormat: dateFormat
        )
    }

    var visibleSections: [ClipSection] {
        ClipLibraryQuery.sections(from: model.rows, options: queryOptions)
    }

    var visibleRows: [ClipRow] {
        var seen = Set<String>()
        var result: [ClipRow] = []
        for section in visibleSections {
            for item in section.items where seen.insert(item.clipID).inserted {
                result.append(item.row)
            }
        }
        return result
    }

    func syncDraftFromSelection() {
        guard let row = singleSelectedRow else {
            state.metadataDraft = .empty
            state.renameDraft = ""
            return
        }
        state.metadataDraft = row.userMetadata
        state.renameDraft = row.fileNameWithoutExtension
    }

    private func hasUnsavedChanges(for row: ClipRow) -> Bool {
        var draft = state.metadataDraft
        draft.isFavorite = row.userMetadata.isFavorite
        draft.gameName = row.userMetadata.gameName
        draft.gameBundleID = row.userMetadata.gameBundleID
        let metadataChanged = draft != row.userMetadata
        let trimmedRename = state.renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let renameChanged = !windowState.isProtected(row.info.fileURL)
            && !trimmedRename.isEmpty
            && trimmedRename != row.fileNameWithoutExtension
        return metadataChanged || renameChanged
    }

    private func saveChanges(for row: ClipRow) {
        var metadata = state.metadataDraft
        metadata.isFavorite = row.userMetadata.isFavorite
        metadata.gameName = row.userMetadata.gameName
        metadata.gameBundleID = row.userMetadata.gameBundleID
        state.metadataDraft = metadata

        let trimmedRename = state.renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let canRename = !windowState.isProtected(row.info.fileURL) && !trimmedRename.isEmpty
        if canRename, trimmedRename != row.fileNameWithoutExtension {
            let oldID = row.id
            if let newID = model.rename(row, to: trimmedRename, metadata: metadata) {
                state.selection = [newID]
            } else {
                state.selection = [oldID]
            }
            syncDraftFromSelection()
        } else {
            model.updateMetadata(for: row, metadata: metadata)
            syncDraftFromSelection()
        }
    }

    private func canExportGIF(_ row: ClipRow) -> Bool {
        row.info.duration.isFinite && row.info.duration > 0
    }

    private func exportWholeClipGIF(for row: ClipRow) {
        let sourceURL = row.info.fileURL
        let end = row.info.duration.isFinite ? row.info.duration : 0
        guard end > 0 else { return }
        windowState.exports.start(source: sourceURL, title: String(localized: "Exporting GIF", bundle: .localization), origin: .mainWindow) {
            let suggestedURL = GIFExporter.uniqueOutputURL(basedOn: sourceURL)
            guard let outputURL = await ExportDestinationPicker.chooseDestination(
                suggestedURL: suggestedURL, contentType: .gif, title: String(localized: "Export GIF", bundle: .localization)
            ) else { return nil }
            return try await ClipExportCoordinator.write(source: sourceURL, destination: outputURL) { staged in
                try await GIFExporter.export(sourceURL: sourceURL, startSeconds: 0, endSeconds: end, to: staged)
            }
        }
    }

    func copyFile(_ url: URL) {
        guard ClipSharing.copyFileToPasteboard(url) else {
            return
        }

        let copiedPath = url.path
        state.copiedFilePath = copiedPath
        Task {
            try? await Task.sleep(for: .seconds(2))
            guard state.copiedFilePath == copiedPath else { return }
            state.copiedFilePath = nil
        }
    }

    static func parseTags(_ text: String) -> [String] {
        text
            .split(whereSeparator: { $0 == "," || $0 == "，" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .uniquedCaseInsensitive()
    }

    @ViewBuilder
    func setGameMenuContent(for targets: [ClipRow]) -> some View {
        let libraryGames = model.availableGames
        if !libraryGames.isEmpty {
            Section(String(localized: "Games in Library", bundle: .localization)) {
                ForEach(libraryGames, id: \.name) { game in
                    let isCurrent = !targets.isEmpty && targets.allSatisfy {
                        $0.gameLabel?.caseInsensitiveCompare(game.name) == .orderedSame
                    }
                    Button {
                        model.setGame(name: game.name, bundleID: game.bundleID, for: targets)
                        syncDraftFromSelection()
                    } label: {
                        if isCurrent {
                            Label(game.name, systemImage: "checkmark")
                        } else {
                            Text(game.name)
                        }
                    }
                }
            }
        }

        let runningApps = runningAppsForGameMenu()
        if !runningApps.isEmpty {
            let manualIDs = Set(Defaults[.autoRecordGameBundleIDs])
            let excludedIDs = Set(Defaults[.autoRecordExcludedBundleIDs])
            Section(String(localized: "Running Apps", bundle: .localization)) {
                ForEach(runningApps) { app in
                    let recognized = GameAppClassifier.isGame(
                        bundleIdentifier: app.bundleID,
                        category: app.category,
                        manualBundleIDs: manualIDs,
                        excludedBundleIDs: excludedIDs
                    )
                    if recognized {
                        Button(app.name) {
                            model.setGame(name: app.name, bundleID: app.bundleID, for: targets)
                            syncDraftFromSelection()
                        }
                    } else {
                        Menu(app.name) {
                            Button(
                                targets.count == 1
                                    ? String(localized: "Just This Clip", bundle: .localization)
                                    : String(localized: "Just These Clips", bundle: .localization)
                            ) {
                                model.setGame(name: app.name, bundleID: app.bundleID, for: targets)
                                syncDraftFromSelection()
                            }
                            Button(String(localized: "Set & Always Detect as Game", bundle: .localization)) {
                                if !Defaults[.autoRecordGameBundleIDs].contains(app.bundleID) {
                                    Defaults[.autoRecordGameBundleIDs].append(app.bundleID)
                                }
                                Defaults[.autoRecordExcludedBundleIDs].removeAll { $0 == app.bundleID }
                                model.setGame(name: app.name, bundleID: app.bundleID, for: targets)
                                syncDraftFromSelection()
                            }
                        }
                    }
                }
            }
        }

        Divider()

        Button(String(localized: "Custom Game Name…", bundle: .localization)) {
            state.customGameDraft = targets.count == 1 ? (targets[0].gameLabel ?? "") : ""
            state.customGameTargets = targets
        }

        if targets.contains(where: { $0.gameLabel != nil }) {
            Divider()
            Button(String(localized: "Clear Game", bundle: .localization), role: .destructive) {
                model.setGame(name: nil, bundleID: nil, for: targets)
                syncDraftFromSelection()
            }
        }
    }

    private struct RunningGameMenuOption: Identifiable {
        let bundleID: String
        let name: String
        let category: String?
        var id: String { bundleID }
    }

    private func runningAppsForGameMenu() -> [RunningGameMenuOption] {
        let ownID = Bundle.main.bundleIdentifier
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> RunningGameMenuOption? in
                guard let bundleID = app.bundleIdentifier,
                      bundleID != ownID,
                      !GameAppClassifier.defaultIgnoredSystemBundleIDs.contains(bundleID),
                      seen.insert(bundleID).inserted else {
                    return nil
                }
                let category = app.bundleURL.flatMap {
                    Bundle(url: $0)?.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String
                }
                return RunningGameMenuOption(
                    bundleID: bundleID,
                    name: app.localizedName ?? bundleID,
                    category: category
                )
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var customGameAlertBinding: Binding<Bool> {
        Binding(
            get: { state.customGameTargets != nil },
            set: { isPresented in
                if !isPresented {
                    state.customGameTargets = nil
                    state.customGameDraft = ""
                }
            }
        )
    }

    private var deleteAlertBinding: Binding<Bool> {
        Binding(
            get: { state.deleteCandidate != nil },
            set: { isPresented in
                if !isPresented {
                    state.deleteCandidate = nil
                }
            }
        )
    }

    private var previewSheetBinding: Binding<Bool> {
        Binding(
            get: { state.previewURL != nil },
            set: { isPresented in
                if !isPresented {
                    state.previewURL = nil
                }
            }
        )
    }

    func openTrim(_ url: URL) {
        windowState.openEditor(url)
    }

}

private enum ClipSharing {
    static func copyFileToPasteboard(_ url: URL) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.writeObjects([url as NSURL])
    }
}

private extension Array where Element == String {
    func uniquedCaseInsensitive() -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for value in self {
            let key = value.lowercased()
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            result.append(value)
        }
        return result
    }
}
