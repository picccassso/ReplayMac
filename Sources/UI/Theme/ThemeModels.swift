import AppKit
import Defaults
import Foundation
import Localization
import SwiftUI

public enum ThemeColorScheme: String, CaseIterable, Identifiable, Codable, Sendable, Defaults.Serializable {
    case system
    case dark
    case light

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: String(localized: "System", bundle: .localization)
        case .dark: String(localized: "Dark", bundle: .localization)
        case .light: String(localized: "Light", bundle: .localization)
        }
    }

    public var icon: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .dark: "moon.stars.fill"
        case .light: "sun.max.fill"
        }
    }

    public var swiftUIColorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .dark: .dark
        case .light: .light
        }
    }

    @MainActor
    public var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .dark: NSAppearance(named: .darkAqua)
        case .light: NSAppearance(named: .aqua)
        }
    }
}

public enum ThemeAtmosphere: String, CaseIterable, Identifiable, Codable, Sendable, Defaults.Serializable {
    case native
    case pitchBlack = "pitch_black"
    case carbonStudio = "carbon_studio"
    case deepOcean = "deep_ocean"
    case arenaBoost = "arena_boost"
    case nordicFrost = "nordic_frost"
    case catppuccinMocha = "catppuccin_mocha"
    case catppuccinMacchiato = "catppuccin_macchiato"
    case catppuccinFrappe = "catppuccin_frappe"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .native: String(localized: "Native", bundle: .localization)
        case .pitchBlack: String(localized: "Pitch Black", bundle: .localization)
        case .carbonStudio: String(localized: "Carbon Studio", bundle: .localization)
        case .deepOcean: String(localized: "Deep Ocean", bundle: .localization)
        case .arenaBoost: String(localized: "Arena Boost", bundle: .localization)
        case .nordicFrost: String(localized: "Nordic Frost", bundle: .localization)
        case .catppuccinMocha: String(localized: "Catppuccin Mocha", bundle: .localization)
        case .catppuccinMacchiato: String(localized: "Catppuccin Macchiato", bundle: .localization)
        case .catppuccinFrappe: String(localized: "Catppuccin Frappé", bundle: .localization)
        }
    }

    public var subtitle: String {
        switch self {
        case .native: String(localized: "macOS system surfaces", bundle: .localization)
        case .pitchBlack: String(localized: "Zero-glow OLED canvas", bundle: .localization)
        case .carbonStudio: String(localized: "Warm broadcast console", bundle: .localization)
        case .deepOcean: String(localized: "Abyssal midnight slate", bundle: .localization)
        case .arenaBoost: String(localized: "High-energy twilight", bundle: .localization)
        case .nordicFrost: String(localized: "Crisp arctic slate", bundle: .localization)
        case .catppuccinMocha: String(localized: "Cozy dark pastel", bundle: .localization)
        case .catppuccinMacchiato: String(localized: "Velvet mid-tone pastel", bundle: .localization)
        case .catppuccinFrappe: String(localized: "Muted dusk pastel", bundle: .localization)
        }
    }

    public var darkCanvasHex: String {
        switch self {
        case .native: "#1E1E1E"
        case .pitchBlack: "#07080A"
        case .carbonStudio: "#131315"
        case .deepOcean: "#0A101D"
        case .arenaBoost: "#110D1C"
        case .nordicFrost: "#171C24"
        case .catppuccinMocha: "#1E1E2E"
        case .catppuccinMacchiato: "#24273A"
        case .catppuccinFrappe: "#303446"
        }
    }

    public var darkCardHex: String {
        switch self {
        case .native: "#2A2A2C"
        case .pitchBlack: "#111318"
        case .carbonStudio: "#1D1E22"
        case .deepOcean: "#121C30"
        case .arenaBoost: "#1B152C"
        case .nordicFrost: "#222936"
        case .catppuccinMocha: "#313244"
        case .catppuccinMacchiato: "#363A4F"
        case .catppuccinFrappe: "#414559"
        }
    }

    public var lightCanvasHex: String {
        switch self {
        case .native: "#F5F5F7"
        case .pitchBlack: "#F4F5F7"
        case .carbonStudio: "#F3F2EE"
        case .deepOcean: "#EEF4FA"
        case .arenaBoost: "#F6F2FA"
        case .nordicFrost: "#ECEFF4"
        case .catppuccinMocha, .catppuccinMacchiato, .catppuccinFrappe: "#EFF1F5"
        }
    }

    public var lightCardHex: String {
        switch self {
        case .native: "#FFFFFF"
        case .pitchBlack: "#FFFFFF"
        case .carbonStudio: "#EAE8E1"
        case .deepOcean: "#E1ECF7"
        case .arenaBoost: "#EDE5F6"
        case .nordicFrost: "#E5E9F0"
        case .catppuccinMocha, .catppuccinMacchiato, .catppuccinFrappe: "#CCD0DA"
        }
    }

    public var defaultPrimaryAccentHex: String {
        switch self {
        case .native: "#007AFF"
        case .pitchBlack: "#00E5CC"
        case .carbonStudio: "#FF6B2C"
        case .deepOcean: "#38BDF8"
        case .arenaBoost: "#F43F5E"
        case .nordicFrost: "#88C0D0"
        case .catppuccinMocha: "#CBA6F7"
        case .catppuccinMacchiato: "#F5BDE6"
        case .catppuccinFrappe: "#BABBF1"
        }
    }

    public var defaultSecondaryAccentHex: String {
        switch self {
        case .native: "#007AFF"
        case .pitchBlack: "#00A3FF"
        case .carbonStudio: "#FFB800"
        case .deepOcean: "#6366F1"
        case .arenaBoost: "#A855F7"
        case .nordicFrost: "#5E81AC"
        case .catppuccinMocha: "#B4BEFE"
        case .catppuccinMacchiato: "#C6A0F6"
        case .catppuccinFrappe: "#85C1DC"
        }
    }
}

public enum ThemeAccentMode: String, CaseIterable, Identifiable, Codable, Sendable, Defaults.Serializable {
    case atmosphere
    case system
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .atmosphere: String(localized: "Atmosphere Default", bundle: .localization)
        case .system: String(localized: "macOS System", bundle: .localization)
        case .custom: String(localized: "Custom", bundle: .localization)
        }
    }
}

public enum ThemeSurfaceStyle: String, CaseIterable, Identifiable, Codable, Sendable, Defaults.Serializable {
    case glass
    case tintedGlass = "tinted_glass"
    case matte

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .glass: String(localized: "Liquid Glass", bundle: .localization)
        case .tintedGlass: String(localized: "Tinted Glass", bundle: .localization)
        case .matte: String(localized: "Solid Matte", bundle: .localization)
        }
    }

    public var subtitle: String {
        switch self {
        case .glass: String(localized: "System-drawn translucency that blends with your desktop.", bundle: .localization)
        case .tintedGlass: String(localized: "Translucent panels subtly infused with your active atmosphere and accent.", bundle: .localization)
        case .matte: String(localized: "Opaque studio surfaces with crisp borders and zero desktop wallpaper bleed-through.", bundle: .localization)
        }
    }
}

public struct ThemeSwatch: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let primaryHex: String
    public let secondaryHex: String

    public init(id: String, title: String, primaryHex: String, secondaryHex: String) {
        self.id = id
        self.title = title
        self.primaryHex = primaryHex
        self.secondaryHex = secondaryHex
    }

    public static var all: [ThemeSwatch] {
        [
            ThemeSwatch(id: "teal", title: String(localized: "Electric Teal", bundle: .localization), primaryHex: "#00E5CC", secondaryHex: "#00A3FF"),
            ThemeSwatch(id: "blue", title: String(localized: "Cobalt Pulse", bundle: .localization), primaryHex: "#38BDF8", secondaryHex: "#3B82F6"),
            ThemeSwatch(id: "indigo", title: String(localized: "Ultraviolet", bundle: .localization), primaryHex: "#6366F1", secondaryHex: "#A855F7"),
            ThemeSwatch(id: "catppuccin_mauve", title: String(localized: "Catppuccin Mauve", bundle: .localization), primaryHex: "#CBA6F7", secondaryHex: "#B4BEFE"),
            ThemeSwatch(id: "catppuccin_pink", title: String(localized: "Catppuccin Rosewater", bundle: .localization), primaryHex: "#F5C2E7", secondaryHex: "#FAB387"),
            ThemeSwatch(id: "arena", title: String(localized: "Boost Magenta", bundle: .localization), primaryHex: "#F43F5E", secondaryHex: "#A855F7"),
            ThemeSwatch(id: "crimson", title: String(localized: "Apex Crimson", bundle: .localization), primaryHex: "#EF4444", secondaryHex: "#F97316"),
            ThemeSwatch(id: "ember", title: String(localized: "Studio Ember", bundle: .localization), primaryHex: "#FF6B2C", secondaryHex: "#FFB800"),
            ThemeSwatch(id: "amber", title: String(localized: "Solar Gold", bundle: .localization), primaryHex: "#F59E0B", secondaryHex: "#FACC15"),
            ThemeSwatch(id: "emerald", title: String(localized: "Pitch Mint", bundle: .localization), primaryHex: "#10B981", secondaryHex: "#06B6D4"),
            ThemeSwatch(id: "frost", title: String(localized: "Glacier", bundle: .localization), primaryHex: "#88C0D0", secondaryHex: "#5E81AC")
        ]
    }
}

public struct ProfileThemeSnapshot: Codable, Equatable, Sendable {
    public var colorSchemeRawValue: String
    public var atmosphereRawValue: String
    public var accentModeRawValue: String
    public var primaryAccentHex: String
    public var secondaryAccentHex: String
    public var useDualToneAccent: Bool
    public var surfaceStyleRawValue: String

    public init(
        colorSchemeRawValue: String,
        atmosphereRawValue: String,
        accentModeRawValue: String,
        primaryAccentHex: String,
        secondaryAccentHex: String,
        useDualToneAccent: Bool,
        surfaceStyleRawValue: String
    ) {
        self.colorSchemeRawValue = colorSchemeRawValue
        self.atmosphereRawValue = atmosphereRawValue
        self.accentModeRawValue = accentModeRawValue
        self.primaryAccentHex = primaryAccentHex
        self.secondaryAccentHex = secondaryAccentHex
        self.useDualToneAccent = useDualToneAccent
        self.surfaceStyleRawValue = surfaceStyleRawValue
    }

    public var summary: String {
        let atmosphere = (ThemeAtmosphere(rawValue: atmosphereRawValue) ?? .native).title
        let scheme = (ThemeColorScheme(rawValue: colorSchemeRawValue) ?? .system).title
        let surface = (ThemeSurfaceStyle(rawValue: surfaceStyleRawValue) ?? .glass).title
        let accent: String
        switch ThemeAccentMode(rawValue: accentModeRawValue) ?? .atmosphere {
        case .atmosphere:
            accent = String(localized: "Theme accent", bundle: .localization)
        case .system:
            accent = String(localized: "System accent", bundle: .localization)
        case .custom:
            accent = useDualToneAccent
                ? "\(ColorHex.normalized(primaryAccentHex)) → \(ColorHex.normalized(secondaryAccentHex))"
                : ColorHex.normalized(primaryAccentHex)
        }
        return "\(atmosphere) · \(scheme) · \(surface) · \(accent)"
    }
}

public enum ColorHex {
    public static func normalized(_ hex: String, defaultHex: String = "#00E5CC") -> String {
        guard let rgba = parseRGBA(hex) else {
            return defaultHex
        }
        let r = Int((rgba.r * 255).rounded())
        let g = Int((rgba.g * 255).rounded())
        let b = Int((rgba.b * 255).rounded())
        return String(format: "#%02X%02X%02X", min(max(r, 0), 255), min(max(g, 0), 255), min(max(b, 0), 255))
    }

    public static func parseRGBA(_ hex: String) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat)? {
        let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard trimmed.count == 6 || trimmed.count == 8,
              let value = UInt64(trimmed, radix: 16) else {
            return nil
        }
        if trimmed.count == 6 {
            let r = CGFloat((value & 0xFF0000) >> 16) / 255.0
            let g = CGFloat((value & 0x00FF00) >> 8) / 255.0
            let b = CGFloat(value & 0x0000FF) / 255.0
            return (r, g, b, 1.0)
        } else {
            let r = CGFloat((value & 0xFF000000) >> 24) / 255.0
            let g = CGFloat((value & 0x00FF0000) >> 16) / 255.0
            let b = CGFloat((value & 0x0000FF00) >> 8) / 255.0
            let a = CGFloat(value & 0x000000FF) / 255.0
            return (r, g, b, a)
        }
    }

    public static func nsColor(from hex: String, fallback: NSColor = .controlAccentColor) -> NSColor {
        guard let rgba = parseRGBA(hex) else { return fallback }
        return NSColor(srgbRed: rgba.r, green: rgba.g, blue: rgba.b, alpha: rgba.a)
    }

    public static func color(from hex: String, fallback: Color = Color(nsColor: .controlAccentColor)) -> Color {
        guard let rgba = parseRGBA(hex) else { return fallback }
        return Color(.sRGB, red: Double(rgba.r), green: Double(rgba.g), blue: Double(rgba.b), opacity: Double(rgba.a))
    }

    public static func hexString(from color: Color) -> String? {
        let nsColor = NSColor(color)
        return hexString(from: nsColor)
    }

    public static func hexString(from nsColor: NSColor) -> String? {
        guard let srgb = nsColor.usingColorSpace(.sRGB) else { return nil }
        let r = Int((min(max(srgb.redComponent, 0), 1) * 255).rounded())
        let g = Int((min(max(srgb.greenComponent, 0), 1) * 255).rounded())
        let b = Int((min(max(srgb.blueComponent, 0), 1) * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}
