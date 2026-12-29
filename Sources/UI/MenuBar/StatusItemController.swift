import Branding
import Cocoa
import Defaults
import Localization
import SwiftUI
import KeyboardShortcuts

@MainActor
public final class StatusItemController: NSObject, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var hostingView: NSHostingView<StatusBadgeView>?
    private var state = MenuBarState()
    private var saveItem: NSMenuItem?
    private var saveLongBufferItem: NSMenuItem?
    private var takeScreenshotItem: NSMenuItem?
    private var toggleSessionRecordingItem: NSMenuItem?
    private var toggleRecordingItem: NSMenuItem?
    private var audioCameraItem: NSMenuItem?
    private var audioCameraSubmenu: NSMenu?
    private var toggleMicMuteItem: NSMenuItem?
    private var toggleCameraOverlayItem: NSMenuItem?
    private var toggleSystemAudioMuteItem: NSMenuItem?
    private var muteAppsItem: NSMenuItem?
    private var muteAppsSubmenu: NSMenu?
    private var lastClipItem: NSMenuItem?
    private var lastClipSubmenu: NSMenu?
    private var lastClipFilenameItem: NSMenuItem?
    private var copyLastClipItem: NSMenuItem?
    private var revealLastClipItem: NSMenuItem?
    private var openLastClipItem: NSMenuItem?
    private var liveStatusItem: NSMenuItem?
    private var bufferSummaryItem: NSMenuItem?
    private var hotkeyHintItem: NSMenuItem?
    private var updateItem: NSMenuItem?
    internal private(set) var activeMenu: NSMenu?

    private var lastClipURL: URL?
    private var isMenuOpen = false

    public var onSaveClip: (() -> Void)?
    public var onSaveLongBuffer: (() -> Void)?
    public var onTakeScreenshot: (() -> Void)?
    public var onToggleSessionRecording: (() -> Void)?
    public var onToggleRecording: (() -> Void)?
    public var onToggleMicrophoneMute: (() -> Void)?
    public var onToggleCameraOverlay: (() -> Void)?
    public var onToggleSystemAudioMute: (() -> Void)?
    public var onCopyLastClip: (() -> Void)?
    public var onOpenMainWindow: (() -> Void)?
    public var onOpenClipLibrary: (() -> Void)?
    public var onOpenSettings: (() -> Void)?
    public var onOpenAudioSettings: (() -> Void)?
    public var onOpenHotkeys: (() -> Void)?
    public var onQuit: (() -> Void)?

    public override init() {
        super.init()
    }

    public func setup(state: MenuBarState) {
        self.state = state

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        configureButton(for: item)
        configureMenu(for: item)
        statusItem = item
        refreshPresentation()
    }

    /// Brings the status item in line with the current state. Capture calls
    /// this every second, so the menu's items are only rebuilt while the menu
    /// is open: `menuWillOpen` refreshes them before they are ever seen, and
    /// rebuilding them behind a closed menu (the running-apps list and its
    /// icons included) was main-thread work nobody could see.
    public func refreshPresentation() {
        state.setCameraOverlayEnabled(AppSettings.cameraOverlayEnabled)
        if isMenuOpen {
            refreshMenuItems()
        }
        updateTooltip()
    }

    /// Records the most recently saved clip so the menu can offer quick access
    /// to it. Pass `nil` to clear (e.g. when the file no longer exists).
    public func setLastClip(_ url: URL?) {
        lastClipURL = url
        refreshMenuItems()
    }

    /// Resolves the most recently saved clip (or the newest video file in the
    /// configured output directory) and writes it as a file object onto the
    /// general pasteboard so it can be pasted directly into apps like Discord or Messages.
    @discardableResult
    public func copyLastClipToPasteboard() -> URL? {
        guard let clipURL = resolveLastClipURL() else {
            return nil
        }
        Self.copyToPasteboard(clipURL)
        return clipURL
    }

    /// The most recently saved clip, falling back to the newest video file in
    /// the configured output directory when the recorded one no longer exists.
    public func resolveLastClipURL() -> URL? {
        if let url = lastClipURL, !FileManager.default.fileExists(atPath: url.path) {
            lastClipURL = nil
        }

        let resolvedURL = lastClipURL ?? Self.mostRecentSavedClipURL(in: AppSettings.outputDirectoryURL)
        guard let clipURL = resolvedURL else {
            return nil
        }

        if lastClipURL == nil {
            lastClipURL = clipURL
            refreshMenuItems()
        }
        return clipURL
    }

    /// Writes `url` as a file object so it pastes as the clip itself.
    /// Static image screenshots also include PNG image data so they paste
    /// directly as images in chat and document apps.
    @discardableResult
    public static func copyToPasteboard(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ext == "png" || ext == "jpg" || ext == "jpeg" || ext == "heic" {
            return copyImageToPasteboard(url)
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.writeObjects([url as NSURL])
    }

    /// Writes both PNG image data and the file URL onto the general pasteboard
    /// so screenshots paste directly into image-aware apps and Finder alike.
    @discardableResult
    public static func copyImageToPasteboard(_ url: URL, pngData: Data? = nil) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        let item = NSPasteboardItem()
        if let data = pngData ?? (try? Data(contentsOf: url)), !data.isEmpty {
            item.setData(data, forType: .png)
        }
        item.setString(url.absoluteString, forType: .fileURL)
        return pasteboard.writeObjects([item])
    }

    internal static func mostRecentSavedClipURL(in directoryURL: URL?) -> URL? {
        guard let directoryURL else { return nil }
        OutputDirectoryAccess.ensureAccessIfNeeded()
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        let supportedExtensions: Set<String> = ["mp4", "mov"]
        var newestURL: URL?
        var newestDate: Date = .distantPast

        for url in contents where supportedExtensions.contains(url.pathExtension.lowercased()) {
            guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                  values.isRegularFile == true else {
                continue
            }
            let modified = values.contentModificationDate ?? .distantPast
            if modified >= newestDate {
                newestDate = modified
                newestURL = url
            }
        }
        return newestURL
    }

    private func configureButton(for item: NSStatusItem) {
        guard let button = item.button else {
            return
        }

        button.image = nil
        button.title = ""

        button.subviews.forEach { $0.removeFromSuperview() }

        let hostedView = NSHostingView(
            rootView: StatusBadgeView(state: state) { [weak self] width in
                self?.updateStatusItemWidth(width)
            }
        )
        hostedView.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(hostedView)

        NSLayoutConstraint.activate([
            hostedView.leadingAnchor.constraint(equalTo: button.leadingAnchor),
            hostedView.trailingAnchor.constraint(equalTo: button.trailingAnchor),
            hostedView.topAnchor.constraint(equalTo: button.topAnchor),
            hostedView.bottomAnchor.constraint(equalTo: button.bottomAnchor)
        ])

        hostingView = hostedView
    }

    private func configureMenu(for item: NSStatusItem) {
        let menu = makeMenu()
        activeMenu = menu
        item.menu = menu
    }

    internal func makeMenuForTesting(state: MenuBarState) -> NSMenu {
        self.state = state
        let menu = makeMenu()
        activeMenu = menu
        return menu
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self

        let saveItem = NSMenuItem(title: "", action: #selector(saveClip), keyEquivalent: "")
        saveItem.target = self
        menu.addItem(saveItem)

        let saveLongBufferItem = NSMenuItem(title: "", action: #selector(saveLongBuffer), keyEquivalent: "")
        saveLongBufferItem.target = self
        menu.addItem(saveLongBufferItem)

        let takeScreenshotLabel = ReplayControlLabels.takeScreenshot()
        let takeScreenshotItem = NSMenuItem(title: takeScreenshotLabel.title, action: #selector(takeScreenshot), keyEquivalent: "")
        takeScreenshotItem.target = self
        takeScreenshotItem.image = NSImage(
            systemSymbolName: takeScreenshotLabel.symbol,
            accessibilityDescription: takeScreenshotLabel.accessibilityDescription
        )
        menu.addItem(takeScreenshotItem)

        let toggleSessionRecordingItem = NSMenuItem(title: "", action: #selector(toggleSessionRecording), keyEquivalent: "")
        toggleSessionRecordingItem.target = self
        menu.addItem(toggleSessionRecordingItem)

        let toggleRecordingItem = NSMenuItem(title: "", action: #selector(toggleRecording), keyEquivalent: "")
        toggleRecordingItem.target = self
        menu.addItem(toggleRecordingItem)

        let hotkeyHintItem = NSMenuItem(title: String(localized: "Set Save Hotkey…", bundle: .localization), action: #selector(openHotkeys), keyEquivalent: "")
        hotkeyHintItem.target = self
        hotkeyHintItem.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: String(localized: "Set save hotkey", bundle: .localization))
        menu.addItem(hotkeyHintItem)

        menu.addItem(NSMenuItem.separator())

        let audioCameraSubmenu = NSMenu()
        let toggleMicMuteItem = NSMenuItem(title: "", action: #selector(toggleMicrophoneMute), keyEquivalent: "")
        toggleMicMuteItem.target = self
        audioCameraSubmenu.addItem(toggleMicMuteItem)

        let toggleSystemAudioMuteItem = NSMenuItem(title: "", action: #selector(toggleSystemAudioMute), keyEquivalent: "")
        toggleSystemAudioMuteItem.target = self
        audioCameraSubmenu.addItem(toggleSystemAudioMuteItem)

        let toggleCameraOverlayItem = NSMenuItem(title: "", action: #selector(toggleCameraOverlay), keyEquivalent: "")
        toggleCameraOverlayItem.target = self
        audioCameraSubmenu.addItem(toggleCameraOverlayItem)

        let muteAppsSubmenu = NSMenu()
        let muteAppsItem = NSMenuItem(title: String(localized: "Mute App Audio", bundle: .localization), action: nil, keyEquivalent: "")
        muteAppsItem.submenu = muteAppsSubmenu
        audioCameraSubmenu.addItem(muteAppsItem)

        audioCameraSubmenu.addItem(NSMenuItem.separator())

        let audioSettingsItem = NSMenuItem(
            title: String(localized: "Audio Settings…", bundle: .localization),
            action: #selector(openAudioSettings),
            keyEquivalent: ""
        )
        audioSettingsItem.target = self
        audioSettingsItem.image = NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: String(localized: "Audio Settings", bundle: .localization))
        audioCameraSubmenu.addItem(audioSettingsItem)

        let audioCameraItem = NSMenuItem(title: String(localized: "Audio & Camera", bundle: .localization), action: nil, keyEquivalent: "")
        audioCameraItem.submenu = audioCameraSubmenu
        menu.addItem(audioCameraItem)

        menu.addItem(NSMenuItem.separator())

        let openMainWindowTitle = String(localized: "Open \(AppBranding.name)", bundle: .localization)
        let openMainWindowItem = NSMenuItem(title: openMainWindowTitle, action: #selector(openMainWindow), keyEquivalent: "")
        openMainWindowItem.target = self
        openMainWindowItem.image = NSImage(systemSymbolName: "macwindow", accessibilityDescription: openMainWindowTitle)
        menu.addItem(openMainWindowItem)

        let clipLibraryTitle = String(localized: "Clip Library", bundle: .localization)
        let libraryItem = NSMenuItem(title: clipLibraryTitle, action: #selector(openClipLibrary), keyEquivalent: "")
        libraryItem.target = self
        libraryItem.image = NSImage(systemSymbolName: "film.stack", accessibilityDescription: clipLibraryTitle)
        menu.addItem(libraryItem)

        let lastClipSubmenu = NSMenu()
        let lastClipFilenameItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        lastClipFilenameItem.isEnabled = false
        lastClipSubmenu.addItem(lastClipFilenameItem)

        lastClipSubmenu.addItem(NSMenuItem.separator())

        let copyClipTitle = String(localized: "Copy Clip", bundle: .localization)
        let copyLastClipItem = NSMenuItem(title: copyClipTitle, action: #selector(copyLastClip), keyEquivalent: "")
        copyLastClipItem.target = self
        copyLastClipItem.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: copyClipTitle)
        lastClipSubmenu.addItem(copyLastClipItem)

        let openClipTitle = String(localized: "Open Clip", bundle: .localization)
        let openLastClipItem = NSMenuItem(title: openClipTitle, action: #selector(openLastClip), keyEquivalent: "")
        openLastClipItem.target = self
        openLastClipItem.image = NSImage(systemSymbolName: "play.rectangle", accessibilityDescription: openClipTitle)
        lastClipSubmenu.addItem(openLastClipItem)

        let revealInFinderTitle = String(localized: "Reveal in Finder", bundle: .localization)
        let revealLastClipItem = NSMenuItem(title: revealInFinderTitle, action: #selector(revealLastClip), keyEquivalent: "")
        revealLastClipItem.target = self
        revealLastClipItem.image = NSImage(systemSymbolName: "folder", accessibilityDescription: revealInFinderTitle)
        lastClipSubmenu.addItem(revealLastClipItem)

        let lastClipTitle = String(localized: "Last Clip", bundle: .localization)
        let lastClipItem = NSMenuItem(title: lastClipTitle, action: nil, keyEquivalent: "")
        lastClipItem.image = NSImage(systemSymbolName: "film", accessibilityDescription: lastClipTitle)
        lastClipItem.submenu = lastClipSubmenu
        menu.addItem(lastClipItem)

        menu.addItem(NSMenuItem.separator())

        let liveStatusItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        liveStatusItem.isEnabled = false
        menu.addItem(liveStatusItem)

        let bufferSummaryItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        bufferSummaryItem.isEnabled = false
        menu.addItem(bufferSummaryItem)

        menu.addItem(NSMenuItem.separator())

        let settingsItem = NSMenuItem(title: String(localized: "Settings…", bundle: .localization), action: #selector(openSettings), keyEquivalent: "")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let updateItem = NSMenuItem(title: "", action: #selector(openAvailableUpdate), keyEquivalent: "")
        updateItem.target = self
        updateItem.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: String(localized: "Update available", bundle: .localization))
        menu.addItem(updateItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: String(localized: "Quit \(AppBranding.name)", bundle: .localization), action: #selector(quitApp), keyEquivalent: "")
        quitItem.target = self
        menu.addItem(quitItem)

        self.saveItem = saveItem
        self.saveLongBufferItem = saveLongBufferItem
        self.takeScreenshotItem = takeScreenshotItem
        self.toggleSessionRecordingItem = toggleSessionRecordingItem
        self.toggleRecordingItem = toggleRecordingItem
        self.audioCameraItem = audioCameraItem
        self.audioCameraSubmenu = audioCameraSubmenu
        self.toggleMicMuteItem = toggleMicMuteItem
        self.toggleCameraOverlayItem = toggleCameraOverlayItem
        self.toggleSystemAudioMuteItem = toggleSystemAudioMuteItem
        self.muteAppsItem = muteAppsItem
        self.muteAppsSubmenu = muteAppsSubmenu
        self.lastClipItem = lastClipItem
        self.lastClipSubmenu = lastClipSubmenu
        self.lastClipFilenameItem = lastClipFilenameItem
        self.copyLastClipItem = copyLastClipItem
        self.openLastClipItem = openLastClipItem
        self.revealLastClipItem = revealLastClipItem
        self.liveStatusItem = liveStatusItem
        self.bufferSummaryItem = bufferSummaryItem
        self.hotkeyHintItem = hotkeyHintItem
        self.updateItem = updateItem
        self.activeMenu = menu
        refreshMenuItems()
        return menu
    }

    public func menuWillOpen(_ menu: NSMenu) {
        guard menu === activeMenu else { return }
        isMenuOpen = true
        refreshPresentation()
    }

    public func menuDidClose(_ menu: NSMenu) {
        guard menu === activeMenu else { return }
        isMenuOpen = false
    }

    internal func refreshMenuItems() {
        let replaySeconds = AppSettings.bufferDurationSeconds
        saveItem?.title = ReplayControlLabels.saveReplay(seconds: replaySeconds).title
        saveItem?.isEnabled = SavePreflight.canSaveQuickReplay(
            isRecording: state.isRecording,
            bufferedSeconds: state.bufferedSeconds,
            saveInProgress: state.isSaveInProgress
        )

        let longBufferSeconds = AppSettings.longBufferDurationSeconds
        saveLongBufferItem?.title = ReplayControlLabels.saveExtendedReplay(seconds: longBufferSeconds).title
        saveLongBufferItem?.isHidden = !AppSettings.longBufferEnabled
        saveLongBufferItem?.isEnabled = SavePreflight.canSaveLongReplay(
            isRecording: state.isRecording,
            saveInProgress: state.isSaveInProgress
        )

        toggleSessionRecordingItem?.title = ReplayControlLabels.session(isRecording: state.isSessionRecording).title
        toggleSessionRecordingItem?.isEnabled = !state.isSaveInProgress
        toggleSessionRecordingItem?.isHidden = !AppSettings.isFeatureEnabled(.sessionRecording) && !state.isSessionRecording

        toggleRecordingItem?.title = ReplayControlLabels.replayBuffer(isRecording: state.isRecording).title

        let microphone = ReplayControlLabels.microphone(isEnabled: AppSettings.captureMicrophone,
                                                         isMuted: state.isMicrophoneMuted)
        toggleMicMuteItem?.title = microphone.title
        toggleMicMuteItem?.image = NSImage(systemSymbolName: microphone.symbol,
                                           accessibilityDescription: microphone.accessibilityDescription)

        let cameraFeatureEnabled = AppSettings.isFeatureEnabled(.cameraOverlay)
        state.setCameraOverlayEnabled(AppSettings.cameraOverlayEnabled)
        let cameraOverlay = ReplayControlLabels.camera(isEnabled: state.isCameraOverlayEnabled)
        toggleCameraOverlayItem?.title = cameraOverlay.title
        toggleCameraOverlayItem?.image = NSImage(systemSymbolName: cameraOverlay.symbol,
                                                 accessibilityDescription: cameraOverlay.accessibilityDescription)
        toggleCameraOverlayItem?.state = state.isCameraOverlayEnabled ? .on : .off
        toggleCameraOverlayItem?.isHidden = !cameraFeatureEnabled

        let systemAudio = ReplayControlLabels.systemAudio(isEnabled: AppSettings.captureSystemAudio,
                                                           isMuted: state.isSystemAudioMuted)
        toggleSystemAudioMuteItem?.title = systemAudio.title
        toggleSystemAudioMuteItem?.image = NSImage(systemSymbolName: systemAudio.symbol,
                                                   accessibilityDescription: systemAudio.accessibilityDescription)

        let audioMixingEnabled = AppSettings.isFeatureEnabled(.audioMixing)
        muteAppsItem?.isHidden = !audioMixingEnabled
        if audioMixingEnabled {
            refreshMuteAppsSubmenu()
        }

        let canMuteApps = audioMixingEnabled && AppSettings.captureSystemAudio && !AppSettings.perAppAudioEnabled
        let effectiveMutedAppCount = canMuteApps ? AppSettings.mutedAudioAppBundleIDs.count : 0
        let audioCamera = ReplayControlLabels.audioAndCameraMenu(
            includesCamera: cameraFeatureEnabled,
            isMicrophoneEnabled: AppSettings.captureMicrophone,
            isMicrophoneMuted: AppSettings.captureMicrophone && state.isMicrophoneMuted,
            isSystemAudioEnabled: AppSettings.captureSystemAudio,
            isSystemAudioMuted: AppSettings.captureSystemAudio && state.isSystemAudioMuted,
            mutedAppCount: effectiveMutedAppCount,
            isCameraOverlayEnabled: state.isCameraOverlayEnabled
        )
        audioCameraItem?.title = audioCamera.title
        audioCameraItem?.image = NSImage(
            systemSymbolName: audioCamera.symbol,
            accessibilityDescription: audioCamera.accessibilityDescription
        ) ?? NSImage(
            systemSymbolName: "speaker.slash.fill",
            accessibilityDescription: audioCamera.accessibilityDescription
        )

        // Drop the reference if the clip has since been moved, renamed, or deleted.
        if let url = lastClipURL, !FileManager.default.fileExists(atPath: url.path) {
            lastClipURL = nil
        }
        let hasLastClip = lastClipURL != nil
        lastClipItem?.isHidden = !hasLastClip
        if let filename = lastClipURL?.lastPathComponent {
            let truncated = ReplayControlLabels.truncatedFilename(filename)
            lastClipFilenameItem?.title = truncated
            lastClipFilenameItem?.toolTip = truncated != filename ? filename : nil
        } else {
            lastClipFilenameItem?.title = ""
            lastClipFilenameItem?.toolTip = nil
        }

        // Match MenuBarState.displayedRecordingSeconds's intentional cap at the largest
        // savable replay window, without calling formattedRecordingDuration directly
        // because that returns sessionElapsedSeconds when both modes are active.
        let quickCap = TimeInterval(replaySeconds)
        let bufferCap = AppSettings.longBufferEnabled
            ? max(quickCap, TimeInterval(longBufferSeconds))
            : quickCap
        let bufferDuration = MenuBarState.formattedDuration(min(state.recordingElapsedSeconds, bufferCap))
        if let liveStatus = ReplayControlLabels.liveStatusLine(
            isRecording: state.isRecording,
            isSessionRecording: state.isSessionRecording,
            recordingDuration: bufferDuration,
            sessionDuration: state.formattedSessionDuration,
            displayName: state.capturedDisplayName,
            isFallbackDisplay: state.isUsingFallbackDisplay
        ) {
            liveStatusItem?.title = liveStatus
            liveStatusItem?.isHidden = false
        } else {
            liveStatusItem?.isHidden = true
        }

        let isSessionOnlyCapture = ReplayControlLabels.isSessionOnlyCapture(
            isRecording: state.isRecording, isSessionRecording: state.isSessionRecording
        )
        bufferSummaryItem?.title = ReplayControlLabels.compactBufferLine(
            bufferedSeconds: state.bufferedSeconds,
            capSeconds: replaySeconds,
            memory: state.formattedBufferMemory,
            isRecording: state.isRecording,
            extendedEnabled: AppSettings.longBufferEnabled,
            extendedElapsedSeconds: state.extendedBufferElapsedSeconds,
            extendedCapSeconds: longBufferSeconds
        )
        bufferSummaryItem?.isHidden = isSessionOnlyCapture

        hotkeyHintItem?.isHidden = hasSaveHotkeyConfigured

        if let availableUpdate = state.availableUpdate {
            updateItem?.title = String(localized: "Update Available: \(availableUpdate.version)", bundle: .localization)
            updateItem?.isHidden = false
        } else {
            updateItem?.isHidden = true
        }

        if let audioCameraSubmenu {
            Self.normalizeSeparators(in: audioCameraSubmenu)
        }
        if let lastClipSubmenu {
            Self.normalizeSeparators(in: lastClipSubmenu)
        }
        if let activeMenu {
            Self.normalizeSeparators(in: activeMenu)
        }
    }

    private static func normalizeSeparators(in menu: NSMenu) {
        var sawVisibleContent = false
        var lastVisibleSeparator: NSMenuItem?

        for item in menu.items {
            if item.isSeparatorItem {
                if sawVisibleContent && lastVisibleSeparator == nil {
                    item.isHidden = false
                    lastVisibleSeparator = item
                } else {
                    item.isHidden = true
                }
            } else if !item.isHidden {
                sawVisibleContent = true
                lastVisibleSeparator = nil
            }
        }
        lastVisibleSeparator?.isHidden = true
    }

    private func refreshMuteAppsSubmenu() {
        guard let muteAppsItem, let submenu = muteAppsSubmenu else { return }
        submenu.removeAllItems()

        let canMuteApps = AppSettings.captureSystemAudio && !AppSettings.perAppAudioEnabled
        let mutedIDs = AppSettings.mutedAudioAppBundleIDs
        let effectiveMutedCount = canMuteApps ? mutedIDs.count : 0

        muteAppsItem.title = ReplayControlLabels.mutedAppsMenuTitle(mutedCount: effectiveMutedCount)
        let symbolName = effectiveMutedCount > 0 ? "speaker.slash.circle.fill" : "speaker.wave.2.bubble.fill"
        let muteAppsAccessibility = String(localized: "Mute application audio", bundle: .localization)
        muteAppsItem.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: muteAppsAccessibility)
            ?? NSImage(systemSymbolName: effectiveMutedCount > 0 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                       accessibilityDescription: muteAppsAccessibility)

        if !AppSettings.captureSystemAudio {
            let infoItem = NSMenuItem(title: String(localized: "System audio capture is off", bundle: .localization), action: nil, keyEquivalent: "")
            infoItem.isEnabled = false
            submenu.addItem(infoItem)
        } else if AppSettings.perAppAudioEnabled {
            let infoItem = NSMenuItem(title: String(localized: "Using Selected App Only mode", bundle: .localization), action: nil, keyEquivalent: "")
            infoItem.isEnabled = false
            submenu.addItem(infoItem)
        } else {
            let runningApps = AppSettings.capturableRunningApplications()
            if runningApps.isEmpty {
                let emptyItem = NSMenuItem(title: String(localized: "No running applications", bundle: .localization), action: nil, keyEquivalent: "")
                emptyItem.isEnabled = false
                submenu.addItem(emptyItem)
            } else {
                let headerItem = NSMenuItem(title: String(localized: "Checked apps are muted in recordings", bundle: .localization), action: nil, keyEquivalent: "")
                headerItem.isEnabled = false
                submenu.addItem(headerItem)

                for app in runningApps {
                    let isMuted = AppSettings.isAppAudioMuted(app.bundleID)
                    let item = NSMenuItem(
                        title: app.name,
                        action: #selector(toggleMutedAppFromMenu(_:)),
                        keyEquivalent: ""
                    )
                    item.target = self
                    item.representedObject = app.bundleID
                    item.state = isMuted ? .on : .off
                    if let icon = AppSettings.appIcon(for: app.bundleID) {
                        let copy = (icon.copy() as? NSImage) ?? icon
                        copy.size = NSSize(width: 16, height: 16)
                        item.image = copy
                    }
                    submenu.addItem(item)
                }
            }

            let nonRunningMuted = mutedIDs.filter { !AppSettings.isApplicationRunning($0) }
            if !nonRunningMuted.isEmpty {
                submenu.addItem(NSMenuItem.separator())
                let header = NSMenuItem(title: String(localized: "Muted (Not Running)", bundle: .localization), action: nil, keyEquivalent: "")
                header.isEnabled = false
                submenu.addItem(header)

                for bundleID in nonRunningMuted {
                    let item = NSMenuItem(
                        title: AppSettings.appDisplayName(for: bundleID),
                        action: #selector(toggleMutedAppFromMenu(_:)),
                        keyEquivalent: ""
                    )
                    item.target = self
                    item.representedObject = bundleID
                    item.state = .on
                    submenu.addItem(item)
                }
            }

            if !mutedIDs.isEmpty {
                submenu.addItem(NSMenuItem.separator())
                let unmuteAllItem = NSMenuItem(
                    title: String(localized: "Unmute All Applications", bundle: .localization),
                    action: #selector(unmuteAllAppsFromMenu),
                    keyEquivalent: ""
                )
                unmuteAllItem.target = self
                submenu.addItem(unmuteAllItem)
            }
        }

        Self.normalizeSeparators(in: submenu)
    }

    private func updateTooltip() {
        guard let button = statusItem?.button else { return }

        let displayDetail = state.capturedDisplayName.map { " (\($0))" } ?? ""
        var muteDetails: [String] = []
        if state.isMicrophoneMuted {
            muteDetails.append(String(localized: "Mic Muted", bundle: .localization))
        }
        if state.isSystemAudioMuted {
            muteDetails.append(String(localized: "System Audio Muted", bundle: .localization))
        } else if AppSettings.captureSystemAudio && !AppSettings.perAppAudioEnabled && !AppSettings.mutedAudioAppBundleIDs.isEmpty {
            let count = AppSettings.mutedAudioAppBundleIDs.count
            muteDetails.append(
                count == 1
                    ? String(localized: "1 App Muted", bundle: .localization)
                    : String(localized: "\(count) Apps Muted", bundle: .localization)
            )
        }
        let muteSuffix = muteDetails.isEmpty ? "" : " · \(muteDetails.joined(separator: ", "))"

        let tooltip: String
        if state.isSessionRecording {
            tooltip = String(
                localized: "\(AppBranding.name) — Session\(displayDetail) \(state.formattedSessionDuration) (stop to save)\(muteSuffix)",
                bundle: .localization
            )
        } else if state.isRecording {
            if AppSettings.longBufferEnabled {
                let longReplayCap = TimeInterval(AppSettings.longBufferDurationSeconds)
                let available = min(state.extendedBufferElapsedSeconds, longReplayCap)
                let availableDuration = MenuBarState.formattedDuration(available)
                let capDuration = MenuBarState.formattedDuration(longReplayCap)
                tooltip = String(
                    localized: "\(AppBranding.name) — Recording\(displayDetail) \(state.formattedRecordingDuration) · Extended replay \(availableDuration)/\(capDuration)\(muteSuffix)",
                    bundle: .localization
                )
            } else {
                let cap = TimeInterval(AppSettings.bufferDurationSeconds)
                let buffered = MenuBarState.formattedDuration(min(state.bufferedSeconds, cap))
                let capDuration = MenuBarState.formattedDuration(cap)
                tooltip = String(
                    localized: "\(AppBranding.name) — Recording\(displayDetail) \(state.formattedRecordingDuration) · Quick replay \(buffered)/\(capDuration)\(muteSuffix)",
                    bundle: .localization
                )
            }
        } else {
            tooltip = String(
                localized: "\(AppBranding.name) — Not recording\(muteSuffix)",
                bundle: .localization
            )
        }

        if button.toolTip != tooltip {
            button.toolTip = tooltip
        }
    }

    private func updateStatusItemWidth(_ contentWidth: CGFloat) {
        let minimumWidth: CGFloat = 22
        statusItem?.length = max(minimumWidth, contentWidth + 8)
    }

    @objc private func saveClip() {
        onSaveClip?()
    }

    @objc private func saveLongBuffer() {
        onSaveLongBuffer?()
    }

    @objc private func takeScreenshot() {
        onTakeScreenshot?()
    }

    @objc private func toggleSessionRecording() {
        onToggleSessionRecording?()
    }

    @objc private func toggleRecording() {
        onToggleRecording?()
    }

    @objc private func toggleMicrophoneMute() {
        onToggleMicrophoneMute?()
    }

    @objc private func toggleCameraOverlay() {
        onToggleCameraOverlay?()
    }

    @objc private func toggleSystemAudioMute() {
        onToggleSystemAudioMute?()
    }

    @objc private func toggleMutedAppFromMenu(_ sender: NSMenuItem) {
        guard let bundleID = sender.representedObject as? String else { return }
        AppSettings.toggleAudioAppMute(bundleID)
        refreshPresentation()
    }

    @objc private func unmuteAllAppsFromMenu() {
        AppSettings.unmuteAllAudioApps()
        refreshPresentation()
    }

    @objc private func openAudioSettings() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let onOpenAudioSettings = self.onOpenAudioSettings {
                onOpenAudioSettings()
                return
            }
            self.openSettings()
        }
    }

    @objc private func openHotkeys() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let onOpenHotkeys = self.onOpenHotkeys {
                onOpenHotkeys()
                return
            }
            self.openSettings()
        }
    }

    @objc private func openSettings() {
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                return
            }

            if let onOpenSettings = self.onOpenSettings {
                onOpenSettings()
                return
            }

            self.onOpenMainWindow?()
        }
    }

    @objc private func openMainWindow() {
        onOpenMainWindow?()
    }

    @objc private func openClipLibrary() {
        if let onOpenClipLibrary {
            onOpenClipLibrary()
        } else {
            onOpenMainWindow?()
        }
    }

    @objc private func copyLastClip() {
        if let onCopyLastClip {
            onCopyLastClip()
        } else {
            copyLastClipToPasteboard()
        }
    }

    @objc private func openLastClip() {
        guard let lastClipURL, FileManager.default.fileExists(atPath: lastClipURL.path) else {
            setLastClip(nil)
            return
        }
        NSWorkspace.shared.open(lastClipURL)
    }

    @objc private func revealLastClip() {
        guard let lastClipURL, FileManager.default.fileExists(atPath: lastClipURL.path) else {
            setLastClip(nil)
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([lastClipURL])
    }

    @objc private func openAvailableUpdate() {
        guard let releaseURL = state.availableUpdate?.releaseURL else {
            return
        }
        NSWorkspace.shared.open(releaseURL)
    }

    @objc private func quitApp() {
        if let onQuit {
            onQuit()
        } else {
            NSApp.terminate(nil)
        }
    }

    private var hasSaveHotkeyConfigured: Bool {
        KeyboardShortcuts.getShortcut(for: .saveClip) != nil
            || KeyboardShortcuts.getShortcut(for: .saveLast15Seconds) != nil
            || KeyboardShortcuts.getShortcut(for: .saveLast60Seconds) != nil
            || KeyboardShortcuts.getShortcut(for: .saveLongBuffer) != nil
            || KeyboardShortcuts.getShortcut(for: .toggleSessionRecording) != nil
    }
}

private struct StatusBadgeView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var state: MenuBarState
    @Default(.staticMenuBarIcon) private var staticMenuBarIcon
    let onWidthChange: (CGFloat) -> Void

    private var isStaticIconActive: Bool {
        staticMenuBarIcon && state.saveStatus == .idle
    }

    var body: some View {
        HStack(spacing: 5) {
            switch state.saveStatus {
            case .saving:
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 12, height: 12)
                Text("Saving…", bundle: .localization)
                    .foregroundStyle(AppTheme.accent)
            case .saved:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(AppTheme.success)
                Text("Saved", bundle: .localization)
                    .foregroundStyle(AppTheme.success)
            case .bufferNotRunning:
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(AppTheme.danger)
                Text("Buffer Not Running", bundle: .localization)
                    .foregroundStyle(AppTheme.danger)
            case .failed:
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(AppTheme.danger)
                Text("Failed", bundle: .localization)
                    .foregroundStyle(AppTheme.danger)
            case .idle:
                if isStaticIconActive {
                    Image(systemName: "record.circle")
                        .foregroundStyle(AppTheme.accent)
                } else {
                    if state.isSessionRecording {
                        Circle()
                            .fill(AppTheme.danger)
                            .frame(width: 8, height: 8)
                            .frame(width: 12, height: 12)
                        Text("S \(state.formattedSessionDuration)", bundle: .localization)
                            .foregroundStyle(AppTheme.textPrimary)
                    } else if state.isRecording {
                        Circle()
                            .fill(AppTheme.danger)
                            .frame(width: 8, height: 8)
                            .frame(width: 12, height: 12)
                        Text(state.formattedRecordingDuration)
                            .foregroundStyle(AppTheme.textPrimary)
                    } else {
                        Image(systemName: "record.circle")
                            .foregroundStyle(AppTheme.accent)
                    }

                    if state.isMicrophoneMuted {
                        Image(systemName: "mic.slash.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(AppTheme.danger)
                    }

                    if state.isSystemAudioMuted {
                        Image(systemName: "speaker.slash.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(AppTheme.danger)
                    }
                }
            }
        }
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .fixedSize()
        .background(
            Capsule()
                .fill(backgroundColor)
        )
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: StatusWidthPreferenceKey.self, value: proxy.size.width)
            }
        )
        .onPreferenceChange(StatusWidthPreferenceKey.self, perform: onWidthChange)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: state.saveStatus)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: state.isRecording)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: state.isSessionRecording)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: state.isMicrophoneMuted)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: state.isSystemAudioMuted)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: isStaticIconActive)
    }

    private var backgroundColor: Color {
        switch state.saveStatus {
        case .saved:
            return AppTheme.success.opacity(0.12)
        case .bufferNotRunning, .failed:
            return AppTheme.danger.opacity(0.12)
        case .saving:
            return AppTheme.accent.opacity(0.12)
        case .idle:
            if !isStaticIconActive && (state.isSessionRecording || state.isRecording) {
                return AppTheme.danger.opacity(0.12)
            }
            return AppTheme.accent.opacity(0.10)
        }
    }
}

private struct StatusWidthPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 22

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
