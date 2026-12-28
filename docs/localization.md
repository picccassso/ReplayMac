# Localization Guide

ReplayMac / ReplayCap uses Apple String Catalogs (`.xcstrings`) with English (`en`) as the source language.

## Catalog Locations

| File | Scope |
| --- | --- |
| `Sources/Localization/Resources/Localizable.xcstrings` | All in-app UI, menu bar, alerts, notifications, and error strings across every SwiftPM module. |
| `Resources/InfoPlist.xcstrings` | macOS system permission prompts (`NSCameraUsageDescription`, `NSScreenCaptureUsageDescription`, etc.). |

## Writing Localized Strings in Swift

Import `Localization` (already wired as a dependency of `ReplayCap`, `UI`, `Feedback`, `Capture`, `Save`, `Hotkeys`, and `CompanionServer`) and pass `bundle: .localization`:

```swift
import Branding
import Localization
import SwiftUI

// SwiftUI Text
Text("Choose a Screenshots Folder", bundle: .localization)

// SwiftUI controls & AppKit / Foundation APIs taking String
Button(String(localized: "Choose Folder…", bundle: .localization)) { ... }
NSMenuItem(title: String(localized: "Settings…", bundle: .localization), action: ..., keyEquivalent: ",")
```

For reference examples, see `Sources/App/ReplayCapApp.swift` and `Sources/UI/Onboarding/ScreenshotFolderPromptSheet.swift`.

### Dual Branding (`ReplayMac` vs `ReplayCap`)

Direct/GitHub builds are branded **ReplayMac** and Mac App Store builds are branded **ReplayCap**:

- **In Swift code:** Always interpolate `AppBranding.name` instead of hardcoding either name:
  ```swift
  Text("\(AppBranding.name) can now take quick PNG screenshots.", bundle: .localization)
  ```
  In `Localizable.xcstrings`, the key uses `%@` (e.g. `"%@ can now take quick PNG screenshots."`). Keep `%@` in the translation.
- **In `Resources/InfoPlist.xcstrings`:** Keep the canonical name `ReplayCap` in both English and translated strings. `./build-app.sh` automatically rebrands `ReplayCap` to `ReplayMac` in the compiled `InfoPlist.strings` files for direct builds, while App Store builds keep `ReplayCap`.

## Testing a Locale Locally

```bash
# Run unit tests
swift test

# Build a fast local .app bundle and launch it in Simplified Chinese
./build-app.sh --debug --native-arch
open dist/ReplayMac.app --args -AppleLanguages '(zh-Hans)'
```

> **Note for Xcode 26 (`llbuild`) vs Xcode 27 / Xcode:** `./build-app.sh` automatically compiles `Resources/InfoPlist.xcstrings` and any uncompiled `.xcstrings` inside SwiftPM resource bundles via `xcrun xcstringstool compile`, and mirrors each `.lproj` into `Contents/Resources/` so macOS enables the language for both direct and App Store builds.

## Adding a New Language

1. Add the language (e.g. `ja`, `de`, `es`) to `Sources/Localization/Resources/Localizable.xcstrings` and `Resources/InfoPlist.xcstrings` (either in Xcode or by editing the JSON directly).
2. Verify with `swift test` and `./build-app.sh --debug --native-arch`, then launch with `-AppleLanguages '(<code)>'`.
