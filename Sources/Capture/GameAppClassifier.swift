import Foundation
import Localization

/// Controls whether ReplayMac automatically binds saved clips to detected games
/// (or active applications) when saving replays and sessions.
public enum ClipGameBindingMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case gamesOnly
    case gamesAndApps
    case off

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .gamesOnly:
            return String(localized: "Games only", bundle: .localization)
        case .gamesAndApps:
            return String(localized: "Games & apps", bundle: .localization)
        case .off:
            return String(localized: "Off", bundle: .localization)
        }
    }

    public var summary: String {
        switch self {
        case .gamesOnly:
            return String(localized: "Binds clips to detected games (including GeForce NOW) and ignores browsers, chat, and utility apps.", bundle: .localization)
        case .gamesAndApps:
            return String(localized: "Prefers detected games, and falls back to the dominant non-excluded app when no game was active.", bundle: .localization)
        case .off:
            return String(localized: "Clips are not bound automatically. You can still assign games manually in the Clip Library.", bundle: .localization)
        }
    }
}

/// Pure rules for deciding whether a running application should be treated as a
/// game for auto-record and automatic clip binding. Kept free of AppKit so the
/// classification logic lives in one place and can be unit tested without a
/// live workspace.
public enum GameAppClassifier {
    /// Curated macOS and Steam game bundle identifiers that frequently omit
    /// `LSApplicationCategoryType` or live in bundles unreadable under the Mac
    /// App Store sandbox.
    public static let knownGameBundleIDs: Set<String> = [
        "com.mojang.minecraftlauncher",
        "com.mojang.minecraft.java",
        "com.larian.bg3",
        "com.cdprojektred.cyberpunk2077",
        "com.factorio",
        "com.concernedape.stardewvalley",
        "com.teamcherry.hollowknight",
        "com.supergiantgames.hades",
        "com.supergiantgames.hades2",
        "org.terraria.Terraria",
        "com.mattmakesgames.celeste",
        "com.aspyr.civ6.appstore",
        "com.aspyr.civ6.steam",
        "com.firaxis.civ7",
        "com.blizzard.worldofwarcraft",
        "com.square-enix.finalfantasyxiv",
        "uk.co.hellogames.nomanssky",
        "jp.co.capcom.village",
        "jp.co.capcom.re4",
        "com.505games.deathstranding",
        "com.neowiz.liesofp",
        "unity.Unknown Worlds.Subnautica",
        "com.ludeon.rimworld",
        "com.megacrit.slaythespire",
        "com.motiontwin.deadcells",
        "com.finji.tunic",
        "com.bluetwelve.stray",
        "com.ea.mac.thesims4",
        "net.runelite.launcher",
        "com.gaijinent.WarThunder",
        "net.wargaming.wot.mac",
        "com.robtopx.geometrydash",
        "com.theindiestone.projectzomboid",
        "com.11bitstudios.frostpunk",
        "com.irongate.valheim",
        "com.pocketpair.palworld",
        "com.mintrocket.davethediver",
        "com.playstack.balatro",
        "com.riotgames.LeagueofLegends.GameClient",
        "com.valvesoftware.dota2",
        "com.valvesoftware.cs2",
        "com.roblox.RobloxPlayer"
    ]

    /// Bundle identifier prefixes associated with Steam and Mac port publishers.
    public static let knownGameBundlePrefixes: [String] = [
        "com.steampowered.game.",
        "steam_app_",
        "com.feralinteractive.",
        "com.aspyr."
    ]

    /// macOS system UI processes that should never be bound in "Games & apps" mode.
    public static let defaultIgnoredSystemBundleIDs: Set<String> = [
        "com.apple.loginwindow",
        "com.apple.Spotlight",
        "com.apple.notificationcenterui",
        "com.apple.ScreenSaver.Engine",
        "com.apple.WindowManager",
        "com.apple.controlcenter",
        "com.apple.dock",
        "com.apple.systemuiserver"
    ]

    /// Whether an `LSApplicationCategoryType` string is one of Apple's App Store
    /// "Games" categories. The parent category is `public.app-category.games`;
    /// every genre subcategory ends in `-games`
    /// (e.g. `public.app-category.action-games`, `public.app-category.role-playing-games`).
    public static func isGameCategory(_ category: String?) -> Bool {
        guard let category, category.hasPrefix("public.app-category.") else {
            return false
        }
        return category == "public.app-category.games" || category.hasSuffix("-games")
    }

    /// Whether a bundle identifier matches the curated list or known publisher prefixes.
    public static func isKnownGameBundleID(_ bundleIdentifier: String) -> Bool {
        if knownGameBundleIDs.contains(bundleIdentifier) {
            return true
        }
        return knownGameBundlePrefixes.contains { bundleIdentifier.hasPrefix($0) }
    }

    /// A running app counts as a game when the user has explicitly listed its
    /// bundle identifier, when it matches the curated known-games catalog, or
    /// when its declared category is a games category — UNLESS its bundle
    /// identifier is present in the excluded list.
    ///
    /// Check order:
    /// 1. `excludedBundleIDs` → false (launcher/user exclusions always win)
    /// 2. `manualBundleIDs` → true
    /// 3. `knownGameBundleIDs` / `knownGameBundlePrefixes` → true
    /// 4. `isGameCategory(category)` → true
    public static func isGame(
        bundleIdentifier: String?,
        category: String?,
        manualBundleIDs: Set<String>,
        excludedBundleIDs: Set<String> = []
    ) -> Bool {
        if let bundleIdentifier, !bundleIdentifier.isEmpty {
            if excludedBundleIDs.contains(bundleIdentifier) {
                return false
            }
            if manualBundleIDs.contains(bundleIdentifier) {
                return true
            }
            if isKnownGameBundleID(bundleIdentifier) {
                return true
            }
        }
        return isGameCategory(category)
    }
}

/// Built-in presets for applications and launchers that users commonly want to exclude.
public enum GameAutoRecordPresets {
    public struct Preset: Identifiable, Hashable, Sendable {
        public var id: String { name }
        public let name: String
        public let bundleIDs: [String]

        public init(name: String, bundleIDs: [String]) {
            self.name = name
            self.bundleIDs = bundleIDs
        }
    }

    public static let defaultExclusionPresets: [Preset] = [
        Preset(name: "Epic Games Launcher", bundleIDs: ["com.epicgames.EpicGamesLauncher", "com.epicgames.launcher"]),
        Preset(name: "Steam", bundleIDs: ["com.valvesoftware.steam"]),
        Preset(name: "Battle.net", bundleIDs: ["net.battle.app"]),
        Preset(name: "Heroic Games Launcher", bundleIDs: ["com.heroicgameslauncher.hgl"]),
        Preset(name: "GOG Galaxy", bundleIDs: ["com.gog.galaxy"]),
        Preset(name: "EA App", bundleIDs: ["com.ea.mac.eaapp", "com.ea.Origin"]),
        Preset(name: "Unreal Editor", bundleIDs: ["com.epicgames.UnrealEditor"]),
        Preset(name: "Unity Editor", bundleIDs: ["com.unity3d.UnityEditor5.x"]),
        Preset(name: "Roblox Player", bundleIDs: ["com.roblox.RobloxPlayer"])
    ]
}

