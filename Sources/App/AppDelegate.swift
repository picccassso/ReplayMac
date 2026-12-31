import Cocoa
import Combine
import Branding
import Localization
import Capture
import Encode
import RingBuffer
import Audio
import Save
import UI
import Hotkeys
import Feedback
import Defaults
import CompanionServer

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    let companionServer = CompanionServer.shared
    let captureManager = CaptureManager()
    let frameCompositor = FrameCompositor()
    let cameraCapture = CameraCapture()
    let videoEncoder = VideoEncoder()
    lazy var videoRingBuffer = VideoRingBuffer(timeCap: AppSettings.ringBufferTimeCapSeconds)
    let dualDisplay1VideoEncoder = VideoEncoder()
    let dualDisplay2VideoEncoder = VideoEncoder()
    lazy var dualDisplay1VideoRingBuffer = VideoRingBuffer(timeCap: AppSettings.ringBufferTimeCapSeconds)
    lazy var dualDisplay2VideoRingBuffer = VideoRingBuffer(timeCap: AppSettings.ringBufferTimeCapSeconds)

    let systemAudioCapture = SystemAudioCapture()
    let perAppAudioCapture = PerAppAudioCapture()
    let micAudioCapture = MicCapture()
    let systemAudioEncoder = AudioEncoder()
    let micAudioEncoder = AudioEncoder()
    lazy var systemAudioRingBuffer = AudioRingBuffer(timeCap: AppSettings.ringBufferTimeCapSeconds)
    lazy var micAudioRingBuffer = AudioRingBuffer(timeCap: AppSettings.ringBufferTimeCapSeconds)

    lazy var clipSaver = ClipSaver(
        videoRingBuffer: videoRingBuffer,
        dualDisplay1VideoRingBuffer: dualDisplay1VideoRingBuffer,
        dualDisplay2VideoRingBuffer: dualDisplay2VideoRingBuffer,
        systemAudioRingBuffer: systemAudioRingBuffer,
        micRingBuffer: micAudioRingBuffer
    )
    let longBufferRecorder = LongBufferRecorder()
    let sessionRecorder = LongBufferRecorder()
    lazy var longBufferAppendPump = LongBufferAppendPump(
        recorders: [longBufferRecorder, sessionRecorder]
    )
    /// Gates the replay ring buffers. Off while a session recording owns the
    /// capture pipeline, so a session never fills a buffer the user did not ask for.
    let replayBufferGate = ReplayBufferGate()
    /// True when the capture pipeline was started by a session recording rather
    /// than by buffer recording, and so should be torn down when it stops.
    var sessionOwnsCapturePipeline = false
    /// True while a start→stop session recording is actively writing to disk.
    var isSessionRecording = false
    var isSessionFinalizeInProgress = false
    var isScreenshotInProgress = false
    var isTerminatingAfterSessionSave = false

    let menuBarState = MenuBarState()
    let statusItemController = StatusItemController()
    let hotkeyManager = HotkeyManager()
    let clipThumbnailController = ClipThumbnailPanelController()
    let gameActivityMonitor = GameActivityMonitor()
    let clipAttributionTracker = ClipAttributionTracker()

    /// True while the current recording was started automatically because a game
    /// is running. Ensures the game watcher only stops recordings it started,
    /// never a manual one.
    var recordingAutoStartedByGame = false

    /// The capture pipeline owns the audio devices while it runs, so the idle
    /// level preview stands down for exactly as long as this is true.
    var isCaptureRunning = false {
        didSet {
            guard isCaptureRunning != oldValue else { return }
            AudioLevelPreview.shared.setCaptureActive(isCaptureRunning)
        }
    }
    var isWorkspaceSessionActive = true
    var areScreensAwake = true
    var shouldResumeCaptureAfterInterruption = false
    var isPreparingCaptureRecovery = false
    var captureRecoveryAttempts = 0
    var captureRecoveryTask: Task<Void, Never>?
    var displayReconfigurationTask: Task<Void, Never>?
    var workspaceAudioFilterRefreshTask: Task<Void, Never>?
    var workspaceVideoFilterRefreshTask: Task<Void, Never>?
    var perAppAudioRecoveryTask: Task<Void, Never>?
    var perAppAudioRecoveryAttempts = 0
    /// Most recently focused regular application (excluding ReplayMac itself),
    /// tracked for `Active app only` video capture.
    var lastFrontmostRegularApp: VideoAppIdentity?
    var monitoringTask: Task<Void, Never>?
    /// System memory pressure, as last reported by macOS. Critical pressure
    /// shortens the replay window until it eases.
    var memoryPressureLevel: MemoryPressureLevel = .normal
    var memoryPressureSource: DispatchSourceMemoryPressure?
    let mainWindowState = MainWindowState()
    weak var mainWindow: NSWindow?
    var mainWindowOpener: (() -> Void)?
    var mainWindowDelegate: SharedWindowDelegate?
    var isQuittingAfterExportCancellation = false
    var hasFinishedLaunching = false
    var hasCompletedLaunchWindowDecision = false
    var launchedToOpenExternalFiles = false
    var pendingExternalOpenURLs: [URL] = []
    var onboardingWindowController: NSWindowController?
    var bufferDurationObservation: Defaults.Observation?
    var settingsObservations: [Defaults.Observation] = []
    var settingsReconcileTask: Task<Void, Never>?
    var companionThemeSubscription: AnyCancellable?
    var companionVolumeBroadcastTask: Task<Void, Never>?
    var pendingRuntimeSettingsReconcile = false
    var pendingVideoShapeReconcile = false
    var pendingRuntimeFullRestart = false
    var isPushToMuteActive = false

    // Current capture dimensions for runtime reconfiguration
    // Stores the original (unscaled) display dimensions so resolution
    // scaling can be re-applied on each pipeline-shape change.
    var originalDisplay = DisplayDimensions()
    var currentFPS: Int = 60
    var isDualMode: Bool = false
    var originalDual1 = DisplayDimensions()
    var originalDual2 = DisplayDimensions()
    var lastMicEnabled = false
    var lastMicDeviceID = ""
    var hasNotifiedMicDenied = false
    var lastCameraEnabled = false
    var lastCameraDeviceID = ""
    var hasNotifiedCameraDenied = false
    /// True while screen frames are routed through `frameCompositor` so the
    /// camera overlay can be composited (single-display + overlay, or dual
    /// side-by-side with the overlay on). False for the direct SCK → encoder
    /// path and dual separate-files.
    var isCameraOverlayRoutingActive = false
    /// Latches the system-audio stall warning so a persistent stall logs once
    /// per outage instead of every monitoring tick.
    var hasWarnedSystemAudioStalled = false
    /// Latches the microphone stall state so companion clients get one update
    /// when the stall appears or clears.
    var hasWarnedMicrophoneStalled = false
    /// Whether system audio is coming from the main ScreenCaptureKit stream
    /// this session. Per-app audio runs its own stream and reports no stats, so
    /// the stall watchdog must not judge it by the main stream's samples.
    var isCapturingMainSystemAudio = false

    /// Detects if the application was started automatically at login via SMAppService / Login Items.
    private var isLaunchedAsLoginItem: Bool {
        MainWindowState.isLoginItemLaunchEvent(NSAppleEventManager.shared().currentAppleEvent)
    }

    override init() {
        // Branding must be set before anything builds user-facing strings or
        // compares against branded defaults (migrateLegacyBrandDefaults). The
        // APPSTORE condition reaches these sources in both build pipelines
        // (build-app.sh --appstore and the Xcode wrapper) but not the package
        // modules — they read AppBranding at runtime.
        #if APPSTORE
        AppBranding.name = "ReplayCap"
        AppBranding.requiresExplicitOutputDirectorySelection = true
        #else
        AppBranding.name = "ReplayMac"
        AppBranding.requiresExplicitOutputDirectorySelection = false
        #endif
        // Capture legacy-install state before any AppSettings access can seed
        // the preferences domain and make a clean install look established.
        OnboardingState.migrateExistingInstallationIfNeeded()
        super.init()
        AppSettings.migrateLegacyBrandDefaults()
        AppSettings.migrateCameraFeatureModuleIfNeeded()
        AppSettings.seedPerformanceDefaultsIfNeeded()
        lastMicEnabled = AppSettings.captureMicrophone
        lastMicDeviceID = AppSettings.microphoneID
        lastCameraEnabled = AppSettings.cameraOverlayEnabled
        lastCameraDeviceID = AppSettings.cameraDeviceID
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Must run before anything touches the output directory: under the
        // sandbox, access to a custom output folder only exists while the
        // security-scoped bookmark is being accessed.
#if APPSTORE
        let restoredOutputDirectoryAccess = OutputDirectoryAccess.restore()
        // App Store builds intentionally have no blanket Movies-folder
        // entitlement. Existing installs from an older build may therefore
        // need to choose their output folder once to create a bookmark.
        if !restoredOutputDirectoryAccess, !OutputDirectoryAccess.hasPendingBookmark {
            // Do not carry an unbookmarked path forward as a proposed location.
            // The user must make a fresh choice through the standard picker.
            Defaults.reset(.outputDirectoryPath)
            Defaults[.hasCompletedOnboarding] = false
        }
        let restoredScreenshotDirectoryAccess = ScreenshotDirectoryAccess.restore()
        if !restoredScreenshotDirectoryAccess, !ScreenshotDirectoryAccess.hasPendingBookmark {
            Defaults.reset(.screenshotDirectoryPath)
        }
#else
        OutputDirectoryAccess.restore()
        ScreenshotDirectoryAccess.restore()
#endif

        NotificationManager.shared.requestAuthorization()
        NotificationManager.shared.onOpenScreenshotSettings = { [weak self] in
            self?.openMainWindow(page: .general)
        }

        // Must run before the first capture starts, so a selection saved as a raw
        // CGDirectDisplayID is upgraded to a stable key while that display is attached.
        AppSettings.migrateDisplaySelectionsIfNeeded()

        configurePipelines()

        statusItemController.onSaveClip = { [weak self] in
            self?.saveClipFromUI()
        }
        statusItemController.onSaveLongBuffer = { [weak self] in
            self?.saveLongBufferFromUI()
        }
        statusItemController.onTakeScreenshot = { [weak self] in
            self?.takeScreenshotFromUI(delayMilliseconds: 200, showModalWarningIfUnset: true)
        }
        statusItemController.onToggleSessionRecording = { [weak self] in
            self?.toggleSessionRecording()
        }
        statusItemController.onToggleRecording = { [weak self] in
            self?.toggleCapturePipeline()
        }
        statusItemController.onToggleMicrophoneMute = { [weak self] in
            self?.toggleMicrophoneMuteFromUI()
        }
        statusItemController.onToggleCameraOverlay = { [weak self] in
            self?.toggleCameraOverlayFromUI()
        }
        statusItemController.onToggleSystemAudioMute = { [weak self] in
            self?.toggleSystemAudioMuteFromUI()
        }
        statusItemController.onCopyLastClip = { [weak self] in
            self?.copyLastClipFromUI()
        }
        statusItemController.onOpenMainWindow = { [weak self] in
            self?.openMainWindow()
        }
        statusItemController.onOpenClipLibrary = { [weak self] in
            self?.openClipLibraryWindow()
        }
        statusItemController.onOpenSettings = { [weak self] in
            self?.openSettingsWindow()
        }
        statusItemController.onOpenAudioSettings = { [weak self] in
            self?.openMainWindow(page: .audio)
        }
        statusItemController.onOpenHotkeys = { [weak self] in
            self?.openMainWindow(page: .hotkeys)
        }
        mainWindowState.controls = ReplayControls(
            saveReplay: { [weak self] in self?.saveClipFromUI() },
            saveExtendedReplay: { [weak self] in self?.saveLongBufferFromUI() },
            takeScreenshot: { [weak self] in self?.takeScreenshotFromUI(delayMilliseconds: 0, showModalWarningIfUnset: true) },
            toggleSession: { [weak self] in self?.toggleSessionRecording() },
            toggleBuffer: { [weak self] in self?.toggleCapturePipeline() },
            toggleMicrophone: { [weak self] in self?.toggleMicrophoneMuteFromUI() },
            toggleSystemAudio: { [weak self] in self?.toggleSystemAudioMuteFromUI() },
            toggleCameraOverlay: { [weak self] in self?.toggleCameraOverlayFromUI() }
        )
        applyEffectiveAudioVolumes()
        syncAudioMuteStateToUI()
        statusItemController.setup(state: menuBarState)
        checkForAvailableUpdate()
        configureHotkeys()
        clipThumbnailController.onTrim = { [weak self] url in
            self?.openClipEditor(url)
        }
        mainWindowState.exports.onExportCompleted = { [weak self] url in
            if AppSettings.showClipThumbnailAfterSave {
                self?.clipThumbnailController.show(url: url)
            }
        }
        Task { [weak self, captureManager] in
            await captureManager.activateDelegateCallbacks()
            await captureManager.setInterruptionHandler { [weak self] interruption in
                Task { @MainActor in
                    self?.handleCaptureInterruption(interruption)
                }
            }
        }

        setupWindowObservers()
        setupPowerObservers()
        setupDisplayObservers()
        setupMemoryPressureObserver()

        // First launch: walk through the setup assistant before anything
        // records. Auto-start (and its screen-recording permission prompt)
        // waits until the user finishes onboarding.
        //
        // When game auto-record is on it owns the recording lifecycle: the app
        // stays idle (no buffering) until a game runs, so it must not auto-start
        // here. If a game is already open at launch, setupGameAutoRecord's scan
        // starts recording instead.
        if !Defaults[.hasCompletedOnboarding] {
            showOnboardingWindow()
        } else if AppSettings.autoStartRecordingOnLaunch, !AppSettings.autoRecordGamesEnabled {
            // Auto-start must not overlap the app's first layout pass: spinning up
            // the capture pipeline during launch-time SwiftUI/AppKit layout has
            // been observed (macOS 26.5) corrupting the process's main dispatch
            // queue header, after which any main-actor isolation check crashes.
            // Deferring capture past the launch window avoids the overlap.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                guard let self, !self.isCaptureRunning else { return }
                self.startCapturePipeline(userInitiated: false)
            }
        }

        bufferDurationObservation = Defaults.observe(.bufferDurationSeconds) { [weak self] _ in
            self?.syncBufferDurationToSettings()
        }

        setupSettingsObservations()
        setupGameAutoRecord()
        clipAttributionTracker.start()
        syncMemoryCapsToSettings()
        configureCompanionServer()

        // Capture the launch Apple Event synchronously before it is popped when
        // applicationDidFinishLaunching returns.
        let launchedAsLoginItem = isLaunchedAsLoginItem
        if MainWindowState.isOpenDocumentsLaunchEvent(NSAppleEventManager.shared().currentAppleEvent) {
            launchedToOpenExternalFiles = true
        }
        hasFinishedLaunching = true

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.hasCompletedLaunchWindowDecision = true
            let openingExternalFiles = self.launchedToOpenExternalFiles || !self.pendingExternalOpenURLs.isEmpty
            if self.mainWindowState.shouldOpenWindowOnLaunch(
                hasCompletedOnboarding: Defaults[.hasCompletedOnboarding],
                isLaunchedAsLoginItem: launchedAsLoginItem,
                isOpeningExternalFiles: openingExternalFiles
            ) {
                self.openMainWindow()
            }
            if Defaults[.hasCompletedOnboarding], !self.pendingExternalOpenURLs.isEmpty {
                let queued = self.pendingExternalOpenURLs
                self.pendingExternalOpenURLs.removeAll()
                self.openExternalVideoURLs(queued)
            }
            self.updateActivationPolicy(bringVisibleWindowToFront: true)
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard !urls.isEmpty else { return }
        if !hasFinishedLaunching {
            launchedToOpenExternalFiles = true
            pendingExternalOpenURLs.append(contentsOf: urls)
            return
        }
        if !Defaults[.hasCompletedOnboarding] {
            launchedToOpenExternalFiles = true
            pendingExternalOpenURLs.append(contentsOf: urls)
            showOnboardingWindow()
            return
        }
        if !hasCompletedLaunchWindowDecision {
            launchedToOpenExternalFiles = true
        }
        openExternalVideoURLs(urls)
    }

    func applicationWillTerminate(_ notification: Notification) {
        clipAttributionTracker.stop()
        companionServer.stop()
        monitoringTask?.cancel()
        settingsReconcileTask?.cancel()
        captureRecoveryTask?.cancel()
        displayReconfigurationTask?.cancel()
        workspaceAudioFilterRefreshTask?.cancel()
        if !isTerminatingAfterSessionSave {
            stopCapturePipeline()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if mainWindowState.exports.isBusy && !isQuittingAfterExportCancellation {
            let alert = NSAlert()
            alert.messageText = String(localized: "An export is still running", bundle: .localization)
            alert.informativeText = String(localized: "Keep \(AppBranding.name) running to finish, or cancel the export and quit.", bundle: .localization)
            alert.addButton(withTitle: String(localized: "Keep Running", bundle: .localization))
            alert.addButton(withTitle: String(localized: "Cancel Export and Quit", bundle: .localization))
            guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
            isQuittingAfterExportCancellation = true
            Task { @MainActor in
                await mainWindowState.exports.cancelAndWait()
                // Re-enter termination so session recordings retain their existing
                // stop-and-save lifecycle after export cancellation completes.
                NSApp.reply(toApplicationShouldTerminate: false)
                NSApp.terminate(nil)
            }
            return .terminateLater
        }
        // Finish an in-progress session recording before quitting so the file
        // is not left as orphaned temp segments.
        guard isSessionRecording || isSessionFinalizeInProgress else {
            return .terminateNow
        }
        if isTerminatingAfterSessionSave {
            return .terminateNow
        }
        isTerminatingAfterSessionSave = true
        Task { @MainActor in
            await stopSessionRecording(userInitiated: false)
            await stopCapturePipelineAsync()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openMainWindow()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

}

/// A display's original (unscaled) capture size, kept so the resolution
/// setting can be re-applied whenever the pipeline is reconfigured.
struct DisplayDimensions {
    var width = 0
    var height = 0
    var pointPixelScale = 1.0
    var pixelWidth = 0
    var pixelHeight = 0

    init() {}

    init(sourceOf config: CaptureConfig) {
        width = config.sourceWidth
        height = config.sourceHeight
        pointPixelScale = config.sourcePointPixelScale
        pixelWidth = config.sourcePixelWidth
        pixelHeight = config.sourcePixelHeight
    }

    /// The output size for these dimensions under the current resolution setting.
    func scaledForCaptureResolution() -> (width: Int, height: Int) {
        AppSettings.scaledDimensions(
            displayWidth: width,
            displayHeight: height,
            pointPixelScale: pointPixelScale,
            maxPixelWidth: pixelWidth,
            maxPixelHeight: pixelHeight
        )
    }
}
