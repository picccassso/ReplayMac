import SwiftUI
import AppKit
import Capture
import Defaults

public struct SettingsView: View {
    @Default(.bufferDurationSeconds) var bufferDurationSeconds
    @Default(.outputDirectoryPath) var outputDirectoryPath
    @Default(.screenshotDirectoryPath) var screenshotDirectoryPath
    @Default(.launchAtLogin) var launchAtLogin
    @Default(.mainWindowLaunchBehavior) var mainWindowLaunchBehavior
    @Default(.mainWindowStartPage) var mainWindowStartPage
    @Default(.autoStartRecordingOnLaunch) var autoStartRecordingOnLaunch
    @Default(.resumeRecordingAfterWake) var resumeRecordingAfterWake
    @Default(.clipGameBindingMode) var clipGameBindingMode
    @Default(.autoRecordGamesEnabled) var autoRecordGamesEnabled
    @Default(.autoRecordStopWhenGameCloses) var autoRecordStopWhenGameCloses
    @Default(.autoRecordGameBundleIDs) var autoRecordGameBundleIDs
    @Default(.autoRecordExcludedBundleIDs) var autoRecordExcludedBundleIDs

    @Default(.captureHDR) var captureHDR
    @Default(.showCursorInRecording) var showCursorInRecording
    @Default(.videoCaptureFilterMode) var videoCaptureFilterModeRawValue
    @Default(.hideMenuBarInRecording) var hideMenuBarInRecording
    @Default(.hideFloatingUtilityApps) var hideFloatingUtilityApps
    @Default(.hiddenVideoAppBundleIDs) var hiddenVideoAppBundleIDs
    @Default(.selectedVideoAppBundleID) var selectedVideoAppBundleID
    @Default(.staticMenuBarIcon) var staticMenuBarIcon
    @Default(.videoCodec) var videoCodecRawValue
    @Default(.captureMode) var captureModeRawValue
    @Default(.captureDisplayID) var captureDisplayID
    @Default(.captureDisplayID2) var captureDisplayID2
    @Default(.captureDisplayPriorities) var captureDisplayPriorities
    @Default(.dualCaptureSaveMode) var dualCaptureSaveModeRawValue
    @Default(.captureResolution) var captureResolutionRawValue
    @Default(.customCaptureWidth) var customCaptureWidth
    @Default(.customCaptureHeight) var customCaptureHeight
    @Default(.frameRate) var frameRate
    @Default(.bitrateMbps) var bitrateMbps
    @Default(.qualityPreset) var qualityPresetRawValue

    @Default(.cameraOverlayEnabled) var cameraOverlayEnabled
    @Default(.cameraDeviceID) var cameraDeviceID
    @Default(.cameraPosition) var cameraPositionRawValue
    @Default(.cameraSize) var cameraSizeRawValue
    @Default(.cameraBorderEnabled) var cameraBorderEnabled
    @Default(.cameraResolution) var cameraResolutionRawValue

    @Default(.captureSystemAudio) var captureSystemAudio
    @Default(.captureMicrophone) var captureMicrophone
    @Default(.mergeAudioTracks) var mergeAudioTracks
    @Default(.microphoneID) var microphoneID
    @Default(.excludeOwnAppAudio) var excludeOwnAppAudio
    @Default(.perAppAudioEnabled) var perAppAudioEnabled
    @Default(.perAppAudioBundleID) var perAppAudioBundleID
    @Default(.mutedAudioAppBundleIDs) var mutedAudioAppBundleIDs
    @Default(.systemAudioVolume) var systemAudioVolume
    @Default(.microphoneVolume) var microphoneVolume
    @Default(.isSystemAudioMuted) var isSystemAudioMuted
    @Default(.isMicrophoneMuted) var isMicrophoneMuted

    @Default(.memoryCapMB) var memoryCapMB
    @Default(.queueDepth) var queueDepth
    @Default(.playAudioCueOnSave) var playAudioCueOnSave
    @Default(.showNotificationOnSave) var showNotificationOnSave
    @Default(.copyScreenshotToClipboard) var copyScreenshotToClipboard
    @Default(.showClipThumbnailAfterSave) var showClipThumbnailAfterSave
    @Default(.clipThumbnailDurationSeconds) var clipThumbnailDurationSeconds
    @Default(.clipFilenameTemplate) var clipFilenameTemplate
    @Default(.clipDateFormat) var clipDateFormat
    @Default(.clipTimeFormat) var clipTimeFormat
    @Default(.longBufferEnabled) var longBufferEnabled
    @Default(.longBufferDurationMinutes) var longBufferDurationMinutes
    @Default(.longBufferWarningAccepted) var longBufferWarningAccepted
    @Default(.captureProfilesJSON) var captureProfilesJSON
    @Default(.enabledFeatureModules) var enabledFeatureModules

    @Default(.themeColorScheme) var themeColorScheme
    @Default(.themeAtmosphere) var themeAtmosphere
    @Default(.themeAccentMode) var themeAccentMode
    @Default(.themePrimaryAccentHex) var themePrimaryAccentHex
    @Default(.themeSecondaryAccentHex) var themeSecondaryAccentHex
    @Default(.themeUseDualToneAccent) var themeUseDualToneAccent
    @Default(.themeSurfaceStyle) var themeSurfaceStyle

    @State var displays: [DisplayOption] = []
    @State var audioApplications: [AudioApplicationOption] = []
    @State var microphones: [MicrophoneOption] = []
    @State var cameras: [CameraOption] = []
    @State var captureProfiles: [CaptureProfile] = []
    @State var selectedProfileID: UUID?
    @State var newProfileName = ""
    @State var includeThemeInProfile = false
    @State var includeCameraInProfile = false
    @State var selectedProfileNameDraft = ""
    @State var profileErrorMessage: String?
    @State var launchAtLoginError: String?
    @State var displayLoadError: String?
    @State var bitrateSliderValue = Defaults[.bitrateMbps]
    @State var bitrateSliderIsEditing = false
    @State var isShowingBitrateExplainer = false
    @State var isApplyingQualityPreset = false
    @State var qualityPresetGuardGeneration = 0
    @State var isPerformanceExpanded = false
    @State var isGameListsExpanded = false
    @Binding var isPresentingCustomiser: Bool
    @Binding var isPresentingManageProfiles: Bool
    @State private var lastNonModalTab: SettingsTab = .general
    @State private var pageWidth: CGFloat = 0
    @Binding var selectedTab: SettingsTab
    var isVisible: Bool

    public init(
        selectedTab: Binding<SettingsTab>,
        isPresentingCustomiser: Binding<Bool> = .constant(false),
        isPresentingManageProfiles: Binding<Bool> = .constant(false),
        isVisible: Bool = true
    ) {
        self._selectedTab = selectedTab
        self._isPresentingCustomiser = isPresentingCustomiser
        self._isPresentingManageProfiles = isPresentingManageProfiles
        self.isVisible = isVisible
    }

    private var readableMargin: CGFloat { max(0, (pageWidth - 760) / 2) }

    public var body: some View {
        ZStack {
            Group {
                switch selectedTab {
                case .general: generalTab
                case .appearance: appearanceTab
                case .video, .advanced: videoTab
                case .audio: audioTab
                case .profiles: profilesTab
                case .hotkeys: hotkeysTab
                case .companion: companionTab
                }
            }
            // The form fills the page so it scrolls under the toolbar with its
            // scroller at the window edge; margins keep rows a readable width.
            .scrollContentBackground(
                themeAtmosphere == .native && themeSurfaceStyle == .glass ? .automatic : .hidden
            )
            .contentMargins(.horizontal, readableMargin, for: .scrollContent)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { pageWidth = $0 }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            if isVisible && enabledFeatureModules.contains(.captureProfiles) {
                SettingsProfilesToolbarHost(
                    profiles: captureProfiles,
                    onApplyProfile: { applyProfile($0) },
                    onManageProfiles: { isPresentingManageProfiles = true }
                )
            }
        }
        .sheet(isPresented: $isPresentingManageProfiles) {
            manageProfilesSheet
        }
        .onAppear {
            if selectedTab != .profiles && selectedTab != .advanced {
                lastNonModalTab = selectedTab
            }
        }
        .onChange(of: selectedTab) { oldValue, newValue in
            if newValue == .profiles {
                let fallback = (oldValue != .profiles && oldValue != .advanced) ? oldValue : lastNonModalTab
                selectedTab = fallback
                if enabledFeatureModules.contains(.captureProfiles) {
                    isPresentingManageProfiles = true
                }
            } else if newValue == .advanced {
                selectedTab = .video
            } else {
                lastNonModalTab = newValue
            }
        }
        .onChange(of: captureProfilesJSON) { _, _ in
            loadCaptureProfiles()
        }
        .onChange(of: enabledFeatureModules) { _, modules in
            if !modules.contains(.captureProfiles) {
                isPresentingManageProfiles = false
            }
        }
        .onChange(of: isVisible) { _, _ in refreshAudioLevelPreview() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in
            refreshAudioApplicationsAfterWorkspaceChange()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in
            refreshAudioApplicationsAfterWorkspaceChange()
        }
        .task {
            loadCaptureProfiles()
            loadMicrophones()
            loadCameras()
            await loadDisplays()
            syncLaunchAtLoginState()
        }
        .onChange(of: qualityPresetRawValue) { _, newValue in
            applyQualityPresetIfNeeded(newValue)
        }
        .onChange(of: videoCodecRawValue) { _, _ in
            updateBitrateForCurrentPresetIfNeeded()
        }
        .onChange(of: captureResolutionRawValue) { _, _ in
            markQualityPresetAsCustomIfNeeded()
        }
        .onChange(of: frameRate) { _, _ in
            markQualityPresetAsCustomIfNeeded()
        }
        .onChange(of: bitrateMbps) { _, newValue in
            if !bitrateSliderIsEditing {
                bitrateSliderValue = newValue
            }
            markQualityPresetAsCustomIfNeeded()
        }
        .onChange(of: launchAtLogin) { _, newValue in
            applyLaunchAtLogin(newValue)
        }
        .onChange(of: captureModeRawValue) { _, _ in
            validateDisplay2Selection()
            validateCaptureResolutionSelection()
            updateBitrateForCurrentPresetIfNeeded()
        }
        .onChange(of: captureDisplayID) { _, _ in
            validateDisplay2Selection()
            validateCaptureResolutionSelection()
            updateBitrateForCurrentPresetIfNeeded()
        }
        .onChange(of: captureDisplayID2) { _, _ in
            validateCaptureResolutionSelection()
            updateBitrateForCurrentPresetIfNeeded()
        }
        .onChange(of: captureDisplayPriorities) { _, newValue in
            if let first = newValue.first(where: { !$0.isEmpty }), captureDisplayID != first {
                captureDisplayID = first
            }
            validateCaptureResolutionSelection()
            updateBitrateForCurrentPresetIfNeeded()
        }
        .onChange(of: dualCaptureSaveModeRawValue) { _, _ in
            updateBitrateForCurrentPresetIfNeeded()
        }
    }

    var companionTab: some View {
        CompanionSettingsView()
    }
}
