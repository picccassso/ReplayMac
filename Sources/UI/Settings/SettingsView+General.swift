import SwiftUI
import AppKit
import Branding
import Defaults
import Localization
import ServiceManagement
import Save

extension SettingsView {
    var generalTab: some View {
        Form {
            Section {
                LabeledContent(String(localized: "App Experience", bundle: .localization)) {
                    HStack(spacing: 10) {
                        Text("\(ExperiencePreset.resolve(from: enabledFeatureModules).title) Mode", bundle: .localization)
                            .foregroundStyle(AppTheme.textSecondary)
                        Button(String(localized: "Customise…", bundle: .localization)) {
                            isPresentingCustomiser = true
                        }
                    }
                }
            }

            Section {
                Stepper(value: $bufferDurationSeconds, in: 15...300, step: 5) {
                    Text("Buffer duration: \(bufferDurationSeconds) seconds", bundle: .localization)
                }
                ReplayBufferMemoryHint {
                    selectedTab = .video
                }
            } header: {
                Text("Replay", bundle: .localization)
            }

            Section {
                LabeledContent(String(localized: "Output directory", bundle: .localization)) {
                    HStack(spacing: 10) {
                        Text(
                            outputDirectoryPath.isEmpty
                                ? String(localized: "No folder selected", bundle: .localization)
                                : UserHome.abbreviateForDisplay(outputDirectoryPath)
                        )
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(AppTheme.textSecondary)
                            .help(outputDirectoryPath.isEmpty ? String(localized: "No folder selected", bundle: .localization) : outputDirectoryPath)
                        Button(String(localized: "Choose…", bundle: .localization)) {
                            chooseOutputDirectory()
                        }
                    }
                }
                LabeledContent(String(localized: "Screenshots folder", bundle: .localization)) {
                    HStack(spacing: 10) {
                        Text(
                            screenshotDirectoryPath.isEmpty
                                ? String(localized: "No folder selected", bundle: .localization)
                                : UserHome.abbreviateForDisplay(screenshotDirectoryPath)
                        )
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(AppTheme.textSecondary)
                            .help(screenshotDirectoryPath.isEmpty ? String(localized: "No folder selected", bundle: .localization) : screenshotDirectoryPath)
                        Button(String(localized: "Choose…", bundle: .localization)) {
                            chooseScreenshotDirectory()
                        }
                    }
                }
            } header: {
                Text("Storage", bundle: .localization)
            }

            feedbackSection

            if AppSettings.isFeatureEnabled(.systemAndFileTuning) {
                clipFileNamesSection
            }

            Section {
                Toggle(String(localized: "Launch at login", bundle: .localization), isOn: $launchAtLogin)
                Picker(String(localized: "On launch", bundle: .localization), selection: $mainWindowLaunchBehavior) {
                    ForEach(MainWindowLaunchBehavior.allCases) { behavior in
                        Text(behavior.title).tag(behavior.rawValue)
                    }
                }
                .help(String(localized: "Whether launching \(AppBranding.name) opens the main window right away or starts quietly in the menu bar. Launching automatically at login always starts in the menu bar.", bundle: .localization))
                Picker(String(localized: "Open window to", bundle: .localization), selection: $mainWindowStartPage) {
                    ForEach(MainWindowStartPage.allCases) { page in
                        Text(page.title).tag(page.rawValue)
                    }
                }
                .help(String(localized: "The page shown when you open \(AppBranding.name) at launch, from the Dock, or via Open \(AppBranding.name) in the menu bar. The menu bar's Clip Library and Settings items always go to their own pages.", bundle: .localization))
                Toggle(String(localized: "Auto-start recording on launch", bundle: .localization), isOn: $autoStartRecordingOnLaunch)
                    .disabled(AppSettings.autoRecordGamesEnabled)
                Toggle(String(localized: "Resume recording after wake", bundle: .localization), isOn: $resumeRecordingAfterWake)
                Toggle(String(localized: "Static menu bar icon", bundle: .localization), isOn: $staticMenuBarIcon)
                    .help(String(localized: "Show a simple icon in the menu bar at all times, without the red recording dot and counting timer.", bundle: .localization))
            } header: {
                Text("Startup & Menu Bar", bundle: .localization)
            } footer: {
                if AppSettings.autoRecordGamesEnabled {
                    Text("Auto-start is off while “Automatically record while playing games” is on — the app stays idle and records only when a game is running.", bundle: .localization)
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }

            if AppSettings.isFeatureEnabled(.autoRecordGames) {
                gamesSection
            }

            if let launchAtLoginError {
                Section {
                    Label(launchAtLoginError, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
        .longReplayTip()
    }

    private var feedbackSection: some View {
        Section {
            Toggle(String(localized: "Play audio cue on save", bundle: .localization), isOn: $playAudioCueOnSave)
            Toggle(String(localized: "Show notification on save", bundle: .localization), isOn: $showNotificationOnSave)
            Toggle(String(localized: "Copy screenshot to clipboard", bundle: .localization), isOn: $copyScreenshotToClipboard)

            if AppSettings.isFeatureEnabled(.quickSaveAndThumbnail) {
                Toggle(String(localized: "Show clip thumbnail after saving", bundle: .localization), isOn: $showClipThumbnailAfterSave)

                if showClipThumbnailAfterSave {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Thumbnail stays for", bundle: .localization)
                            Spacer()
                            Text(ClipThumbnailPanelController.durationLabel(forStoredSeconds: clipThumbnailDurationSeconds))
                                .foregroundStyle(AppTheme.accent)
                                .fontWeight(.semibold)
                        }
                        Slider(value: clipThumbnailSliderValue, in: ClipThumbnailPanelController.sliderRange, step: 1)
                            .tint(AppTheme.accent)
                    }

                    Label(String(localized: "The thumbnail appears in the bottom-left corner after replay saves and clip exports, with Trim, Copy, and Show in Finder. It never takes focus from your game. You can also show it any time with the Edit last clip hotkey.", bundle: .localization), systemImage: "info.circle")
                        .foregroundStyle(AppTheme.textSecondary)
                        .font(.system(size: 12, design: .rounded))
                }
            }
        } header: {
            Text("Feedback", bundle: .localization)
        }
    }

    private var clipFileNamesSection: some View {
        Section {
            TextField(String(localized: "File name template", bundle: .localization), text: $clipFilenameTemplate)
                .textFieldStyle(.roundedBorder)

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Preview", bundle: .localization)
                    .foregroundStyle(AppTheme.textSecondary)
                Spacer()
                Text("\(filenamePreview).mp4")
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(AppTheme.textSecondary)
                    .font(.system(.callout, design: .monospaced))
            }

            Picker(String(localized: "Date format", bundle: .localization), selection: $clipDateFormat) {
                ForEach(FilenameTemplate.dateFormats, id: \.self) { pattern in
                    Text(FilenameTemplate.example(for: pattern)).tag(pattern)
                }
            }

            Picker(String(localized: "Time format", bundle: .localization), selection: $clipTimeFormat) {
                ForEach(FilenameTemplate.timeFormats, id: \.self) { pattern in
                    Text(FilenameTemplate.example(for: pattern)).tag(pattern)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                ForEach(FilenameTemplate.tokens, id: \.token) { entry in
                    HStack(spacing: 8) {
                        Text(entry.token)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(AppTheme.accent)
                        Text(entry.description)
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
            }

            Button(String(localized: "Reset to Default", bundle: .localization)) {
                clipFilenameTemplate = FilenameTemplate.default
                clipDateFormat = FilenameTemplate.defaultDateFormat
                clipTimeFormat = FilenameTemplate.defaultTimeFormat
            }
            .buttonStyle(.link)
            .disabled(
                clipFilenameTemplate == FilenameTemplate.default
                    && clipDateFormat == FilenameTemplate.defaultDateFormat
                    && clipTimeFormat == FilenameTemplate.defaultTimeFormat
            )
        } header: {
            Text("Clip File Names", bundle: .localization)
        } footer: {
            Text("Applied to new clips. \"\(FilenameTemplate.tokens[0].token)\" uses the app that was in front when you saved.", bundle: .localization)
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
        }
    }

    private var filenamePreview: String {
        FilenameTemplate.resolve(
            template: clipFilenameTemplate,
            appName: "Rocket League",
            dateFormat: clipDateFormat,
            timeFormat: clipTimeFormat
        )
    }

    func chooseOutputDirectory() {
        if let path = OutputDirectoryAccess.promptUserToChoose() {
            outputDirectoryPath = path
        }
    }

    func chooseScreenshotDirectory() {
        if let path = ScreenshotDirectoryAccess.promptUserToChoose() {
            screenshotDirectoryPath = path
        }
    }

    func syncLaunchAtLoginState() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func applyLaunchAtLogin(_ enabled: Bool) {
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
