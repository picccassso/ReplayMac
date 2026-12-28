import Foundation

public extension Bundle {
    /// The shared localization bundle containing ReplayMac / ReplayCap's
    /// compiled `Localizable.xcstrings` catalog.
    ///
    /// Pass `.localization` for user-facing strings across every module so all
    /// translations stay in one String Catalog
    /// (`Sources/Localization/Resources/Localizable.xcstrings`):
    ///
    /// ```swift
    /// Text("Choose a Screenshots Folder", bundle: .localization)
    /// Button(String(localized: "Choose Folder…", bundle: .localization)) { ... }
    /// Text("\(AppBranding.name) can now take quick PNG screenshots.", bundle: .localization)
    /// ```
    static let localization: Bundle = .module
}
