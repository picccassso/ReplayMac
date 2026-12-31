import AppKit
import Capture
import Foundation
import Branding
import Defaults
import Localization
import os
import Save

extension ClipGameBindingMode: Defaults.Serializable {}

public enum VideoCodec: String, CaseIterable, Identifiable {
    case hevc
    case h264

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .hevc:
            return "HEVC"
        case .h264:
            return "H.264"
        }
    }
}

public enum CaptureResolution: String, CaseIterable, Identifiable {
    case native
    case retina
    case half
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .native:
            return String(localized: "Current", bundle: .localization)
        case .retina:
            return String(localized: "Retina", bundle: .localization)
        case .half:
            return String(localized: "Half", bundle: .localization)
        case .custom:
            return String(localized: "Custom", bundle: .localization)
        }
    }
}

public enum CaptureMode: String, CaseIterable, Identifiable {
    case single
    case dualSideBySide = "dual_side_by_side"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .single:
            return String(localized: "Single Display", bundle: .localization)
        case .dualSideBySide:
            return String(localized: "Dual Side-by-Side", bundle: .localization)
        }
    }
}

public enum DualCaptureSaveMode: String, CaseIterable, Identifiable {
    case sideBySide = "side_by_side"
    case separateFiles = "separate_files"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .sideBySide:
            return String(localized: "One side-by-side file", bundle: .localization)
        case .separateFiles:
            return String(localized: "Two separate files", bundle: .localization)
        }
    }
}

public enum QualityPreset: String, CaseIterable, Identifiable {
    case performance
    case quality
    case ultra
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .performance:
            return String(localized: "Performance", bundle: .localization)
        case .quality:
            return String(localized: "Quality", bundle: .localization)
        case .ultra:
            return String(localized: "Ultra", bundle: .localization)
        case .custom:
            return String(localized: "Custom", bundle: .localization)
        }
    }
}

public enum LongBufferDuration: Int, CaseIterable, Identifiable {
    case fiveMinutes = 5
    case tenMinutes = 10
    case thirtyMinutes = 30

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .fiveMinutes:
            return String(localized: "5 minutes", bundle: .localization)
        case .tenMinutes:
            return String(localized: "10 minutes", bundle: .localization)
        case .thirtyMinutes:
            return String(localized: "30 minutes", bundle: .localization)
        }
    }

    public var seconds: Int {
        rawValue * 60
    }
}

public enum AppSettings {
    static let logger = Logger(subsystem: "com.replaycap", category: "Settings")

    /// App Store installs have no proposed output folder. Direct builds retain
    /// their traditional user-visible Movies folder default.
    public static var defaultOutputDirectoryPath: String {
        defaultOutputDirectoryPath(
            requiresExplicitSelection: AppBranding.requiresExplicitOutputDirectorySelection,
            directBuildDefault: ClipMetadata.defaultOutputDirectory
        )
    }

    /// Screenshots never preset a default folder — both new users and existing
    /// users upgrading to this version explicitly choose one (or decline).
    public static var defaultScreenshotDirectoryPath: String { "" }

    public static var needsScreenshotDirectoryPrompt: Bool {
        needsScreenshotDirectoryPrompt(in: .standard)
    }

    public static func needsScreenshotDirectoryPrompt(in defaults: UserDefaults) -> Bool {
        needsScreenshotDirectoryPrompt(
            hasCompletedOnboarding: defaults.bool(forKey: "hasCompletedOnboarding"),
            didPrompt: defaults.bool(forKey: "didPromptForScreenshotDirectory"),
            screenshotDirectoryPath: defaults.string(forKey: "screenshotDirectoryPath") ?? defaultScreenshotDirectoryPath
        )
    }

    public static func needsScreenshotDirectoryPrompt(
        hasCompletedOnboarding: Bool,
        didPrompt: Bool,
        screenshotDirectoryPath: String
    ) -> Bool {
        hasCompletedOnboarding
            && !didPrompt
            && screenshotDirectoryURL(for: screenshotDirectoryPath) == nil
    }

    public static func defaultOutputDirectoryPath(
        requiresExplicitSelection: Bool,
        directBuildDefault: URL
    ) -> String {
        requiresExplicitSelection
            ? ""
            : directBuildDefault.standardizedFileURL.path(percentEncoded: false)
    }

    /// Updates only the old built-in file-name template. Custom templates and
    /// previously selected output folders remain untouched across the rename.
    public static func migrateLegacyBrandDefaults() {
        if Defaults[.clipFilenameTemplate] == "ReplayMac_{date}_{time}" {
            Defaults[.clipFilenameTemplate] = FilenameTemplate.default
        }
    }

    public static var enabledFeatureModules: Set<FeatureModule> {
        Defaults[.enabledFeatureModules]
    }

    public static var experiencePreset: ExperiencePreset {
        ExperiencePreset.resolve(from: enabledFeatureModules)
    }

    public static func isFeatureEnabled(_ module: FeatureModule) -> Bool {
        Defaults[.enabledFeatureModules].contains(module)
    }

    public static func setFeatureEnabled(_ module: FeatureModule, _ enabled: Bool) {
        var current = Defaults[.enabledFeatureModules]
        if enabled {
            current.insert(module)
        } else {
            current.remove(module)
        }
        Defaults[.enabledFeatureModules] = current
    }

    /// Camera Overlay arrived after people had already picked a preset. Full
    /// means every feature, so it joins a stored Full set once, as it does for
    /// anyone who already turned the overlay on; other presets opt in from
    /// Customise Features.
    public static func migrateCameraFeatureModuleIfNeeded() {
        guard !Defaults[.didAddCameraFeatureModule] else { return }
        Defaults[.didAddCameraFeatureModule] = true
        var modules = Defaults[.enabledFeatureModules]
        guard !modules.contains(.cameraOverlay) else { return }
        if modules == ExperiencePreset.full.modules.subtracting([.cameraOverlay]) || Defaults[.cameraOverlayEnabled] {
            modules.insert(.cameraOverlay)
            Defaults[.enabledFeatureModules] = modules
        }
    }

    public static func applyExperiencePreset(_ preset: ExperiencePreset) {
        guard preset != .custom else { return }
        Defaults[.enabledFeatureModules] = preset.modules
    }

    public static var bufferDurationSeconds: Int { Defaults[.bufferDurationSeconds] }

    /// Extra seconds retained in the ring buffers beyond the user-facing replay
    /// window. The video buffer itself never evicts below its cap (it only drops
    /// a whole GOP when the rest still covers the cap), but a saved clip starts
    /// at the keyframe at or before the window, so the audio buffers keep a
    /// little slack to cover that lead-in on a typical ~2s GOP.
    public static let ringBufferHeadroomSeconds: TimeInterval = 3.0

    /// Internal ring-buffer time cap: the user-facing replay window plus headroom.
    /// Saves still request exactly `bufferDurationSeconds`; the extra retention
    /// only exists so that full window is always available to hand out.
    public static var ringBufferTimeCapSeconds: TimeInterval {
        TimeInterval(bufferDurationSeconds) + ringBufferHeadroomSeconds
    }

    public static var outputDirectoryURL: URL? {
        outputDirectoryURL(for: Defaults[.outputDirectoryPath])
    }

    public static var screenshotDirectoryURL: URL? {
        screenshotDirectoryURL(for: Defaults[.screenshotDirectoryPath])
    }

    public static func screenshotDirectoryURL(for path: String) -> URL? {
        outputDirectoryURL(for: path)
    }

    public static func outputDirectoryURL(for path: String) -> URL? {
        guard !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return URL(filePath: (path as NSString).expandingTildeInPath, directoryHint: .isDirectory)
            .standardizedFileURL
    }

    public static var autoStartRecordingOnLaunch: Bool { Defaults[.autoStartRecordingOnLaunch] }
    public static var resumeRecordingAfterWake: Bool { Defaults[.resumeRecordingAfterWake] }
    public static var clipGameBindingMode: ClipGameBindingMode { Defaults[.clipGameBindingMode] }
    public static var autoRecordGamesEnabled: Bool {
        isFeatureEnabled(.autoRecordGames) && Defaults[.autoRecordGamesEnabled]
    }
    public static var autoRecordStopWhenGameCloses: Bool { Defaults[.autoRecordStopWhenGameCloses] }
    public static var autoRecordGameBundleIDs: [String] { Defaults[.autoRecordGameBundleIDs] }
    public static var autoRecordExcludedBundleIDs: [String] { Defaults[.autoRecordExcludedBundleIDs] }
    public static var captureSystemAudio: Bool { Defaults[.captureSystemAudio] }
    public static var captureMicrophone: Bool { Defaults[.captureMicrophone] }
    public static var mergeAudioTracks: Bool {
        isFeatureEnabled(.audioMixing) ? Defaults[.mergeAudioTracks] : true
    }
    public static var playAudioCueOnSave: Bool { Defaults[.playAudioCueOnSave] }
    /// When on, the menu bar shows a plain static icon instead of the red recording indicator and timer.
    public static var staticMenuBarIcon: Bool { Defaults[.staticMenuBarIcon] }
    public static var showNotificationOnSave: Bool { Defaults[.showNotificationOnSave] }
    public static var copyScreenshotToClipboard: Bool { Defaults[.copyScreenshotToClipboard] }
    public static var showClipThumbnailAfterSave: Bool {
        isFeatureEnabled(.quickSaveAndThumbnail) && Defaults[.showClipThumbnailAfterSave]
    }
    public static var clipThumbnailDurationSeconds: Int { Defaults[.clipThumbnailDurationSeconds] }
    public static var clipFilenameTemplate: String {
        isFeatureEnabled(.systemAndFileTuning) ? Defaults[.clipFilenameTemplate] : FilenameTemplate.default
    }
    public static var clipDateFormat: String {
        isFeatureEnabled(.systemAndFileTuning) ? Defaults[.clipDateFormat] : FilenameTemplate.defaultDateFormat
    }
    public static var clipTimeFormat: String {
        isFeatureEnabled(.systemAndFileTuning) ? Defaults[.clipTimeFormat] : FilenameTemplate.defaultTimeFormat
    }
    public static var memoryCapMB: Double {
        isFeatureEnabled(.systemAndFileTuning) ? Defaults[.memoryCapMB] : Defaults.Keys.memoryCapMB.defaultValue
    }

    public static var frameRate: Int {
        Defaults[.frameRate]
    }

    public static var queueDepth: Int {
        isFeatureEnabled(.systemAndFileTuning) ? Defaults[.queueDepth] : Defaults.Keys.queueDepth.defaultValue
    }

    public static var captureMode: String {
        isFeatureEnabled(.proVideo) ? Defaults[.captureMode] : CaptureMode.single.rawValue
    }

    public static var captureDisplayID: String {
        Defaults[.captureDisplayID]
    }

    public static var captureDisplayID2: String {
        Defaults[.captureDisplayID2]
    }

    public static var captureDisplayPriorities: [String] {
        let stored = Defaults[.captureDisplayPriorities]
        if !stored.isEmpty {
            return stored
        }
        let single = Defaults[.captureDisplayID]
        return single.isEmpty ? [] : [single]
    }

    /// Upgrade display selections that were saved as raw `CGDirectDisplayID`s.
    ///
    /// Runs at launch. A value can only be migrated while the display it points at is
    /// still attached, so anything unresolvable is left untouched and picked up on a
    /// later launch — the raw ID keeps working in the meantime.
    public static func migrateDisplaySelectionsIfNeeded() {
        let online = DisplayIdentity.onlineDisplayIDs()
        guard !online.isEmpty else { return }

        let keys: [Defaults.Key<String>] = [.captureDisplayID, .captureDisplayID2]
        for key in keys {
            let stored = Defaults[key]
            if let migrated = DisplayIdentity.migratedKey(forLegacyValue: stored, among: online) {
                Defaults[key] = migrated
            }
        }

        let priorities = Defaults[.captureDisplayPriorities]
        if !priorities.isEmpty {
            var updated = priorities
            var changed = false
            for (idx, key) in priorities.enumerated() {
                if let migrated = DisplayIdentity.migratedKey(forLegacyValue: key, among: online) {
                    updated[idx] = migrated
                    changed = true
                }
            }
            if changed {
                Defaults[.captureDisplayPriorities] = updated
            }
        }
    }

    public static var dualCaptureSaveMode: String {
        Defaults[.dualCaptureSaveMode]
    }

    public static var dualCaptureSaveModeEnum: DualCaptureSaveMode {
        DualCaptureSaveMode(rawValue: Defaults[.dualCaptureSaveMode]) ?? .sideBySide
    }

    public static var cameraOverlayEnabled: Bool {
        isFeatureEnabled(.cameraOverlay) && Defaults[.cameraOverlayEnabled]
    }
    /// Empty string means the system default camera.
    public static var cameraDeviceID: String { Defaults[.cameraDeviceID] }
    public static var cameraPositionEnum: CameraOverlayPosition {
        CameraOverlayPosition(rawValue: Defaults[.cameraPosition]) ?? .topLeft
    }
    public static var cameraSizeEnum: CameraOverlaySize {
        CameraOverlaySize(rawValue: Defaults[.cameraSize]) ?? .small
    }
    public static var cameraBorderEnabled: Bool { Defaults[.cameraBorderEnabled] }
    public static var cameraResolutionEnum: CameraCaptureResolution {
        CameraCaptureResolution(rawValue: Defaults[.cameraResolution]) ?? .hd720p30
    }
    public static var cameraOverlayLayout: CameraOverlayLayout {
        CameraOverlayLayout(
            position: cameraPositionEnum,
            size: cameraSizeEnum,
            borderEnabled: cameraBorderEnabled
        )
    }

    public static var systemAudioVolume: Double { Defaults[.systemAudioVolume] }
    public static var microphoneVolume: Double { Defaults[.microphoneVolume] }
    public static var isSystemAudioMuted: Bool { Defaults[.isSystemAudioMuted] }
    public static var isMicrophoneMuted: Bool { Defaults[.isMicrophoneMuted] }

    public static func setSystemAudioVolume(_ volume: Double) {
        Defaults[.systemAudioVolume] = min(max(volume, 0.0), 1.0)
    }

    /// The microphone slider goes past 100% because a built-in or headset
    /// mic is captured raw and sits far below game audio, and there is no
    /// other way to bring a voice up to it. 400% is +12 dB. System audio
    /// arrives at full level already, so its slider only turns down.
    public static let maximumMicrophoneVolume = 4.0

    public static func setMicrophoneVolume(_ volume: Double) {
        Defaults[.microphoneVolume] = clampedMicrophoneVolume(volume)
    }

    public static func clampedMicrophoneVolume(_ volume: Double) -> Double {
        guard volume.isFinite else { return 1.0 }
        return min(max(volume, 0.0), maximumMicrophoneVolume)
    }

    public static func selectPrimaryDisplay(_ displayKey: String) {
        let trimmed = displayKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let previousPrimary = Defaults[.captureDisplayID]
        let onlineKeys = DisplayIdentity.onlineDisplayIDs().map { DisplayIdentity.stableKey(for: $0) }
        var priorities = Defaults[.captureDisplayPriorities].filter { !$0.isEmpty }
        for key in onlineKeys where !priorities.contains(key) {
            priorities.append(key)
        }
        priorities.removeAll { $0 == trimmed }
        priorities.insert(trimmed, at: 0)

        Defaults[.captureDisplayPriorities] = priorities
        Defaults[.captureDisplayID] = trimmed

        if Defaults[.captureMode] == CaptureMode.dualSideBySide.rawValue,
           Defaults[.captureDisplayID2] == trimmed,
           !previousPrimary.isEmpty,
           previousPrimary != trimmed {
            Defaults[.captureDisplayID2] = previousPrimary
        }
    }

    public static func loadCaptureProfiles() -> [CaptureProfile] {
        guard let data = Defaults[.captureProfilesJSON].data(using: .utf8) else {
            return []
        }
        do {
            let profiles = try JSONDecoder().decode([CaptureProfile].self, from: data)
            return profiles.sorted { $0.updatedAt > $1.updatedAt }
        } catch {
            logger.error("Saved capture profiles could not be decoded: \(String(describing: error), privacy: .public)")
            return []
        }
    }

    public static func isCaptureProfileActive(_ profile: CaptureProfile) -> Bool {
        let currentHDR = Defaults[.captureHDR]
        let profileHDR = profile.captureHDR ?? false
        guard currentHDR == profileHDR,
              Defaults[.videoCodec] == profile.videoCodecRawValue,
              Defaults[.captureMode] == profile.captureModeRawValue,
              Defaults[.captureResolution] == profile.captureResolutionRawValue,
              Defaults[.frameRate] == profile.frameRate,
              abs(Defaults[.bitrateMbps] - profile.bitrateMbps) < 0.01,
              Defaults[.captureSystemAudio] == profile.captureSystemAudio,
              Defaults[.captureMicrophone] == profile.captureMicrophone,
              Defaults[.perAppAudioEnabled] == profile.perAppAudioEnabled,
              Defaults[.longBufferEnabled] == profile.longBufferEnabled,
              Defaults[.longBufferDurationMinutes] == profile.longBufferDurationMinutes else {
            return false
        }
        if profile.captureModeRawValue == CaptureMode.dualSideBySide.rawValue,
           Defaults[.dualCaptureSaveMode] != profile.dualCaptureSaveModeRawValue {
            return false
        }
        if profile.captureResolutionRawValue == CaptureResolution.custom.rawValue,
           (Defaults[.customCaptureWidth] != profile.customCaptureWidth
            || Defaults[.customCaptureHeight] != profile.customCaptureHeight) {
            return false
        }
        if !profile.captureDisplayID.isEmpty && Defaults[.captureDisplayID] != profile.captureDisplayID {
            return false
        }
        if profile.captureModeRawValue == CaptureMode.dualSideBySide.rawValue,
           !profile.captureDisplayID2.isEmpty,
           Defaults[.captureDisplayID2] != profile.captureDisplayID2 {
            return false
        }
        if let merge = profile.mergeAudioTracks, Defaults[.mergeAudioTracks] != merge {
            return false
        }
        if Defaults[.microphoneID] != profile.microphoneID {
            return false
        }
        if Defaults[.excludeOwnAppAudio] != profile.excludeOwnAppAudio {
            return false
        }
        if profile.perAppAudioEnabled,
           !profile.perAppAudioBundleID.isEmpty,
           Defaults[.perAppAudioBundleID] != profile.perAppAudioBundleID {
            return false
        }
        if let mutedApps = profile.mutedAudioAppBundleIDs,
           Defaults[.mutedAudioAppBundleIDs] != mutedApps {
            return false
        }
        if abs(Defaults[.systemAudioVolume] - profile.systemAudioVolume) >= 0.01 {
            return false
        }
        if abs(Defaults[.microphoneVolume] - clampedMicrophoneVolume(profile.microphoneVolume)) >= 0.01 {
            return false
        }
        if abs(Defaults[.memoryCapMB] - profile.memoryCapMB) >= 0.5 {
            return false
        }
        if Defaults[.queueDepth] != profile.queueDepth {
            return false
        }
        // Camera fields are optional: profiles saved before the camera overlay
        // existed have nil here and don't constrain the current camera settings.
        if let value = profile.cameraOverlayEnabled, Defaults[.cameraOverlayEnabled] != value {
            return false
        }
        if let value = profile.cameraDeviceID, Defaults[.cameraDeviceID] != value {
            return false
        }
        if let value = profile.cameraPosition, Defaults[.cameraPosition] != value {
            return false
        }
        if let value = profile.cameraSize, Defaults[.cameraSize] != value {
            return false
        }
        if let value = profile.cameraBorderEnabled, Defaults[.cameraBorderEnabled] != value {
            return false
        }
        if let value = profile.cameraResolution, Defaults[.cameraResolution] != value {
            return false
        }
        if let value = profile.videoCaptureFilterModeRawValue, Defaults[.videoCaptureFilterMode] != value {
            return false
        }
        if let value = profile.hideMenuBarInRecording, Defaults[.hideMenuBarInRecording] != value {
            return false
        }
        if let value = profile.hideFloatingUtilityApps, Defaults[.hideFloatingUtilityApps] != value {
            return false
        }
        if let value = profile.hiddenVideoAppBundleIDs, Defaults[.hiddenVideoAppBundleIDs] != value {
            return false
        }
        if let value = profile.selectedVideoAppBundleID, Defaults[.selectedVideoAppBundleID] != value {
            return false
        }
        if let theme = profile.themeSnapshot, currentThemeSnapshot() != theme {
            return false
        }
        return true
    }

    public static func currentThemeSnapshot() -> ProfileThemeSnapshot {
        ProfileThemeSnapshot(
            colorSchemeRawValue: Defaults[.themeColorScheme].rawValue,
            atmosphereRawValue: Defaults[.themeAtmosphere].rawValue,
            accentModeRawValue: Defaults[.themeAccentMode].rawValue,
            primaryAccentHex: ColorHex.normalized(Defaults[.themePrimaryAccentHex]),
            secondaryAccentHex: ColorHex.normalized(Defaults[.themeSecondaryAccentHex], defaultHex: "#00A3FF"),
            useDualToneAccent: Defaults[.themeUseDualToneAccent],
            surfaceStyleRawValue: Defaults[.themeSurfaceStyle].rawValue
        )
    }

    public static func applyThemeSnapshot(_ snapshot: ProfileThemeSnapshot) {
        Defaults[.themeColorScheme] = ThemeColorScheme(rawValue: snapshot.colorSchemeRawValue) ?? .system
        Defaults[.themeAtmosphere] = ThemeAtmosphere(rawValue: snapshot.atmosphereRawValue) ?? .native
        Defaults[.themeAccentMode] = ThemeAccentMode(rawValue: snapshot.accentModeRawValue) ?? .atmosphere
        Defaults[.themePrimaryAccentHex] = ColorHex.normalized(snapshot.primaryAccentHex)
        Defaults[.themeSecondaryAccentHex] = ColorHex.normalized(snapshot.secondaryAccentHex, defaultHex: "#00A3FF")
        Defaults[.themeUseDualToneAccent] = snapshot.useDualToneAccent
        Defaults[.themeSurfaceStyle] = ThemeSurfaceStyle(rawValue: snapshot.surfaceStyleRawValue) ?? .glass
    }

    public static func resetThemeToDefaults() {
        Defaults[.themeColorScheme] = .system
        Defaults[.themeAtmosphere] = .native
        Defaults[.themeAccentMode] = .atmosphere
        Defaults[.themePrimaryAccentHex] = "#00E5CC"
        Defaults[.themeSecondaryAccentHex] = "#00A3FF"
        Defaults[.themeUseDualToneAccent] = true
        Defaults[.themeSurfaceStyle] = .glass
    }

    @discardableResult
    public static func applyCaptureProfile(id: String) -> Bool {
        let profiles = loadCaptureProfiles()
        guard let profile = profiles.first(where: {
            $0.id.uuidString.caseInsensitiveCompare(id) == .orderedSame || $0.id.uuidString == id
        }) else {
            return false
        }

        applyCaptureProfile(profile)
        return true
    }

    public static func applyCaptureProfile(_ profile: CaptureProfile) {
        Defaults[.captureHDR] = profile.captureHDR ?? false
        Defaults[.videoCodec] = profile.videoCodecRawValue
        Defaults[.captureMode] = profile.captureModeRawValue
        Defaults[.captureDisplayID] = profile.captureDisplayID
        Defaults[.captureDisplayID2] = profile.captureDisplayID2
        if let priorities = profile.captureDisplayPriorities, !priorities.isEmpty {
            Defaults[.captureDisplayPriorities] = priorities
        } else if !profile.captureDisplayID.isEmpty {
            Defaults[.captureDisplayPriorities] = [profile.captureDisplayID]
        }
        Defaults[.dualCaptureSaveMode] = profile.dualCaptureSaveModeRawValue
        Defaults[.captureResolution] = profile.captureResolutionRawValue
        Defaults[.customCaptureWidth] = profile.customCaptureWidth
        Defaults[.customCaptureHeight] = profile.customCaptureHeight
        Defaults[.frameRate] = profile.frameRate
        Defaults[.bitrateMbps] = profile.bitrateMbps
        Defaults[.qualityPreset] = profile.qualityPresetRawValue

        Defaults[.captureSystemAudio] = profile.captureSystemAudio
        Defaults[.captureMicrophone] = profile.captureMicrophone
        Defaults[.mergeAudioTracks] = profile.mergeAudioTracks ?? true
        Defaults[.microphoneID] = profile.microphoneID
        Defaults[.excludeOwnAppAudio] = profile.excludeOwnAppAudio
        Defaults[.perAppAudioEnabled] = profile.perAppAudioEnabled
        Defaults[.perAppAudioBundleID] = profile.perAppAudioBundleID
        Defaults[.mutedAudioAppBundleIDs] = profile.mutedAudioAppBundleIDs ?? []
        Defaults[.systemAudioVolume] = profile.systemAudioVolume
        Defaults[.microphoneVolume] = clampedMicrophoneVolume(profile.microphoneVolume)

        Defaults[.memoryCapMB] = profile.memoryCapMB
        Defaults[.queueDepth] = profile.queueDepth
        Defaults[.longBufferEnabled] = profile.longBufferEnabled
        Defaults[.longBufferDurationMinutes] = profile.longBufferDurationMinutes
        if let cameraOverlayEnabled = profile.cameraOverlayEnabled {
            Defaults[.cameraOverlayEnabled] = cameraOverlayEnabled
        }
        if let cameraDeviceID = profile.cameraDeviceID {
            Defaults[.cameraDeviceID] = cameraDeviceID
        }
        if let cameraPosition = profile.cameraPosition {
            Defaults[.cameraPosition] = cameraPosition
        }
        if let cameraSize = profile.cameraSize {
            Defaults[.cameraSize] = cameraSize
        }
        if let cameraBorderEnabled = profile.cameraBorderEnabled {
            Defaults[.cameraBorderEnabled] = cameraBorderEnabled
        }
        if let cameraResolution = profile.cameraResolution {
            Defaults[.cameraResolution] = cameraResolution
        }
        if let videoCaptureFilterMode = profile.videoCaptureFilterModeRawValue {
            Defaults[.videoCaptureFilterMode] = videoCaptureFilterMode
        }
        if let hideMenuBar = profile.hideMenuBarInRecording {
            Defaults[.hideMenuBarInRecording] = hideMenuBar
        }
        if let hideFloating = profile.hideFloatingUtilityApps {
            Defaults[.hideFloatingUtilityApps] = hideFloating
        }
        if let hiddenApps = profile.hiddenVideoAppBundleIDs {
            Defaults[.hiddenVideoAppBundleIDs] = hiddenApps
        }
        if let selectedApp = profile.selectedVideoAppBundleID {
            Defaults[.selectedVideoAppBundleID] = selectedApp
        }
        if let themeSnapshot = profile.themeSnapshot {
            applyThemeSnapshot(themeSnapshot)
        }
    }

    public static func effectiveSystemAudioVolume(
        volume: Double = systemAudioVolume,
        isMuted: Bool = isSystemAudioMuted
    ) -> Double {
        isMuted ? 0.0 : volume
    }

    public static func effectiveMicrophoneVolume(
        volume: Double = microphoneVolume,
        isMuted: Bool = isMicrophoneMuted,
        isPushToMuteActive: Bool = false
    ) -> Double {
        (isMuted || isPushToMuteActive) ? 0.0 : clampedMicrophoneVolume(volume)
    }

    public static var captureHDR: Bool {
        isFeatureEnabled(.proVideo) && Defaults[.captureHDR]
    }
    public static var isHDRCaptureActive: Bool {
        // The camera overlay is composited in 8-bit SDR, so HDR is impossible
        // while it is enabled.
        captureHDR && !cameraOverlayEnabled && CaptureManager.supportsHDRCapture
            && (captureMode != CaptureMode.dualSideBySide.rawValue || dualCaptureSaveModeEnum == .separateFiles)
    }
    public static var effectiveVideoCodec: String { isHDRCaptureActive ? "hevc" : videoCodec }
    public static var showCursorInRecording: Bool { Defaults[.showCursorInRecording] }
    public static var videoCaptureFilterMode: String { Defaults[.videoCaptureFilterMode] }
    public static var videoCaptureFilterModeEnum: VideoCaptureFilterMode {
        VideoCaptureFilterMode(rawValue: Defaults[.videoCaptureFilterMode]) ?? .fullDisplay
    }
    public static var hideMenuBarInRecording: Bool { Defaults[.hideMenuBarInRecording] }
    public static var hideFloatingUtilityApps: Bool { Defaults[.hideFloatingUtilityApps] }
    public static var hiddenVideoAppBundleIDs: [String] { Defaults[.hiddenVideoAppBundleIDs] }
    public static var selectedVideoAppBundleID: String { Defaults[.selectedVideoAppBundleID] }
    /// True whenever video content filtering excludes applications from the
    /// video SCStream, requiring system audio to be routed through a separate
    /// unfiltered audio stream so other apps are not silently muted.
    public static var videoFilterRequiresSplitSystemAudio: Bool {
        videoCaptureFilterModeEnum != .fullDisplay
    }

    public static func makeVideoContentFilterConfig(
        activeAppPID: pid_t? = nil,
        activeAppBundleID: String? = nil
    ) -> VideoContentFilterConfig {
        VideoContentFilterConfig(
            mode: videoCaptureFilterModeEnum,
            hideMenuBar: hideMenuBarInRecording,
            hideFloatingUtilityApps: hideFloatingUtilityApps,
            hiddenBundleIDs: hiddenVideoAppBundleIDs,
            selectedAppBundleID: selectedVideoAppBundleID,
            activeAppPID: activeAppPID,
            activeAppBundleID: activeAppBundleID,
            ownBundleID: Bundle.main.bundleIdentifier
        )
    }

    public static func isVideoAppHidden(_ bundleID: String) -> Bool {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return Defaults[.hiddenVideoAppBundleIDs].contains {
            $0.caseInsensitiveCompare(trimmed) == .orderedSame
        }
    }

    public static func hideVideoApp(_ bundleID: String) {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isVideoAppHidden(trimmed) else { return }
        Defaults[.hiddenVideoAppBundleIDs].append(trimmed)
    }

    public static func unhideVideoApp(_ bundleID: String) {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        Defaults[.hiddenVideoAppBundleIDs].removeAll {
            $0.caseInsensitiveCompare(trimmed) == .orderedSame
        }
    }

    public static func unhideAllVideoApps() {
        guard !Defaults[.hiddenVideoAppBundleIDs].isEmpty else { return }
        Defaults[.hiddenVideoAppBundleIDs] = []
    }

    public static var videoCodec: String {
        isFeatureEnabled(.proVideo) ? Defaults[.videoCodec] : VideoCodec.hevc.rawValue
    }
    public static var bitrateMbps: Double { Defaults[.bitrateMbps] }
    public static var captureResolution: String {
        if !isFeatureEnabled(.proVideo) && Defaults[.captureResolution] == CaptureResolution.custom.rawValue {
            return CaptureResolution.native.rawValue
        }
        return Defaults[.captureResolution]
    }
    public static var customCaptureWidth: Int { Defaults[.customCaptureWidth] }
    public static var customCaptureHeight: Int { Defaults[.customCaptureHeight] }
    public static var excludeOwnAppAudio: Bool {
        isFeatureEnabled(.audioMixing) ? Defaults[.excludeOwnAppAudio] : true
    }
    public static var microphoneID: String {
        isFeatureEnabled(.audioMixing) ? Defaults[.microphoneID] : ""
    }
    public static var perAppAudioEnabled: Bool {
        isFeatureEnabled(.audioMixing) && Defaults[.perAppAudioEnabled]
    }
    public static var perAppAudioBundleID: String { Defaults[.perAppAudioBundleID] }
    public static var mutedAudioAppBundleIDs: [String] {
        isFeatureEnabled(.audioMixing) ? Defaults[.mutedAudioAppBundleIDs] : []
    }

    public static func isAppAudioMuted(_ bundleID: String) -> Bool {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return Defaults[.mutedAudioAppBundleIDs].contains {
            $0.caseInsensitiveCompare(trimmed) == .orderedSame
        }
    }

    public static func muteAudioApp(_ bundleID: String) {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isAppAudioMuted(trimmed) else { return }
        Defaults[.mutedAudioAppBundleIDs].append(trimmed)
    }

    public static func unmuteAudioApp(_ bundleID: String) {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        Defaults[.mutedAudioAppBundleIDs].removeAll {
            $0.caseInsensitiveCompare(trimmed) == .orderedSame
        }
    }

    public static func toggleAudioAppMute(_ bundleID: String) {
        if isAppAudioMuted(bundleID) {
            unmuteAudioApp(bundleID)
        } else {
            muteAudioApp(bundleID)
        }
    }

    public static func unmuteAllAudioApps() {
        guard !Defaults[.mutedAudioAppBundleIDs].isEmpty else { return }
        Defaults[.mutedAudioAppBundleIDs] = []
    }

    /// Running user applications (excluding this app itself), sorted alphabetically.
    public static func capturableRunningApplications(excluding excludedBundleIDs: [String] = []) -> [AudioApplicationOption] {
        let excludedLowercased = Set(excludedBundleIDs.map { $0.lowercased() })
        let ownID = Bundle.main.bundleIdentifier?.lowercased()
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> AudioApplicationOption? in
                guard let bundleID = app.bundleIdentifier, !bundleID.isEmpty else { return nil }
                let lower = bundleID.lowercased()
                guard lower != ownID,
                      !excludedLowercased.contains(lower),
                      seen.insert(lower).inserted else {
                    return nil
                }
                return AudioApplicationOption(bundleID: bundleID, name: app.localizedName ?? bundleID)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public static func isApplicationRunning(_ bundleID: String) -> Bool {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier?.caseInsensitiveCompare(trimmed) == .orderedSame
        }
    }

    public static func appDisplayName(for bundleID: String) -> String {
        if let running = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier?.caseInsensitiveCompare(bundleID) == .orderedSame
        }), let name = running.localizedName, !name.isEmpty {
            return name
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
           let bundle = Bundle(url: url) {
            if let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, !name.isEmpty {
                return name
            }
            if let name = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String, !name.isEmpty {
                return name
            }
            return url.deletingPathExtension().lastPathComponent
        }
        if let preset = GameAutoRecordPresets.defaultExclusionPresets.first(where: { $0.bundleIDs.contains(bundleID) }) {
            return preset.name
        }
        return bundleID
    }

    public static func appIcon(for bundleID: String) -> NSImage? {
        if let running = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier?.caseInsensitiveCompare(bundleID) == .orderedSame
        }), let icon = running.icon {
            return icon
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return nil
    }

    // NSCache is documented as thread-safe, but the SDK doesn't mark it Sendable.
    nonisolated(unsafe) private static let appIconBase64Cache = NSCache<NSString, NSString>()
    private static let missingIconSentinel = "__none__"

    public static func appIconBase64(for bundleID: String, dimension: Int = 64) -> String? {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let cacheKey = "\(trimmed.lowercased()):\(dimension)" as NSString
        if let cached = appIconBase64Cache.object(forKey: cacheKey) {
            let value = cached as String
            return value == missingIconSentinel ? nil : value
        }
        guard let icon = appIcon(for: trimmed),
              let bitmap = NSBitmapImageRep(
                  bitmapDataPlanes: nil,
                  pixelsWide: dimension,
                  pixelsHigh: dimension,
                  bitsPerSample: 8,
                  samplesPerPixel: 4,
                  hasAlpha: true,
                  isPlanar: false,
                  colorSpaceName: .deviceRGB,
                  bytesPerRow: 0,
                  bitsPerPixel: 0
              ) else {
            appIconBase64Cache.setObject(missingIconSentinel as NSString, forKey: cacheKey)
            return nil
        }
        bitmap.size = NSSize(width: dimension, height: dimension)
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current = context
        context?.imageInterpolation = .high
        icon.draw(
            in: NSRect(x: 0, y: 0, width: dimension, height: dimension),
            from: .zero,
            operation: .copy,
            fraction: 1.0
        )
        NSGraphicsContext.restoreGraphicsState()
        guard let pngData = bitmap.representation(using: .png, properties: [:]) else {
            appIconBase64Cache.setObject(missingIconSentinel as NSString, forKey: cacheKey)
            return nil
        }
        let encoded = pngData.base64EncodedString()
        appIconBase64Cache.setObject(encoded as NSString, forKey: cacheKey)
        return encoded
    }

    public static var longBufferEnabled: Bool {
        isFeatureEnabled(.extendedReplay) && Defaults[.longBufferEnabled]
    }
    public static var longBufferDurationMinutes: Int { Defaults[.longBufferDurationMinutes] }
    public static var longBufferDurationSeconds: Int {
        LongBufferDuration(rawValue: longBufferDurationMinutes)?.seconds ?? LongBufferDuration.fiveMinutes.seconds
    }
    public static var companionServerEnabled: Bool {
        isFeatureEnabled(.companion) && Defaults[.companionServerEnabled]
    }
    public static var companionServerPort: Int { Defaults[.companionServerPort] }
    public static var companionCustomServerName: String { Defaults[.companionCustomServerName] }

    /// The memory cap every install had before it scaled with the Mac's RAM.
    public static let legacyMemoryCapMB: Double = 1536

    /// Memory cap a new install starts with: about a tenth of the Mac's RAM,
    /// on the Memory cap slider's 64 MB steps, between 512 MB and the 1536 MB
    /// every Mac used to get. An 8 GB Mac starts at 768 MB; 16 GB and up keep
    /// 1536 MB. The cap is a ceiling for long replay buffers, not what a
    /// buffer uses, and Settings offers to raise it when a buffer needs more.
    public static func defaultMemoryCapMB(
        physicalMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory
    ) -> Double {
        let step = 64.0
        let tenthMB = Double(physicalMemoryBytes) / (1024 * 1024) / 10
        let stepped = (tenthMB / step).rounded(.down) * step
        return min(max(stepped, 512), legacyMemoryCapMB)
    }

    /// Bitrate a new install starts with: what the Quality preset recommends
    /// for the size it will capture at. The flat 25 Mbps default suits a
    /// 1440p capture; on a MacBook Air's smaller display it buffered two and
    /// a half times the video the picture needs.
    public static func initialBitrateMbps(
        displayWidth: Int,
        displayHeight: Int,
        preset: QualityPreset = .quality,
        frameRate: Int = Defaults.Keys.frameRate.defaultValue
    ) -> Double {
        guard displayWidth > 0, displayHeight > 0 else {
            return Defaults.Keys.bitrateMbps.defaultValue
        }
        return BitrateGuide.recommendedMbps(
            preset: preset,
            width: displayWidth,
            height: displayHeight,
            frameRate: frameRate,
            isH264SDR: false
        )
    }

    /// One-time setup of the defaults that depend on the Mac itself. Runs at
    /// launch, after onboarding has decided whether this is an established
    /// installation.
    ///
    /// A new install gets a bitrate sized for its display, and the RAM-scaled
    /// memory cap simply by never storing one. An established install keeps
    /// what it has been recording with: its memory cap is pinned to the old
    /// default if it never chose one, and its bitrate is left alone.
    public static func seedPerformanceDefaultsIfNeeded(
        isEstablishedInstall: Bool = Defaults[.hasCompletedOnboarding],
        mainDisplaySize: CGSize = CGDisplayBounds(CGMainDisplayID()).size,
        store: UserDefaults = .standard
    ) {
        guard !Defaults[.didSeedPerformanceDefaults] else { return }
        Defaults[.didSeedPerformanceDefaults] = true

        if isEstablishedInstall {
            if store.object(forKey: Defaults.Keys.memoryCapMB.name) == nil,
               Defaults.Keys.memoryCapMB.defaultValue != legacyMemoryCapMB {
                Defaults[.memoryCapMB] = legacyMemoryCapMB
            }
            return
        }

        if store.object(forKey: Defaults.Keys.bitrateMbps.name) == nil {
            Defaults[.bitrateMbps] = initialBitrateMbps(
                displayWidth: Int(mainDisplaySize.width),
                displayHeight: Int(mainDisplaySize.height),
                preset: QualityPreset(rawValue: Defaults[.qualityPreset]) ?? .quality,
                frameRate: Defaults[.frameRate]
            )
        }
    }

    /// RAM one audio ring buffer uses per second. Audio is buffered as 48 kHz
    /// stereo 16-bit PCM (capture delivers Float32, which the ring buffer
    /// halves; AAC encoding only happens when a clip is saved), so it is
    /// still far heavier than the compressed track that ends up in the file.
    public static let audioRingBufferBytesPerSecond: Double = 48_000 * 2 * 2

    /// Extra audio kept beyond the retained window, for the keyframe a clip
    /// starts on: the encoder keeps keyframes under 3 s apart.
    public static let audioKeyframeMarginSeconds: TimeInterval = 3.0

    /// Video ring buffers that actually fill in a capture mode. Side-by-side
    /// dual capture encodes one composite stream into the primary buffer, and
    /// only separate files fill one buffer per display. Splitting the cap
    /// across all three buffers that exist left most of it unused in dual mode.
    public static func activeVideoBufferCount(isDualMode: Bool, isSeparateDualSave: Bool) -> Int {
        isDualMode && isSeparateDualSave ? 2 : 1
    }

    /// Splits the memory cap between the ring buffers, audio first.
    ///
    /// PCM audio fills at a fixed 192 kB/s per source, while video fills at
    /// whatever the encoder actually produces, usually well under the bitrate
    /// setting. Any split that guesses the video rate leaves audio running out
    /// first whenever the guess is high, and a clip then opens on silence. So
    /// each audio buffer gets exactly what the retained window needs (plus
    /// the keyframe margin) and video gets the rest. If the cap is too small
    /// for both, video is what comes up short: clips get shorter but keep
    /// their sound.
    public static func ringBufferMemoryCaps(
        isDualMode: Bool,
        isSeparateDualSave: Bool,
        captureSystemAudio: Bool,
        captureMicrophone: Bool,
        retainedSeconds: TimeInterval = ringBufferTimeCapSeconds,
        totalCapMB: Double = memoryCapMB
    ) -> (videoPerBuffer: Int, audioPerBuffer: Int) {
        let totalBytes = Int(totalCapMB * 1024 * 1024)
        let videoBufferCount = activeVideoBufferCount(isDualMode: isDualMode, isSeparateDualSave: isSeparateDualSave)

        var audioBufferCount = 0
        if captureSystemAudio {
            audioBufferCount += 1
        }
        if captureMicrophone {
            audioBufferCount += 1
        }

        let minimumVideoBytes = 32 * 1024 * 1024
        let minimumAudioBytes = 8 * 1024 * 1024

        guard audioBufferCount > 0 else {
            return (max(minimumVideoBytes, totalBytes / videoBufferCount), minimumAudioBytes)
        }

        let audioNeed = Int((max(retainedSeconds, 0) + audioKeyframeMarginSeconds) * audioRingBufferBytesPerSecond)
        let affordable = (totalBytes - minimumVideoBytes * videoBufferCount) / audioBufferCount
        let audioPerBuffer = max(minimumAudioBytes, min(audioNeed, affordable))
        let videoPool = totalBytes - audioPerBuffer * audioBufferCount
        let videoPerBuffer = max(minimumVideoBytes, videoPool / videoBufferCount)

        return (videoPerBuffer, audioPerBuffer)
    }

    public static func retinaPixelDimension(
        for pointDimension: Int,
        pointPixelScale: Double,
        maxPixelDimension: Int? = nil
    ) -> Int {
        let safeScale = max(pointPixelScale, 1.0)
        let scaledDimension = max(Int((Double(pointDimension) * safeScale).rounded()), 1)

        guard let maxPixelDimension, maxPixelDimension > 0 else {
            return scaledDimension
        }

        return min(scaledDimension, maxPixelDimension)
    }

    public static func scaledDimensions(
        displayWidth: Int,
        displayHeight: Int,
        pointPixelScale: Double = 1.0,
        maxPixelWidth: Int? = nil,
        maxPixelHeight: Int? = nil
    ) -> (width: Int, height: Int) {
        switch captureResolution {
        case CaptureResolution.half.rawValue:
            return (displayWidth / 2, displayHeight / 2)
        case CaptureResolution.retina.rawValue:
            return (
                retinaPixelDimension(
                    for: displayWidth,
                    pointPixelScale: pointPixelScale,
                    maxPixelDimension: maxPixelWidth
                ),
                retinaPixelDimension(
                    for: displayHeight,
                    pointPixelScale: pointPixelScale,
                    maxPixelDimension: maxPixelHeight
                )
            )
        case CaptureResolution.custom.rawValue:
            return (customCaptureWidth, customCaptureHeight)
        default:
            return (displayWidth, displayHeight)
        }
    }
}

public extension Defaults.Keys {
    static let bufferDurationSeconds = Key<Int>("bufferDurationSeconds", default: 30)
    static let outputDirectoryPath = Key<String>("outputDirectoryPath", default: AppSettings.defaultOutputDirectoryPath)
    static let screenshotDirectoryPath = Key<String>("screenshotDirectoryPath", default: AppSettings.defaultScreenshotDirectoryPath)
    static let launchAtLogin = Key<Bool>("launchAtLogin", default: false)
    static let mainWindowLaunchBehavior = Key<String>(MainWindowState.launchBehaviorKey, default: MainWindowLaunchBehavior.mainWindow.rawValue)
    static let mainWindowStartPage = Key<String>(MainWindowState.startPageKey, default: MainWindowStartPage.home.rawValue)
    static let autoStartRecordingOnLaunch = Key<Bool>("autoStartRecordingOnLaunch", default: true)
    static let resumeRecordingAfterWake = Key<Bool>("resumeRecordingAfterWake", default: true)
    static let clipGameBindingMode = Key<ClipGameBindingMode>("clipGameBindingMode", default: .gamesOnly)
    static let autoRecordGamesEnabled = Key<Bool>("autoRecordGamesEnabled", default: false)
    static let autoRecordStopWhenGameCloses = Key<Bool>("autoRecordStopWhenGameCloses", default: true)
    static let autoRecordGameBundleIDs = Key<[String]>("autoRecordGameBundleIDs", default: [])
    static let autoRecordExcludedBundleIDs = Key<[String]>("autoRecordExcludedBundleIDs", default: [])

    static let captureHDR = Key<Bool>("captureHDR", default: false)
    static let showCursorInRecording = Key<Bool>("showCursorInRecording", default: true)
    static let videoCaptureFilterMode = Key<String>("videoCaptureFilterMode", default: VideoCaptureFilterMode.fullDisplay.rawValue)
    static let hideMenuBarInRecording = Key<Bool>("hideMenuBarInRecording", default: false)
    static let hideFloatingUtilityApps = Key<Bool>("hideFloatingUtilityApps", default: true)
    static let hiddenVideoAppBundleIDs = Key<[String]>("hiddenVideoAppBundleIDs", default: [])
    static let selectedVideoAppBundleID = Key<String>("selectedVideoAppBundleID", default: "")
    static let staticMenuBarIcon = Key<Bool>("staticMenuBarIcon", default: false)
    static let videoCodec = Key<String>("videoCodec", default: VideoCodec.hevc.rawValue)
    static let captureMode = Key<String>("captureMode", default: "single")
    static let captureDisplayID = Key<String>("captureDisplayID", default: "")
    static let captureDisplayID2 = Key<String>("captureDisplayID2", default: "")
    static let captureDisplayPriorities = Key<[String]>("captureDisplayPriorities", default: [])
    static let dualCaptureSaveMode = Key<String>("dualCaptureSaveMode", default: DualCaptureSaveMode.sideBySide.rawValue)
    static let captureResolution = Key<String>("captureResolution", default: CaptureResolution.native.rawValue)
    static let customCaptureWidth = Key<Int>("customCaptureWidth", default: 1920)
    static let customCaptureHeight = Key<Int>("customCaptureHeight", default: 1080)
    static let frameRate = Key<Int>("frameRate", default: 60)
    static let bitrateMbps = Key<Double>("bitrateMbps", default: 25)
    static let qualityPreset = Key<String>("qualityPreset", default: QualityPreset.quality.rawValue)

    static let cameraOverlayEnabled = Key<Bool>("cameraOverlayEnabled", default: false)
    static let cameraDeviceID = Key<String>("cameraDeviceID", default: "")   // "" = system default
    static let cameraPosition = Key<String>("cameraPosition", default: CameraOverlayPosition.topLeft.rawValue)
    static let cameraSize = Key<String>("cameraSize", default: CameraOverlaySize.small.rawValue)
    static let cameraBorderEnabled = Key<Bool>("cameraBorderEnabled", default: true)
    static let cameraResolution = Key<String>("cameraResolution", default: CameraCaptureResolution.hd720p30.rawValue)

    static let captureSystemAudio = Key<Bool>("captureSystemAudio", default: true)
    static let captureMicrophone = Key<Bool>("captureMicrophone", default: false)
    static let mergeAudioTracks = Key<Bool>("mergeAudioTracks", default: true)
    static let microphoneID = Key<String>("microphoneID", default: "")
    static let excludeOwnAppAudio = Key<Bool>("excludeOwnAppAudio", default: true)
    static let perAppAudioEnabled = Key<Bool>("perAppAudioEnabled", default: false)
    static let perAppAudioBundleID = Key<String>("perAppAudioBundleID", default: "")
    static let mutedAudioAppBundleIDs = Key<[String]>("mutedAudioAppBundleIDs", default: [])

    static let memoryCapMB = Key<Double>("memoryCapMB", default: AppSettings.defaultMemoryCapMB())
    static let didSeedPerformanceDefaults = Key<Bool>("didSeedPerformanceDefaults", default: false)
    static let queueDepth = Key<Int>("queueDepth", default: 5)
    static let playAudioCueOnSave = Key<Bool>("playAudioCueOnSave", default: true)
    static let showNotificationOnSave = Key<Bool>("showNotificationOnSave", default: true)
    static let copyScreenshotToClipboard = Key<Bool>("copyScreenshotToClipboard", default: false)
    // Off by default: a card after every save would get in the way while playing.
    static let showClipThumbnailAfterSave = Key<Bool>("showClipThumbnailAfterSave", default: false)
    /// Seconds the clip thumbnail stays on screen; 0 keeps it until dismissed.
    static let clipThumbnailDurationSeconds = Key<Int>("clipThumbnailDurationSeconds", default: 6)
    static let clipFilenameTemplate = Key<String>("clipFilenameTemplate", default: FilenameTemplate.default)
    static let clipDateFormat = Key<String>("clipDateFormat", default: FilenameTemplate.defaultDateFormat)
    static let clipTimeFormat = Key<String>("clipTimeFormat", default: FilenameTemplate.defaultTimeFormat)
    static let longBufferEnabled = Key<Bool>("longBufferEnabled", default: false)
    static let longBufferDurationMinutes = Key<Int>("longBufferDurationMinutes", default: LongBufferDuration.fiveMinutes.rawValue)
    static let longBufferWarningAccepted = Key<Bool>("longBufferWarningAccepted", default: false)
    static let longReplayTipDismissed = Key<Bool>("longReplayTipDismissed", default: false)
    static let captureProfilesJSON = Key<String>("captureProfilesJSON", default: "[]")

    static let systemAudioVolume = Key<Double>("systemAudioVolume", default: 1.0)
    static let microphoneVolume = Key<Double>("microphoneVolume", default: 1.0)
    static let isSystemAudioMuted = Key<Bool>("isSystemAudioMuted", default: false)
    static let isMicrophoneMuted = Key<Bool>("isMicrophoneMuted", default: false)

    // Off until the user opts in: no open port or Local Network prompt for
    // people who never use the companion app.
    static let companionServerEnabled = Key<Bool>("companionServerEnabled", default: false)
    static let companionServerPort = Key<Int>("companionServerPort", default: 7375)
    static let companionHideSensitiveInfo = Key<Bool>("companionHideSensitiveInfo", default: false)
    static let companionCustomServerName = Key<String>("companionCustomServerName", default: "")

    static let hasCompletedOnboarding = Key<Bool>("hasCompletedOnboarding", default: false)
    static let didPromptForScreenshotDirectory = Key<Bool>("didPromptForScreenshotDirectory", default: false)
    static let enabledFeatureModules = Key<Set<FeatureModule>>("enabledFeatureModules", default: ExperiencePreset.balanced.modules)
    static let didInitializeExperiencePreset = Key<Bool>("didInitializeExperiencePreset", default: false)
    static let didAddCameraFeatureModule = Key<Bool>("didAddCameraFeatureModule", default: false)

    static let themeColorScheme = Key<ThemeColorScheme>("themeColorScheme", default: .system)
    static let themeAtmosphere = Key<ThemeAtmosphere>("themeAtmosphere", default: .native)
    static let themeAccentMode = Key<ThemeAccentMode>("themeAccentMode", default: .atmosphere)
    static let themePrimaryAccentHex = Key<String>("themePrimaryAccentHex", default: "#00E5CC")
    static let themeSecondaryAccentHex = Key<String>("themeSecondaryAccentHex", default: "#00A3FF")
    static let themeUseDualToneAccent = Key<Bool>("themeUseDualToneAccent", default: true)
    static let themeSurfaceStyle = Key<ThemeSurfaceStyle>("themeSurfaceStyle", default: .glass)
}
