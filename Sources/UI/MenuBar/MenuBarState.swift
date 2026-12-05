import Foundation
import SwiftUI

public enum SaveStatus: Equatable {
    case idle
    case saving
    case saved
    case bufferNotRunning
    case failed
}

@MainActor
public final class MenuBarState: ObservableObject {
    @Published public private(set) var isRecording = false
    @Published public private(set) var isSessionRecording = false
    @Published public private(set) var saveStatus: SaveStatus = .idle
    /// High-frequency metrics are kept un-@Published so steady-state 1 Hz ticks
    /// only notify SwiftUI when a displayed value actually changes (see `DisplayKey`).
    public private(set) var recordingElapsedSeconds: TimeInterval = 0
    public private(set) var extendedBufferElapsedSeconds: TimeInterval = 0
    public private(set) var sessionElapsedSeconds: TimeInterval = 0
    public private(set) var bufferedSeconds: TimeInterval = 0
    public private(set) var bufferMemoryBytes: Int = 0
    @Published public private(set) var availableUpdate: AvailableUpdate?
    @Published public private(set) var capturedDisplayName: String?
    @Published public private(set) var isUsingFallbackDisplay = false
    @Published public private(set) var isMicrophoneMuted = false
    @Published public private(set) var isSystemAudioMuted = false
    @Published public private(set) var isCameraOverlayEnabled = false
    public var onSaveStatusChanged: (@MainActor () -> Void)?
    /// Fires when the buffer, session, captured display or mute state shown to the user changes.
    public var onDisplayedStateChanged: (@MainActor () -> Void)?

    private struct DisplayKey: Equatable {
        let displayedRecordingSeconds: Int
        let displayedExtendedSeconds: Int
        let displayedSessionSeconds: Int
        let clampedBufferedSeconds: Int
        let hasMinimumQuickBuffer: Bool
        let isQuickBufferReady: Bool
        let formattedBufferMemory: String
    }

    private var lastPublishedDisplayKey: DisplayKey?
    private var saveStatusResetTask: Task<Void, Never>?
    private var recordingStartedAt: Date?
    private var extendedBufferStartedAt: Date?
    private var sessionStartedAt: Date?

    public init() {
        lastPublishedDisplayKey = makeDisplayKey(
            recordingElapsedSeconds: 0,
            extendedBufferElapsedSeconds: 0,
            sessionElapsedSeconds: 0,
            bufferedSeconds: 0,
            bufferMemoryBytes: 0
        )
    }

    public var isSaveInProgress: Bool {
        saveStatus == .saving
    }

    /// When the static menu bar icon setting is on, the idle badge shows a
    /// plain icon instead of the red recording indicator and timer.
    public var isStaticIconActive: Bool {
        AppSettings.staticMenuBarIcon && saveStatus == .idle
    }

    public var saveStatusString: String {
        switch saveStatus {
        case .idle: return "idle"
        case .saving: return "saving"
        case .saved: return "saved"
        case .bufferNotRunning, .failed: return "failed"
        }
    }

    public func setRecording(_ isRecording: Bool, at date: Date = Date()) {
        if isRecording && !self.isRecording {
            recordingStartedAt = date
            recordingElapsedSeconds = 0
        } else if !isRecording {
            recordingStartedAt = nil
            recordingElapsedSeconds = 0
        }
        if isRecording && saveStatus == .bufferNotRunning {
            saveStatusResetTask?.cancel()
            saveStatus = .idle
            onSaveStatusChanged?()
        }
        guard self.isRecording != isRecording else { return }
        self.isRecording = isRecording
        syncDisplayKey()
        onDisplayedStateChanged?()
    }

    public func updateRecordingElapsed(at date: Date = Date()) {
        let nextRecording = (isRecording ? recordingStartedAt.map { max(0, date.timeIntervalSince($0)) } : nil)
            ?? recordingElapsedSeconds
        let nextExtended = extendedBufferStartedAt.map { max(0, date.timeIntervalSince($0)) }
            ?? extendedBufferElapsedSeconds
        let nextSession = (isSessionRecording ? sessionStartedAt.map { max(0, date.timeIntervalSince($0)) } : nil)
            ?? sessionElapsedSeconds

        applyMetricChanges(
            recordingElapsedSeconds: nextRecording,
            extendedBufferElapsedSeconds: nextExtended,
            sessionElapsedSeconds: nextSession,
            bufferedSeconds: bufferedSeconds,
            bufferMemoryBytes: bufferMemoryBytes
        )
    }

    /// Updates elapsed timers and buffered duration together so a 1 Hz
    /// monitoring tick emits at most one SwiftUI `objectWillChange` while
    /// filling and zero once the displayed values reach steady state.
    public func updateMonitoringMetrics(bufferedSeconds: TimeInterval, at date: Date = Date()) {
        let nextRecording = (isRecording ? recordingStartedAt.map { max(0, date.timeIntervalSince($0)) } : nil)
            ?? recordingElapsedSeconds
        let nextExtended = extendedBufferStartedAt.map { max(0, date.timeIntervalSince($0)) }
            ?? extendedBufferElapsedSeconds
        let nextSession = (isSessionRecording ? sessionStartedAt.map { max(0, date.timeIntervalSince($0)) } : nil)
            ?? sessionElapsedSeconds

        applyMetricChanges(
            recordingElapsedSeconds: nextRecording,
            extendedBufferElapsedSeconds: nextExtended,
            sessionElapsedSeconds: nextSession,
            bufferedSeconds: max(0, bufferedSeconds),
            bufferMemoryBytes: bufferMemoryBytes
        )
    }

    public func setExtendedBufferRecording(_ isRecording: Bool, at date: Date = Date()) {
        let nextExtended: TimeInterval
        if isRecording && extendedBufferStartedAt == nil {
            extendedBufferStartedAt = date
            nextExtended = 0
        } else if !isRecording {
            extendedBufferStartedAt = nil
            nextExtended = 0
        } else {
            return
        }
        applyMetricChanges(
            recordingElapsedSeconds: recordingElapsedSeconds,
            extendedBufferElapsedSeconds: nextExtended,
            sessionElapsedSeconds: sessionElapsedSeconds,
            bufferedSeconds: bufferedSeconds,
            bufferMemoryBytes: bufferMemoryBytes
        )
    }

    public func setSessionRecording(_ isRecording: Bool, at date: Date = Date()) {
        if isRecording && !isSessionRecording {
            sessionStartedAt = date
            sessionElapsedSeconds = 0
        } else if !isRecording {
            sessionStartedAt = nil
            sessionElapsedSeconds = 0
        }
        guard isSessionRecording != isRecording else { return }
        isSessionRecording = isRecording
        syncDisplayKey()
        onDisplayedStateChanged?()
    }

    public func setBufferedSeconds(_ bufferedSeconds: TimeInterval) {
        applyMetricChanges(
            recordingElapsedSeconds: recordingElapsedSeconds,
            extendedBufferElapsedSeconds: extendedBufferElapsedSeconds,
            sessionElapsedSeconds: sessionElapsedSeconds,
            bufferedSeconds: max(0, bufferedSeconds),
            bufferMemoryBytes: bufferMemoryBytes
        )
    }

    public func setBufferMemoryBytes(_ bytes: Int) {
        applyMetricChanges(
            recordingElapsedSeconds: recordingElapsedSeconds,
            extendedBufferElapsedSeconds: extendedBufferElapsedSeconds,
            sessionElapsedSeconds: sessionElapsedSeconds,
            bufferedSeconds: bufferedSeconds,
            bufferMemoryBytes: max(0, bytes)
        )
    }

    private func applyMetricChanges(
        recordingElapsedSeconds nextRecording: TimeInterval,
        extendedBufferElapsedSeconds nextExtended: TimeInterval,
        sessionElapsedSeconds nextSession: TimeInterval,
        bufferedSeconds nextBuffered: TimeInterval,
        bufferMemoryBytes nextMemoryBytes: Int
    ) {
        let nextKey = makeDisplayKey(
            recordingElapsedSeconds: nextRecording,
            extendedBufferElapsedSeconds: nextExtended,
            sessionElapsedSeconds: nextSession,
            bufferedSeconds: nextBuffered,
            bufferMemoryBytes: nextMemoryBytes
        )
        if nextKey != lastPublishedDisplayKey {
            objectWillChange.send()
            lastPublishedDisplayKey = nextKey
        }
        self.recordingElapsedSeconds = nextRecording
        self.extendedBufferElapsedSeconds = nextExtended
        self.sessionElapsedSeconds = nextSession
        self.bufferedSeconds = nextBuffered
        self.bufferMemoryBytes = nextMemoryBytes
    }

    private func syncDisplayKey() {
        lastPublishedDisplayKey = makeDisplayKey(
            recordingElapsedSeconds: recordingElapsedSeconds,
            extendedBufferElapsedSeconds: extendedBufferElapsedSeconds,
            sessionElapsedSeconds: sessionElapsedSeconds,
            bufferedSeconds: bufferedSeconds,
            bufferMemoryBytes: bufferMemoryBytes
        )
    }

    private func makeDisplayKey(
        recordingElapsedSeconds: TimeInterval,
        extendedBufferElapsedSeconds: TimeInterval,
        sessionElapsedSeconds: TimeInterval,
        bufferedSeconds: TimeInterval,
        bufferMemoryBytes: Int
    ) -> DisplayKey {
        let quickCap = TimeInterval(max(1, AppSettings.bufferDurationSeconds))
        let longEnabled = AppSettings.longBufferEnabled
        let longCap = TimeInterval(max(1, AppSettings.longBufferDurationSeconds))
        let recordingCap = longEnabled ? max(quickCap, longCap) : quickCap

        let displayedRec: Int
        if isSessionRecording {
            displayedRec = max(0, Int(sessionElapsedSeconds.rounded(.down)))
        } else {
            displayedRec = max(0, Int(min(recordingElapsedSeconds, recordingCap).rounded(.down)))
        }
        let displayedExt = longEnabled
            ? max(0, Int(min(extendedBufferElapsedSeconds, longCap).rounded(.down)))
            : 0
        let displayedSess = isSessionRecording
            ? max(0, Int(sessionElapsedSeconds.rounded(.down)))
            : 0
        let clampedBuf = max(0, Int(min(bufferedSeconds, quickCap).rounded(.down)))
        let formattedMemory = ByteCountFormatter.string(fromByteCount: Int64(bufferMemoryBytes), countStyle: .file)

        return DisplayKey(
            displayedRecordingSeconds: displayedRec,
            displayedExtendedSeconds: displayedExt,
            displayedSessionSeconds: displayedSess,
            clampedBufferedSeconds: clampedBuf,
            hasMinimumQuickBuffer: bufferedSeconds >= 1.0,
            isQuickBufferReady: bufferedSeconds >= quickCap,
            formattedBufferMemory: formattedMemory
        )
    }

    public func setAvailableUpdate(_ update: AvailableUpdate?) {
        availableUpdate = update
    }

    public func setCapturedDisplay(name: String?, isFallback: Bool = false) {
        guard capturedDisplayName != name || isUsingFallbackDisplay != isFallback else { return }
        capturedDisplayName = name
        isUsingFallbackDisplay = isFallback
        onDisplayedStateChanged?()
    }

    public func setAudioMuteState(isMicrophoneMuted: Bool, isSystemAudioMuted: Bool) {
        guard self.isMicrophoneMuted != isMicrophoneMuted || self.isSystemAudioMuted != isSystemAudioMuted else { return }
        self.isMicrophoneMuted = isMicrophoneMuted
        self.isSystemAudioMuted = isSystemAudioMuted
        onDisplayedStateChanged?()
    }

    public func setCameraOverlayEnabled(_ enabled: Bool) {
        guard isCameraOverlayEnabled != enabled else { return }
        isCameraOverlayEnabled = enabled
        onDisplayedStateChanged?()
    }

    @discardableResult
    public func beginSaving() -> Bool {
        guard saveStatus != .saving else {
            return false
        }

        saveStatusResetTask?.cancel()
        saveStatus = .saving
        onSaveStatusChanged?()
        return true
    }

    public func finishSaving(success: Bool) {
        saveStatusResetTask?.cancel()
        saveStatus = success ? .saved : .failed
        onSaveStatusChanged?()

        saveStatusResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.saveStatus = .idle
            self?.onSaveStatusChanged?()
        }
    }

    public func showBufferNotRunningBriefly() {
        saveStatusResetTask?.cancel()
        saveStatus = .bufferNotRunning
        onSaveStatusChanged?()

        saveStatusResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.saveStatus = .idle
            self?.onSaveStatusChanged?()
        }
    }

    public func showSaveFailedBriefly() {
        saveStatusResetTask?.cancel()
        saveStatus = .failed
        onSaveStatusChanged?()

        saveStatusResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.saveStatus = .idle
            self?.onSaveStatusChanged?()
        }
    }

    public var formattedBufferMemory: String {
        ByteCountFormatter.string(fromByteCount: Int64(bufferMemoryBytes), countStyle: .file)
    }

    /// Recording time shown to the user, capped at the largest configured
    /// replay window — elapsed time beyond what can still be saved isn't
    /// actionable. Session recording shows uncapped elapsed time instead.
    public var displayedRecordingSeconds: TimeInterval {
        if isSessionRecording {
            return sessionElapsedSeconds
        }
        let quickCap = TimeInterval(AppSettings.bufferDurationSeconds)
        let cap = AppSettings.longBufferEnabled
            ? max(quickCap, TimeInterval(AppSettings.longBufferDurationSeconds))
            : quickCap
        return min(recordingElapsedSeconds, cap)
    }

    public var formattedRecordingDuration: String {
        Self.formattedDuration(displayedRecordingSeconds)
    }

    public var formattedExtendedBufferDuration: String {
        Self.formattedDuration(extendedBufferElapsedSeconds)
    }

    public var formattedSessionDuration: String {
        Self.formattedDuration(sessionElapsedSeconds)
    }

    public static func formattedDuration(_ seconds: TimeInterval) -> String {
        let totalSeconds = max(0, Int(seconds.rounded(.down)))
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let secs = totalSeconds % 60
        if hours > 0 {
            return String(format: "%02d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }
}
