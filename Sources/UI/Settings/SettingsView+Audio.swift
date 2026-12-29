import Branding
import SwiftUI
import Audio
import Defaults
import Localization

extension SettingsView {
    var systemAudioModeBinding: Binding<SystemAudioMode> {
        Binding(
            get: {
                if !captureSystemAudio {
                    return .off
                }
                return perAppAudioEnabled ? .selectedApp : .allApps
            },
            set: { mode in
                switch mode {
                case .off:
                    captureSystemAudio = false
                    perAppAudioEnabled = false
                case .allApps:
                    captureSystemAudio = true
                    perAppAudioEnabled = false
                case .selectedApp:
                    captureSystemAudio = true
                    perAppAudioEnabled = true
                }
            }
        )
    }

    var audioTab: some View {
        Form {
            if AppSettings.isFeatureEnabled(.audioMixing) {
                fullAudioContent
            } else {
                simpleAudioContent
            }
        }
        .formStyle(.grouped)
        // The meters are fed by the capture pipeline while recording, and by
        // AudioLevelPreview the rest of the time, so they stay live whenever
        // the source is enabled.
        .onAppear { refreshAudioLevelPreview() }
        .onDisappear { AudioLevelPreview.shared.setConfiguration(nil) }
        .onChange(of: selectedTab) { _, _ in refreshAudioLevelPreview() }
        .onChange(of: captureSystemAudio) { _, _ in refreshAudioLevelPreview() }
        .onChange(of: captureMicrophone) { _, _ in refreshAudioLevelPreview() }
        .onChange(of: perAppAudioEnabled) { _, _ in refreshAudioLevelPreview() }
        .onChange(of: perAppAudioBundleID) { _, _ in refreshAudioLevelPreview() }
        .onChange(of: mutedAudioAppBundleIDs) { _, _ in refreshAudioLevelPreview() }
        .onChange(of: excludeOwnAppAudio) { _, _ in refreshAudioLevelPreview() }
        .onChange(of: microphoneID) { _, _ in refreshAudioLevelPreview() }
        .onChange(of: systemAudioVolume) { _, _ in refreshAudioLevelPreview() }
        .onChange(of: microphoneVolume) { _, _ in refreshAudioLevelPreview() }
        .onChange(of: isSystemAudioMuted) { _, _ in refreshAudioLevelPreview() }
        .onChange(of: isMicrophoneMuted) { _, _ in refreshAudioLevelPreview() }
    }

    @ViewBuilder
    private var simpleAudioContent: some View {
        Section {
            Toggle(String(localized: "Record system audio", bundle: .localization), isOn: $captureSystemAudio)
            Text("Includes game and application sound in your clips.", bundle: .localization)
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)

            Toggle(String(localized: "Capture microphone", bundle: .localization), isOn: $captureMicrophone)
            Text("Includes your voice. macOS will ask for microphone permission when recording starts.", bundle: .localization)
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
        } header: {
            Text("Audio Sources", bundle: .localization)
        } footer: {
            Text("Volume sliders, mic device selection, and per-app audio routing can be enabled in App Experience → Customise Features.", bundle: .localization)
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
        }
    }

    @ViewBuilder
    private var fullAudioContent: some View {
        Section {
            Picker(String(localized: "System audio", bundle: .localization), selection: systemAudioModeBinding) {
                ForEach(SystemAudioMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }

            if systemAudioModeBinding.wrappedValue == .selectedApp {
                if audioApplications.isEmpty {
                    HStack {
                        Text("Audio app", bundle: .localization)
                        Spacer()
                        Text("No capturable apps detected", bundle: .localization)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                } else {
                    Picker(String(localized: "Audio app", bundle: .localization), selection: $perAppAudioBundleID) {
                        ForEach(audioApplications) { app in
                            Text(app.name).tag(app.bundleID)
                        }
                    }
                }

                Label(selectedAppAudioHelpText, systemImage: "info.circle")
                    .foregroundStyle(AppTheme.textSecondary)
                    .font(.system(size: 12, design: .rounded))
            } else if systemAudioModeBinding.wrappedValue == .allApps {
                mutedApplicationsSubSection
            }

            Toggle(String(localized: "Capture microphone", bundle: .localization), isOn: $captureMicrophone)
            Toggle(String(localized: "Merge audio tracks", bundle: .localization), isOn: $mergeAudioTracks)
            Label(String(localized: "Combines system audio and microphone into one track for sharing. Turn off for separate tracks in editors.", bundle: .localization), systemImage: "info.circle")
                .foregroundStyle(AppTheme.textSecondary)
                .font(.system(size: 12, design: .rounded))
            Toggle(String(localized: "Exclude \(AppBranding.name) audio", bundle: .localization), isOn: $excludeOwnAppAudio)
                .disabled(systemAudioModeBinding.wrappedValue == .off)
        } header: {
            Text("Sources", bundle: .localization)
        } footer: {
            Text("Audio source changes apply automatically.", bundle: .localization)
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
        }

        Section {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("System audio volume", bundle: .localization)
                    Spacer()
                    Button {
                        isSystemAudioMuted.toggle()
                    } label: {
                        Label(
                            isSystemAudioMuted
                                ? String(localized: "Muted", bundle: .localization)
                                : String(localized: "Mute", bundle: .localization),
                            systemImage: isSystemAudioMuted ? "speaker.slash.fill" : "speaker.wave.2.fill"
                        )
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(isSystemAudioMuted ? AppTheme.danger : AppTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .help(isSystemAudioMuted
                        ? String(localized: "Unmute system audio", bundle: .localization)
                        : String(localized: "Mute system audio", bundle: .localization))

                    Text(isSystemAudioMuted
                        ? String(localized: "Muted (\(Self.percent(systemAudioVolume))%)", bundle: .localization)
                        : "\(Self.percent(systemAudioVolume))%")
                        .foregroundStyle(isSystemAudioMuted ? AppTheme.danger : AppTheme.accent)
                        .fontWeight(.semibold)
                }
                Slider(value: $systemAudioVolume, in: 0...1, step: 0.05)
                    .tint(isSystemAudioMuted ? AppTheme.danger : AppTheme.accent)
                LiveAudioLevelMeter(source: .systemAudio, isEnabled: captureSystemAudio && !isSystemAudioMuted)
            }
            .disabled(!captureSystemAudio)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Microphone volume", bundle: .localization)
                    Spacer()
                    Button {
                        isMicrophoneMuted.toggle()
                    } label: {
                        Label(
                            isMicrophoneMuted
                                ? String(localized: "Muted", bundle: .localization)
                                : String(localized: "Mute", bundle: .localization),
                            systemImage: isMicrophoneMuted ? "mic.slash.fill" : "mic.fill"
                        )
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(isMicrophoneMuted ? AppTheme.danger : AppTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .help(isMicrophoneMuted
                        ? String(localized: "Unmute microphone", bundle: .localization)
                        : String(localized: "Mute microphone", bundle: .localization))

                    Text(isMicrophoneMuted
                        ? String(localized: "Muted (\(Self.percent(microphoneVolume))%)", bundle: .localization)
                        : "\(Self.percent(microphoneVolume))%")
                        .foregroundStyle(isMicrophoneMuted ? AppTheme.danger : AppTheme.accent)
                        .fontWeight(.semibold)
                }
                Slider(value: $microphoneVolume, in: 0...AppSettings.maximumMicrophoneVolume, step: 0.05)
                    .tint(isMicrophoneMuted ? AppTheme.danger : AppTheme.accent)
                LiveAudioLevelMeter(source: .microphone, isEnabled: captureMicrophone && !isMicrophoneMuted)
                Text("Above 100% boosts a quiet microphone so your voice can keep up with game audio. Loud moments are held back so they don't distort.", bundle: .localization)
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            .disabled(!captureMicrophone)
        } header: {
            Text("Levels", bundle: .localization)
        }

        Section {
            if microphones.isEmpty {
                HStack {
                    Text("Mic device", bundle: .localization)
                    Spacer()
                    Text("No microphones detected", bundle: .localization)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            } else {
                Picker(String(localized: "Mic device", bundle: .localization), selection: $microphoneID) {
                    ForEach(microphones) { microphone in
                        Text(microphone.name).tag(microphone.id)
                    }
                }

                Label(String(localized: "Changing mic restarts the mic track; recording continues.", bundle: .localization), systemImage: "info.circle")
                    .foregroundStyle(AppTheme.textSecondary)
                    .font(.system(size: 12, design: .rounded))
            }
        } header: {
            Text("Microphone", bundle: .localization)
        }
    }

    private var mutedApplicationsSubSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("Muted Applications", bundle: .localization)
                    .font(.subheadline.weight(.medium))
                Spacer()
                if !mutedAudioAppBundleIDs.isEmpty {
                    Button(String(localized: "Unmute All", bundle: .localization)) {
                        AppSettings.unmuteAllAudioApps()
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
                Menu {
                    let running = addableMutedAudioApps()
                    if !running.isEmpty {
                        Section(String(localized: "Running Applications", bundle: .localization)) {
                            ForEach(running) { app in
                                Button(app.name) {
                                    AppSettings.muteAudioApp(app.bundleID)
                                }
                            }
                        }
                    }
                    Section {
                        Button(String(localized: "Choose Application from Disk…", bundle: .localization)) {
                            promptToChooseApp { bundleID in
                                AppSettings.muteAudioApp(bundleID)
                            }
                        }
                    }
                } label: {
                    Label(String(localized: "Mute App…", bundle: .localization), systemImage: "plus")
                }
            }

            if mutedAudioAppBundleIDs.isEmpty {
                Text("No applications muted. Muted apps stay visible on screen, but their audio is left out of replays and session recordings.", bundle: .localization)
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            } else {
                ForEach(mutedAudioAppBundleIDs, id: \.self) { bundleID in
                    HStack(spacing: 8) {
                        if let icon = AppSettings.appIcon(for: bundleID) {
                            Image(nsImage: icon)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 16, height: 16)
                        }
                        Image(systemName: "speaker.slash.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(AppTheme.danger)
                        Text(AppSettings.appDisplayName(for: bundleID))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if !AppSettings.isApplicationRunning(bundleID) {
                            Text("Not running", bundle: .localization)
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textSecondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    Capsule()
                                        .fill(AppTheme.textSecondary.opacity(0.14))
                                )
                        }
                        Spacer()
                        Button {
                            AppSettings.unmuteAudioApp(bundleID)
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .help(String(localized: "Unmute \(AppSettings.appDisplayName(for: bundleID))", bundle: .localization))
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func addableMutedAudioApps() -> [AudioApplicationOption] {
        var combined = AppSettings.capturableRunningApplications(excluding: mutedAudioAppBundleIDs)
        var seen = Set(combined.map { $0.bundleID.lowercased() })
        let mutedSet = Set(mutedAudioAppBundleIDs.map { $0.lowercased() })
        let ownID = Bundle.main.bundleIdentifier?.lowercased()

        for app in audioApplications {
            let lower = app.bundleID.lowercased()
            if lower != ownID, !mutedSet.contains(lower), seen.insert(lower).inserted {
                combined.append(app)
            }
        }
        return combined.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Rounded, not truncated: 1.15 * 100 is 114.99… in floating point.
    static func percent(_ volume: Double) -> Int {
        Int((volume * 100).rounded())
    }

    func refreshAudioLevelPreview() {
        guard isVisible, selectedTab == .audio else {
            AudioLevelPreview.shared.setConfiguration(nil)
            return
        }

        AudioLevelPreview.shared.setConfiguration(
            AudioLevelPreview.Configuration(
                monitorSystemAudio: captureSystemAudio,
                monitorMicrophone: captureMicrophone,
                microphoneDeviceID: microphoneID,
                perAppAudioBundleID: perAppAudioEnabled && !perAppAudioBundleID.isEmpty ? perAppAudioBundleID : nil,
                excludedAudioBundleIDs: !perAppAudioEnabled ? mutedAudioAppBundleIDs : [],
                excludeOwnAppAudio: excludeOwnAppAudio,
                systemAudioVolume: AppSettings.effectiveSystemAudioVolume(
                    volume: systemAudioVolume,
                    isMuted: isSystemAudioMuted
                ),
                microphoneVolume: AppSettings.effectiveMicrophoneVolume(
                    volume: microphoneVolume,
                    isMuted: isMicrophoneMuted
                )
            )
        )
    }

    var selectedAppAudioHelpText: String {
        let appName = audioApplications.first { $0.bundleID == perAppAudioBundleID }?.name
            ?? String(localized: "the selected app", bundle: .localization)
        return String(localized: "Only \(appName) audio will be recorded. If \(appName) is unavailable, no system audio is captured.", bundle: .localization)
    }
}

private struct LiveAudioLevelMeter: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let source: Source
    let isEnabled: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            let snapshot = AudioLevelMonitor.shared.snapshot()
            let level = source == .systemAudio ? snapshot.systemAudio : snapshot.microphone

            HStack(spacing: 8) {
                Text("Live level", bundle: .localization)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: 52, alignment: .leading)

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(AppTheme.textSecondary.opacity(0.16))
                        Capsule()
                            .fill(meterColor(for: level))
                            .frame(width: proxy.size.width * level)
                    }
                }
                .frame(height: 6)
            }
            .opacity(isEnabled ? 1 : 0.45)
            .animation(reduceMotion ? nil : .linear(duration: 0.1), value: level)
        }
    }

    private func meterColor(for level: Double) -> Color {
        if level >= 0.9 {
            return AppTheme.danger
        }
        if level >= 0.72 {
            return .orange
        }
        return AppTheme.success
    }

    enum Source {
        case systemAudio
        case microphone
    }
}
