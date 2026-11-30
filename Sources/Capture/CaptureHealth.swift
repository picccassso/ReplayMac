import CoreGraphics
import Foundation

public enum CaptureHealth {
    /// True when a newly started stream has not delivered even a single video
    /// callback within `timeout`.
    ///
    /// ScreenCaptureKit is damage-driven: once a stream has delivered its
    /// initial frame(s), macOS stops invoking the `.screen` callback whenever
    /// the captured display is visually still (while keeping the stream alive
    /// and continuing to deliver audio). Treating an aging `lastVideoSampleDate`
    /// as a stall therefore tears down healthy recordings on static displays.
    ///
    /// Mid-session terminations (system stop, permission revocation, display
    /// disconnect, daemon crash) are handled by `SCStreamDelegate`, display
    /// reconfiguration observers, and workspace sleep/session observers; this
    /// watchdog exists specifically to catch streams that start silently wedged
    /// (for example immediately after wake) and never deliver a first frame.
    public static func isVideoStalled(
        isCaptureRunning: Bool,
        isSessionActive: Bool,
        monitoringStartedAt: Date,
        lastVideoSampleDate: Date?,
        now: Date,
        expectsInitialVideoFrames: Bool = true,
        timeout: TimeInterval = 15
    ) -> Bool {
        guard isCaptureRunning, isSessionActive, expectsInitialVideoFrames, timeout > 0 else {
            return false
        }
        guard lastVideoSampleDate == nil else {
            return false
        }

        return now.timeIntervalSince(monitoringStartedAt) >= timeout
    }

    /// True when the captured display has vanished from the online display list.
    ///
    /// Complements `didChangeScreenParametersNotification` and
    /// `SCStreamDelegate.stream(_:didStopWithError:)` as a zero-false-positive
    /// mid-session liveness check that never misfires on a static screen.
    public static func isCapturedDisplayOffline(
        isCaptureRunning: Bool,
        isSessionActive: Bool,
        capturedDisplayID: CGDirectDisplayID?,
        onlineDisplayIDs: [CGDirectDisplayID]
    ) -> Bool {
        guard isCaptureRunning, isSessionActive,
              let capturedDisplayID,
              !onlineDisplayIDs.isEmpty else {
            return false
        }
        return !onlineDisplayIDs.contains(capturedDisplayID)
    }

    /// True when a capture-side audio track has gone quiet for `timeout`.
    ///
    /// ScreenCaptureKit keeps delivering buffers while a stream is up, silence
    /// included, so a genuinely idle machine still ticks this over. A gap means
    /// the audio tap itself has stalled — which is what an output-device change
    /// mid-call produces, and which the stream-stopped delegate never reports
    /// because the video half of the stream carries on.
    ///
    /// The timeout is deliberately long: this only ever raises a warning, since
    /// tearing the pipeline down mid-recording on a false positive would cost
    /// the user more than the stall does.
    public static func isAudioStalled(
        isCaptureRunning: Bool,
        isCapturingAudio: Bool,
        isSessionActive: Bool,
        monitoringStartedAt: Date,
        lastAudioSampleDate: Date?,
        now: Date,
        timeout: TimeInterval = 30
    ) -> Bool {
        guard isCaptureRunning, isCapturingAudio, isSessionActive, timeout > 0 else {
            return false
        }

        let referenceDate = lastAudioSampleDate ?? monitoringStartedAt
        return now.timeIntervalSince(referenceDate) >= timeout
    }
}

public enum CaptureRecoveryPolicy {
    public static let maximumAttempts = 5

    public static func shouldScheduleRecovery(
        automaticResumeEnabled: Bool,
        shouldResume: Bool,
        isSessionActive: Bool,
        areScreensAwake: Bool,
        isPreparingRecovery: Bool,
        hasScheduledRecovery: Bool
    ) -> Bool {
        automaticResumeEnabled
            && shouldResume
            && isSessionActive
            && areScreensAwake
            && !isPreparingRecovery
            && !hasScheduledRecovery
    }

    public static func shouldRecoverUnexpectedStreamStop(
        automaticResumeEnabled: Bool,
        captureWasRunning: Bool
    ) -> Bool {
        automaticResumeEnabled && captureWasRunning
    }

    public static func shouldPreserveTransitionStop(
        automaticResumeEnabled: Bool,
        shouldResume: Bool,
        isSessionActive: Bool,
        areScreensAwake: Bool,
        isPreparingRecovery: Bool
    ) -> Bool {
        automaticResumeEnabled && shouldResume
            && (isPreparingRecovery || !isSessionActive || !areScreensAwake)
    }

    public static func retryDelay(completedAttempts: Int) -> TimeInterval {
        let attempt = max(0, completedAttempts)
        return min(2 * pow(2, Double(attempt)), 10)
    }

    /// True when a recovered capture session stayed running through its settle
    /// window and proved video delivery for this attempt.
    ///
    /// ScreenCaptureKit only emits `.screen` callbacks when display pixels
    /// change, so a static desktop after wake may deliver only its initial
    /// frame(s) right as the stream starts and then remain silent for the
    /// entire settle window. Requiring a frame since `restartStartedAt`
    /// (rather than within the last few seconds) validates liveness without
    /// falsely failing recovery on a still screen.
    public static func isStableRestart(
        isCaptureRunning: Bool,
        restartStartedAt: Date,
        lastVideoSampleDate: Date?,
        expectsInitialVideoFrames: Bool = true
    ) -> Bool {
        guard isCaptureRunning else {
            return false
        }
        guard expectsInitialVideoFrames else {
            return true
        }
        guard let lastVideoSampleDate else {
            return false
        }
        return lastVideoSampleDate >= restartStartedAt
    }
}
