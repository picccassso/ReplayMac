import AppKit
import Branding
import CompanionServer
import Defaults
import Hotkeys
import KeyboardShortcuts
import Localization
import SwiftUI

/// A control centre for the window: the menu bar's capture actions, live
/// buffer status, and each action's hotkey.
struct HomeView: View {
    @ObservedObject var windowState: MainWindowState
    @ObservedObject var menuBar: MenuBarState
    @ObservedObject private var companionServer = CompanionServer.shared
    @ObservedObject private var pairingManager = CompanionPairingManager.shared
    @Default(.bufferDurationSeconds) private var replaySeconds
    @Default(.longBufferEnabled) private var longBufferEnabled
    @Default(.longBufferDurationMinutes) private var longBufferMinutes
    @Default(.captureMicrophone) private var captureMicrophone
    @Default(.captureSystemAudio) private var captureSystemAudio
    @Default(.cameraOverlayEnabled) private var cameraOverlayEnabled
    @Default(.perAppAudioEnabled) private var perAppAudioEnabled
    @Default(.mutedAudioAppBundleIDs) private var mutedAudioAppBundleIDs
    @Default(.enabledFeatureModules) private var enabledFeatureModules
    /// Read when the page appears; returning from Hotkeys rebuilds this view.
    @State private var shortcuts: [KeyboardShortcuts.Name: String] = [:]
    /// Natural width of "Stop Buffer", so the button can grow from a circle to a pill.
    @State private var stopLabelWidth: CGFloat = 72
    @State private var copiedScreenshotID: UUID?
    @State private var existingRecentClips: [RecentClip] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var controls: ReplayControls { windowState.controls }
    private var longBufferSeconds: Int {
        LongBufferDuration(rawValue: longBufferMinutes)?.seconds ?? LongBufferDuration.fiveMinutes.seconds
    }
    private var isSessionOnlyCapture: Bool {
        ReplayControlLabels.isSessionOnlyCapture(isRecording: menuBar.isRecording,
                                                 isSessionRecording: menuBar.isSessionRecording)
    }

    /// Only a start/stop toggle animates it (the `value:` below), so values that
    /// tick every second never pick up the spring.
    private var stateAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : .smooth(duration: 0.4)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                statusCard
                controlsSection
                sessionHistory
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(stateAnimation, value: menuBar.isRecording)
            .animation(stateAnimation, value: menuBar.isSessionRecording)
            .animation(stateAnimation, value: companionServer.connectedClientsCount)
        }
        .onAppear {
            reloadShortcuts()
            refreshVisibleRecentClips()
        }
        .onChange(of: windowState.recentClips.map(\.id)) { _, _ in
            refreshVisibleRecentClips()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshVisibleRecentClips()
        }
    }

    // MARK: Status

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                StatusDot(isLive: menuBar.isRecording || menuBar.isSessionRecording)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(headline)
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .contentTransition(.opacity)
                    Text(subheadline)
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(.secondary)
                        .contentTransition(.opacity)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                if let label = companionConnectionLabel {
                    companionPillButton(label: label)
                }
                if let shortcut = shortcuts[.toggleRecording] {
                    Text(shortcut)
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilityHidden(true)
                }
                bufferToggleButton
            }
            .frame(minHeight: 34)

            if menuBar.isRecording && !isSessionOnlyCapture {
                VStack(alignment: .leading, spacing: 16) {
                    let quickAvailable = ReplayControlLabels.quickReplayAvailable(
                        bufferedSeconds: menuBar.bufferedSeconds, capSeconds: replaySeconds)
                    meter(String(localized: "Quick replay", bundle: .localization), available: quickAvailable, capSeconds: replaySeconds,
                          detail: String(localized: "\(menuBar.formattedBufferMemory) in memory", bundle: .localization))
                    if AppSettings.isFeatureEnabled(.extendedReplay) && longBufferEnabled {
                        meter(String(localized: "Extended replay", bundle: .localization),
                              available: min(menuBar.extendedBufferElapsedSeconds, TimeInterval(longBufferSeconds)),
                              capSeconds: longBufferSeconds,
                              detail: String(localized: "Kept on disk", bundle: .localization))
                    }
                }
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel()
    }

    /// Starts or stops the replay buffer, kept within reach of the status it describes.
    /// One capsule morphs between the play circle and the "Stop Buffer" pill.
    private var bufferToggleButton: some View {
        let label = ReplayControlLabels.replayBuffer(isRecording: menuBar.isRecording)
        let isRunning = menuBar.isRecording
        return Button(action: controls.toggleBuffer) {
            HStack(spacing: 0) {
                Image(systemName: isRunning ? "stop.fill" : "play.fill")
                    .font(.system(size: 11))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 12)
                    .accessibilityHidden(true)
                Text("Stop Buffer", bundle: .localization)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .fixedSize()
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { stopLabelWidth = $0 }
                    .opacity(isRunning ? 1 : 0)
                    .frame(width: isRunning ? stopLabelWidth : 0, alignment: .leading)
                    .clipped()
                    .padding(.leading, isRunning ? 6 : 0)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, isRunning ? 12 : 11)
            .frame(height: isRunning ? 28 : 34)
            .background(AppTheme.danger.opacity(0.15), in: Capsule())
        }
        .buttonStyle(HomeStatusButtonStyle())
        .help(shortcuts[.toggleRecording].map { "\(label.title) (\($0))" } ?? label.title)
        .accessibilityLabel(label.title)
        .accessibilityHint(shortcuts[.toggleRecording].map { String(localized: "Shortcut \($0)", bundle: .localization) } ?? "")
    }

    private var companionConnectionLabel: String? {
        guard AppSettings.isFeatureEnabled(.companion), companionServer.connectedClientsCount > 0 else { return nil }
        if companionServer.connectedClientsCount == 1,
           let firstId = companionServer.connectedDeviceIds.first,
           let device = pairingManager.device(for: firstId),
           !device.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return String(localized: "\(device.name) Connected", bundle: .localization)
        } else if companionServer.connectedClientsCount == 1 {
            return String(localized: "Companion Connected", bundle: .localization)
        } else {
            return String(localized: "\(companionServer.connectedClientsCount) Companions Connected", bundle: .localization)
        }
    }

    private func companionPillButton(label: String) -> some View {
        Button {
            windowState.select(.companion)
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(AppTheme.success)
                    .frame(width: 7, height: 7)
                Text(label)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(AppTheme.textPrimary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(AppTheme.success.opacity(0.12), in: Capsule())
            .overlay(Capsule().stroke(AppTheme.success.opacity(0.25), lineWidth: 0.5))
        }
        .buttonStyle(CompanionPillButtonStyle())
        .help(String(localized: "Companion app connected. Click to open Companion Settings.", bundle: .localization))
        .accessibilityLabel(String(localized: "\(label), open Companion Settings", bundle: .localization))
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.95)))
    }

    private var headline: String {
        if menuBar.isSessionRecording { return String(localized: "Session recording", bundle: .localization) }
        return menuBar.isRecording
            ? String(localized: "Replay buffer running", bundle: .localization)
            : String(localized: "Not recording", bundle: .localization)
    }

    private var subheadline: String {
        guard menuBar.isRecording || menuBar.isSessionRecording else {
            return String(localized: "Start the replay buffer to keep your last \(replaySeconds) seconds ready to save.", bundle: .localization)
        }
        var parts = [menuBar.isSessionRecording ? menuBar.formattedSessionDuration : menuBar.formattedRecordingDuration]
        if let display = menuBar.capturedDisplayName {
            parts.append(
                menuBar.isUsingFallbackDisplay
                    ? String(localized: "\(display) (Fallback)", bundle: .localization)
                    : display
            )
        }
        return parts.joined(separator: " · ")
    }

    private func meter(_ title: String, available: TimeInterval, capSeconds: Int, detail: String) -> some View {
        let suffix = ReplayControlLabels.fillSuffix(isRecording: true, available: available, capSeconds: capSeconds)
        let isReady = available >= TimeInterval(capSeconds)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).fontWeight(.medium)
                Spacer()
                Text("\(MenuBarState.formattedDuration(available)) / \(MenuBarState.formattedDuration(TimeInterval(capSeconds)))")
                    .monospacedDigit()
                if let suffix {
                    Text(suffix.capitalized)
                        .foregroundStyle(isReady ? AppTheme.success : .secondary)
                }
            }
            .font(.system(size: 12, design: .rounded))
            ProgressView(value: available, total: TimeInterval(max(capSeconds, 1)))
                .tint(isReady ? AppTheme.success : AppTheme.accent)
            Text(detail)
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Session history

    /// Renamed, moved or deleted clips drop out rather than offering a dead Trim button.
    /// Cached outside `body` so 1 Hz status updates never run synchronous disk checks.
    private func refreshVisibleRecentClips() {
        existingRecentClips = windowState.recentClips.filter { FileManager.default.fileExists(atPath: $0.url.path) }
    }

    private var sessionHistory: some View {
        let clips = existingRecentClips
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("This Session", bundle: .localization)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if clips.contains(where: { !$0.kind.isScreenshot }) {
                    Button(String(localized: "Show All in Clip Library", bundle: .localization)) { windowState.select(.library) }
                        .buttonStyle(.link)
                        .font(.system(size: 12, design: .rounded))
                }
            }
            if clips.isEmpty {
                Text("Clips and screenshots you save appear here until you quit \(AppBranding.name).", bundle: .localization)
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppTheme.backgroundSecondary,
                                in: RoundedRectangle(cornerRadius: AppTheme.cornerRadiusMedium, style: .continuous))
            } else {
                VStack(spacing: 0) {
                    ForEach(clips) { clip in
                        recentClipRow(clip)
                        if clip.id != clips.last?.id {
                            Divider().padding(.leading, 122)
                        }
                    }
                }
                .glassPanel(cornerRadius: AppTheme.cornerRadiusMedium)
            }
        }
        .padding(.top, 8)
    }

    private func recentClipRow(_ clip: RecentClip) -> some View {
        HStack(spacing: 12) {
            Group {
                if let data = clip.thumbnail, let image = NSImage(data: data) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        Color.black.opacity(0.35)
                        Image(systemName: clip.kind.isScreenshot ? "photo" : "film").foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 96, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(clip.url.deletingPathExtension().lastPathComponent)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(details(for: clip))
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([clip.url])
            } label: {
                Image(systemName: "folder")
            }
            .buttonStyle(.borderless)
            .help(String(localized: "Show in Finder", bundle: .localization))
            .accessibilityLabel(String(localized: "Show \(clip.url.lastPathComponent) in Finder", bundle: .localization))
            if clip.kind.isScreenshot {
                let isCopied = copiedScreenshotID == clip.id
                Button(
                    isCopied
                        ? String(localized: "Copied", bundle: .localization)
                        : String(localized: "Copy", bundle: .localization),
                    systemImage: isCopied ? "checkmark" : "doc.on.doc"
                ) {
                    copyScreenshot(clip)
                }
                .buttonStyle(AppButtonStyle())
                .help(String(localized: "Copy screenshot to clipboard", bundle: .localization))
            } else {
                Button(String(localized: "Trim", bundle: .localization), systemImage: "scissors") { windowState.openEditor(clip.url) }
                    .buttonStyle(AppButtonStyle())
                    .help(String(localized: "Trim or crop this clip and export it", bundle: .localization))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
    }

    private func details(for clip: RecentClip) -> String {
        var parts = [clip.kind.title]
        if let duration = clip.duration { parts.append(MenuBarState.formattedDuration(duration)) }
        if let size = clip.fileSize {
            parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
        }
        parts.append(String(localized: "Saved \(clip.savedAt.formatted(date: .omitted, time: .shortened))", bundle: .localization))
        return parts.joined(separator: " · ")
    }

    // MARK: Actions

    private var visibleShortcutNames: [KeyboardShortcuts.Name] {
        var names: [KeyboardShortcuts.Name] = [.saveClip, .takeScreenshot]
        if AppSettings.isFeatureEnabled(.extendedReplay) && longBufferEnabled {
            names.append(.saveLongBuffer)
        }
        if AppSettings.isFeatureEnabled(.sessionRecording) || menuBar.isSessionRecording {
            names.append(.toggleSessionRecording)
        }
        if AppSettings.isFeatureEnabled(.audioMixing) {
            names.append(contentsOf: [.toggleMicrophoneMute, .toggleSystemAudioMute])
        }
        if AppSettings.isFeatureEnabled(.cameraOverlay) {
            names.append(.toggleCameraOverlay)
        }
        return names
    }

    private var hasUnboundVisibleShortcut: Bool {
        visibleShortcutNames.contains { shortcuts[$0] == nil }
    }

    private var controlsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Controls", bundle: .localization)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if hasUnboundVisibleShortcut {
                    Button(String(localized: "Configure Hotkeys…", bundle: .localization)) { windowState.select(.hotkeys) }
                        .buttonStyle(.link)
                        .font(.system(size: 12, design: .rounded))
                }
            }
            // Three flexible columns stretch the tiles to fill any window width.
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 3),
                      alignment: .leading, spacing: 16) {
                tiles
            }
        }
    }

    @ViewBuilder
    private var tiles: some View {
        tile(ReplayControlLabels.saveReplay(seconds: replaySeconds), shortcut: .saveClip, prominent: true,
             isEnabled: SavePreflight.canSaveQuickReplay(isRecording: menuBar.isRecording,
                                                         bufferedSeconds: menuBar.bufferedSeconds,
                                                         saveInProgress: menuBar.isSaveInProgress),
             action: controls.saveReplay)
        tile(ReplayControlLabels.takeScreenshot(), shortcut: .takeScreenshot,
             action: controls.takeScreenshot)
        if AppSettings.isFeatureEnabled(.extendedReplay) && longBufferEnabled {
            tile(ReplayControlLabels.saveExtendedReplay(seconds: longBufferSeconds), shortcut: .saveLongBuffer,
                 isEnabled: SavePreflight.canSaveLongReplay(isRecording: menuBar.isRecording,
                                                            saveInProgress: menuBar.isSaveInProgress),
                 action: controls.saveExtendedReplay)
        }
        if AppSettings.isFeatureEnabled(.sessionRecording) || menuBar.isSessionRecording {
            tile(ReplayControlLabels.session(isRecording: menuBar.isSessionRecording), shortcut: .toggleSessionRecording,
                 isActive: menuBar.isSessionRecording, isEnabled: !menuBar.isSaveInProgress,
                 action: controls.toggleSession)
        }
        tile(ReplayControlLabels.microphone(isEnabled: captureMicrophone, isMuted: menuBar.isMicrophoneMuted),
             shortcut: .toggleMicrophoneMute, action: controls.toggleMicrophone)
        tile(ReplayControlLabels.systemAudio(isEnabled: captureSystemAudio, isMuted: menuBar.isSystemAudioMuted),
             shortcut: .toggleSystemAudioMute, action: controls.toggleSystemAudio)
        if AppSettings.isFeatureEnabled(.cameraOverlay) {
            tile(ReplayControlLabels.camera(isEnabled: cameraOverlayEnabled), shortcut: .toggleCameraOverlay,
                 action: controls.toggleCameraOverlay)
        }
        if AppSettings.isFeatureEnabled(.audioMixing) {
            muteAppsTile
        }
    }

    private var muteAppsTile: some View {
        let canMuteApps = captureSystemAudio && !perAppAudioEnabled
        let mutedCount = canMuteApps ? mutedAudioAppBundleIDs.count : 0
        let label = ReplayControlLabels.appAudioMute(
            isSystemAudioEnabled: captureSystemAudio,
            isPerAppMode: perAppAudioEnabled,
            mutedCount: mutedCount
        )
        let isActive = mutedCount > 0

        return VStack(alignment: .leading, spacing: 6) {
            if canMuteApps {
                Menu {
                    let runningApps = AppSettings.capturableRunningApplications()
                    if runningApps.isEmpty {
                        Text("No running applications", bundle: .localization)
                    } else {
                        Section(String(localized: "Mute Application Audio", bundle: .localization)) {
                            ForEach(runningApps) { app in
                                Toggle(
                                    app.name,
                                    isOn: Binding(
                                        get: { AppSettings.isAppAudioMuted(app.bundleID) },
                                        set: { shouldMute in
                                            if shouldMute {
                                                AppSettings.muteAudioApp(app.bundleID)
                                            } else {
                                                AppSettings.unmuteAudioApp(app.bundleID)
                                            }
                                        }
                                    )
                                )
                            }
                        }
                    }

                    let nonRunningMuted = mutedAudioAppBundleIDs.filter { !AppSettings.isApplicationRunning($0) }
                    if !nonRunningMuted.isEmpty {
                        Section(String(localized: "Muted (Not Running)", bundle: .localization)) {
                            ForEach(nonRunningMuted, id: \.self) { bundleID in
                                Button(String(localized: "Unmute \(AppSettings.appDisplayName(for: bundleID))", bundle: .localization)) {
                                    AppSettings.unmuteAudioApp(bundleID)
                                }
                            }
                        }
                    }

                    if !mutedAudioAppBundleIDs.isEmpty {
                        Divider()
                        Button(String(localized: "Unmute All Applications", bundle: .localization)) {
                            AppSettings.unmuteAllAudioApps()
                        }
                    }

                    Divider()
                    Button(String(localized: "Audio Settings…", bundle: .localization)) {
                        windowState.select(.audio)
                    }
                } label: {
                    muteAppsTileContent(label: label, isActive: isActive, showsMenuChevron: true)
                }
                .menuStyle(.button)
                .buttonStyle(HomeTileButtonStyle(prominent: false))
                .help(String(localized: "Choose applications whose audio should be muted in recordings", bundle: .localization))
            } else {
                Button {
                    windowState.select(.audio)
                } label: {
                    muteAppsTileContent(label: label, isActive: false, showsMenuChevron: false)
                }
                .buttonStyle(HomeTileButtonStyle(prominent: false))
                .help(String(localized: "Open Audio Settings", bundle: .localization))
            }

            muteAppsHint(canMuteApps: canMuteApps)
                .padding(.horizontal, 6)
        }
    }

    private func muteAppsTileContent(label: ReplayControlLabel, isActive: Bool, showsMenuChevron: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: label.symbol)
                .font(.system(size: 20))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(isActive ? AppTheme.danger : AppTheme.accent)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(label.title)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .contentTransition(.opacity)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if showsMenuChevron {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func muteAppsHint(canMuteApps: Bool) -> some View {
        if !captureSystemAudio {
            Button(String(localized: "System audio off", bundle: .localization)) { windowState.select(.audio) }
                .buttonStyle(.link)
                .font(.system(size: 11, design: .rounded))
        } else if perAppAudioEnabled {
            Button(String(localized: "Selected app only", bundle: .localization)) { windowState.select(.audio) }
                .buttonStyle(.link)
                .font(.system(size: 11, design: .rounded))
        } else if mutedAudioAppBundleIDs.isEmpty {
            Button(String(localized: "All apps audible", bundle: .localization)) { windowState.select(.audio) }
                .buttonStyle(.link)
                .font(.system(size: 11, design: .rounded))
        } else {
            let names = mutedAudioAppBundleIDs.map { AppSettings.appDisplayName(for: $0) }.joined(separator: ", ")
            Button(names) { windowState.select(.audio) }
                .buttonStyle(.link)
                .font(.system(size: 11, design: .rounded))
                .lineLimit(1)
                .truncationMode(.tail)
                .help(String(localized: "Muted: \(names). Click to open Audio Settings.", bundle: .localization))
        }
    }

    private func tile(_ label: ReplayControlLabel, shortcut: KeyboardShortcuts.Name,
                      prominent: Bool = false, isActive: Bool = false, isEnabled: Bool = true,
                      action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: action) {
                HStack(spacing: 10) {
                    Image(systemName: label.symbol)
                        .font(.system(size: 20))
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(prominent ? Color.white : (isActive ? AppTheme.danger : AppTheme.accent))
                        .frame(width: 24)
                        .accessibilityHidden(true)
                    Text(label.title)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .contentTransition(.opacity)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(HomeTileButtonStyle(prominent: prominent))
            .disabled(!isEnabled)
            .help(label.title)

            if let shortcut = shortcuts[shortcut] {
                Text(shortcut)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .accessibilityLabel(String(localized: "Shortcut \(shortcut)", bundle: .localization))
            }
        }
    }

    private func copyScreenshot(_ clip: RecentClip) {
        StatusItemController.copyImageToPasteboard(clip.url)
        copiedScreenshotID = clip.id
        let copiedID = clip.id
        Task {
            try? await Task.sleep(for: .milliseconds(1200))
            if copiedScreenshotID == copiedID {
                copiedScreenshotID = nil
            }
        }
    }

    private func reloadShortcuts() {
        let names: [KeyboardShortcuts.Name] = [.saveClip, .takeScreenshot, .saveLongBuffer, .toggleRecording,
                                               .toggleSessionRecording, .toggleMicrophoneMute,
                                               .toggleSystemAudioMute, .toggleCameraOverlay]
        shortcuts = Dictionary(uniqueKeysWithValues: names.compactMap { name in
            KeyboardShortcuts.getShortcut(for: name).map { (name, $0.description) }
        })
    }
}

/// A full-width action tile: accent-filled for the primary action, otherwise a
/// quiet fill that follows the system appearance.
private struct HomeTileButtonStyle: ButtonStyle {
    let prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        TileBody(configuration: configuration, prominent: prominent)
    }

    private struct TileBody: View {
        let configuration: ButtonStyleConfiguration
        let prominent: Bool
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: AppTheme.cornerRadiusMedium, style: .continuous)
            configuration.label
                .foregroundStyle(prominent ? Color.white : AppTheme.textPrimary)
                .background {
                    if prominent {
                        shape.fill(AppTheme.horizontalAccentGradient)
                    } else {
                        shape.fill(AppTheme.backgroundSecondary)
                    }
                }
                .overlay {
                    if !prominent && (AppTheme.surfaceStyle != .glass || AppTheme.atmosphere != .native) {
                        shape.strokeBorder(AppTheme.cardBorderColor, lineWidth: 1)
                    }
                }
                .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
                .animation(.easeInOut(duration: 0.2), value: isEnabled)
        }
    }
}

/// Red foreground for the status card's buffer button, whose label draws its own
/// soft fill. Dims when pressed or disabled like the tiles, and lightens on hover.
private struct HomeStatusButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StatusBody(configuration: configuration)
    }

    private struct StatusBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .foregroundStyle(AppTheme.danger)
                .contentShape(Rectangle())
                .brightness(isHovering && isEnabled ? 0.06 : 0)
                .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
                .onHover { isHovering = $0 }
        }
    }
}

/// The status light: red while capturing, with a soft ring that pulses outward
/// so a running buffer reads as live. The pulse is skipped under Reduce Motion.
private struct StatusDot: View {
    let isLive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .fill(isLive ? AppTheme.danger : Color.secondary.opacity(0.5))
            .frame(width: 10, height: 10)
            .overlay {
                if isLive && !reduceMotion {
                    PulseRing().transition(.opacity)
                }
            }
    }

    private struct PulseRing: View {
        @State private var expanded = false

        var body: some View {
            Circle()
                .stroke(AppTheme.danger.opacity(0.5), lineWidth: 1.5)
                .scaleEffect(expanded ? 2.4 : 1)
                .opacity(expanded ? 0 : 1)
                .onAppear {
                    withAnimation(.easeOut(duration: 1.8).repeatForever(autoreverses: false)) { expanded = true }
                }
        }
    }
}

/// Subtle hover and active states for the companion status pill on the Home screen.
private struct CompanionPillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PillBody(configuration: configuration)
    }

    private struct PillBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .contentShape(Capsule())
                .brightness(isHovering && isEnabled ? 0.05 : 0)
                .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
                .onHover { isHovering = $0 }
        }
    }
}
