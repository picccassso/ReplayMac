import Foundation

/// Tracks the last companion-visible telemetry state so ReplayMac skips sending
/// redundant 1 Hz `telemetry_tick` frames over Wi-Fi once the replay buffer is
/// full and nothing visible on the companion has changed.
public struct CompanionTelemetryFilter: Sendable {
    public struct Context: Sendable, Equatable {
        public let isRecording: Bool
        public let isSessionRecording: Bool
        public let bufferDurationSeconds: Int
        public let longBufferEnabled: Bool
        public let longBufferDurationSeconds: Int

        public init(
            isRecording: Bool,
            isSessionRecording: Bool,
            bufferDurationSeconds: Int,
            longBufferEnabled: Bool,
            longBufferDurationSeconds: Int
        ) {
            self.isRecording = isRecording
            self.isSessionRecording = isSessionRecording
            self.bufferDurationSeconds = bufferDurationSeconds
            self.longBufferEnabled = longBufferEnabled
            self.longBufferDurationSeconds = longBufferDurationSeconds
        }

        public init(snapshot: CompanionStateSnapshot) {
            self.init(
                isRecording: snapshot.isRecording,
                isSessionRecording: snapshot.isSessionRecording,
                bufferDurationSeconds: snapshot.bufferDurationSeconds,
                longBufferEnabled: snapshot.longBufferEnabled,
                longBufferDurationSeconds: snapshot.longBufferDurationSeconds
            )
        }
    }

    private struct DisplayKey: Equatable, Sendable {
        let displayedRecordingSeconds: Int
        let displayedBufferedSeconds: Int
        let isQuickBufferReady: Bool
        let hasMinimumQuickBuffer: Bool
        let displayedExtendedSeconds: Int
        let isExtendedBufferReady: Bool
        let bufferMemoryFormatted: String
    }

    private var lastContext: Context?
    private var lastDisplayKey: DisplayKey?

    public init() {}

    /// Records the latest full snapshot sent to clients so subsequent ticks are
    /// compared against what companions already display.
    public mutating func recordSnapshot(_ snapshot: CompanionStateSnapshot) {
        let context = Context(snapshot: snapshot)
        lastContext = context
        lastDisplayKey = Self.displayKey(
            recordingElapsedSeconds: snapshot.recordingElapsedSeconds,
            extendedBufferElapsedSeconds: snapshot.extendedBufferElapsedSeconds,
            sessionElapsedSeconds: snapshot.sessionElapsedSeconds,
            bufferedSeconds: snapshot.bufferedSeconds,
            bufferMemoryFormatted: snapshot.bufferMemoryFormatted,
            context: context
        )
    }

    /// Clears cached state (e.g. when the server stops).
    public mutating func reset() {
        lastContext = nil
        lastDisplayKey = nil
    }

    /// Returns `true` if `tick` changes anything visible on connected companions
    /// (or if no context has been established yet).
    public mutating func shouldBroadcast(
        _ tick: CompanionTelemetryTick,
        context: Context? = nil
    ) -> Bool {
        guard let effectiveContext = context ?? lastContext else {
            return true
        }
        let nextKey = Self.displayKey(
            recordingElapsedSeconds: tick.recordingElapsedSeconds,
            extendedBufferElapsedSeconds: tick.extendedBufferElapsedSeconds,
            sessionElapsedSeconds: tick.sessionElapsedSeconds,
            bufferedSeconds: tick.bufferedSeconds,
            bufferMemoryFormatted: tick.bufferMemoryFormatted,
            context: effectiveContext
        )
        if effectiveContext == lastContext, nextKey == lastDisplayKey {
            return false
        }
        lastContext = effectiveContext
        lastDisplayKey = nextKey
        return true
    }

    private static func displayKey(
        recordingElapsedSeconds: Double,
        extendedBufferElapsedSeconds: Double,
        sessionElapsedSeconds: Double,
        bufferedSeconds: Double,
        bufferMemoryFormatted: String,
        context: Context
    ) -> DisplayKey {
        let quickCap = max(1, context.bufferDurationSeconds)
        let extendedCap = max(1, context.longBufferDurationSeconds)
        let recordingCap = context.longBufferEnabled ? max(quickCap, extendedCap) : quickCap

        let displayedRecordingSeconds: Int
        if context.isSessionRecording {
            displayedRecordingSeconds = max(0, Int(sessionElapsedSeconds))
        } else if context.isRecording {
            displayedRecordingSeconds = max(0, Int(min(recordingElapsedSeconds, Double(recordingCap))))
        } else {
            displayedRecordingSeconds = 0
        }

        let displayedBufferedSeconds = max(0, Int(min(bufferedSeconds, Double(quickCap))))
        let displayedExtendedSeconds = context.longBufferEnabled
            ? max(0, Int(min(extendedBufferElapsedSeconds, Double(extendedCap))))
            : 0

        return DisplayKey(
            displayedRecordingSeconds: displayedRecordingSeconds,
            displayedBufferedSeconds: displayedBufferedSeconds,
            isQuickBufferReady: bufferedSeconds >= Double(quickCap),
            hasMinimumQuickBuffer: bufferedSeconds >= 1.0,
            displayedExtendedSeconds: displayedExtendedSeconds,
            isExtendedBufferReady: context.longBufferEnabled && extendedBufferElapsedSeconds >= Double(extendedCap),
            bufferMemoryFormatted: bufferMemoryFormatted
        )
    }
}
