import Foundation
import Defaults
import Localization

enum ClipLibraryLayout: String, CaseIterable, Identifiable, Codable, Sendable, Defaults.Serializable {
    case list
    case grid

    var id: String { rawValue }

    var title: String {
        switch self {
        case .list: return String(localized: "List", bundle: .localization)
        case .grid: return String(localized: "Grid", bundle: .localization)
        }
    }

    var systemImage: String {
        switch self {
        case .list: return "list.bullet"
        case .grid: return "square.grid.2x2"
        }
    }
}

enum ClipGroupMode: String, CaseIterable, Identifiable, Codable, Sendable, Defaults.Serializable {
    case none
    case date
    case game
    case favorites
    case tag

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return String(localized: "None", bundle: .localization)
        case .date: return String(localized: "Date", bundle: .localization)
        case .game: return String(localized: "Game", bundle: .localization)
        case .favorites: return String(localized: "Favorites", bundle: .localization)
        case .tag: return String(localized: "Tag", bundle: .localization)
        }
    }

    var systemImage: String {
        switch self {
        case .none: return "rectangle.stack"
        case .date: return "calendar"
        case .game: return "gamecontroller"
        case .favorites: return "star"
        case .tag: return "tag"
        }
    }
}

enum ClipSortMode: String, CaseIterable, Identifiable, Codable, Sendable, Defaults.Serializable {
    case date
    case name
    case duration
    case size

    var id: String { rawValue }

    var title: String {
        switch self {
        case .date: return String(localized: "Date", bundle: .localization)
        case .name: return String(localized: "Name", bundle: .localization)
        case .duration: return String(localized: "Duration", bundle: .localization)
        case .size: return String(localized: "Size", bundle: .localization)
        }
    }

    var defaultDirection: ClipSortDirection {
        switch self {
        case .name: return .ascending
        case .date, .duration, .size: return .descending
        }
    }

    func directionLabel(for direction: ClipSortDirection) -> String {
        switch (self, direction) {
        case (.date, .descending): return String(localized: "Newest First", bundle: .localization)
        case (.date, .ascending): return String(localized: "Oldest First", bundle: .localization)
        case (.name, .ascending): return String(localized: "A to Z", bundle: .localization)
        case (.name, .descending): return String(localized: "Z to A", bundle: .localization)
        case (.duration, .descending): return String(localized: "Longest First", bundle: .localization)
        case (.duration, .ascending): return String(localized: "Shortest First", bundle: .localization)
        case (.size, .descending): return String(localized: "Largest First", bundle: .localization)
        case (.size, .ascending): return String(localized: "Smallest First", bundle: .localization)
        }
    }
}

enum ClipSortDirection: String, CaseIterable, Identifiable, Codable, Sendable, Defaults.Serializable {
    case ascending
    case descending

    var id: String { rawValue }

    var toggled: ClipSortDirection {
        self == .ascending ? .descending : .ascending
    }
}

enum ClipDateFilter: String, CaseIterable, Identifiable, Codable, Sendable, Defaults.Serializable {
    case all
    case today
    case last7Days
    case last30Days
    case thisMonth

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return String(localized: "Any Date", bundle: .localization)
        case .today: return String(localized: "Today", bundle: .localization)
        case .last7Days: return String(localized: "Last 7 Days", bundle: .localization)
        case .last30Days: return String(localized: "Last 30 Days", bundle: .localization)
        case .thisMonth: return String(localized: "This Month", bundle: .localization)
        }
    }
}

enum ClipDateFormatStyle: String, CaseIterable, Identifiable, Codable, Sendable, Defaults.Serializable {
    case medium
    case relative
    case iso

    var id: String { rawValue }

    var title: String {
        switch self {
        case .medium: return String(localized: "Date & Time", bundle: .localization)
        case .relative: return String(localized: "Relative", bundle: .localization)
        case .iso: return String(localized: "Numeric (YYYY-MM-DD)", bundle: .localization)
        }
    }
}

enum ClipTableDensity: String, CaseIterable, Identifiable, Codable, Sendable, Defaults.Serializable {
    case compact
    case comfortable
    case spacious

    var id: String { rawValue }

    var title: String {
        switch self {
        case .compact: return String(localized: "Compact", bundle: .localization)
        case .comfortable: return String(localized: "Comfortable", bundle: .localization)
        case .spacious: return String(localized: "Spacious", bundle: .localization)
        }
    }

    var thumbnailSize: CGSize {
        switch self {
        case .compact: return CGSize(width: 56, height: 32)
        case .comfortable: return CGSize(width: 80, height: 45)
        case .spacious: return CGSize(width: 112, height: 63)
        }
    }

    var titleFontSize: CGFloat {
        switch self {
        case .compact: return 12
        case .comfortable: return 13
        case .spacious: return 14
        }
    }

    var subtitleFontSize: CGFloat {
        switch self {
        case .compact: return 10
        case .comfortable: return 11
        case .spacious: return 11.5
        }
    }

    var cellFontSize: CGFloat {
        switch self {
        case .compact: return 11.5
        case .comfortable: return 12
        case .spacious: return 12.5
        }
    }
}

enum ClipTableColumn: String, CaseIterable, Identifiable, Codable, Sendable, Defaults.Serializable {
    case favorite
    case game
    case tags
    case duration
    case size
    case resolution
    case created
    case notes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .favorite: return String(localized: "Favorite Star", bundle: .localization)
        case .game: return String(localized: "Game", bundle: .localization)
        case .tags: return String(localized: "Tags", bundle: .localization)
        case .duration: return String(localized: "Duration", bundle: .localization)
        case .size: return String(localized: "Size", bundle: .localization)
        case .resolution: return String(localized: "Resolution", bundle: .localization)
        case .created: return String(localized: "Created", bundle: .localization)
        case .notes: return String(localized: "Notes", bundle: .localization)
        }
    }

    static let defaultVisible: Set<ClipTableColumn> = [
        .favorite, .game, .tags, .duration, .size, .created
    ]
}

enum ClipGridSubtitleField: String, CaseIterable, Identifiable, Codable, Sendable, Defaults.Serializable {
    case date
    case size
    case duration
    case resolution

    var id: String { rawValue }

    var title: String {
        switch self {
        case .date: return String(localized: "Date", bundle: .localization)
        case .size: return String(localized: "File Size", bundle: .localization)
        case .duration: return String(localized: "Duration", bundle: .localization)
        case .resolution: return String(localized: "Resolution", bundle: .localization)
        }
    }

    static let defaultFields: Set<ClipGridSubtitleField> = [.date, .size]
}

struct ClipGridDisplayOptions: Equatable, Sendable {
    var showTagBadges: Bool
    var showDurationBadge: Bool
    var showFavoriteBadge: Bool
    var showGameLabel: Bool
    var subtitleFields: Set<ClipGridSubtitleField>
    var dateFormat: ClipDateFormatStyle

    static let `default` = ClipGridDisplayOptions(
        showTagBadges: true,
        showDurationBadge: true,
        showFavoriteBadge: true,
        showGameLabel: true,
        subtitleFields: ClipGridSubtitleField.defaultFields,
        dateFormat: .medium
    )
}

struct ClipLibraryQueryOptions: Equatable, Sendable {
    var groupMode: ClipGroupMode = .date
    var sortMode: ClipSortMode = .date
    var sortDirection: ClipSortDirection = .descending
    var favoritesFirst: Bool = false
    var favoritesOnly: Bool = false
    var dateFilter: ClipDateFilter = .all
    var selectedTags: [String] = []
    var selectedGames: [String] = []
    var searchText: String = ""
}

enum ClipLibraryViewOptions {
    static func resetToDefaults() {
        Defaults.reset(
            .clipLibraryGroupMode,
            .clipLibrarySortMode,
            .clipLibrarySortDirection,
            .clipLibrarySortFavoritesFirst
        )
        resetDisplayOptions()
    }

    static func resetDisplayOptions() {
        Defaults.reset(
            .clipLibraryDateFormat,
            .clipLibraryGridCardWidth,
            .clipLibraryTableDensity,
            .clipLibraryVisibleColumns,
            .clipLibraryGridSubtitleFields,
            .clipLibraryGridShowTagBadges,
            .clipLibraryGridShowDurationBadge,
            .clipLibraryGridShowFavoriteBadge,
            .clipLibraryGridShowGameLabel
        )
    }

    static func resetFilters() {
        Defaults.reset(
            .clipLibraryFavoritesOnly,
            .clipLibraryDateFilter,
            .clipLibrarySelectedTags,
            .clipLibrarySelectedGames
        )
    }
}

extension Defaults.Keys {
    static let clipLibraryLayout = Key<ClipLibraryLayout>("clipLibraryLayout", default: .list)
    /// Smallest width a grid card may shrink to; cards stretch to fill each row.
    static let clipLibraryGridCardWidth = Key<Double>("clipLibraryGridCardWidth", default: 240)
    static let clipLibraryGroupMode = Key<ClipGroupMode>("clipLibraryGroupMode", default: .date)
    static let clipLibrarySortMode = Key<ClipSortMode>("clipLibrarySortMode", default: .date)
    static let clipLibrarySortDirection = Key<ClipSortDirection>("clipLibrarySortDirection", default: .descending)
    static let clipLibrarySortFavoritesFirst = Key<Bool>("clipLibrarySortFavoritesFirst", default: false)
    static let clipLibraryFavoritesOnly = Key<Bool>("clipLibraryFavoritesOnly", default: false)
    static let clipLibraryDateFilter = Key<ClipDateFilter>("clipLibraryDateFilter", default: .all)
    static let clipLibrarySelectedTags = Key<[String]>("clipLibrarySelectedTags", default: [])
    static let clipLibrarySelectedGames = Key<[String]>("clipLibrarySelectedGames", default: [])
    static let clipLibraryDateFormat = Key<ClipDateFormatStyle>("clipLibraryDateFormat", default: .medium)
    static let clipLibraryTableDensity = Key<ClipTableDensity>("clipLibraryTableDensity", default: .comfortable)
    static let clipLibraryVisibleColumns = Key<Set<ClipTableColumn>>(
        "clipLibraryVisibleColumns",
        default: ClipTableColumn.defaultVisible
    )
    static let clipLibraryGridSubtitleFields = Key<Set<ClipGridSubtitleField>>(
        "clipLibraryGridSubtitleFields",
        default: ClipGridSubtitleField.defaultFields
    )
    static let clipLibraryGridShowTagBadges = Key<Bool>("clipLibraryGridShowTagBadges", default: true)
    static let clipLibraryGridShowDurationBadge = Key<Bool>("clipLibraryGridShowDurationBadge", default: true)
    static let clipLibraryGridShowFavoriteBadge = Key<Bool>("clipLibraryGridShowFavoriteBadge", default: true)
    static let clipLibraryGridShowGameLabel = Key<Bool>("clipLibraryGridShowGameLabel", default: true)
}
