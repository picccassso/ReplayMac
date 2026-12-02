import Foundation
import KeyboardShortcuts

@MainActor
public final class HotkeyManager {
    public var onSaveClip: (() -> Void)?
    public var onTakeScreenshot: (() -> Void)?
    public var onToggleRecording: (() -> Void)?
    public var onSaveLast15Seconds: (() -> Void)?
    public var onSaveLast60Seconds: (() -> Void)?
    public var onSaveLongBuffer: (() -> Void)?
    public var onToggleSessionRecording: (() -> Void)?
    public var onOpenClipLibrary: (() -> Void)?
    public var onToggleMicrophoneMute: (() -> Void)?
    public var onPushToMuteMicrophoneChanged: ((Bool) -> Void)?
    public var onToggleSystemAudioMute: (() -> Void)?
    public var onToggleCameraOverlay: (() -> Void)?
    public var onCopyLastClip: (() -> Void)?
    public var onEditLastClip: (() -> Void)?

    private var isStarted = false

    public init() {}

    // KeyboardShortcuts 3 is main-actor isolated. The manager is owned by
    // AppDelegate, so its last release always happens on the main thread.
    deinit {
        MainActor.assumeIsolated {
            KeyboardShortcuts.removeHandler(for: .saveClip)
            KeyboardShortcuts.removeHandler(for: .takeScreenshot)
            KeyboardShortcuts.removeHandler(for: .toggleRecording)
            KeyboardShortcuts.removeHandler(for: .saveLast15Seconds)
            KeyboardShortcuts.removeHandler(for: .saveLast60Seconds)
            KeyboardShortcuts.removeHandler(for: .saveLongBuffer)
            KeyboardShortcuts.removeHandler(for: .toggleSessionRecording)
            KeyboardShortcuts.removeHandler(for: .openClipLibrary)
            KeyboardShortcuts.removeHandler(for: .toggleMicrophoneMute)
            KeyboardShortcuts.removeHandler(for: .pushToMuteMicrophone)
            KeyboardShortcuts.removeHandler(for: .toggleSystemAudioMute)
            KeyboardShortcuts.removeHandler(for: .toggleCameraOverlay)
            KeyboardShortcuts.removeHandler(for: .copyLastClip)
            KeyboardShortcuts.removeHandler(for: .editLastClip)
        }
    }

    public func start() {
        guard !isStarted else {
            return
        }
        isStarted = true

        KeyboardShortcuts.onKeyUp(for: .saveClip) { [weak self] in
            self?.onSaveClip?()
        }
        KeyboardShortcuts.onKeyUp(for: .takeScreenshot) { [weak self] in
            self?.onTakeScreenshot?()
        }
        KeyboardShortcuts.onKeyUp(for: .toggleRecording) { [weak self] in
            self?.onToggleRecording?()
        }
        KeyboardShortcuts.onKeyUp(for: .saveLast15Seconds) { [weak self] in
            self?.onSaveLast15Seconds?()
        }
        KeyboardShortcuts.onKeyUp(for: .saveLast60Seconds) { [weak self] in
            self?.onSaveLast60Seconds?()
        }
        KeyboardShortcuts.onKeyUp(for: .saveLongBuffer) { [weak self] in
            self?.onSaveLongBuffer?()
        }
        KeyboardShortcuts.onKeyUp(for: .toggleSessionRecording) { [weak self] in
            self?.onToggleSessionRecording?()
        }
        KeyboardShortcuts.onKeyUp(for: .openClipLibrary) { [weak self] in
            self?.onOpenClipLibrary?()
        }
        KeyboardShortcuts.onKeyUp(for: .toggleMicrophoneMute) { [weak self] in
            self?.onToggleMicrophoneMute?()
        }
        KeyboardShortcuts.onKeyDown(for: .pushToMuteMicrophone) { [weak self] in
            self?.onPushToMuteMicrophoneChanged?(true)
        }
        KeyboardShortcuts.onKeyUp(for: .pushToMuteMicrophone) { [weak self] in
            self?.onPushToMuteMicrophoneChanged?(false)
        }
        KeyboardShortcuts.onKeyUp(for: .toggleSystemAudioMute) { [weak self] in
            self?.onToggleSystemAudioMute?()
        }
        KeyboardShortcuts.onKeyUp(for: .toggleCameraOverlay) { [weak self] in
            self?.onToggleCameraOverlay?()
        }
        KeyboardShortcuts.onKeyUp(for: .copyLastClip) { [weak self] in
            self?.onCopyLastClip?()
        }
        KeyboardShortcuts.onKeyUp(for: .editLastClip) { [weak self] in
            self?.onEditLastClip?()
        }
    }
}
