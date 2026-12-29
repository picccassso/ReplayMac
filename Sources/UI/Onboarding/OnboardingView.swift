import Branding
import SwiftUI
import AppKit
import Defaults
import Hotkeys
import KeyboardShortcuts
import Localization
import Save
import ServiceManagement

/// First-run setup assistant. Walks through the settings a new user should
/// see before the first recording — where clips are saved, buffer length,
/// audio sources, and hotkeys — writing straight to the shared Defaults keys
/// so Settings reflects every choice afterwards.
public struct OnboardingView: View {
    private enum Step: Int, CaseIterable {
        case welcome
        case experience
        case storage
        case screenshots
        case capture
        case hotkeys
        case finish
    }

    @Default(.bufferDurationSeconds) var bufferDurationSeconds
    @Default(.outputDirectoryPath) var outputDirectoryPath
    @Default(.screenshotDirectoryPath) var screenshotDirectoryPath
    @Default(.captureSystemAudio) var captureSystemAudio
    @Default(.captureMicrophone) var captureMicrophone
    @Default(.launchAtLogin) var launchAtLogin
    @Default(.autoStartRecordingOnLaunch) var autoStartRecordingOnLaunch
    @Default(.showNotificationOnSave) var showNotificationOnSave

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step: Step = .welcome
    @State private var launchAtLoginError: String?
    @State private var hasSelectedOutputDirectory = false
    @State private var isPresentingCustomiser = false

    private let onFinish: () -> Void

    public init(onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
    }

    public var body: some View {
        VStack(spacing: 0) {
            stepContent
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.horizontal, 40)
                .padding(.top, 36)

            footer
        }
        .frame(width: 580, height: 560)
        .background(AppTheme.backgroundPrimary)
        .themedWindowRoot()
        .onChange(of: launchAtLogin) { _, newValue in
            applyLaunchAtLogin(newValue)
        }
    }

    // MARK: - Steps

    @ViewBuilder
    private var stepContent: some View {
        switch step {
        case .welcome:
            welcomeStep
        case .experience:
            experienceStep
        case .storage:
            storageStep
        case .screenshots:
            screenshotsStep
        case .capture:
            captureStep
        case .hotkeys:
            hotkeysStep
        case .finish:
            finishStep
        }
    }

    private var welcomeStep: some View {
        VStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)

            Text("Welcome to \(AppBranding.name)", bundle: .localization)
                .font(.system(size: 26, weight: .bold, design: .rounded))

            Text("Never miss a moment. \(AppBranding.name) keeps a rolling recording of your screen so the highlight is always ready to save — after it happens.", bundle: .localization)
                .multilineTextAlignment(.center)
                .foregroundStyle(AppTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 14) {
                featureRow(
                    icon: "record.circle",
                    title: String(localized: "Always-on replay buffer", bundle: .localization),
                    detail: String(localized: "The last few minutes of your screen are held in memory, never written to disk until you ask.", bundle: .localization)
                )
                featureRow(
                    icon: "keyboard",
                    title: String(localized: "Save with a hotkey", bundle: .localization),
                    detail: String(localized: "Press your hotkey and the moment is saved as an MP4 clip.", bundle: .localization)
                )
                featureRow(
                    icon: "film.stack",
                    title: String(localized: "Clip library", bundle: .localization),
                    detail: String(localized: "Browse, preview, and export everything you've saved.", bundle: .localization)
                )
            }
            .padding(.top, 8)
        }
    }

    private var experienceStep: some View {
        stepLayout(
            icon: "slider.horizontal.2.square",
            title: String(localized: "Choose your experience", bundle: .localization),
            subtitle: String(localized: "Balanced gives you the essentials out of the box, or pick Simple or Full. You can change or customise this any time.", bundle: .localization)
        ) {
            ExperiencePresetCardsView(isPresentingCustomiser: $isPresentingCustomiser, showsHeader: false)
                .sheet(isPresented: $isPresentingCustomiser) {
                    FeatureCustomiserSheet()
                }
        }
    }

    private var storageStep: some View {
        stepLayout(
            icon: "folder",
            title: String(localized: "Where clips are saved", bundle: .localization),
            subtitle: String(localized: "Saved clips are regular MP4 files you can open in Finder any time.", bundle: .localization)
        ) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(storageLocationTitle)
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)

                    HStack(spacing: 10) {
                        Image(systemName: "folder.fill")
                            .foregroundStyle(AppTheme.accent)
                        Text(storageLocationDisplayPath)
                            .font(.system(.body, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(outputDirectoryPath.isEmpty ? String(localized: "No folder selected", bundle: .localization) : outputDirectoryPath)
                        Spacer()
                    }
                }
                .padding(12)
                .background(AppTheme.backgroundSecondary)
                .clipShape(RoundedRectangle(cornerRadius: AppTheme.cornerRadiusSmall, style: .continuous))

                Button(String(localized: "Choose Folder…", bundle: .localization)) {
                    if let path = OutputDirectoryAccess.promptUserToChoose() {
                        outputDirectoryPath = path
                        hasSelectedOutputDirectory = true
                    }
                }
                .buttonStyle(AccentButtonStyle())

                Text(
                    hasSelectedOutputDirectory
                        ? String(localized: "\(AppBranding.name) will save clips in this folder. Nothing is uploaded anywhere.", bundle: .localization)
                        : String(localized: "No folder selected. Choose a user-accessible folder before continuing.", bundle: .localization)
                )
                    .font(.caption)
                    .foregroundStyle(hasSelectedOutputDirectory ? AppTheme.textSecondary : .orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var storageLocationTitle: String {
        if hasSelectedOutputDirectory {
            return String(localized: "Selected folder", bundle: .localization)
        }
        return AppBranding.requiresExplicitOutputDirectorySelection
            ? String(localized: "No folder selected", bundle: .localization)
            : String(localized: "Suggested location", bundle: .localization)
    }

    private var storageLocationDisplayPath: String {
        guard !outputDirectoryPath.isEmpty else {
            return String(localized: "Choose a folder to continue", bundle: .localization)
        }
        return UserHome.abbreviateForDisplay(outputDirectoryPath)
    }

    private var screenshotsStep: some View {
        let hasSelectedScreenshotsFolder = !screenshotDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return stepLayout(
            icon: "camera.viewfinder",
            title: String(localized: "Where screenshots are saved", bundle: .localization),
            subtitle: String(localized: "Take instant PNG screenshots of your current screen with a hotkey. This is optional — you can say no if you only want video clips.", bundle: .localization)
        ) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(
                        hasSelectedScreenshotsFolder
                            ? String(localized: "Selected folder", bundle: .localization)
                            : String(localized: "No folder selected", bundle: .localization)
                    )
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)

                    HStack(spacing: 10) {
                        Image(systemName: "folder.fill")
                            .foregroundStyle(hasSelectedScreenshotsFolder ? AppTheme.accent : AppTheme.textSecondary)
                        Text(
                            hasSelectedScreenshotsFolder
                                ? UserHome.abbreviateForDisplay(screenshotDirectoryPath)
                                : String(localized: "None selected (optional)", bundle: .localization)
                        )
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(hasSelectedScreenshotsFolder ? AppTheme.textPrimary : AppTheme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(hasSelectedScreenshotsFolder ? screenshotDirectoryPath : String(localized: "No folder selected", bundle: .localization))
                        Spacer()
                    }
                }
                .padding(12)
                .background(AppTheme.backgroundSecondary)
                .clipShape(RoundedRectangle(cornerRadius: AppTheme.cornerRadiusSmall, style: .continuous))

                HStack(spacing: 10) {
                    Button(String(localized: "Choose Folder…", bundle: .localization)) {
                        if let path = ScreenshotDirectoryAccess.promptUserToChoose() {
                            screenshotDirectoryPath = path
                        }
                    }
                    .buttonStyle(AccentButtonStyle())

                    if hasSelectedScreenshotsFolder {
                        Button(String(localized: "Clear", bundle: .localization)) {
                            Defaults[.screenshotDirectoryBookmark] = nil
                            Defaults.reset(.screenshotDirectoryPath)
                            screenshotDirectoryPath = ""
                        }
                        .buttonStyle(.link)
                        .font(.callout)
                    }
                }

                Text(
                    hasSelectedScreenshotsFolder
                        ? String(localized: "\(AppBranding.name) will save screenshots in this folder. Nothing is uploaded anywhere.", bundle: .localization)
                        : String(localized: "You can click No Thanks to skip screenshots for now. If you try to take a screenshot later without a folder selected, \(AppBranding.name) will warn you to pick one.", bundle: .localization)
                )
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var captureStep: some View {
        stepLayout(
            icon: "video",
            title: String(localized: "Recording", bundle: .localization),
            subtitle: String(localized: "How much of the past to keep, and what to record alongside the screen.", bundle: .localization)
        ) {
            VStack(alignment: .leading, spacing: 18) {
                Stepper(value: $bufferDurationSeconds, in: 15...300, step: 5) {
                    HStack(spacing: 6) {
                        Image(systemName: "timer")
                            .foregroundStyle(AppTheme.accent)
                        Text("Replay buffer: last \(bufferDurationSeconds) seconds", bundle: .localization)
                    }
                }
                ReplayBufferMemoryHint()

                Divider()

                Toggle(isOn: $captureSystemAudio) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Record system audio", bundle: .localization)
                        Text("Game and app sound is included in clips.", bundle: .localization)
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }

                Toggle(isOn: $captureMicrophone) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Record microphone", bundle: .localization)
                        Text("macOS will ask for microphone access when recording starts.", bundle: .localization)
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }

                Text("Video quality, frame rate, and dual-display capture live in Settings → Video.", bundle: .localization)
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            .longReplayTip()
        }
    }

    private var hotkeysStep: some View {
        stepLayout(
            icon: "keyboard",
            title: String(localized: "Hotkeys", bundle: .localization),
            subtitle: String(localized: "These work system-wide, even while you're in a full-screen game.", bundle: .localization)
        ) {
            VStack(alignment: .leading, spacing: 14) {
                KeyboardShortcuts.Recorder(String(localized: "Save clip", bundle: .localization), name: .saveClip)
                KeyboardShortcuts.Recorder(String(localized: "Take screenshot", bundle: .localization), name: .takeScreenshot)
                KeyboardShortcuts.Recorder(String(localized: "Start/stop replay buffer", bundle: .localization), name: .toggleRecording)

                Text("The replay buffer keeps your most recent footage ready, and Save clip writes it to a file. Stopping the buffer discards anything you haven't saved.", bundle: .localization)
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Quick presets (save last 15 or 60 seconds, extended replay, session recording, open library) can be assigned in Settings → Hotkeys.", bundle: .localization)
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var finishStep: some View {
        stepLayout(
            icon: "checkmark.circle",
            title: String(localized: "You're all set", bundle: .localization),
            subtitle: String(localized: "A couple of startup preferences, then \(AppBranding.name) gets out of your way in the menu bar.", bundle: .localization)
        ) {
            VStack(alignment: .leading, spacing: 18) {
                Toggle(String(localized: "Launch \(AppBranding.name) at login", bundle: .localization), isOn: $launchAtLogin)
                Toggle(String(localized: "Start recording automatically on launch", bundle: .localization), isOn: $autoStartRecordingOnLaunch)
                Toggle(String(localized: "Show a notification when a clip is saved", bundle: .localization), isOn: $showNotificationOnSave)

                if let launchAtLoginError {
                    Label(launchAtLoginError, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                Divider()

                Label {
                    Text("macOS will ask for Screen Recording permission the first time recording starts. Everything here can be changed later in Settings.", bundle: .localization)
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "lock.shield")
                        .foregroundStyle(AppTheme.accent)
                }
            }
        }
    }

    // MARK: - Chrome

    private var footer: some View {
        HStack {
            Button(String(localized: "Back", bundle: .localization)) {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) {
                    step = Step(rawValue: step.rawValue - 1) ?? .welcome
                }
            }
            .opacity(step == .welcome ? 0 : 1)
            .disabled(step == .welcome)

            Spacer()

            HStack(spacing: 6) {
                ForEach(Step.allCases, id: \.rawValue) { candidate in
                    Circle()
                        .fill(candidate == step ? AppTheme.accent : AppTheme.textSecondary.opacity(0.3))
                        .frame(width: 7, height: 7)
                }
            }

            Spacer()

            Button(primaryFooterTitle) {
                if step == .screenshots {
                    Defaults[.didPromptForScreenshotDirectory] = true
                }
                if step == .finish {
                    onFinish()
                } else {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) {
                        step = Step(rawValue: step.rawValue + 1) ?? .finish
                    }
                }
            }
            .buttonStyle(AccentButtonStyle())
            .keyboardShortcut(.defaultAction)
            .disabled(step == .storage && !hasSelectedOutputDirectory)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
        .background(AppTheme.backgroundSecondary)
    }

    private var primaryFooterTitle: String {
        switch step {
        case .finish:
            return String(localized: "Get Started", bundle: .localization)
        case .screenshots:
            return screenshotDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? String(localized: "No Thanks", bundle: .localization)
                : String(localized: "Continue", bundle: .localization)
        default:
            return String(localized: "Continue", bundle: .localization)
        }
    }

    private func stepLayout(
        icon: String,
        title: String,
        subtitle: String,
        @ViewBuilder content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(AppTheme.accent)
                Text(title)
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                Text(subtitle)
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            content()
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func featureRow(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(AppTheme.accent)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .fontWeight(.semibold)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func applyLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = String(localized: "Launch at login update failed: \(error.localizedDescription)", bundle: .localization)
            launchAtLogin.toggle()
        }
    }
}
