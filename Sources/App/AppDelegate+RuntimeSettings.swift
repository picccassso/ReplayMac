import Audio
import AVFoundation
import Branding
import Capture
import Defaults
import Encode
import Feedback
import Localization
import os
import UI

private let runtimeSettingsLogger = Logger(subsystem: "com.replaycap", category: "RuntimeSettings")

@MainActor
extension AppDelegate {
    // MARK: - Runtime settings reconciler

    func applyEffectiveAudioVolumes() {
        systemAudioCapture.setVolume(AppSettings.effectiveSystemAudioVolume())
        micAudioCapture.setVolume(
            AppSettings.effectiveMicrophoneVolume(isPushToMuteActive: isPushToMuteActive)
        )
    }

    func syncAudioMuteStateToUI() {
        let micMuted = AppSettings.captureMicrophone && (AppSettings.isMicrophoneMuted || isPushToMuteActive)
        let sysMuted = AppSettings.captureSystemAudio && AppSettings.isSystemAudioMuted
        menuBarState.setAudioMuteState(isMicrophoneMuted: micMuted, isSystemAudioMuted: sysMuted)
        statusItemController.refreshPresentation()
        broadcastCompanionSnapshot()
    }

    func setupSettingsObservations() {
        // Group 1: Live mutable settings - apply directly
        settingsObservations.append(Defaults.observe(.companionServerEnabled) { [weak self] change in
            guard let self else { return }
            if change.newValue {
                do {
                    try self.companionServer.start(port: UInt16(AppSettings.companionServerPort))
                } catch {
                    runtimeSettingsLogger.error("Failed to start companion server: \(String(describing: error), privacy: .public)")
                }
            } else {
                self.companionServer.stop()
            }
        })
        settingsObservations.append(Defaults.observe(.companionServerPort) { [weak self] change in
            guard let self, self.companionServer.isRunning else { return }
            self.companionServer.stop()
            do {
                try self.companionServer.start(port: UInt16(change.newValue))
            } catch {
                runtimeSettingsLogger.error("Failed to restart companion server on port \(change.newValue): \(String(describing: error), privacy: .public)")
            }
        })
        settingsObservations.append(Defaults.observe(.systemAudioVolume) { [weak self] _ in
            self?.applyEffectiveAudioVolumes()
            self?.refreshCompanionAudioLevelPreview()
            self?.scheduleCompanionVolumeSnapshotBroadcast()
        })
        settingsObservations.append(Defaults.observe(.microphoneVolume) { [weak self] _ in
            self?.applyEffectiveAudioVolumes()
            self?.refreshCompanionAudioLevelPreview()
            self?.scheduleCompanionVolumeSnapshotBroadcast()
        })
        settingsObservations.append(Defaults.observe(.isSystemAudioMuted) { [weak self] _ in
            self?.applyEffectiveAudioVolumes()
            self?.syncAudioMuteStateToUI()
            self?.refreshCompanionAudioLevelPreview()
        })
        settingsObservations.append(Defaults.observe(.isMicrophoneMuted) { [weak self] _ in
            self?.applyEffectiveAudioVolumes()
            self?.syncAudioMuteStateToUI()
            self?.refreshCompanionAudioLevelPreview()
        })

        // Debounced through one reconciler so preset/UI changes do not race.
        settingsObservations.append(Defaults.observe(.frameRate) { [weak self] _ in
            self?.scheduleRuntimeSettingsReconcile()
        })
        settingsObservations.append(Defaults.observe(.queueDepth) { [weak self] _ in
            self?.scheduleRuntimeSettingsReconcile()
        })
        settingsObservations.append(Defaults.observe(.excludeOwnAppAudio) { [weak self] _ in
            self?.refreshCompanionAudioLevelPreview()
            self?.scheduleRuntimeSettingsReconcile(needsVideoReset: false, needsFullRestart: false)
        })

        settingsObservations.append(Defaults.observe(.captureHDR) { [weak self] _ in
            self?.scheduleRuntimeSettingsReconcile(needsFullRestart: true)
        })
        settingsObservations.append(Defaults.observe(.showCursorInRecording) { [weak self] _ in
            self?.broadcastCompanionSnapshot()
            Task { @MainActor [weak self] in
                await self?.applyCursorVisibilitySettingIfNeeded()
            }
        })
        settingsObservations.append(Defaults.observe(.videoCaptureFilterMode, options: []) { [weak self] _ in
            self?.scheduleVideoContentFilterUpdate(updateAudioRouting: true)
        })
        settingsObservations.append(Defaults.observe(.hideMenuBarInRecording, options: []) { [weak self] _ in
            self?.scheduleVideoContentFilterUpdate(updateAudioRouting: false)
        })
        settingsObservations.append(Defaults.observe(.hideFloatingUtilityApps, options: []) { [weak self] _ in
            self?.scheduleVideoContentFilterUpdate(updateAudioRouting: false)
        })
        settingsObservations.append(Defaults.observe(.hiddenVideoAppBundleIDs, options: []) { [weak self] _ in
            self?.scheduleVideoContentFilterUpdate(updateAudioRouting: false)
        })
        settingsObservations.append(Defaults.observe(.selectedVideoAppBundleID, options: []) { [weak self] _ in
            self?.scheduleVideoContentFilterUpdate(updateAudioRouting: false)
        })
        settingsObservations.append(Defaults.observe(.videoCodec) { [weak self] _ in
            self?.scheduleRuntimeSettingsReconcile()
        })
        settingsObservations.append(Defaults.observe(.bitrateMbps) { [weak self] _ in
            self?.scheduleRuntimeSettingsReconcile()
        })
        settingsObservations.append(Defaults.observe(.captureResolution) { [weak self] _ in
            self?.scheduleRuntimeSettingsReconcile()
        })
        settingsObservations.append(Defaults.observe(.customCaptureWidth) { [weak self] _ in
            self?.scheduleRuntimeSettingsReconcile()
        })
        settingsObservations.append(Defaults.observe(.customCaptureHeight) { [weak self] _ in
            self?.scheduleRuntimeSettingsReconcile()
        })
        settingsObservations.append(Defaults.observe(.captureMicrophone) { [weak self] _ in
            self?.syncMemoryCapsToSettings()
            self?.syncAudioMuteStateToUI()
            self?.refreshCompanionAudioLevelPreview()
            self?.scheduleRuntimeSettingsReconcile(needsVideoReset: false)
        })
        settingsObservations.append(Defaults.observe(.microphoneID) { [weak self] _ in
            self?.refreshCompanionAudioLevelPreview()
            self?.scheduleRuntimeSettingsReconcile(needsVideoReset: false)
        })
        // Camera overlay enable/device/resolution can change the video routing
        // (direct vs compositor) and force SDR, so they need a full restart
        // while capture is running.
        settingsObservations.append(Defaults.observe(.cameraOverlayEnabled) { [weak self] _ in
            guard let self else { return }
            self.statusItemController.refreshPresentation()
            self.broadcastCompanionSnapshot()
            guard self.isCaptureRunning else { return }
            self.scheduleRuntimeSettingsReconcile(needsFullRestart: true)
        })
        settingsObservations.append(Defaults.observe(.cameraDeviceID) { [weak self] _ in
            guard let self, self.isCaptureRunning else { return }
            self.scheduleRuntimeSettingsReconcile(needsFullRestart: true)
        })
        settingsObservations.append(Defaults.observe(.cameraResolution) { [weak self] _ in
            guard let self, self.isCaptureRunning else { return }
            self.scheduleRuntimeSettingsReconcile(needsFullRestart: true)
        })
        // Pure overlay-layout changes are live-applied to the compositor while
        // capture runs — no pipeline restart needed.
        settingsObservations.append(Defaults.observe(.cameraPosition) { [weak self] _ in
            guard let self else { return }
            self.broadcastCompanionSnapshot()
            guard self.isCaptureRunning else { return }
            self.frameCompositor.setCameraOverlay(AppSettings.cameraOverlayEnabled ? AppSettings.cameraOverlayLayout : nil)
        })
        settingsObservations.append(Defaults.observe(.cameraSize) { [weak self] _ in
            guard let self else { return }
            self.broadcastCompanionSnapshot()
            guard self.isCaptureRunning else { return }
            self.frameCompositor.setCameraOverlay(AppSettings.cameraOverlayEnabled ? AppSettings.cameraOverlayLayout : nil)
        })
        settingsObservations.append(Defaults.observe(.cameraBorderEnabled) { [weak self] _ in
            guard let self, self.isCaptureRunning else { return }
            self.frameCompositor.setCameraOverlay(AppSettings.cameraOverlayEnabled ? AppSettings.cameraOverlayLayout : nil)
        })
        settingsObservations.append(Defaults.observe(.memoryCapMB) { [weak self] _ in
            self?.syncMemoryCapsToSettings()
        })
        settingsObservations.append(Defaults.observe(.captureSystemAudio) { [weak self] _ in
            self?.syncMemoryCapsToSettings()
            self?.syncAudioMuteStateToUI()
            self?.refreshCompanionAudioLevelPreview()
            self?.scheduleRuntimeSettingsReconcile(needsVideoReset: false, needsFullRestart: false)
        })
        settingsObservations.append(Defaults.observe(.perAppAudioEnabled) { [weak self] _ in
            self?.statusItemController.refreshPresentation()
            self?.refreshCompanionAudioLevelPreview()
            self?.broadcastCompanionSnapshot()
            self?.scheduleRuntimeSettingsReconcile(needsVideoReset: false, needsFullRestart: false)
        })
        settingsObservations.append(Defaults.observe(.perAppAudioBundleID) { [weak self] _ in
            self?.refreshCompanionAudioLevelPreview()
            self?.scheduleRuntimeSettingsReconcile(needsVideoReset: false, needsFullRestart: false)
        })
        settingsObservations.append(Defaults.observe(.mutedAudioAppBundleIDs) { [weak self] _ in
            self?.statusItemController.refreshPresentation()
            self?.refreshCompanionAudioLevelPreview()
            self?.broadcastCompanionSnapshot()
            self?.scheduleRuntimeSettingsReconcile(needsVideoReset: false, needsFullRestart: false)
        })
        settingsObservations.append(Defaults.observe(.captureProfilesJSON) { [weak self] _ in
            self?.broadcastCompanionSnapshot()
        })
        settingsObservations.append(Defaults.observe(.dualCaptureSaveMode) { [weak self] _ in
            self?.scheduleRuntimeSettingsReconcile(needsFullRestart: true)
        })
        settingsObservations.append(Defaults.observe(.longBufferEnabled) { [weak self] _ in
            self?.broadcastCompanionSnapshot()
            self?.scheduleRuntimeSettingsReconcile(needsVideoReset: false, needsFullRestart: false)
        })
        settingsObservations.append(Defaults.observe(.longBufferDurationMinutes) { [weak self] _ in
            self?.scheduleRuntimeSettingsReconcile(needsVideoReset: false, needsFullRestart: false)
        })
        // No `.initial` fire: capture start configures the long buffer itself.
        // Access is restored inside configureLongBufferForCurrentSettings, after
        // the folder picker has adopted the new bookmark.
        settingsObservations.append(Defaults.observe(.outputDirectoryPath, options: []) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.configureLongBufferForCurrentSettings()
            }
        })

        // Capture mode and display selection trigger full pipeline restart
        settingsObservations.append(Defaults.observe(.captureMode) { [weak self] _ in
            guard let self else { return }
            guard self.isCaptureRunning else { return }
            self.scheduleRuntimeSettingsReconcile(needsFullRestart: true)
        })
        settingsObservations.append(Defaults.observe(.captureDisplayID) { [weak self] _ in
            self?.broadcastCompanionSnapshot()
            self?.scheduleRuntimeSettingsReconcile(needsFullRestart: true)
        })
        settingsObservations.append(Defaults.observe(.captureDisplayID2) { [weak self] _ in
            self?.broadcastCompanionSnapshot()
            self?.scheduleRuntimeSettingsReconcile(needsFullRestart: true)
        })
        settingsObservations.append(Defaults.observe(.captureDisplayPriorities) { [weak self] _ in
            self?.broadcastCompanionSnapshot()
            self?.scheduleRuntimeSettingsReconcile(needsFullRestart: true)
        })
        // No `.initial` fire: launch already applies the current modules, and
        // starting capture here would bypass the deferred launch auto-start.
        settingsObservations.append(Defaults.observe(.enabledFeatureModules, options: []) { [weak self] change in
            self?.applyFeatureModuleChange(FeatureModuleChange(from: change.oldValue, to: change.newValue))
        })
    }

    /// Applies only what the toggled modules actually affect, so switching a
    /// UI-only module never restarts capture or resumes a stopped buffer.
    func applyFeatureModuleChange(_ change: FeatureModuleChange) {
        if change.reconcileCompanionServer {
            if AppSettings.companionServerEnabled {
                if !companionServer.isRunning {
                    do {
                        try companionServer.start(port: UInt16(AppSettings.companionServerPort))
                    } catch {
                        runtimeSettingsLogger.error("Failed to start companion server: \(String(describing: error), privacy: .public)")
                    }
                }
            } else if companionServer.isRunning {
                companionServer.stop()
            }
        }

        if change.reconcileGameAutoRecord {
            syncGameAutoRecordMonitoringState()
        }
        if change.resumeAlwaysOnRecording,
           Defaults[.hasCompletedOnboarding],
           AppSettings.autoStartRecordingOnLaunch,
           !isCaptureRunning {
            startCapturePipeline(userInitiated: false)
        }

        if change.refreshAudio {
            applyEffectiveAudioVolumes()
            syncAudioMuteStateToUI()
        }
        if change.syncMemoryCaps {
            syncMemoryCapsToSettings()
        }

        statusItemController.refreshPresentation()
        broadcastCompanionSnapshot()

        if change.reconcileCapture {
            scheduleRuntimeSettingsReconcile(
                needsVideoReset: change.needsVideoReset,
                needsFullRestart: change.needsFullRestart
            )
        }
    }

    // MARK: - Runtime settings reconciler handlers

    func scheduleRuntimeSettingsReconcile(needsVideoReset: Bool = true, needsFullRestart: Bool = false) {
        pendingRuntimeSettingsReconcile = true
        pendingVideoShapeReconcile = pendingVideoShapeReconcile || needsVideoReset
        pendingRuntimeFullRestart = pendingRuntimeFullRestart || needsFullRestart

        guard settingsReconcileTask == nil else { return }

        settingsReconcileTask = Task { [weak self] in
            while true {
                do {
                    try await Task.sleep(for: .milliseconds(150))
                } catch {
                    await MainActor.run {
                        self?.settingsReconcileTask = nil
                    }
                    return
                }

                guard let self else { return }
                let (needsVideoReset, needsFullRestart) = await MainActor.run {
                    let needsVideoReset = self.pendingVideoShapeReconcile
                    let needsFullRestart = self.pendingRuntimeFullRestart
                    self.pendingRuntimeSettingsReconcile = false
                    self.pendingVideoShapeReconcile = false
                    self.pendingRuntimeFullRestart = false
                    return (needsVideoReset, needsFullRestart)
                }

                await self.reconcileRuntimeSettings(
                    needsVideoReset: needsVideoReset,
                    needsFullRestart: needsFullRestart
                )

                let shouldContinue = await MainActor.run {
                    if self.pendingRuntimeSettingsReconcile {
                        return true
                    }

                    self.settingsReconcileTask = nil
                    return false
                }

                if !shouldContinue {
                    return
                }
            }
        }
    }

    func reconcileRuntimeSettings(needsVideoReset: Bool = true, needsFullRestart: Bool) async {
        guard isCaptureRunning else { return }

        do {
            if needsFullRestart {
                await restartFullPipeline()
            } else {
                if needsVideoReset {
                    try await applyPipelineShapeChanges()
                }
                await applySystemAudioSettingIfNeeded()
                await applyMicSettingIfNeeded()
                await applyCameraSettingIfNeeded()
                await configureLongBufferForCurrentSettings()
            }
        } catch {
            runtimeSettingsLogger.error("Failed to apply runtime settings: \(String(describing: error), privacy: .public)")
            NotificationManager.shared.showOperationalNotification(
                title: String(localized: "Capture Settings Failed", bundle: .localization),
                body: String(localized: "\(AppBranding.name) could not apply the new capture settings cleanly. Recording is restarting.", bundle: .localization)
            )
            await restartFullPipeline()
        }
    }

    func applyPipelineShapeChanges() async throws {
        // Keep stream and encoder in the same range until a full HDR restart.
        let captureHDR = (isDualMode ? dualDisplay1VideoEncoder.currentConfiguration : videoEncoder.currentConfiguration)?.captureHDR ?? false
        let codec: Encode.VideoCodec = captureHDR || AppSettings.videoCodec == "hevc" ? .hevc : .h264
        let bitrate = Int(AppSettings.bitrateMbps * 1_000_000)
        let fps = AppSettings.frameRate

        // Clear video ring buffers since encoded format may change
        videoRingBuffer.clear()
        dualDisplay1VideoRingBuffer.clear()
        dualDisplay2VideoRingBuffer.clear()

        // Stop all video encoders (SCK streams keep running at native resolution)
        videoEncoder.stop()
        if isDualMode {
            dualDisplay1VideoEncoder.stop()
            dualDisplay2VideoEncoder.stop()
        }

        // Recalculate scaled dimensions from original (unscaled) display sizes
        if isDualMode {
            let scaled1 = originalDual1.scaledForCaptureResolution()
            let scaled2 = originalDual2.scaledForCaptureResolution()
            let dualSaveMode = AppSettings.dualCaptureSaveModeEnum

            let compositeWidth = scaled1.width + scaled2.width
            let compositeHeight = max(scaled1.height, scaled2.height)

            frameCompositor.configure(
                display1Width: scaled1.width,
                display1Height: scaled1.height,
                display2Width: scaled2.width,
                display2Height: scaled2.height,
                fps: fps
            )
            frameCompositor.setCameraOverlay(isCameraOverlayRoutingActive ? AppSettings.cameraOverlayLayout : nil)

            try await captureManager.updateDualStreamConfigurations(
                fps: fps,
                queueDepth: AppSettings.queueDepth,
                excludeOwnAppAudio: AppSettings.excludeOwnAppAudio,
                resolution1: CaptureResolutionConfig(width: scaled1.width, height: scaled1.height),
                resolution2: CaptureResolutionConfig(width: scaled2.width, height: scaled2.height)
            )

            await configureDualVideoHandlers(saveMode: dualSaveMode)

            // Restart encoders with new codec/bitrate/resolution
            try startDualVideoEncoders(
                saveMode: dualSaveMode,
                compositeWidth: compositeWidth,
                compositeHeight: compositeHeight,
                display1Width: scaled1.width,
                display1Height: scaled1.height,
                display2Width: scaled2.width,
                display2Height: scaled2.height,
                fps: fps,
                codec: codec,
                bitrate: bitrate,
                captureHDR: captureHDR
            )
        } else {
            let scaled = originalDisplay.scaledForCaptureResolution()

            try await captureManager.updateStreamConfiguration(
                fps: fps,
                queueDepth: AppSettings.queueDepth,
                excludeOwnAppAudio: AppSettings.excludeOwnAppAudio,
                resolution: CaptureResolutionConfig(width: scaled.width, height: scaled.height)
            )

            // Single-display + overlay routes screen frames through the
            // compositor, so its canvas must be re-created at the new scaled
            // size. Without the overlay the direct SCK → encoder path is
            // untouched.
            if isCameraOverlayRoutingActive {
                frameCompositor.configureSingleDisplay(width: scaled.width, height: scaled.height, fps: fps)
                frameCompositor.setCameraOverlay(AppSettings.cameraOverlayLayout)
            }

            // Restart encoder with new codec/bitrate/resolution
            try videoEncoder.start(width: scaled.width, height: scaled.height, fps: fps, codec: codec, bitrate: bitrate, captureHDR: captureHDR)
        }

        currentFPS = fps
        // The save mode decides how many video buffers share the memory cap.
        syncMemoryCapsToSettings()
    }

    func configureDualVideoHandlers(saveMode: DualCaptureSaveMode) async {
        switch saveMode {
        case .sideBySide:
            await captureManager.setVideoHandler1(replayCapPrimaryFrameCompositorHandler(frameCompositor))
            await captureManager.setVideoHandler2(replayCapSecondaryFrameCompositorHandler(frameCompositor))
        case .separateFiles:
            await captureManager.setVideoHandler1(replayCapVideoEncodeHandler(dualDisplay1VideoEncoder))
            await captureManager.setVideoHandler2(replayCapVideoEncodeHandler(dualDisplay2VideoEncoder))
        }
    }

    func startDualVideoEncoders(
        saveMode: DualCaptureSaveMode,
        compositeWidth: Int,
        compositeHeight: Int,
        display1Width: Int,
        display1Height: Int,
        display2Width: Int,
        display2Height: Int,
        fps: Int,
        codec: Encode.VideoCodec,
        bitrate: Int,
        captureHDR: Bool
    ) throws {
        switch saveMode {
        case .sideBySide:
            try videoEncoder.start(
                width: compositeWidth,
                height: compositeHeight,
                fps: fps,
                codec: codec,
                bitrate: bitrate,
                captureHDR: captureHDR
            )
        case .separateFiles:
            try dualDisplay1VideoEncoder.start(
                width: display1Width,
                height: display1Height,
                fps: fps,
                codec: codec,
                bitrate: bitrate,
                captureHDR: captureHDR
            )
            try dualDisplay2VideoEncoder.start(
                width: display2Width,
                height: display2Height,
                fps: fps,
                codec: codec,
                bitrate: bitrate,
                captureHDR: captureHDR
            )
        }
    }

    func applyCursorVisibilitySettingIfNeeded() async {
        guard isCaptureRunning else { return }
        do {
            try await captureManager.updateCursorVisibility(AppSettings.showCursorInRecording)
        } catch {
            runtimeSettingsLogger.error("Failed to update cursor visibility: \(String(describing: error), privacy: .public)")
        }
    }

    func scheduleVideoContentFilterUpdate(
        updateAudioRouting: Bool,
        debounceMilliseconds: Int = 60,
        followUpSettleMilliseconds: Int? = nil
    ) {
        guard isCaptureRunning else { return }
        workspaceVideoFilterRefreshTask?.cancel()
        workspaceVideoFilterRefreshTask = Task { @MainActor [weak self] in
            if debounceMilliseconds > 0 {
                try? await Task.sleep(for: .milliseconds(debounceMilliseconds))
            }
            guard !Task.isCancelled, let self, self.isCaptureRunning else { return }
            await self.applyVideoContentFilterSettingIfNeeded(updateAudioRouting: updateAudioRouting)

            if let settle = followUpSettleMilliseconds, settle > 0 {
                try? await Task.sleep(for: .milliseconds(settle))
                guard !Task.isCancelled, self.isCaptureRunning else { return }
                await self.applyVideoContentFilterSettingIfNeeded(updateAudioRouting: false)
            }
        }
    }

    func applyVideoContentFilterSettingIfNeeded(updateAudioRouting: Bool) async {
        guard isCaptureRunning else { return }
        refreshLastFrontmostRegularAppIfNeeded()
        if updateAudioRouting {
            await applySystemAudioSettingIfNeeded()
        }
        do {
            try await captureManager.updateContentFilter(currentVideoContentFilterConfig())
        } catch {
            runtimeSettingsLogger.error("Failed to update video content filter: \(String(describing: error), privacy: .public)")
        }
    }

    func applySystemAudioSettingIfNeeded() async {
        guard isCaptureRunning else { return }

        let captureSystemAudio = AppSettings.captureSystemAudio
        let excludeOwn = AppSettings.excludeOwnAppAudio
        let perAppEnabled = AppSettings.perAppAudioEnabled
        let perAppBundleID = AppSettings.perAppAudioBundleID
        let mutedBundleIDs = AppSettings.mutedAudioAppBundleIDs
        let preferredDisplayID = await preferredAudioDisplayID()

        if !captureSystemAudio {
            isCapturingMainSystemAudio = false
            perAppAudioRecoveryTask?.cancel()
            perAppAudioRecoveryTask = nil
            perAppAudioRecoveryAttempts = 0
            await perAppAudioCapture.stop()
            await updateMainStreamAudioCapture(false, excludeOwnAppAudio: excludeOwn)
            AudioLevelMonitor.shared.resetSystemAudio()
            return
        }

        if perAppEnabled && !perAppBundleID.isEmpty {
            isCapturingMainSystemAudio = false
            await updateMainStreamAudioCapture(false, excludeOwnAppAudio: excludeOwn)
            do {
                try await perAppAudioCapture.start(
                    mode: .includeOnly(bundleID: perAppBundleID),
                    excludeOwnAppAudio: excludeOwn,
                    preferredDisplayID: preferredDisplayID
                )
                perAppAudioRecoveryAttempts = 0
            } catch {
                await perAppAudioCapture.stop()
                NotificationManager.shared.showOperationalNotification(
                    title: String(localized: "Per-App Audio Unavailable", bundle: .localization),
                    body: String(localized: "No system audio will be captured for this session. \(error.localizedDescription)", bundle: .localization)
                )
            }
            return
        }

        if !perAppEnabled && !mutedBundleIDs.isEmpty {
            isCapturingMainSystemAudio = false
            await updateMainStreamAudioCapture(false, excludeOwnAppAudio: excludeOwn)
            do {
                try await perAppAudioCapture.start(
                    mode: .exclude(bundleIDs: mutedBundleIDs),
                    excludeOwnAppAudio: excludeOwn,
                    preferredDisplayID: preferredDisplayID
                )
                perAppAudioRecoveryAttempts = 0
            } catch {
                await perAppAudioCapture.stop()
                await updateMainStreamAudioCapture(true, excludeOwnAppAudio: excludeOwn)
                isCapturingMainSystemAudio = true
            }
            return
        }

        if AppSettings.videoFilterRequiresSplitSystemAudio {
            isCapturingMainSystemAudio = false
            await updateMainStreamAudioCapture(false, excludeOwnAppAudio: excludeOwn)
            do {
                try await perAppAudioCapture.start(
                    mode: .exclude(bundleIDs: []),
                    excludeOwnAppAudio: excludeOwn,
                    preferredDisplayID: preferredDisplayID
                )
                perAppAudioRecoveryAttempts = 0
            } catch {
                runtimeSettingsLogger.error("Failed to start split system audio stream: \(String(describing: error), privacy: .public)")
                await perAppAudioCapture.stop()
                await updateMainStreamAudioCapture(true, excludeOwnAppAudio: excludeOwn)
                isCapturingMainSystemAudio = true
            }
            return
        }

        if perAppAudioCapture.isRunning {
            isCapturingMainSystemAudio = false
            do {
                try await perAppAudioCapture.start(
                    mode: .exclude(bundleIDs: []),
                    excludeOwnAppAudio: excludeOwn,
                    preferredDisplayID: preferredDisplayID
                )
                perAppAudioRecoveryAttempts = 0
                return
            } catch {
                await perAppAudioCapture.stop()
            }
        }

        await perAppAudioCapture.stop()
        do {
            try await captureManager.updateAudioCapture(
                captureAudio: true,
                excludeOwnAppAudio: excludeOwn
            )
            isCapturingMainSystemAudio = true
        } catch {
            runtimeSettingsLogger.error("Failed to update main stream audio capture: \(String(describing: error), privacy: .public)")
        }
    }

    /// Toggles audio on the main capture stream where a failure has no
    /// better fallback than carrying on with the stream as it was.
    private func updateMainStreamAudioCapture(_ captureAudio: Bool, excludeOwnAppAudio: Bool) async {
        do {
            try await captureManager.updateAudioCapture(
                captureAudio: captureAudio,
                excludeOwnAppAudio: excludeOwnAppAudio
            )
        } catch {
            runtimeSettingsLogger.error("Failed to update main stream audio capture: \(String(describing: error), privacy: .public)")
        }
    }

    func applyMicSettingIfNeeded() async {
        let shouldCaptureMic = AppSettings.captureMicrophone
        let selectedMicDeviceID = AppSettings.microphoneID
        let micSettingsChanged = shouldCaptureMic != lastMicEnabled || selectedMicDeviceID != lastMicDeviceID
        guard micSettingsChanged else { return }

        if shouldCaptureMic {
            let micPermissionGranted = await requestMicrophonePermissionIfNeeded()
            if micPermissionGranted {
                micAudioCapture.stop()
                micAudioRingBuffer.clear()
                do {
                    try micAudioCapture.start(deviceID: selectedMicDeviceID)
                    lastMicEnabled = true
                    lastMicDeviceID = selectedMicDeviceID
                } catch {
                    runtimeSettingsLogger.error("Failed to restart mic capture: \(String(describing: error), privacy: .public)")
                    NotificationManager.shared.showOperationalNotification(
                        title: String(localized: "Microphone Unavailable", bundle: .localization),
                        body: error.localizedDescription
                    )
                }
            } else {
                notifyMicPermissionDeniedIfNeeded()
            }
        } else {
            micAudioCapture.stop()
            micAudioRingBuffer.clear()
            lastMicEnabled = false
            lastMicDeviceID = selectedMicDeviceID
        }
    }

    func notifyMicPermissionDeniedIfNeeded() {
        guard !hasNotifiedMicDenied else { return }
        hasNotifiedMicDenied = true
        NotificationManager.shared.showOperationalNotification(
            title: String(localized: "Microphone Access Denied", bundle: .localization),
            body: String(localized: "Clips will not include a microphone track. Enable microphone access in System Settings → Privacy & Security → Microphone.", bundle: .localization)
        )
    }

    /// Starts/stops/restarts the camera capture to match the current camera
    /// settings, mirroring `applyMicSettingIfNeeded`. Only runs when the
    /// enable/device actually changed since the pipeline last configured it.
    func applyCameraSettingIfNeeded() async {
        // Dual separate-files never composites, so the overlay is inactive there.
        let shouldCaptureCamera = AppSettings.cameraOverlayEnabled && !isSeparateDualSaveMode
        let selectedCameraDeviceID = AppSettings.cameraDeviceID
        let cameraSettingsChanged = shouldCaptureCamera != lastCameraEnabled || selectedCameraDeviceID != lastCameraDeviceID
        guard cameraSettingsChanged else { return }

        if shouldCaptureCamera {
            let cameraPermissionGranted = await requestCameraPermissionIfNeeded()
            if cameraPermissionGranted {
                cameraCapture.stop()
                frameCompositor.clearCameraFrame()
                do {
                    try cameraCapture.start(
                        deviceID: selectedCameraDeviceID.isEmpty ? nil : selectedCameraDeviceID,
                        resolution: AppSettings.cameraResolutionEnum
                    )
                    lastCameraEnabled = true
                    lastCameraDeviceID = selectedCameraDeviceID
                } catch {
                    runtimeSettingsLogger.error("Failed to restart camera capture: \(String(describing: error), privacy: .public)")
                    NotificationManager.shared.showOperationalNotification(
                        title: String(localized: "Camera Unavailable", bundle: .localization),
                        body: String(localized: "Recording continues without the camera overlay. \(error.localizedDescription)", bundle: .localization)
                    )
                }
            } else {
                notifyCameraPermissionDeniedIfNeeded()
            }
        } else {
            cameraCapture.stop()
            frameCompositor.setCameraOverlay(nil)
            frameCompositor.clearCameraFrame()
            lastCameraEnabled = false
            lastCameraDeviceID = selectedCameraDeviceID
        }
    }

    func notifyCameraPermissionDeniedIfNeeded() {
        guard !hasNotifiedCameraDenied else { return }
        hasNotifiedCameraDenied = true
        NotificationManager.shared.showOperationalNotification(
            title: String(localized: "Camera Access Denied", bundle: .localization),
            body: String(localized: "Clips will not include a camera overlay. Enable camera access in System Settings → Privacy & Security → Camera.", bundle: .localization)
        )
    }

    func restartFullPipeline() async {
        await stopCapturePipelineAsync()
        await startCapturePipelineAsync(userInitiated: false)
    }

    func requestMicrophonePermissionIfNeeded() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    /// Just-in-time camera permission: prompts only when the status is
    /// `.notDetermined` (the user just enabled the overlay or started a
    /// recording with it). Never called at launch and never polled.
    func requestCameraPermissionIfNeeded() async -> Bool {
        switch CameraCapture.authorizationStatus() {
        case .authorized:
            return true
        case .notDetermined:
            return await CameraCapture.requestAccess()
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

}
