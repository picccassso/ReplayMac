import AppKit
import Foundation
import os

import Audio
import Branding
import Capture
import Defaults
import Encode
import Feedback
import Localization
import Save
import UI

let captureRecoveryLogger = Logger(subsystem: "com.replaycap", category: "CaptureRecovery")
private let capturePipelineLogger = Logger(subsystem: "com.replaycap", category: "CapturePipeline")

@MainActor
extension AppDelegate {
    func configurePipelines() {
        videoEncoder.outputHandler = replayCapPrimaryVideoOutputHandler(
            videoRingBuffer: videoRingBuffer,
            longBufferAppendPump: longBufferAppendPump,
            replayBufferGate: replayBufferGate
        )
        dualDisplay1VideoEncoder.outputHandler = replayCapDualVideoOutputHandler(
            dualDisplay1VideoRingBuffer,
            replayBufferGate: replayBufferGate
        )
        dualDisplay2VideoEncoder.outputHandler = replayCapDualVideoOutputHandler(
            dualDisplay2VideoRingBuffer,
            replayBufferGate: replayBufferGate
        )

        frameCompositor.outputHandler = replayCapFrameCompositorOutputHandler(videoEncoder)

        // Camera frames are stored by the compositor; while the screen is
        // idle they also re-emit the last screen frame so the overlay keeps
        // the camera's frame rate.
        cameraCapture.setFrameHandler { [frameCompositor] sampleBuffer in
            frameCompositor.pushCameraFrame(sampleBuffer)
        }
        cameraCapture.setErrorHandler { [weak self] error in
            Task { @MainActor in
                guard let self else { return }
                capturePipelineLogger.error("Camera capture error: \(String(describing: error), privacy: .public)")
                NotificationManager.shared.showOperationalNotification(
                    title: String(localized: "Camera Overlay Unavailable", bundle: .localization),
                    body: String(localized: "Recording continues without the camera overlay. \(error.localizedDescription)", bundle: .localization)
                )
            }
        }

        systemAudioEncoder.outputHandler = replayCapSystemAudioOutputHandler(
            systemAudioRingBuffer: systemAudioRingBuffer,
            longBufferAppendPump: longBufferAppendPump,
            replayBufferGate: replayBufferGate
        )
        systemAudioCapture.setHandler(replayCapAudioEncodeHandler(systemAudioEncoder))
        perAppAudioCapture.setHandler(replayCapPerAppAudioHandler(systemAudioCapture))
        perAppAudioCapture.setUnexpectedStopHandler { [weak self] error in
            Task { @MainActor [weak self] in
                self?.handlePerAppAudioUnexpectedStop(error: error)
            }
        }

        micAudioEncoder.outputHandler = replayCapMicrophoneOutputHandler(
            micAudioRingBuffer: micAudioRingBuffer,
            longBufferAppendPump: longBufferAppendPump,
            replayBufferGate: replayBufferGate
        )
        micAudioCapture.setHandler(replayCapAudioEncodeHandler(micAudioEncoder))

        // Audio keeps as much history as the video it will be saved against.
        let videoBuffers = [videoRingBuffer, dualDisplay1VideoRingBuffer, dualDisplay2VideoRingBuffer]
        systemAudioRingBuffer.retainHistory(coveredBy: videoBuffers)
        micAudioRingBuffer.retainHistory(coveredBy: videoBuffers)
    }

    func startCapturePipeline(userInitiated: Bool = true) {
        if userInitiated {
            shouldResumeCaptureAfterInterruption = false
            captureRecoveryAttempts = 0
            captureRecoveryTask?.cancel()
            captureRecoveryTask = nil
        }
        Task {
            await startCapturePipelineAsync(userInitiated: userInitiated)
        }
    }

    func startCapturePipelineAsync(
        userInitiated: Bool = true,
        showFailureNotification: Bool = true,
        isRecoveryAttempt: Bool = false
    ) async {
        // Capture must never begin while first-run setup is still active. Keep
        // this guard at the authoritative async entry point so menu actions,
        // hotkeys, game detection, session recording, recovery, and launch
        // auto-start cannot accidentally bypass onboarding.
        guard Defaults[.hasCompletedOnboarding] else {
            showOnboardingWindow()
            return
        }

        guard !isCaptureRunning else {
            return
        }

        // Hand the audio devices over from the idle level preview before the
        // pipeline claims them, rather than after it has already started.
        AudioLevelPreview.shared.setCaptureActive(true)

        do {
            videoRingBuffer.clear()
            dualDisplay1VideoRingBuffer.clear()
            dualDisplay2VideoRingBuffer.clear()
            systemAudioRingBuffer.clear()
            micAudioRingBuffer.clear()
            systemAudioCapture.reset()
            AudioLevelMonitor.shared.reset()
            applyEffectiveAudioVolumes()
            syncAudioMuteStateToUI()
            longBufferAppendPump.reset()
            await configureLongBufferForCurrentSettings()

                let shouldCaptureMic = AppSettings.captureMicrophone
                let micPermissionGranted = shouldCaptureMic ? await requestMicrophonePermissionIfNeeded() : false
                if shouldCaptureMic && !micPermissionGranted {
                    notifyMicPermissionDeniedIfNeeded()
                }

                let shouldCaptureCamera = AppSettings.cameraOverlayEnabled
                let cameraPermissionGranted = shouldCaptureCamera ? await requestCameraPermissionIfNeeded() : false
                if shouldCaptureCamera && !cameraPermissionGranted {
                    notifyCameraPermissionDeniedIfNeeded()
                }
                // Dual separate-files mode writes two raw per-display files and
                // never composites, so the overlay is not applied there.
                let cameraActive = shouldCaptureCamera && cameraPermissionGranted && !isSeparateDualSaveMode

                // Start the camera session before the screen capture below, so
                // its cold start (first frames + auto-exposure settling) overlaps
                // with the rest of the pipeline setup. Nothing waits on it: the
                // overlay simply appears once the first camera frame arrives.
                if cameraActive {
                    do {
                        try cameraCapture.start(
                            deviceID: AppSettings.cameraDeviceID.isEmpty ? nil : AppSettings.cameraDeviceID,
                            resolution: AppSettings.cameraResolutionEnum
                        )
                        lastCameraEnabled = true
                        lastCameraDeviceID = AppSettings.cameraDeviceID
                    } catch {
                        // The overlay is optional: recording continues without it.
                        capturePipelineLogger.error("Failed to start camera capture: \(String(describing: error), privacy: .public)")
                        NotificationManager.shared.showOperationalNotification(
                            title: String(localized: "Camera Unavailable", bundle: .localization),
                            body: String(localized: "Recording continues without the camera overlay. \(error.localizedDescription)", bundle: .localization)
                        )
                    }
                }

                refreshLastFrontmostRegularAppIfNeeded()
                let videoContentFilterConfig = currentVideoContentFilterConfig()

                let isDual = AppSettings.captureMode == CaptureMode.dualSideBySide.rawValue
                let captureHDR = AppSettings.isHDRCaptureActive
                let codec: Encode.VideoCodec = captureHDR || AppSettings.videoCodec == "hevc" ? .hevc : .h264
                let bitrate = Int(AppSettings.bitrateMbps * 1_000_000)
                let fps = AppSettings.frameRate
                let queueDepth = AppSettings.queueDepth
                let excludeOwn = AppSettings.excludeOwnAppAudio
                var captureSystemAudioForSession = AppSettings.captureSystemAudio
                let useSelectedAppAudio = captureSystemAudioForSession
                    && AppSettings.perAppAudioEnabled
                    && !AppSettings.perAppAudioBundleID.isEmpty
                let mutedBundleIDs = AppSettings.mutedAudioAppBundleIDs
                let useExcludedAppsAudio = captureSystemAudioForSession
                    && !AppSettings.perAppAudioEnabled
                    && !mutedBundleIDs.isEmpty
                let useSplitUnfilteredAudio = captureSystemAudioForSession
                    && !useSelectedAppAudio
                    && !useExcludedAppsAudio
                    && AppSettings.videoFilterRequiresSplitSystemAudio
                var useFilteredSystemAudio = useSelectedAppAudio || useExcludedAppsAudio || useSplitUnfilteredAudio

                perAppAudioRecoveryTask?.cancel()
                perAppAudioRecoveryTask = nil
                perAppAudioRecoveryAttempts = 0

                if useSelectedAppAudio {
                    do {
                        try await perAppAudioCapture.start(
                            mode: .includeOnly(bundleID: AppSettings.perAppAudioBundleID),
                            excludeOwnAppAudio: excludeOwn
                        )
                    } catch {
                        NotificationManager.shared.showOperationalNotification(
                            title: String(localized: "Per-App Audio Unavailable", bundle: .localization),
                            body: String(localized: "No system audio will be captured for this session. \(error.localizedDescription)", bundle: .localization)
                        )
                        useFilteredSystemAudio = false
                        captureSystemAudioForSession = false
                    }
                } else if useExcludedAppsAudio {
                    do {
                        try await perAppAudioCapture.start(
                            mode: .exclude(bundleIDs: mutedBundleIDs),
                            excludeOwnAppAudio: excludeOwn
                        )
                    } catch {
                        // Fall back to main stream system audio if the filtered stream fails to start.
                        useFilteredSystemAudio = false
                    }
                } else if useSplitUnfilteredAudio {
                    do {
                        try await perAppAudioCapture.start(
                            mode: .exclude(bundleIDs: []),
                            excludeOwnAppAudio: excludeOwn
                        )
                    } catch {
                        capturePipelineLogger.error("Failed to start split unfiltered system audio stream: \(String(describing: error), privacy: .public)")
                        useFilteredSystemAudio = false
                    }
                }
                let captureMainSystemAudio = captureSystemAudioForSession && !useFilteredSystemAudio
                isCapturingMainSystemAudio = captureMainSystemAudio

            if isDual {
                    let dualSaveMode = AppSettings.dualCaptureSaveModeEnum
                    await configureDualVideoHandlers(saveMode: dualSaveMode)
                    await captureManager.setAudioHandler1(replayCapSystemAudioProcessHandler(systemAudioCapture))

                    let captureDisplayID1 = AppSettings.captureDisplayID.isEmpty ? nil : AppSettings.captureDisplayID
                    let captureDisplayID2 = AppSettings.captureDisplayID2.isEmpty ? nil : AppSettings.captureDisplayID2

                    let dualConfigs: (config1: CaptureConfig, config2: CaptureConfig)?
                    do {
                        dualConfigs = try await captureManager.startDual(
                            interactivePermissionPrompt: userInitiated,
                            captureDisplayID1: captureDisplayID1,
                            captureDisplayID2: captureDisplayID2,
                            fps: fps,
                            queueDepth: queueDepth,
                            outputWidth1: nil,
                            outputHeight1: nil,
                            outputWidth2: nil,
                            outputHeight2: nil,
                            excludeOwnAppAudio: excludeOwn,
                            captureAudio: captureMainSystemAudio,
                            captureHDR: captureHDR,
                            showsCursor: AppSettings.showCursorInRecording,
                            contentFilterConfig: videoContentFilterConfig
                        )
                    } catch CaptureError.notEnoughDisplays {
                        dualConfigs = nil
                        capturePipelineLogger.warning("Dual capture unavailable; falling back to single display capture.")
                        try await startSingleDisplayCapture(
                            userInitiated: userInitiated,
                            fps: fps,
                            queueDepth: queueDepth,
                            excludeOwnAppAudio: excludeOwn,
                            codec: codec,
                            bitrate: bitrate,
                            captureAudio: captureMainSystemAudio,
                            captureHDR: captureHDR,
                            cameraActive: cameraActive
                        )
                    }

                    if let dualConfigs {
                        originalDual1 = DisplayDimensions(sourceOf: dualConfigs.config1)
                        originalDual2 = DisplayDimensions(sourceOf: dualConfigs.config2)

                        let scaled1 = originalDual1.scaledForCaptureResolution()
                        let scaled2 = originalDual2.scaledForCaptureResolution()

                        try await captureManager.updateDualStreamConfigurations(
                            fps: fps,
                            queueDepth: queueDepth,
                            excludeOwnAppAudio: excludeOwn,
                            resolution1: CaptureResolutionConfig(width: scaled1.width, height: scaled1.height),
                            resolution2: CaptureResolutionConfig(width: scaled2.width, height: scaled2.height)
                        )

                        let compositeWidth = scaled1.width + scaled2.width
                        let compositeHeight = max(scaled1.height, scaled2.height)

                        frameCompositor.configure(
                            display1Width: scaled1.width,
                            display1Height: scaled1.height,
                            display2Width: scaled2.width,
                            display2Height: scaled2.height,
                            fps: fps
                        )
                        frameCompositor.setCameraOverlay(cameraActive ? AppSettings.cameraOverlayLayout : nil)
                        isCameraOverlayRoutingActive = cameraActive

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

                        isDualMode = true
                        syncMemoryCapsToSettings()

                        capturePipelineLogger.info("Dual capture started: Display1=\(self.originalDual1.width)x\(self.originalDual1.height) @\(self.originalDual1.pointPixelScale)x -> \(scaled1.width)x\(scaled1.height), Display2=\(self.originalDual2.width)x\(self.originalDual2.height) @\(self.originalDual2.pointPixelScale)x -> \(scaled2.width)x\(scaled2.height), Composite=\(compositeWidth)x\(compositeHeight)")
                    }
                } else {
                    try await startSingleDisplayCapture(
                        userInitiated: userInitiated,
                        fps: fps,
                        queueDepth: queueDepth,
                        excludeOwnAppAudio: excludeOwn,
                        codec: codec,
                        bitrate: bitrate,
                        captureAudio: captureMainSystemAudio,
                        captureHDR: captureHDR,
                        cameraActive: cameraActive
                    )
                }

                currentFPS = fps
                lastMicEnabled = shouldCaptureMic
                lastCameraEnabled = cameraActive

                if shouldCaptureMic && micPermissionGranted {
                    do {
                        try micAudioCapture.start(deviceID: AppSettings.microphoneID)
                        lastMicDeviceID = AppSettings.microphoneID
                    } catch {
                        capturePipelineLogger.error("Failed to start mic capture: \(String(describing: error), privacy: .public)")
                        NotificationManager.shared.showOperationalNotification(
                            title: String(localized: "Microphone Unavailable", bundle: .localization),
                            body: error.localizedDescription
                        )
                    }
                }

                // The camera session was already started above, before screen
                // capture began.
                isCaptureRunning = true
                if !isRecoveryAttempt {
                    shouldResumeCaptureAfterInterruption = false
                    captureRecoveryAttempts = 0
                }
                let capturedID = await captureManager.capturedDisplayID
                let isFallback = await captureManager.isUsingFallbackDisplay
                let displayName = capturedID.map { DisplayIdentity.localizedDisplayName(for: $0) }
                menuBarState.setCapturedDisplay(name: displayName, isFallback: isFallback)
                menuBarState.setRecording(replayBufferGate.isEnabled)
                menuBarState.setExtendedBufferRecording(
                    replayBufferGate.isEnabled
                        && AppSettings.longBufferEnabled
                        && !isSeparateDualSaveMode
                )
                statusItemController.refreshPresentation()
                startMonitoring()
        } catch {
            if !userInitiated,
               !UserDefaults.standard.bool(forKey: "hasPromptedForScreenCapture") {
                UserDefaults.standard.set(true, forKey: "hasPromptedForScreenCapture")
                await startCapturePipelineAsync(
                    userInitiated: true,
                    showFailureNotification: showFailureNotification,
                    isRecoveryAttempt: isRecoveryAttempt
                )
                return
            }

            await cleanupAfterFailedCaptureStart()
            isCaptureRunning = false
            menuBarState.setRecording(false)
            statusItemController.refreshPresentation()
            let message = CaptureStartErrorMapper.userMessage(for: error)
            if showFailureNotification {
                NotificationManager.shared.showOperationalNotification(title: message.title, body: message.body)
            }
            capturePipelineLogger.error("Failed to start capture: \(String(describing: error), privacy: .public)")
        }
    }

    func cleanupAfterFailedCaptureStart() async {
        isCapturingMainSystemAudio = false
        workspaceAudioFilterRefreshTask?.cancel()
        workspaceAudioFilterRefreshTask = nil
        workspaceVideoFilterRefreshTask?.cancel()
        workspaceVideoFilterRefreshTask = nil
        perAppAudioRecoveryTask?.cancel()
        perAppAudioRecoveryTask = nil
        perAppAudioRecoveryAttempts = 0
        menuBarState.setCapturedDisplay(name: nil, isFallback: false)
        stopVideoEncoderIdleRefresh()
        await captureManager.stop()
        await perAppAudioCapture.stop()
        longBufferAppendPump.reset()
        await longBufferRecorder.stop(deleteSegments: false)
        micAudioCapture.stop()
        cameraCapture.stop()
        videoEncoder.stop()
        dualDisplay1VideoEncoder.stop()
        dualDisplay2VideoEncoder.stop()
        systemAudioEncoder.stop()
        micAudioEncoder.stop()
        systemAudioCapture.reset()
        frameCompositor.setCameraOverlay(nil)
        frameCompositor.clearCameraFrame()
        frameCompositor.reset()
        frameCompositor.releaseResources()
        isCameraOverlayRoutingActive = false
        AudioLevelMonitor.shared.reset()
        AudioLevelPreview.shared.setCaptureActive(false)
    }

    func startSingleDisplayCapture(
        userInitiated: Bool,
        fps: Int,
        queueDepth: Int,
        excludeOwnAppAudio: Bool,
        codec: Encode.VideoCodec,
        bitrate: Int,
        captureAudio: Bool,
        captureHDR: Bool,
        cameraActive: Bool = false
    ) async throws {
        if cameraActive {
            // Overlay active: route screen frames through the compositor so the
            // camera can be drawn on top (an SDR 4:2:0 canvas into the encoder).
            await captureManager.setVideoHandler(replayCapPrimaryFrameCompositorHandler(frameCompositor))
        } else {
            // No overlay: keep the direct SCK 420YpCbCr8 → encoder path.
            await captureManager.setVideoHandler(replayCapVideoEncodeHandler(videoEncoder))
        }
        await captureManager.setAudioHandler(replayCapSystemAudioProcessHandler(systemAudioCapture))

        let config = try await captureManager.start(
            interactivePermissionPrompt: userInitiated,
            captureDisplayID: AppSettings.captureDisplayID.isEmpty ? nil : AppSettings.captureDisplayID,
            captureDisplayPriorities: AppSettings.captureDisplayPriorities,
            fps: fps,
            queueDepth: queueDepth,
            excludeOwnAppAudio: excludeOwnAppAudio,
            captureAudio: captureAudio,
            captureHDR: captureHDR,
            showsCursor: AppSettings.showCursorInRecording,
            contentFilterConfig: currentVideoContentFilterConfig()
        )

        originalDisplay = DisplayDimensions(sourceOf: config)

        let scaled = originalDisplay.scaledForCaptureResolution()

        try await captureManager.updateStreamConfiguration(
            fps: fps,
            queueDepth: queueDepth,
            excludeOwnAppAudio: excludeOwnAppAudio,
            resolution: CaptureResolutionConfig(width: scaled.width, height: scaled.height)
        )

        if cameraActive {
            frameCompositor.configureSingleDisplay(width: scaled.width, height: scaled.height, fps: fps)
            frameCompositor.setCameraOverlay(AppSettings.cameraOverlayLayout)
            isCameraOverlayRoutingActive = true
        } else {
            isCameraOverlayRoutingActive = false
        }

        try videoEncoder.start(
            width: scaled.width,
            height: scaled.height,
            fps: fps,
            codec: codec,
            bitrate: bitrate,
            // The overlay composites into an 8-bit SDR canvas, so the encoder
            // must run SDR whenever the overlay is active.
            captureHDR: cameraActive ? false : captureHDR
        )

        isDualMode = false
        syncMemoryCapsToSettings()

        capturePipelineLogger.info("Single capture started: Display=\(self.originalDisplay.width)x\(self.originalDisplay.height) @\(self.originalDisplay.pointPixelScale)x -> \(scaled.width)x\(scaled.height)")
    }

    /// Ends the encoders' still-screen repeats before any teardown await, so
    /// nothing but the final flush reaches the recorders once capture stops.
    func stopVideoEncoderIdleRefresh() {
        videoEncoder.stopIdleRefresh()
        dualDisplay1VideoEncoder.stopIdleRefresh()
        dualDisplay2VideoEncoder.stopIdleRefresh()
    }

    func stopCapturePipeline() {
        Task {
            await stopCapturePipelineAsync()
        }
    }

    func stopCapturePipelineAsync(preserveResumeIntent: Bool = false) async {
        if !preserveResumeIntent {
            shouldResumeCaptureAfterInterruption = false
            captureRecoveryAttempts = 0
            captureRecoveryTask?.cancel()
            captureRecoveryTask = nil
        }
        guard isCaptureRunning else {
            if isSessionRecording {
                await stopSessionRecording(userInitiated: false, releaseCaptureOwnership: false)
            }
            sessionOwnsCapturePipeline = false
            replayBufferGate.setEnabled(true)
            return
        }

        monitoringTask?.cancel()
        monitoringTask = nil
        workspaceAudioFilterRefreshTask?.cancel()
        workspaceAudioFilterRefreshTask = nil

        // Finalize session to a real file before tearing capture down. On a
        // recoverable interruption we discard instead so resume starts clean.
        if isSessionRecording {
            if preserveResumeIntent {
                await discardSessionRecording()
            } else {
                await stopSessionRecording(userInitiated: false, releaseCaptureOwnership: false)
            }
        }

        // Capture that a session started has nothing to resume into — the
        // recording was just discarded — and resuming would silently leave
        // buffer recording running, which is the state the session was
        // deliberately avoiding. Drop the resume intent and return to idle.
        // The recovery paths gate on this flag, so clearing it is enough;
        // cancelling the task here could cancel the caller.
        if preserveResumeIntent, sessionOwnsCapturePipeline {
            shouldResumeCaptureAfterInterruption = false
            captureRecoveryAttempts = 0
        }

        workspaceVideoFilterRefreshTask?.cancel()
        workspaceVideoFilterRefreshTask = nil
        perAppAudioRecoveryTask?.cancel()
        perAppAudioRecoveryTask = nil
        perAppAudioRecoveryAttempts = 0

        stopVideoEncoderIdleRefresh()
        await captureManager.stop()
        await perAppAudioCapture.stop()
        longBufferAppendPump.reset()
        await longBufferRecorder.stop(deleteSegments: !preserveResumeIntent)
        await sessionRecorder.stop(deleteSegments: true)
        micAudioCapture.stop()
        cameraCapture.stop()
        videoEncoder.stop()
        dualDisplay1VideoEncoder.stop()
        dualDisplay2VideoEncoder.stop()
        systemAudioEncoder.stop()
        micAudioEncoder.stop()
        systemAudioCapture.reset()
        frameCompositor.setCameraOverlay(nil)
        frameCompositor.clearCameraFrame()
        frameCompositor.reset()
        frameCompositor.releaseResources()
        isCameraOverlayRoutingActive = false
        AudioLevelMonitor.shared.reset()

        isCaptureRunning = false
        isCapturingMainSystemAudio = false
        hasWarnedSystemAudioStalled = false
        hasWarnedMicrophoneStalled = false
        sessionOwnsCapturePipeline = false
        replayBufferGate.setEnabled(true)
        menuBarState.setRecording(false)
        menuBarState.setExtendedBufferRecording(false)
        menuBarState.setSessionRecording(false)
        menuBarState.setBufferedSeconds(0)
        menuBarState.setCapturedDisplay(name: nil, isFallback: false)
        statusItemController.refreshPresentation()
    }

    func configureLongBufferForCurrentSettings() async {
        OutputDirectoryAccess.ensureAccessIfNeeded()
        guard let outputDirectory = AppSettings.outputDirectoryURL,
              SavePreflight.unmountedExternalVolumeName(for: outputDirectory) == nil else {
            await longBufferRecorder.stop(deleteSegments: true)
            menuBarState.setExtendedBufferRecording(false)
            return
        }

        let separateDualSave = AppSettings.captureMode == CaptureMode.dualSideBySide.rawValue
            && AppSettings.dualCaptureSaveMode == DualCaptureSaveMode.separateFiles.rawValue
        let enabled = AppSettings.longBufferEnabled && !separateDualSave && replayBufferGate.isEnabled
        await longBufferRecorder.configure(
            enabled: enabled,
            maxDurationSeconds: TimeInterval(AppSettings.longBufferDurationSeconds),
            outputDirectory: outputDirectory
        )
        if enabled {
            // Segments only open on a keyframe. When this runs against a
            // running encoder — a settings change mid-capture — waiting for the
            // next scheduled one would silently drop up to two seconds.
            videoEncoder.requestKeyframe()
        }
        menuBarState.setExtendedBufferRecording(enabled && isCaptureRunning)

        if AppSettings.longBufferEnabled && separateDualSave {
            NotificationManager.shared.showOperationalNotification(
                title: String(localized: "Long Buffer Disabled", bundle: .localization),
                body: String(localized: "Extended replay is not available while dual display clips are saved as separate files.", bundle: .localization)
            )
        }

        // Session recording uses the primary/composited stream only.
        if isSessionRecording && separateDualSave {
            NotificationManager.shared.showOperationalNotification(
                title: String(localized: "Session Recording Stopped", bundle: .localization),
                body: String(localized: "Session recording can’t continue while dual display clips are saved as separate files. Saving what was captured…", bundle: .localization)
            )
            await stopSessionRecording(userInitiated: false)
        }
    }

    func refreshLastFrontmostRegularAppIfNeeded() {
        guard let frontmost = NSWorkspace.shared.frontmostApplication,
              frontmost.activationPolicy == .regular,
              frontmost.bundleIdentifier != Bundle.main.bundleIdentifier else {
            return
        }
        lastFrontmostRegularApp = VideoAppIdentity(
            pid: frontmost.processIdentifier,
            bundleIdentifier: frontmost.bundleIdentifier
        )
    }

    func currentVideoContentFilterConfig() -> VideoContentFilterConfig {
        AppSettings.makeVideoContentFilterConfig(
            activeAppPID: lastFrontmostRegularApp?.pid,
            activeAppBundleID: lastFrontmostRegularApp?.bundleIdentifier
        )
    }

    func preferredAudioDisplayID() async -> CGDirectDisplayID? {
        if isDualMode {
            return await captureManager.capturedDisplayID1
        }
        return await captureManager.capturedDisplayID
    }

    func handlePerAppAudioUnexpectedStop(error: Error) {
        capturePipelineLogger.error("Split/per-app system audio stream stopped unexpectedly: \(String(describing: error), privacy: .public)")
        guard isCaptureRunning,
              isWorkspaceSessionActive,
              areScreensAwake,
              !isPreparingCaptureRecovery,
              AppSettings.captureSystemAudio else {
            return
        }
        guard perAppAudioRecoveryAttempts < CaptureRecoveryPolicy.maximumAttempts else {
            capturePipelineLogger.error("Exceeded split/per-app audio recovery attempts; leaving system audio off until next setting change or restart.")
            return
        }

        let delaySeconds = CaptureRecoveryPolicy.retryDelay(completedAttempts: perAppAudioRecoveryAttempts)
        perAppAudioRecoveryAttempts += 1
        perAppAudioRecoveryTask?.cancel()
        perAppAudioRecoveryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delaySeconds))
            guard !Task.isCancelled, let self, self.isCaptureRunning else { return }
            await self.applySystemAudioSettingIfNeeded()
        }
    }

    func toggleCapturePipeline() {
        // A manual start or stop hands recording control back to the user, so
        // the game watcher must no longer treat this session as one it owns.
        recordingAutoStartedByGame = false
        if isCaptureRunning {
            Task { await stopCapturePipelineAsync() }
        } else {
            startCapturePipeline(userInitiated: true)
        }
    }

    func handleCaptureInterruption(_ interruption: CaptureInterruption) {
        let shouldRecoverUnexpectedStop = CaptureRecoveryPolicy.shouldRecoverUnexpectedStreamStop(
            automaticResumeEnabled: AppSettings.resumeRecordingAfterWake,
            captureWasRunning: isCaptureRunning
        )
        if shouldRecoverUnexpectedStop {
            switch interruption {
            case .permissionRevoked:
                break
            case .systemStopped:
                beginRecoverableCaptureInterruption(reason: "ScreenCaptureKit system stop")
                return
            case .displayDisconnected:
                beginRecoverableCaptureInterruption(reason: "display became unavailable")
                return
            case .stopped(let reason):
                beginRecoverableCaptureInterruption(reason: "unexpected stream stop: \(reason)")
                return
            }
        }

        let shouldRecoverTransitionStop = CaptureRecoveryPolicy.shouldPreserveTransitionStop(
            automaticResumeEnabled: AppSettings.resumeRecordingAfterWake,
            shouldResume: shouldResumeCaptureAfterInterruption,
            isSessionActive: isWorkspaceSessionActive,
            areScreensAwake: areScreensAwake,
            isPreparingRecovery: isPreparingCaptureRecovery
        )
        if shouldRecoverTransitionStop {
            switch interruption {
            case .permissionRevoked:
                break
            case .systemStopped:
                beginRecoverableCaptureInterruption(reason: "ScreenCaptureKit system stop")
                return
            case .displayDisconnected:
                beginRecoverableCaptureInterruption(reason: "display changed during sleep or session transition")
                return
            case .stopped(let reason):
                beginRecoverableCaptureInterruption(
                    reason: "stream stopped during sleep or session transition: \(reason)"
                )
                return
            }
        }

        switch interruption {
        case .systemStopped:
            beginRecoverableCaptureInterruption(reason: "ScreenCaptureKit system stop")
        case .permissionRevoked, .displayDisconnected, .stopped:
            if let message = interruption.userMessage {
                NotificationManager.shared.showOperationalNotification(title: message.title, body: message.body)
            }
            if case .stopped(let reason) = interruption {
                capturePipelineLogger.info("Capture stopped: \(reason, privacy: .public)")
            }
            stopCapturePipeline()
        }
    }

    func beginRecoverableCaptureInterruption(reason: String) {
        guard AppSettings.resumeRecordingAfterWake else {
            NotificationManager.shared.showOperationalNotification(
                title: String(localized: "Recording Paused", bundle: .localization),
                body: String(localized: "macOS interrupted screen capture. Choose Start Replay Buffer to continue.", bundle: .localization)
            )
            stopCapturePipeline()
            return
        }
        guard isCaptureRunning || shouldResumeCaptureAfterInterruption else {
            return
        }
        guard !isPreparingCaptureRecovery else { return }

        shouldResumeCaptureAfterInterruption = true
        isPreparingCaptureRecovery = true
        captureRecoveryLogger.warning("Preparing capture recovery after \(reason, privacy: .public)")

        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.stopCapturePipelineAsync(preserveResumeIntent: true)
            self.isPreparingCaptureRecovery = false
            self.scheduleCaptureRecoveryIfNeeded(reason: reason)
        }
    }

    func scheduleCaptureRecoveryIfNeeded(reason: String) {
        let shouldSchedule = CaptureRecoveryPolicy.shouldScheduleRecovery(
            automaticResumeEnabled: AppSettings.resumeRecordingAfterWake,
            shouldResume: shouldResumeCaptureAfterInterruption,
            isSessionActive: isWorkspaceSessionActive,
            areScreensAwake: areScreensAwake,
            isPreparingRecovery: isPreparingCaptureRecovery,
            hasScheduledRecovery: captureRecoveryTask != nil
        )
        guard shouldSchedule else {
            captureRecoveryLogger.debug(
                "Recovery not scheduled reason=\(reason, privacy: .public) enabled=\(AppSettings.resumeRecordingAfterWake, privacy: .public) shouldResume=\(self.shouldResumeCaptureAfterInterruption, privacy: .public) sessionActive=\(self.isWorkspaceSessionActive, privacy: .public) screensAwake=\(self.areScreensAwake, privacy: .public) preparing=\(self.isPreparingCaptureRecovery, privacy: .public) alreadyScheduled=\(self.captureRecoveryTask != nil, privacy: .public)"
            )
            return
        }

        captureRecoveryTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var shouldRetry = false
            defer {
                self.captureRecoveryTask = nil
                if shouldRetry {
                    self.scheduleCaptureRecoveryIfNeeded(reason: reason)
                }
            }

            // External displays can take substantially longer than the user
            // session to return. Back off across attempts so ScreenCaptureKit
            // receives fresh display objects rather than exhausting retries in
            // the first few seconds after loginwindow disappears.
            let delay = CaptureRecoveryPolicy.retryDelay(
                completedAttempts: self.captureRecoveryAttempts
            )
            captureRecoveryLogger.info(
                "Scheduling capture recovery attempt \(self.captureRecoveryAttempts + 1, privacy: .public) after \(delay, privacy: .public)s; reason=\(reason, privacy: .public)"
            )
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled,
                  AppSettings.resumeRecordingAfterWake,
                  self.shouldResumeCaptureAfterInterruption,
                  self.isWorkspaceSessionActive,
                  self.areScreensAwake else {
                return
            }

            if self.isCaptureRunning {
                await self.stopCapturePipelineAsync(preserveResumeIntent: true)
            }
            let restartStartedAt = Date()
            await self.startCapturePipelineAsync(
                userInitiated: false,
                showFailureNotification: false,
                isRecoveryAttempt: true
            )

            if self.isCaptureRunning {
                captureRecoveryLogger.info(
                    "Validating capture recovery attempt \(self.captureRecoveryAttempts + 1, privacy: .public) for video callbacks"
                )
                try? await Task.sleep(for: .seconds(5))
            }
            guard !Task.isCancelled else {
                return
            }

            let stats = self.isDualMode
                ? self.captureManager.captureStats1()
                : self.captureManager.captureStats()
            let expectsInitialVideoFrames = await self.captureManager.expectsInitialVideoFrames
            let now = Date()
            let isStable = CaptureRecoveryPolicy.isStableRestart(
                isCaptureRunning: self.isCaptureRunning,
                restartStartedAt: restartStartedAt,
                lastVideoSampleDate: stats.lastVideoSampleDate,
                expectsInitialVideoFrames: expectsInitialVideoFrames
            )

            if isStable {
                self.shouldResumeCaptureAfterInterruption = false
                self.captureRecoveryAttempts = 0
                captureRecoveryLogger.info("Capture recovery succeeded after \(reason, privacy: .public)")
                let localizedReason = Self.localizedRecoveryReason(reason)
                NotificationManager.shared.showOperationalNotification(
                    title: String(localized: "Recording Resumed", bundle: .localization),
                    body: String(localized: "\(AppBranding.name) resumed recording after \(localizedReason).", bundle: .localization)
                )
            } else {
                self.captureRecoveryAttempts += 1
                let lastVideoAge = stats.lastVideoSampleDate
                    .map { now.timeIntervalSince($0) } ?? -1
                captureRecoveryLogger.error(
                    "Capture recovery attempt \(self.captureRecoveryAttempts, privacy: .public) was not stable after \(reason, privacy: .public); running=\(self.isCaptureRunning, privacy: .public) lastVideoAge=\(lastVideoAge, privacy: .public)"
                )
                shouldRetry = self.captureRecoveryAttempts < CaptureRecoveryPolicy.maximumAttempts
                if !shouldRetry {
                    NotificationManager.shared.showOperationalNotification(
                        title: String(localized: "Recording Could Not Resume", bundle: .localization),
                        body: String(localized: "\(AppBranding.name) could not restore screen capture automatically. Choose Start Replay Buffer to try again.", bundle: .localization)
                    )
                }
            }
        }
    }

    private static func localizedRecoveryReason(_ reason: String) -> String {
        switch reason {
        case "system sleep":
            return String(localized: "system sleep", bundle: .localization)
        case "system wake":
            return String(localized: "system wake", bundle: .localization)
        case "screens sleeping":
            return String(localized: "screens sleeping", bundle: .localization)
        case "screen wake":
            return String(localized: "screen wake", bundle: .localization)
        case "session resigned active":
            return String(localized: "session resigned active", bundle: .localization)
        case "session reactivated":
            return String(localized: "session reactivated", bundle: .localization)
        case "capture watchdog":
            return String(localized: "capture watchdog", bundle: .localization)
        case "captured display went offline":
            return String(localized: "captured display went offline", bundle: .localization)
        case "ScreenCaptureKit system stop":
            return String(localized: "ScreenCaptureKit system stop", bundle: .localization)
        case "display became unavailable":
            return String(localized: "display became unavailable", bundle: .localization)
        case "display changed during sleep or session transition":
            return String(localized: "display changed during sleep or session transition", bundle: .localization)
        default:
            let unexpectedPrefix = "unexpected stream stop: "
            if reason.hasPrefix(unexpectedPrefix) {
                let detail = String(reason.dropFirst(unexpectedPrefix.count))
                return String(localized: "unexpected stream stop: \(detail)", bundle: .localization)
            }
            let transitionPrefix = "stream stopped during sleep or session transition: "
            if reason.hasPrefix(transitionPrefix) {
                let detail = String(reason.dropFirst(transitionPrefix.count))
                return String(localized: "stream stopped during sleep or session transition: \(detail)", bundle: .localization)
            }
            return reason
        }
    }

}
