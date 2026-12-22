import SwiftUI
import AppKit
import Branding
import Defaults
import ServiceManagement
import Save

extension SettingsView {
    var generalTab: some View {
        Form {
            Section {
                LabeledContent("App Experience") {
                    HStack(spacing: 10) {
                        Text("\(ExperiencePreset.resolve(from: enabledFeatureModules).title) Mode")
                            .foregroundStyle(AppTheme.textSecondary)
                        Button("Customise…") {
                            isPresentingCustomiser = true
                        }
                    }
                }
            }

            Section {
                Stepper(value: $bufferDurationSeconds, in: 15...300, step: 5) {
                    Text("Buffer duration: \(bufferDurationSeconds) seconds")
                }
                ReplayBufferMemoryHint {
                    selectedTab = .video
                }
            } header: {
                Text("Replay")
            }

            Section {
                LabeledContent("Output directory") {
                    HStack(spacing: 10) {
                        Text(
                            outputDirectoryPath.isEmpty
                                ? "No folder selected"
                                : UserHome.abbreviateForDisplay(outputDirectoryPath)
                        )
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(AppTheme.textSecondary)
                            .help(outputDirectoryPath.isEmpty ? "No folder selected" : outputDirectoryPath)
                        Button("Choose…") {
                            chooseOutputDirectory()
                        }
                    }
                }
                LabeledContent("Screenshots folder") {
                    HStack(spacing: 10) {
                        Text(
                            screenshotDirectoryPath.isEmpty
                                ? "No folder selected"
                                : UserHome.abbreviateForDisplay(screenshotDirectoryPath)
                        )
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(AppTheme.textSecondary)
                            .help(screenshotDirectoryPath.isEmpty ? "No folder selected" : screenshotDirectoryPath)
                        Button("Choose…") {
                            chooseScreenshotDirectory()
                        }
                    }
                }
            } header: {
                Text("Storage")
            }

            feedbackSection

            if AppSettings.isFeatureEnabled(.systemAndFileTuning) {
                clipFileNamesSection
            }

            Section {
                Toggle("Launch at login", isOn: $launchAtLogin)
                Picker("On launch", selection: $mainWindowLaunchBehavior) {
                    ForEach(MainWindowLaunchBehavior.allCases) { behavior in
                        Text(behavior.title).tag(behavior.rawValue)
                    }
                }
                .help("Whether launching \(AppBranding.name) opens the main window right away or starts quietly in the menu bar. Launching automatically at login always starts in the menu bar.")
                Picker("Open window to", selection: $mainWindowStartPage) {
                    ForEach(MainWindowStartPage.allCases) { page in
                        Text(page.title).tag(page.rawValue)
                    }
                }
                .help("The page shown when you open \(AppBranding.name) at launch, from the Dock, or via Open \(AppBranding.name) in the menu bar. The menu bar's Clip Library and Settings items always go to their own pages.")
                Toggle("Auto-start recording on launch", isOn: $autoStartRecordingOnLaunch)
                    .disabled(AppSettings.autoRecordGamesEnabled)
                Toggle("Resume recording after wake", isOn: $resumeRecordingAfterWake)
                Toggle("Static menu bar icon", isOn: $staticMenuBarIcon)
                    .help("Show a simple icon in the menu bar at all times, without the red recording dot and counting timer.")
            } header: {
                Text("Startup & Menu Bar")
            } footer: {
                if AppSettings.autoRecordGamesEnabled {
                    Text("Auto-start is off while “Automatically record while playing games” is on — the app stays idle and records only when a game is running.")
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
            Toggle("Play audio cue on save", isOn: $playAudioCueOnSave)
            Toggle("Show notification on save", isOn: $showNotificationOnSave)
            Toggle("Copy screenshot to clipboard", isOn: $copyScreenshotToClipboard)

            if AppSettings.isFeatureEnabled(.quickSaveAndThumbnail) {
                Toggle("Show clip thumbnail after saving", isOn: $showClipThumbnailAfterSave)

                if showClipThumbnailAfterSave {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Thumbnail stays for")
                            Spacer()
                            Text(ClipThumbnailPanelController.durationLabel(forStoredSeconds: clipThumbnailDurationSeconds))
                                .foregroundStyle(AppTheme.accent)
                                .fontWeight(.semibold)
                        }
                        Slider(value: clipThumbnailSliderValue, in: ClipThumbnailPanelController.sliderRange, step: 1)
                            .tint(AppTheme.accent)
                    }

                    Label("The thumbnail appears in the bottom-left corner after replay saves and clip exports, with Trim, Copy, and Show in Finder. It never takes focus from your game. You can also show it any time with the Edit last clip hotkey.", systemImage: "info.circle")
                        .foregroundStyle(AppTheme.textSecondary)
                        .font(.system(size: 12, design: .rounded))
                }
            }
        } header: {
            Text("Feedback")
        }
    }

    private var clipFileNamesSection: some View {
        Section {
            TextField("File name template", text: $clipFilenameTemplate)
                .textFieldStyle(.roundedBorder)

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Preview")
                    .foregroundStyle(AppTheme.textSecondary)
                Spacer()
                Text("\(filenamePreview).mp4")
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(AppTheme.textSecondary)
                    .font(.system(.callout, design: .monospaced))
            }

            Picker("Date format", selection: $clipDateFormat) {
                ForEach(FilenameTemplate.dateFormats, id: \.self) { pattern in
                    Text(FilenameTemplate.example(for: pattern)).tag(pattern)
                }
            }

            Picker("Time format", selection: $clipTimeFormat) {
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

            Button("Reset to Default") {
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
            Text("Clip File Names")
        } footer: {
            Text("Applied to new clips. \"\(FilenameTemplate.tokens[0].token)\" uses the app that was in front when you saved.")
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
            launchAtLoginError = "Launch at login update failed: \(error.localizedDescription)"
            launchAtLogin.toggle()
        }
    }
}
