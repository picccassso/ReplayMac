import SwiftUI
import Defaults
import Localization

/// Supplies the library's search field and actions to the window toolbar.
/// The library view itself stays alive behind other pages to keep its state,
/// so its toolbar comes from this separate view, which exists only while the
/// library is frontmost.
struct ClipLibraryToolbarHost: View {
    @ObservedObject var state: ClipLibraryState
    @ObservedObject var model: ClipLibraryViewModel
    @Default(.clipLibraryLayout) private var layout
    @Default(.clipLibraryGroupMode) private var groupMode
    @Default(.clipLibrarySortMode) private var sortMode
    @Default(.clipLibrarySortDirection) private var sortDirection
    @Default(.clipLibrarySortFavoritesFirst) private var favoritesFirst
    @Default(.clipLibraryFavoritesOnly) private var favoritesOnly
    @Default(.clipLibraryDateFilter) private var dateFilter
    @Default(.clipLibrarySelectedTags) private var selectedTags
    @Default(.clipLibrarySelectedGames) private var selectedGames

    init(state: ClipLibraryState) {
        self.state = state
        self.model = state.model
    }

    private var hasActiveFilters: Bool {
        favoritesOnly || dateFilter != .all || !selectedTags.isEmpty || !selectedGames.isEmpty
    }

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .background {
                refreshShortcutHost
            }
            .searchable(text: $state.searchText, placement: .toolbar, prompt: String(localized: "Search clips, games, tags, notes", bundle: .localization))
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Picker(String(localized: "View", bundle: .localization), selection: $layout) {
                        ForEach(ClipLibraryLayout.allCases) { layout in
                            Label(layout.title, systemImage: layout.systemImage).tag(layout)
                        }
                    }
                    .pickerStyle(.segmented)
                    .help(String(localized: "Show clips as a list or a grid", bundle: .localization))
                }

                ToolbarItemGroup(placement: .primaryAction) {
                    Menu {
                        Picker(String(localized: "Group By", bundle: .localization), selection: $groupMode) {
                            ForEach(ClipGroupMode.allCases) { mode in
                                Label(mode.title, systemImage: mode.systemImage).tag(mode)
                            }
                        }
                        .pickerStyle(.inline)

                        Divider()

                        Picker(String(localized: "Sort By", bundle: .localization), selection: sortModeBinding) {
                            ForEach(ClipSortMode.allCases) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.inline)

                        Picker(String(localized: "Order", bundle: .localization), selection: $sortDirection) {
                            Text(sortMode.directionLabel(for: .descending)).tag(ClipSortDirection.descending)
                            Text(sortMode.directionLabel(for: .ascending)).tag(ClipSortDirection.ascending)
                        }
                        .pickerStyle(.inline)

                        Divider()

                        Toggle(String(localized: "Favorites First", bundle: .localization), isOn: $favoritesFirst)
                    } label: {
                        Label(String(localized: "Group & Sort", bundle: .localization), systemImage: "arrow.up.arrow.down")
                    }
                    .help(String(localized: "Group and sort clips", bundle: .localization))

                    Menu {
                        Toggle(String(localized: "Favorites Only", bundle: .localization), isOn: $favoritesOnly)

                        Divider()

                        Picker(String(localized: "Date Range", bundle: .localization), selection: $dateFilter) {
                            ForEach(ClipDateFilter.allCases) { filter in
                                Text(filter.title).tag(filter)
                            }
                        }
                        .pickerStyle(.inline)

                        Divider()

                        let availableGames = model.availableGames
                        if !availableGames.isEmpty || !selectedGames.isEmpty {
                            Menu(String(localized: "Game", bundle: .localization)) {
                                ForEach(availableGames, id: \.name) { game in
                                    Toggle(game.name, isOn: gameBinding(game.name))
                                }
                                if !selectedGames.isEmpty {
                                    Divider()
                                    Button(String(localized: "Clear Selected Games", bundle: .localization)) {
                                        selectedGames = []
                                    }
                                }
                            }
                        }

                        Menu(String(localized: "Tags", bundle: .localization)) {
                            let tags = model.availableTags
                            if tags.isEmpty {
                                Text("No tags yet", bundle: .localization)
                            } else {
                                ForEach(tags, id: \.self) { tag in
                                    Toggle(tag, isOn: tagBinding(tag))
                                }
                                if !selectedTags.isEmpty {
                                    Divider()
                                    Button(String(localized: "Clear Selected Tags", bundle: .localization)) {
                                        selectedTags = []
                                    }
                                }
                            }
                        }

                        if hasActiveFilters {
                            Divider()
                            Button(String(localized: "Clear All Filters", bundle: .localization)) {
                                ClipLibraryViewOptions.resetFilters()
                            }
                        }
                    } label: {
                        Label(
                            String(localized: "Filter", bundle: .localization),
                            systemImage: hasActiveFilters
                                ? "line.3.horizontal.decrease.circle.fill"
                                : "line.3.horizontal.decrease.circle"
                        )
                    }
                    .help(
                        hasActiveFilters
                            ? String(localized: "Filter clips (active)", bundle: .localization)
                            : String(localized: "Filter clips", bundle: .localization)
                    )

                    Button {
                        state.viewOptionsPresented.toggle()
                    } label: {
                        Label(String(localized: "View Options", bundle: .localization), systemImage: "slider.horizontal.3")
                    }
                    .keyboardShortcut("j", modifiers: .command)
                    .help(String(localized: "Show View Options (⌘J)", bundle: .localization))
                    .popover(isPresented: $state.viewOptionsPresented, arrowEdge: .bottom) {
                        ClipLibraryViewOptionsPopover()
                    }
                }

                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button(String(localized: "Refresh", bundle: .localization), systemImage: "arrow.clockwise") {
                            reloadLibrary()
                        }
                        .keyboardShortcut("r", modifiers: .command)

                        Divider()

                        Button(String(localized: "Clean Up…", bundle: .localization), systemImage: "externaldrive.badge.minus") {
                            state.cleanupSheetPresented = true
                        }
                        .disabled(model.rows.isEmpty)
                    } label: {
                        Label(String(localized: "More", bundle: .localization), systemImage: "ellipsis.circle")
                    }
                    .help(String(localized: "Refresh or clean up clips", bundle: .localization))
                }
            }
    }

    /// Keeps ⌘R active while the More menu is closed (menu item shortcuts in a
    /// closed toolbar Menu may not register until the menu is opened on macOS).
    private var refreshShortcutHost: some View {
        Button(String(localized: "Refresh", bundle: .localization)) {
            reloadLibrary()
        }
        .buttonStyle(.plain)
        .keyboardShortcut("r", modifiers: .command)
        .opacity(0)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
        .focusable(false)
        .accessibilityHidden(true)
    }

    private func reloadLibrary() {
        Task { await model.reload() }
    }

    private var sortModeBinding: Binding<ClipSortMode> {
        Binding(
            get: { sortMode },
            set: { newMode in
                guard newMode != sortMode else { return }
                sortMode = newMode
                sortDirection = newMode.defaultDirection
            }
        )
    }

    private func gameBinding(_ gameName: String) -> Binding<Bool> {
        Binding(
            get: { selectedGames.contains(where: { $0.caseInsensitiveCompare(gameName) == .orderedSame }) },
            set: { enabled in
                if enabled {
                    if !selectedGames.contains(where: { $0.caseInsensitiveCompare(gameName) == .orderedSame }) {
                        selectedGames.append(gameName)
                    }
                } else {
                    selectedGames.removeAll { $0.caseInsensitiveCompare(gameName) == .orderedSame }
                }
            }
        )
    }

    private func tagBinding(_ tag: String) -> Binding<Bool> {
        Binding(
            get: { selectedTags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) },
            set: { enabled in
                if enabled {
                    if !selectedTags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
                        selectedTags.append(tag)
                    }
                } else {
                    selectedTags.removeAll { $0.caseInsensitiveCompare(tag) == .orderedSame }
                }
            }
        )
    }
}
