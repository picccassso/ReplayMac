import SwiftUI
import Hotkeys
import KeyboardShortcuts
import Localization

extension SettingsView {
    var hotkeysTab: some View {
        Form {
            Section {
                KeyboardShortcuts.Recorder(String(localized: "Save clip", bundle: .localization), name: .saveClip)
                KeyboardShortcuts.Recorder(String(localized: "Take screenshot", bundle: .localization), name: .takeScreenshot)
                KeyboardShortcuts.Recorder(String(localized: "Start/stop replay buffer", bundle: .localization), name: .toggleRecording)
                Label(
                    AppSettings.isFeatureEnabled(.sessionRecording)
                        ? String(localized: "The replay buffer keeps your most recent footage ready, and Save clip writes it to a file. Stopping the buffer discards anything you haven't saved. To record from start to stop instead, use session recording below.", bundle: .localization)
                        : String(localized: "The replay buffer keeps your most recent footage ready, and Save clip writes it to a file. Stopping the buffer discards anything you haven't saved.", bundle: .localization),
                    systemImage: "info.circle"
                )
                .foregroundStyle(AppTheme.textSecondary)
                .font(.system(size: 12, design: .rounded))
            } header: {
                Text("Primary", bundle: .localization)
            }

            if AppSettings.isFeatureEnabled(.quickSaveAndThumbnail) || AppSettings.isFeatureEnabled(.extendedReplay) {
                Section {
                    if AppSettings.isFeatureEnabled(.quickSaveAndThumbnail) {
                        KeyboardShortcuts.Recorder(String(localized: "Save last 15 seconds", bundle: .localization), name: .saveLast15Seconds)
                        KeyboardShortcuts.Recorder(String(localized: "Save last 60 seconds", bundle: .localization), name: .saveLast60Seconds)
                    }
                    if AppSettings.isFeatureEnabled(.extendedReplay) {
                        KeyboardShortcuts.Recorder(String(localized: "Save extended replay", bundle: .localization), name: .saveLongBuffer)
                        Label(
                            String(localized: "Save extended replay saves the last 5, 10, or 30 minutes from a separate, longer buffer kept on disk. Turn on Extended replay buffer in Settings → Video.", bundle: .localization),
                            systemImage: "info.circle"
                        )
                        .foregroundStyle(AppTheme.textSecondary)
                        .font(.system(size: 12, design: .rounded))
                    }
                } header: {
                    Text("Quick Presets", bundle: .localization)
                }
            }

            if AppSettings.isFeatureEnabled(.sessionRecording) {
                Section {
                    KeyboardShortcuts.Recorder(String(localized: "Start/stop session recording", bundle: .localization), name: .toggleSessionRecording)
                    Label(
                        String(localized: "Records until you stop, then saves one file with screen, system audio, and mic. Separate from the instant-replay buffer.", bundle: .localization),
                        systemImage: "info.circle"
                    )
                    .foregroundStyle(AppTheme.textSecondary)
                    .font(.system(size: 12, design: .rounded))
                } header: {
                    Text("Session Recording", bundle: .localization)
                }
            }

            if AppSettings.isFeatureEnabled(.audioMixing) {
                Section {
                    KeyboardShortcuts.Recorder(String(localized: "Mute/unmute microphone", bundle: .localization), name: .toggleMicrophoneMute)
                    KeyboardShortcuts.Recorder(String(localized: "Push-to-mute microphone (hold)", bundle: .localization), name: .pushToMuteMicrophone)
                    KeyboardShortcuts.Recorder(String(localized: "Mute/unmute system audio", bundle: .localization), name: .toggleSystemAudioMute)
                    Label(
                        String(localized: "Silences audio live without restarting capture or clearing the replay buffer.", bundle: .localization),
                        systemImage: "info.circle"
                    )
                    .foregroundStyle(AppTheme.textSecondary)
                    .font(.system(size: 12, design: .rounded))
                } header: {
                    Text("Audio", bundle: .localization)
                }
            }

            if AppSettings.isFeatureEnabled(.cameraOverlay) {
                Section {
                    KeyboardShortcuts.Recorder(String(localized: "Show/hide camera overlay", bundle: .localization), name: .toggleCameraOverlay)
                    Label(
                        String(localized: "Adds or removes your camera from recordings. Choose the camera, position, and size in Settings → Video.", bundle: .localization),
                        systemImage: "info.circle"
                    )
                    .foregroundStyle(AppTheme.textSecondary)
                    .font(.system(size: 12, design: .rounded))
                } header: {
                    Text("Camera", bundle: .localization)
                }
            }

            Section {
                KeyboardShortcuts.Recorder(String(localized: "Copy last saved clip", bundle: .localization), name: .copyLastClip)
                KeyboardShortcuts.Recorder(String(localized: "Show or hide clip library", bundle: .localization), name: .openClipLibrary)
                if AppSettings.isFeatureEnabled(.quickSaveAndThumbnail) {
                    KeyboardShortcuts.Recorder(String(localized: "Edit last clip", bundle: .localization), name: .editLastClip)
                    Label(
                        String(localized: "Edit last clip shows a thumbnail of your most recent clip with Trim, Copy, and Show in Finder. It won't take focus from your game. To show it after every replay save, turn it on in Settings → General.", bundle: .localization),
                        systemImage: "info.circle"
                    )
                    .foregroundStyle(AppTheme.textSecondary)
                    .font(.system(size: 12, design: .rounded))
                }
            } header: {
                Text("Library", bundle: .localization)
            }
        }
        .formStyle(.grouped)
    }
}
