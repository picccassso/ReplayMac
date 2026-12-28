import Foundation
import Testing
@testable import Localization

@Suite("Localization")
struct LocalizationTests {
    @Test("Shared localization bundle loads and includes English fallback")
    func localizationBundleLoads() {
        let bundle = Bundle.localization
        #expect(bundle.localizations.contains("en") || bundle.developmentLocalization == "en")
    }

    @Test("Default English string lookup works with and without interpolation")
    func englishLookupAndInterpolation() {
        let openVideo = String(
            localized: "Open Video…",
            bundle: .localization,
            locale: Locale(identifier: "en")
        )
        #expect(openVideo == "Open Video…")

        let appName = "ReplayMac"
        let body = String(
            localized: "\(appName) can now take quick PNG screenshots of your current screen with a hotkey. Choose where you'd like screenshots saved — or say no if you don't need screenshots.",
            bundle: .localization,
            locale: Locale(identifier: "en")
        )
        #expect(body.hasPrefix("ReplayMac can now take quick PNG screenshots"))
    }

    @Test("Simplified Chinese reference strings are bundled and valid")
    func simplifiedChineseTranslationsAvailable() throws {
        let bundle = Bundle.localization

        if let lprojPath = bundle.path(forResource: "zh-Hans", ofType: "lproj"),
           let zhBundle = Bundle(path: lprojPath) {
            // Compiled String Catalog path (Xcode / SwiftBuild / packaged app)
            let settings = zhBundle.localizedString(forKey: "Settings…", value: nil, table: "Localizable")
            #expect(settings == "设置…")

            let format = zhBundle.localizedString(
                forKey: "%@ can now take quick PNG screenshots of your current screen with a hotkey. Choose where you'd like screenshots saved — or say no if you don't need screenshots.",
                value: nil,
                table: "Localizable"
            )
            #expect(format.contains("%@"))
            #expect(String(format: format, "ReplayMac").hasPrefix("ReplayMac"))
        } else if let xcstringsURL = bundle.url(forResource: "Localizable", withExtension: "xcstrings") {
            // Native llbuild SwiftPM fallback (raw .xcstrings copied into bundle before build-app.sh compiles it)
            let data = try Data(contentsOf: xcstringsURL)
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            #expect(json?["sourceLanguage"] as? String == "en")
            let strings = json?["strings"] as? [String: Any]
            let settingsEntry = strings?["Settings…"] as? [String: Any]
            let localizations = settingsEntry?["localizations"] as? [String: Any]
            let zhHans = localizations?["zh-Hans"] as? [String: Any]
            let stringUnit = zhHans?["stringUnit"] as? [String: Any]
            #expect(stringUnit?["value"] as? String == "设置…")
        } else {
            Issue.record("Expected either compiled zh-Hans.lproj or Localizable.xcstrings in Bundle.localization")
        }
    }
}
