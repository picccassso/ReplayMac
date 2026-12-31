import Foundation
import Localization
import os
import Save
import UI
import Feedback
import CompanionServer

private let sessionRecordingLogger = Logger(subsystem: "com.replaycap", category: "SessionRecording")

@MainActor
extension AppDelegate {
    /// Start→stop session recording: writes continuously until stopped, then
    /// saves one MP4 (screen + system audio + mic per current capture settings).
    func toggleSessionRecording() {
        Task {
            if isSessionRecording {
                await stopSessionRecording(userInitiated: true)
            } else {
                await startSessionRecording(userInitiated: true)
            }
        }
    }

    func startSessionRecording(userInitiated: Bool) async {
        guard !isSessionRecording, !isSessionFinalizeInProgress else {
            return
        }

        guard let outputDirectory = selectedOutputDirectoryOrNotify() else {
            return
        }

        if isSeparateDualSaveMode {
            let title = String(localized: "Session Recording Unavailable", bundle: .localization)
            let body = String(localized: "Session recording is not available while dual display clips are saved as separate files. Switch to a side-by-side save, or use single-display capture.", bundle: .localization)
            NotificationManager.shared.showOperationalNotification(title: title, body: body)
            companionServer.broadcastActionFeedback(kind: .error, title: title, message: body)
            return
        }

        // Reserve room for at least a few minutes so we don't start into a full disk.
        if let diskFailure = diskSpaceFailure(lastSeconds: 5 * 60, streamCount: 1) {
            let message = SavePreflight.notificationMessage(for: diskFailure)
            NotificationManager.shared.showOperationalNotification(title: message.title, body: message.body)
            companionServer.broadcastActionFeedback(kind: .error, title: message.title, message: message.body)
            return
        }

        // Starting capture for a session must not start buffer recording too.
        // When buffer recording is already running the user asked for both, so
        // the buffers are left alone and capture outlives the session.
        if !isCaptureRunning {
            sessionOwnsCapturePipeline = true
            replayBufferGate.setEnabled(false)
            await startCapturePipelineAsync(userInitiated: userInitiated)
            guard isCaptureRunning else {
                sessionOwnsCapturePipeline = false
                replayBufferGate.setEnabled(true)
                return
            }
        }

        await sessionRecorder.configure(
            enabled: true,
            maxDurationSeconds: .infinity,
            outputDirectory: outputDirectory,
            storage: .session
        )
        // The recorder can only open its first segment on a keyframe, and when
        // capture was already running the encoder's next scheduled one can be
        // up to two seconds out. Ask for one now so the session starts on the
        // frame the user pressed the hotkey on.
        videoEncoder.requestKeyframe()

        isSessionRecording = true
        menuBarState.setSessionRecording(true)
        statusItemController.refreshPresentation()

        if userInitiated {
            NotificationManager.shared.showOperationalNotification(
                title: String(localized: "Session Recording Started", bundle: .localization),
                body: String(localized: "Recording until you stop it. Stop from the menu bar or your session hotkey to save the file.", bundle: .localization)
            )
        }
    }

    /// - Parameter releaseCaptureOwnership: pass `false` from capture teardown,
    ///   which is already stopping the pipeline and would otherwise re-enter it.
    @discardableResult
    func stopSessionRecording(
        userInitiated: Bool,
        releaseCaptureOwnership: Bool = true
    ) async -> URL? {
        let savedURL = await performStopSessionRecording(userInitiated: userInitiated)

        // Only tear capture down once the session has genuinely finished. A
        // stop request arriving mid-save returns early and must leave the
        // in-flight export alone.
        if releaseCaptureOwnership,
           sessionOwnsCapturePipeline,
           !isSessionRecording,
           !isSessionFinalizeInProgress {
            await stopCapturePipelineAsync()
        }
        return savedURL
    }

    @discardableResult
    private func performStopSessionRecording(userInitiated: Bool) async -> URL? {
        guard isSessionRecording || isSessionFinalizeInProgress else {
            return nil
        }
        guard !isSessionFinalizeInProgress else {
            return nil
        }

        isSessionFinalizeInProgress = true
        isSessionRecording = false
        menuBarState.setSessionRecording(false)
        statusItemController.refreshPresentation()

        let durationHint = max(menuBarState.sessionElapsedSeconds, 1)
        if let diskFailure = diskSpaceFailure(lastSeconds: durationHint, streamCount: 2) {
            let message = SavePreflight.notificationMessage(for: diskFailure)
            NotificationManager.shared.showOperationalNotification(title: message.title, body: message.body)
            companionServer.broadcastActionFeedback(kind: .error, title: message.title, message: message.body)
            await discardSessionRecording()
            isSessionFinalizeInProgress = false
            statusItemController.refreshPresentation()
            return nil
        }

        if !menuBarState.beginSaving() {
            // Another save is in flight — wait briefly then try again once.
            try? await Task.sleep(for: .milliseconds(400))
            if !menuBarState.beginSaving() {
                await discardSessionRecording()
                isSessionFinalizeInProgress = false
                NotificationManager.shared.showOperationalNotification(
                    title: String(localized: "Couldn’t Save Session", bundle: .localization),
                    body: String(localized: "Another save was already in progress. The session recording was discarded.", bundle: .localization)
                )
                statusItemController.refreshPresentation()
                return nil
            }
        }
        statusItemController.refreshPresentation()

        do {
            guard let outputDirectory = selectedOutputDirectoryOrNotify() else {
                await discardSessionRecording()
                menuBarState.finishSaving(success: false)
                isSessionFinalizeInProgress = false
                statusItemController.refreshPresentation()
                return nil
            }

            let recordedSeconds = await sessionRecorder.recordedDurationSeconds()
            guard recordedSeconds >= SavePreflight.minimumBufferedSeconds else {
                await discardSessionRecording()
                menuBarState.finishSaving(success: false)
                isSessionFinalizeInProgress = false
                statusItemController.refreshPresentation()
                if userInitiated {
                    NotificationManager.shared.showOperationalNotification(
                        title: String(localized: "Session Too Short", bundle: .localization),
                        body: String(localized: "Wait a moment after starting before stopping so there is something to save.", bundle: .localization)
                    )
                }
                return nil
            }

            let gameBinding = resolveClipGameBinding(forDuration: recordedSeconds)
            let savedURL = try await sessionRecorder.saveEntireRecording(
                outputDirectory: outputDirectory,
                mergeAudioTracks: AppSettings.mergeAudioTracks,
                baseName: resolvedClipBaseName(gameName: gameBinding?.gameName)
            )
            await sessionRecorder.configure(
                enabled: false,
                maxDurationSeconds: .infinity,
                outputDirectory: outputDirectory,
                storage: .session
            )

            persistGameBinding(gameBinding, for: [savedURL], in: outputDirectory)
            menuBarState.finishSaving(success: true)
            statusItemController.setLastClip(savedURL)
            mainWindowState.recordSavedClips([savedURL], kind: .session)
            isSessionFinalizeInProgress = false
            statusItemController.refreshPresentation()

            if AppSettings.playAudioCueOnSave {
                AudioCue.playSaveSuccess()
            }
            if AppSettings.showNotificationOnSave || !userInitiated {
                NotificationManager.shared.showClipSavedNotification(
                    fileURL: savedURL,
                    clipDuration: recordedSeconds
                )
            }
            sessionRecordingLogger.info("Session recording saved: \(savedURL.path)")
            return savedURL
        } catch LongBufferRecorderError.longBufferExportAlreadyInProgress {
            await discardSessionRecording()
            menuBarState.finishSaving(success: false)
            isSessionFinalizeInProgress = false
            statusItemController.refreshPresentation()
            NotificationManager.shared.showOperationalNotification(
                title: String(localized: "Session Already Saving", bundle: .localization),
                body: String(localized: "Wait for the current export to finish before stopping another session.", bundle: .localization)
            )
            return nil
        } catch {
            await discardSessionRecording()
            menuBarState.finishSaving(success: false)
            isSessionFinalizeInProgress = false
            statusItemController.refreshPresentation()
            NotificationManager.shared.showSaveFailedNotification(error: error.localizedDescription)
            companionServer.broadcastActionFeedback(
                kind: .error,
                title: String(localized: "Session Save Failed", bundle: .localization),
                message: error.localizedDescription
            )
            sessionRecordingLogger.error("Failed to save session recording: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    func discardSessionRecording() async {
        isSessionRecording = false
        menuBarState.setSessionRecording(false)
        if let outputDirectory = AppSettings.outputDirectoryURL {
            await sessionRecorder.configure(
                enabled: false,
                maxDurationSeconds: .infinity,
                outputDirectory: outputDirectory,
                storage: .session
            )
        } else {
            await sessionRecorder.stop(deleteSegments: true)
        }
    }
}
