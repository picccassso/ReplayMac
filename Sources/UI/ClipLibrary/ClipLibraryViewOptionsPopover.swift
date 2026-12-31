import SwiftUI
import Defaults
import Localization

struct ClipLibraryViewOptionsPopover: View {
    @Default(.clipLibraryLayout) private var layout
    @Default(.clipLibraryDateFormat) private var dateFormat
    @Default(.clipLibraryGridCardWidth) private var gridCardWidth
    @Default(.clipLibraryGridShowTagBadges) private var showTagBadges
    @Default(.clipLibraryGridShowDurationBadge) private var showDurationBadge
    @Default(.clipLibraryGridShowFavoriteBadge) private var showFavoriteBadge
    @Default(.clipLibraryGridShowGameLabel) private var showGameLabel
    @Default(.clipLibraryGridSubtitleFields) private var gridSubtitleFields
    @Default(.clipLibraryTableDensity) private var tableDensity
    @Default(.clipLibraryVisibleColumns) private var visibleColumns

    private let twoColumns = [
        GridItem(.flexible(), alignment: .leading),
        GridItem(.flexible(), alignment: .leading)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("View Options", bundle: .localization)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Button(String(localized: "Reset", bundle: .localization)) {
                    ClipLibraryViewOptions.resetDisplayOptions()
                }
                .buttonStyle(.link)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .help(String(localized: "Restore default display options", bundle: .localization))
            }

            Divider()

            sectionHeader(String(localized: "Dates", bundle: .localization))
            labeledPicker(String(localized: "Format", bundle: .localization), selection: $dateFormat) {
                ForEach(ClipDateFormatStyle.allCases) { style in
                    Text(style.title).tag(style)
                }
            }

            Divider()

            if layout == .grid {
                gridOptionsSection
            } else {
                listOptionsSection
            }
        }
        .padding(14)
        .frame(width: 304, alignment: .leading)
        .presentationBackground(Color(nsColor: .windowBackgroundColor))
    }

    private var gridOptionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(String(localized: "Grid Display", bundle: .localization))

            HStack(spacing: 8) {
                Text("Card size", bundle: .localization)
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: 66, alignment: .leading)
                Slider(value: $gridCardWidth, in: ClipGridMetrics.cardWidthRange)
                    .controlSize(.small)
                Text("\(Int(gridCardWidth))pt")
                    .font(.system(size: 11, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: 36, alignment: .trailing)
            }

            Text("Thumbnail overlays", bundle: .localization)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(AppTheme.textSecondary)

            LazyVGrid(columns: twoColumns, alignment: .leading, spacing: 6) {
                Toggle(String(localized: "Tags", bundle: .localization), isOn: $showTagBadges)
                Toggle(String(localized: "Duration", bundle: .localization), isOn: $showDurationBadge)
                Toggle(String(localized: "Favorite star", bundle: .localization), isOn: $showFavoriteBadge)
                Toggle(String(localized: "Game", bundle: .localization), isOn: $showGameLabel)
            }
            .toggleStyle(.checkbox)
            .font(.system(size: 12, design: .rounded))

            Text("Card subtitle", bundle: .localization)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(AppTheme.textSecondary)

            LazyVGrid(columns: twoColumns, alignment: .leading, spacing: 6) {
                ForEach(ClipGridSubtitleField.allCases) { field in
                    Toggle(field.title, isOn: subtitleFieldBinding(field))
                }
            }
            .toggleStyle(.checkbox)
            .font(.system(size: 12, design: .rounded))
        }
    }

    private var listOptionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(String(localized: "List Display", bundle: .localization))

            labeledPicker(String(localized: "Density", bundle: .localization), selection: $tableDensity) {
                ForEach(ClipTableDensity.allCases) { density in
                    Text(density.title).tag(density)
                }
            }

            Text("Visible columns", bundle: .localization)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(AppTheme.textSecondary)

            LazyVGrid(columns: twoColumns, alignment: .leading, spacing: 6) {
                ForEach(ClipTableColumn.allCases) { column in
                    Toggle(column.title, isOn: columnBinding(column))
                }
            }
            .toggleStyle(.checkbox)
            .font(.system(size: 12, design: .rounded))
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .foregroundStyle(AppTheme.textSecondary)
    }

    private func labeledPicker<SelectionValue: Hashable, Content: View>(
        _ label: String,
        selection: Binding<SelectionValue>,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(AppTheme.textSecondary)
                .frame(width: 66, alignment: .leading)
            Picker(label, selection: selection) {
                content()
            }
            .labelsHidden()
            .controlSize(.small)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func subtitleFieldBinding(_ field: ClipGridSubtitleField) -> Binding<Bool> {
        Binding(
            get: { gridSubtitleFields.contains(field) },
            set: { enabled in
                if enabled {
                    gridSubtitleFields.insert(field)
                } else {
                    gridSubtitleFields.remove(field)
                }
            }
        )
    }

    private func columnBinding(_ column: ClipTableColumn) -> Binding<Bool> {
        Binding(
            get: { visibleColumns.contains(column) },
            set: { enabled in
                if enabled {
                    visibleColumns.insert(column)
                } else {
                    visibleColumns.remove(column)
                }
            }
        )
    }
}
