import AppKit
import Defaults
import Feedback
import Hotkeys
import Localization
import UI

@MainActor
extension AppDelegate {
    func configureHotkeys() {
        hotkeyManager.onSaveClip = { [weak self] in
            self?.saveClipFromUI()
        }
        hotkeyManager.onTakeScreenshot = { [weak self] in
            self?.takeScreenshotFromUI(delayMilliseconds: 0, showModalWarningIfUnset: false)
        }
        hotkeyManager.onToggleRecording = { [weak self] in
            self?.toggleCapturePipeline()
        }
        hotkeyManager.onSaveLast15Seconds = { [weak self] in
            guard AppSettings.isFeatureEnabled(.quickSaveAndThumbnail) else { return }
            self?.saveClip(lastSeconds: 15)
        }
        hotkeyManager.onSaveLast60Seconds = { [weak self] in
            guard AppSettings.isFeatureEnabled(.quickSaveAndThumbnail) else { return }
            self?.saveClip(lastSeconds: 60)
        }
        hotkeyManager.onSaveLongBuffer = { [weak self] in
            guard AppSettings.isFeatureEnabled(.extendedReplay) else { return }
            self?.saveLongBufferFromUI()
        }
        hotkeyManager.onToggleSessionRecording = { [weak self] in
            guard let self else { return }
            guard AppSettings.isFeatureEnabled(.sessionRecording) || self.menuBarState.isSessionRecording else { return }
            self.toggleSessionRecording()
        }
        hotkeyManager.onOpenClipLibrary = { [weak self] in
            self?.toggleClipLibraryWindow()
        }
        hotkeyManager.onToggleMicrophoneMute = { [weak self] in
            guard AppSettings.isFeatureEnabled(.audioMixing) else { return }
            self?.toggleMicrophoneMuteFromUI()
        }
        hotkeyManager.onPushToMuteMicrophoneChanged = { [weak self] isPressed in
            guard AppSettings.isFeatureEnabled(.audioMixing) else { return }
            self?.setPushToMuteMicrophone(isPressed)
        }
        hotkeyManager.onToggleSystemAudioMute = { [weak self] in
            guard AppSettings.isFeatureEnabled(.audioMixing) else { return }
            self?.toggleSystemAudioMuteFromUI()
        }
        hotkeyManager.onToggleCameraOverlay = { [weak self] in
            guard AppSettings.isFeatureEnabled(.cameraOverlay) else { return }
            self?.toggleCameraOverlayFromUI()
        }
        hotkeyManager.onCopyLastClip = { [weak self] in
            self?.copyLastClipFromUI()
        }
        hotkeyManager.onEditLastClip = { [weak self] in
            guard AppSettings.isFeatureEnabled(.quickSaveAndThumbnail) else { return }
            self?.editLastClipFromUI()
        }
        hotkeyManager.start()
    }

    func toggleMicrophoneMuteFromUI() {
        isPushToMuteActive = false
        if !AppSettings.captureMicrophone {
            Defaults[.captureMicrophone] = true
            Defaults[.isMicrophoneMuted] = false
        } else {
            Defaults[.isMicrophoneMuted].toggle()
        }

        applyEffectiveAudioVolumes()
        syncAudioMuteStateToUI()

        if AppSettings.playAudioCueOnSave {
            if AppSettings.isMicrophoneMuted {
                AudioCue.playMute()
            } else {
                AudioCue.playUnmute()
            }
        }
    }

    func setPushToMuteMicrophone(_ isPressed: Bool) {
        guard isPushToMuteActive != isPressed else { return }

        if isPressed && !AppSettings.captureMicrophone {
            Defaults[.captureMicrophone] = true
            Defaults[.isMicrophoneMuted] = false
        }

        let wasEffectivelyMuted = AppSettings.isMicrophoneMuted || isPushToMuteActive
        isPushToMuteActive = isPressed
        let isNowEffectivelyMuted = AppSettings.isMicrophoneMuted || isPushToMuteActive

        applyEffectiveAudioVolumes()
        syncAudioMuteStateToUI()

        if wasEffectivelyMuted != isNowEffectivelyMuted, AppSettings.playAudioCueOnSave {
            if isNowEffectivelyMuted {
                AudioCue.playMute()
            } else {
                AudioCue.playUnmute()
            }
        }
    }

    func toggleCameraOverlayFromUI() {
        Defaults[.cameraOverlayEnabled].toggle()
        statusItemController.refreshPresentation()
    }

    func toggleSystemAudioMuteFromUI() {
        if !AppSettings.captureSystemAudio {
            Defaults[.captureSystemAudio] = true
            Defaults[.isSystemAudioMuted] = false
        } else {
            Defaults[.isSystemAudioMuted].toggle()
        }

        applyEffectiveAudioVolumes()
        syncAudioMuteStateToUI()

        if AppSettings.playAudioCueOnSave {
            if AppSettings.isSystemAudioMuted {
                AudioCue.playMute()
            } else {
                AudioCue.playUnmute()
            }
        }
    }

    func editLastClipFromUI() {
        guard let url = statusItemController.resolveLastClipURL() else {
            NotificationManager.shared.showOperationalNotification(
                title: String(localized: "No Saved Clip Found", bundle: .localization),
                body: String(localized: "Save a clip first, then press Edit last clip to trim it.", bundle: .localization)
            )
            return
        }
        clipThumbnailController.show(url: url)
    }

    /// Brings ReplayMac forward and opens the Trim & Export window, even when
    /// the app is running from the menu bar with no window open.
    func openClipEditor(_ url: URL) {
        guard !enforceOnboardingWindowExclusivity() else {
            pendingExternalOpenURLs.append(url)
            return
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        mainWindowState.openEditor(url)
    }

    func copyLastClipFromUI() {
        if let copiedURL = statusItemController.copyLastClipToPasteboard() {
            if AppSettings.playAudioCueOnSave {
                AudioCue.playSaveSuccess()
            }
            if AppSettings.showNotificationOnSave {
                NotificationManager.shared.showOperationalNotification(
                    title: String(localized: "Clip Copied to Clipboard", bundle: .localization),
                    body: String(localized: "\(copiedURL.lastPathComponent) is ready to paste.", bundle: .localization)
                )
            }
        } else {
            NotificationManager.shared.showOperationalNotification(
                title: String(localized: "No Saved Clip Found", bundle: .localization),
                body: String(localized: "Save a clip first before copying to the clipboard.", bundle: .localization)
            )
        }
    }
}
