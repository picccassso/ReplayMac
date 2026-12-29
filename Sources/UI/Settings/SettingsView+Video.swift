import Branding
import SwiftUI
import Defaults
import Capture
import Localization

extension SettingsView {
    var isSideBySideCapture: Bool {
        captureModeRawValue == CaptureMode.dualSideBySide.rawValue
            && dualCaptureSaveModeRawValue == DualCaptureSaveMode.sideBySide.rawValue
    }

    /// The overlay only records while its feature is on in Customise Features.
    var isCameraOverlayActive: Bool {
        AppSettings.isFeatureEnabled(.cameraOverlay) && cameraOverlayEnabled
    }

    var hdrCaptureEnabled: Bool {
        captureHDR && CaptureManager.supportsHDRCapture && !isSideBySideCapture && !isCameraOverlayActive
    }

    var hdrCaptureHelp: String {
        if !CaptureManager.supportsHDRCapture {
            return String(localized: "HDR recording requires an Apple silicon Mac. This Mac records in SDR.", bundle: .localization)
        }
        if isSideBySideCapture {
            return String(localized: "Combined side-by-side video records in SDR. Choose separate files or a single display to record in HDR.", bundle: .localization)
        }
        if isCameraOverlayActive {
            return String(localized: "The camera overlay is composited in 8-bit SDR, so HDR recording is turned off while the overlay is on.", bundle: .localization)
        }
        return String(localized: "Preserves HDR highlights using 10-bit HEVC. For HDR gameplay, enable HDR on your display. Playback appearance depends on the display and player.", bundle: .localization)
    }

    var dualDisplayOptions: [DisplayOption] {
        displays.filter { $0.id != captureDisplayID }
    }

    var videoTab: some View {
        Form {
            Section {
                if AppSettings.isFeatureEnabled(.proVideo) {
                    Toggle(String(localized: "Record in HDR", bundle: .localization), isOn: $captureHDR)
                        .disabled(!CaptureManager.supportsHDRCapture || isSideBySideCapture || isCameraOverlayActive)
                    Text(hdrCaptureHelp)
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(AppTheme.textSecondary)

                    Picker(String(localized: "Codec", bundle: .localization), selection: Binding(
                        get: { hdrCaptureEnabled ? VideoCodec.hevc.rawValue : videoCodecRawValue },
                        set: { videoCodecRawValue = $0 }
                    )) {
                        ForEach(VideoCodec.allCases) { codec in
                            Text(codec.title).tag(codec.rawValue)
                        }
                    }
                    .disabled(hdrCaptureEnabled)

                    Picker(String(localized: "Capture mode", bundle: .localization), selection: $captureModeRawValue) {
                        ForEach(CaptureMode.allCases) { mode in
                            Text(mode.title).tag(mode.rawValue)
                        }
                    }

                    if captureModeRawValue == CaptureMode.dualSideBySide.rawValue {
                        Label(
                            String(localized: "Recording two displays captures and encodes twice the pixels, and the replay buffers split the memory cap between them, so each display keeps less footage.", bundle: .localization),
                            systemImage: "gauge.with.dots.needle.67percent"
                        )
                        .foregroundStyle(AppTheme.textSecondary)
                        .font(.system(size: 12, design: .rounded))
                    }
                }

                if displays.isEmpty {
                    HStack {
                        Text("Capture source", bundle: .localization)
                        Spacer()
                        Text(displayLoadError ?? String(localized: "No displays available yet", bundle: .localization))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                } else if AppSettings.isFeatureEnabled(.proVideo) && captureModeRawValue == CaptureMode.dualSideBySide.rawValue {
                    Picker(String(localized: "Display 1", bundle: .localization), selection: $captureDisplayID) {
                        ForEach(displays) { display in
                            Text(display.name).tag(display.id)
                        }
                    }

                    Picker(String(localized: "Display 2", bundle: .localization), selection: $captureDisplayID2) {
                        ForEach(dualDisplayOptions) { display in
                            Text(display.name).tag(display.id)
                        }
                    }

                    Picker(String(localized: "Save dual recording as", bundle: .localization), selection: $dualCaptureSaveModeRawValue) {
                        ForEach(DualCaptureSaveMode.allCases) { mode in
                            Text(mode.title).tag(mode.rawValue)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Capture display priority", bundle: .localization)
                                .font(.system(size: 13, weight: .medium))
                            Spacer()
                            if prioritizedDisplayOptions.count > 1 {
                                Text("Top connected display is recorded", bundle: .localization)
                                    .font(.system(size: 11))
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                        }

                        VStack(spacing: 6) {
                            ForEach(Array(prioritizedDisplayOptions.enumerated()), id: \.element.id) { index, display in
                                displayPriorityRow(index: index, display: display, count: prioritizedDisplayOptions.count)
                            }
                        }
                        .padding(8)
                        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                        Label(
                            String(localized: "When recording starts, the highest-priority connected display is captured. If disconnected, capture falls back to the next available screen automatically.", bundle: .localization),
                            systemImage: "arrow.triangle.branch"
                        )
                        .foregroundStyle(AppTheme.textSecondary)
                        .font(.system(size: 11, design: .rounded))
                    }
                }
                Toggle(String(localized: "Show cursor in recordings", bundle: .localization), isOn: $showCursorInRecording)
                Text("Hides the mouse cursor from recorded video. The cursor stays visible on your screen.", bundle: .localization)
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(AppTheme.textSecondary)

                Picker(String(localized: "Capture content", bundle: .localization), selection: $videoCaptureFilterModeRawValue) {
                    ForEach(VideoCaptureFilterMode.allCases) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }

                captureContentFilterControls
            } header: {
                Text("Capture", bundle: .localization)
            }

            Section {
                Picker(String(localized: "Resolution", bundle: .localization), selection: $captureResolutionRawValue) {
                    ForEach(captureResolutionOptions) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(effectiveVideoDimensionsLabel)
                    if let dualResolutionDetailLabel {
                        Text(dualResolutionDetailLabel)
                    }
                    Text(resolutionHelpLabel)
                }
                .foregroundStyle(AppTheme.textSecondary)
                .font(.system(size: 12, design: .rounded))

                if AppSettings.isFeatureEnabled(.proVideo) && captureResolutionRawValue == CaptureResolution.custom.rawValue {
                    Stepper(value: $customCaptureWidth, in: 640...7680, step: 16) {
                        Text("Custom width: \(customCaptureWidth)", bundle: .localization)
                    }
                    Stepper(value: $customCaptureHeight, in: 360...4320, step: 16) {
                        Text("Custom height: \(customCaptureHeight)", bundle: .localization)
                    }

                    if let customResolutionAspectLabel {
                        Label(customResolutionAspectLabel, systemImage: "aspectratio")
                            .foregroundStyle(AppTheme.textSecondary)
                            .font(.system(size: 12, design: .rounded))
                    }
                }

                Picker(String(localized: "Frame rate", bundle: .localization), selection: $frameRate) {
                    Text("30 fps").tag(30)
                    Text("60 fps").tag(60)
                    Text("120 fps").tag(120)
                }

                ForEach(encoderLoadHints, id: \.self) { hint in
                    Label(hint, systemImage: "gauge.with.dots.needle.67percent")
                        .foregroundStyle(AppTheme.textSecondary)
                        .font(.system(size: 12, design: .rounded))
                }

                if AppSettings.isFeatureEnabled(.proVideo) {
                    let guide = bitrateGuide
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Bitrate", bundle: .localization)
                            Button(String(localized: "What does bitrate do?", bundle: .localization)) { isShowingBitrateExplainer = true }
                                .buttonStyle(.link)
                                .font(.system(size: 12, design: .rounded))
                            Spacer()
                            Text(bitrateValueLabel)
                                .foregroundStyle(AppTheme.accent)
                                .fontWeight(.semibold)
                        }
                        Slider(
                            value: $bitrateSliderValue,
                            in: BitrateGuide.sliderRange,
                            step: 1,
                            label: { Text("Bitrate", bundle: .localization) },
                            onEditingChanged: handleBitrateSliderEditingChanged
                        )
                            .labelsHidden()
                            .tint(AppTheme.accent)
                            .background(BitrateSweetSpotBand(sweetSpot: guide.sweetSpot))
                            .accessibilityHint(guide.message(for: bitrateSliderValue.rounded()))
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            BitrateZoneLabel(guide: guide, bitrateMbps: bitrateSliderValue.rounded())
                            Spacer()
                            Group {
                                if isAtRecommendedBitrate {
                                    Text(recommendedBitrateLabel)
                                } else {
                                    Button(recommendedBitrateLabel, action: applyRecommendedBitrate)
                                        .buttonStyle(.link)
                                        .help(String(localized: "Set the bitrate to the recommendation", bundle: .localization))
                                }
                            }
                            .foregroundStyle(AppTheme.textSecondary)
                            .font(.system(size: 12, design: .rounded))
                            .fixedSize(horizontal: true, vertical: false)
                        }
                        BitrateCostHint(bitrateMbps: bitrateSliderValue.rounded())
                        if let bitrateScopeLabel {
                            Label(bitrateScopeLabel, systemImage: "info.circle")
                                .foregroundStyle(AppTheme.textSecondary)
                                .font(.system(size: 12, design: .rounded))
                        }
                    }
                    .sheet(isPresented: $isShowingBitrateExplainer) {
                        BitrateExplainerSheet(
                            context: bitrateExplainerContext,
                            initialMbps: bitrateSliderValue.rounded(),
                            apply: applyBitrate
                        )
                    }
                }

                Picker(String(localized: "Quality preset", bundle: .localization), selection: $qualityPresetRawValue) {
                    ForEach(QualityPreset.allCases) { preset in
                        Text(preset.title).tag(preset.rawValue)
                    }
                }
            } header: {
                Text("Encoding", bundle: .localization)
            } footer: {
                Text("Encoding changes apply automatically and reset the video replay buffer.", bundle: .localization)
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }

            if AppSettings.isFeatureEnabled(.cameraOverlay) {
                Section {
                    Toggle(String(localized: "Add camera to recordings", bundle: .localization), isOn: $cameraOverlayEnabled)

                    if cameraOverlayEnabled {
                        if cameraAccessNotDetermined {
                            Button(String(localized: "Grant Camera Access…", bundle: .localization)) {
                                Task { await requestCameraAccess() }
                            }
                        } else if cameraAccessDenied {
                            Link(
                                destination: URL(
                                    string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera"
                                )!
                            ) {
                                Label(
                                    String(localized: "Open System Settings → Privacy & Security → Camera", bundle: .localization),
                                    systemImage: "lock.shield"
                                )
                            }
                        }

                        if cameras.isEmpty {
                            if !cameraAccessNotDetermined && !cameraAccessDenied {
                                HStack {
                                    Text("Camera", bundle: .localization)
                                    Spacer()
                                    Text("No cameras detected", bundle: .localization)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                            }
                        } else {
                            Picker(String(localized: "Camera", bundle: .localization), selection: $cameraDeviceID) {
                                Text("Default", bundle: .localization).tag("")
                                ForEach(cameras) { camera in
                                    Text(camera.name).tag(camera.id)
                                }
                            }
                        }

                        Picker(String(localized: "Position", bundle: .localization), selection: $cameraPositionRawValue) {
                            ForEach(CameraOverlayPosition.allCases, id: \.rawValue) { position in
                                Text(cameraPositionTitle(position)).tag(position.rawValue)
                            }
                        }

                        Picker(String(localized: "Size", bundle: .localization), selection: $cameraSizeRawValue) {
                            ForEach(CameraOverlaySize.allCases, id: \.rawValue) { size in
                                Text(cameraSizeTitle(size)).tag(size.rawValue)
                            }
                        }

                        Picker(String(localized: "Camera resolution", bundle: .localization), selection: $cameraResolutionRawValue) {
                            ForEach(CameraCaptureResolution.allCases, id: \.rawValue) { resolution in
                                Text(resolution.rawValue).tag(resolution.rawValue)
                            }
                        }

                        Toggle(String(localized: "Border & rounded corners", bundle: .localization), isOn: $cameraBorderEnabled)
                    }
                } header: {
                    Text("Camera", bundle: .localization)
                } footer: {
                    if cameraOverlayEnabled {
                        Text("Camera access is requested only when you grant access or record with the overlay on, never at launch. Frames are processed on-device in your local recording (nothing is uploaded), macOS shows the green menu-bar camera indicator while active (it cannot be hidden), and separate dual-display files are not overlaid.", bundle: .localization)
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
            }

            if AppSettings.isFeatureEnabled(.extendedReplay) {
                Section {
                    Toggle(String(localized: "Extended replay buffer", bundle: .localization), isOn: longBufferToggleBinding)

                    Picker(String(localized: "Long buffer duration", bundle: .localization), selection: $longBufferDurationMinutes) {
                        ForEach(LongBufferDuration.allCases) { duration in
                            Text(duration.title).tag(duration.rawValue)
                        }
                    }
                    .disabled(!longBufferEnabled)

                    Label(
                        String(localized: "A second buffer, separate from the normal replay buffer that Save clip uses. To save this longer window, use the Save extended replay hotkey or its Save Last item in the menu bar.", bundle: .localization),
                        systemImage: "info.circle"
                    )
                    .foregroundStyle(AppTheme.textSecondary)
                    .font(.system(size: 12, design: .rounded))

                    Label(longBufferWarningText, systemImage: "externaldrive.badge.timemachine")
                        .foregroundStyle(longBufferEnabled ? .orange : AppTheme.textSecondary)
                        .font(.system(size: 12, design: .rounded))
                } header: {
                    Text("Long Buffer", bundle: .localization)
                }
            }

            if AppSettings.isFeatureEnabled(.systemAndFileTuning) {
                let isCapLimited = replayMemoryEstimate.isCapLimited
                Section {
                    DisclosureGroup(isExpanded: $isPerformanceExpanded) {
                        performanceControls
                    } label: {
                        HStack(spacing: 8) {
                            Text("Performance & Memory", bundle: .localization)
                            if isCapLimited {
                                Label(String(localized: "Cap too low", bundle: .localization), systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.orange)
                                    .accessibilityLabel(String(localized: "Warning: memory cap too low", bundle: .localization))
                            }
                        }
                    }
                }
                .onAppear {
                    if isCapLimited {
                        isPerformanceExpanded = true
                    }
                }
                .onChange(of: isCapLimited) { _, limited in
                    if limited {
                        isPerformanceExpanded = true
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    func cameraPositionTitle(_ position: CameraOverlayPosition) -> String {
        switch position {
        case .topLeft: return String(localized: "Top left", bundle: .localization)
        case .topRight: return String(localized: "Top right", bundle: .localization)
        case .bottomLeft: return String(localized: "Bottom left", bundle: .localization)
        case .bottomRight: return String(localized: "Bottom right", bundle: .localization)
        }
    }

    func cameraSizeTitle(_ size: CameraOverlaySize) -> String {
        switch size {
        case .small: return String(localized: "Small", bundle: .localization)
        case .medium: return String(localized: "Medium", bundle: .localization)
        case .large: return String(localized: "Large", bundle: .localization)
        }
    }

    func validateDisplay2Selection() {
        let remaining = displays.filter { $0.id != captureDisplayID }
        if !remaining.contains(where: { $0.id == captureDisplayID2 }) {
            captureDisplayID2 = remaining.first?.id ?? ""
        }
    }

    /// Notes on settings that add noticeable GPU or encoder load.
    var encoderLoadHints: [String] {
        var hints: [String] = []
        if frameRate >= 120 {
            hints.append(String(localized: "120 fps roughly doubles the encoding work and replay buffer size compared to 60 fps. Fine on most Apple silicon Macs, but it can cost game performance on older or busier ones.", bundle: .localization))
        }
        let dimensions = effectiveVideoDimensions(resolutionRawValue: captureResolutionRawValue)
        if dimensions.width * dimensions.height > 3840 * 2160 {
            hints.append(String(localized: "Recording above 4K adds GPU and encoder load. Half or a custom size is lighter if games stutter while recording.", bundle: .localization))
        }
        return hints
    }

    var longBufferToggleBinding: Binding<Bool> {
        Binding(
            get: { longBufferEnabled },
            set: { newValue in
                if newValue {
                    longBufferWarningAccepted = true
                }
                longBufferEnabled = newValue
            }
        )
    }

    var longBufferWarningText: String {
        let duration = LongBufferDuration(rawValue: longBufferDurationMinutes) ?? .fiveMinutes
        let estimatedGB = estimatedLongBufferDiskGB(minutes: duration.rawValue)
        return String(localized: "Opt-in only. Uses temporary disk space while recording, writes continuously to the SSD, and may use about \(estimatedGB) GB at your current bitrate before old segments rotate.", bundle: .localization)
    }

    func estimatedLongBufferDiskGB(minutes: Int) -> String {
        let videoMbps = bitrateMbps
        let audioMbps = (systemAudioModeBinding.wrappedValue == .off ? 0 : 0.2) + (captureMicrophone ? 0.2 : 0)
        let totalMbps = videoMbps + audioMbps
        let bytes = totalMbps * 1_000_000 / 8 * Double(minutes * 60)
        return String(format: "%.1f", bytes / 1_000_000_000)
    }

    var prioritizedDisplayOptions: [DisplayOption] {
        var result: [DisplayOption] = []
        var seen = Set<String>()
        for id in captureDisplayPriorities where !id.isEmpty {
            if let match = displays.first(where: { $0.id == id }) {
                result.append(match)
                seen.insert(id)
            }
        }
        for display in displays where !seen.contains(display.id) {
            result.append(display)
            seen.insert(display.id)
        }
        return result
    }

    @ViewBuilder
    func displayPriorityRow(index: Int, display: DisplayOption, count: Int) -> some View {
        HStack(spacing: 8) {
            Text("\(index + 1)")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(AppTheme.accent)
                .frame(width: 20, height: 20)
                .background(AppTheme.accent.opacity(0.12))
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(display.name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(display.isConnected ? AppTheme.textPrimary : AppTheme.textSecondary)
            }

            Spacer()

            if display.id == resolvedPriorityDisplay?.id {
                Text("Active", bundle: .localization)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(AppTheme.accent.opacity(0.18))
                    .foregroundStyle(AppTheme.accent)
                    .clipShape(Capsule())
            } else if display.isConnected {
                Text("Connected", bundle: .localization)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.12))
                    .foregroundStyle(AppTheme.textSecondary)
                    .clipShape(Capsule())
            } else {
                Text("Offline", bundle: .localization)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.orange.opacity(0.15))
                    .foregroundStyle(.orange)
                    .clipShape(Capsule())
            }

            HStack(spacing: 2) {
                Button {
                    moveDisplayPriority(from: index, to: index - 1)
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.borderless)
                .disabled(index == 0)

                Button {
                    moveDisplayPriority(from: index, to: index + 1)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.borderless)
                .disabled(index == count - 1)
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(display.id == resolvedPriorityDisplay?.id ? AppTheme.accent.opacity(0.06) : Color.clear)
        )
    }

    func moveDisplayPriority(from sourceIndex: Int, to destinationIndex: Int) {
        var list = prioritizedDisplayOptions.map(\.id)
        guard sourceIndex >= 0, sourceIndex < list.count,
              destinationIndex >= 0, destinationIndex < list.count,
              sourceIndex != destinationIndex else { return }

        let item = list.remove(at: sourceIndex)
        list.insert(item, at: destinationIndex)
        captureDisplayPriorities = list
        if let top = list.first {
            captureDisplayID = top
        }
    }

    // MARK: - Capture Content Filter Controls

    private var videoCaptureFilterModeEnum: VideoCaptureFilterMode {
        VideoCaptureFilterMode(rawValue: videoCaptureFilterModeRawValue) ?? .fullDisplay
    }

    @ViewBuilder
    private var captureContentFilterControls: some View {
        switch videoCaptureFilterModeEnum {
        case .fullDisplay:
            EmptyView()

        case .hideOverlays:
            Text("Hides macOS notifications, volume & mute HUDs, Control Center, Spotlight, Siri, and \(AppBranding.name)'s saved-clip thumbnail.", bundle: .localization)
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(AppTheme.textSecondary)

            Toggle(String(localized: "Hide floating notch & menu-bar utility apps", bundle: .localization), isOn: $hideFloatingUtilityApps)
            Text("Excludes menu-bar utility overlays (such as MacBook notch widgets and mic-mute badges) automatically.", bundle: .localization)
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(AppTheme.textSecondary)

            Toggle(String(localized: "Hide menu bar", bundle: .localization), isOn: $hideMenuBarInRecording)

            hiddenVideoApplicationsSubSection

        case .activeApp:
            Text("Records only the currently active app on the captured display, automatically hiding desktop, Dock, menu bar, notifications, and overlays. Non-fullscreen windows appear on a black background. System audio continues according to your Audio settings.", bundle: .localization)
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(AppTheme.textSecondary)

        case .selectedApp:
            selectedVideoApplicationControls
        }
    }

    private static let chooseVideoAppFromDiskTag = "__replaymac_choose_video_app_from_disk__"

    @ViewBuilder
    private var selectedVideoApplicationControls: some View {
        let options = selectableVideoApplications()
        Picker(String(localized: "Selected app", bundle: .localization), selection: Binding(
            get: { selectedVideoAppBundleID },
            set: { newValue in
                if newValue == Self.chooseVideoAppFromDiskTag {
                    DispatchQueue.main.async {
                        promptToChooseApp { bundleID in
                            selectedVideoAppBundleID = bundleID
                        }
                    }
                } else {
                    selectedVideoAppBundleID = newValue
                }
            }
        )) {
            if selectedVideoAppBundleID.isEmpty {
                Text("Choose an app…", bundle: .localization).tag("")
            }
            ForEach(options) { app in
                Text(app.name).tag(app.bundleID)
            }
            Divider()
            Text("Choose Application from Disk…", bundle: .localization).tag(Self.chooseVideoAppFromDiskTag)
        }

        if !selectedVideoAppBundleID.isEmpty && !AppSettings.isApplicationRunning(selectedVideoAppBundleID) {
            Label(
                String(localized: "\(AppSettings.appDisplayName(for: selectedVideoAppBundleID)) is not running. Video will stay blank until it opens on the captured display.", bundle: .localization),
                systemImage: "eye.slash"
            )
            .font(.system(size: 12, design: .rounded))
            .foregroundStyle(AppTheme.textSecondary)
        } else {
            Text("Stays locked on this app even if you switch windows. While the app isn't open on the captured display, video stays blank instead of exposing other windows. System audio continues according to your Audio settings.", bundle: .localization)
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(AppTheme.textSecondary)
        }
    }

    private var hiddenVideoApplicationsSubSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("Hidden Applications", bundle: .localization)
                    .font(.subheadline.weight(.medium))
                Spacer()
                if !hiddenVideoAppBundleIDs.isEmpty {
                    Button(String(localized: "Show All", bundle: .localization)) {
                        AppSettings.unhideAllVideoApps()
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
                Menu {
                    let running = addableHiddenVideoApps()
                    if !running.isEmpty {
                        Section(String(localized: "Running Applications", bundle: .localization)) {
                            ForEach(running) { app in
                                Button(app.name) {
                                    AppSettings.hideVideoApp(app.bundleID)
                                }
                            }
                        }
                    }
                    Section {
                        Button(String(localized: "Choose Application from Disk…", bundle: .localization)) {
                            promptToChooseApp { bundleID in
                                AppSettings.hideVideoApp(bundleID)
                            }
                        }
                    }
                } label: {
                    Label(String(localized: "Hide App…", bundle: .localization), systemImage: "plus")
                }
            }

            if hiddenVideoAppBundleIDs.isEmpty {
                Text("Optionally hide additional apps from recorded video while keeping them visible on your screen.", bundle: .localization)
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            } else {
                ForEach(hiddenVideoAppBundleIDs, id: \.self) { bundleID in
                    HStack(spacing: 8) {
                        if let icon = AppSettings.appIcon(for: bundleID) {
                            Image(nsImage: icon)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 16, height: 16)
                        }
                        Image(systemName: "eye.slash.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(AppTheme.textSecondary)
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
                            AppSettings.unhideVideoApp(bundleID)
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .help(String(localized: "Show \(AppSettings.appDisplayName(for: bundleID)) in recordings", bundle: .localization))
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func selectableVideoApplications() -> [AudioApplicationOption] {
        var combined = AppSettings.capturableRunningApplications()
        var seen = Set(combined.map { $0.bundleID.lowercased() })
        let ownID = Bundle.main.bundleIdentifier?.lowercased()

        for app in audioApplications {
            let lower = app.bundleID.lowercased()
            if lower != ownID, seen.insert(lower).inserted {
                combined.append(app)
            }
        }

        let current = selectedVideoAppBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !current.isEmpty, seen.insert(current.lowercased()).inserted {
            combined.append(
                AudioApplicationOption(
                    bundleID: current,
                    name: String(localized: "\(AppSettings.appDisplayName(for: current)) (Not running)", bundle: .localization)
                )
            )
        }
        return combined.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func addableHiddenVideoApps() -> [AudioApplicationOption] {
        var combined = AppSettings.capturableRunningApplications(excluding: hiddenVideoAppBundleIDs)
        var seen = Set(combined.map { $0.bundleID.lowercased() })
        let hiddenSet = Set(hiddenVideoAppBundleIDs.map { $0.lowercased() })
        let ownID = Bundle.main.bundleIdentifier?.lowercased()

        for app in audioApplications {
            let lower = app.bundleID.lowercased()
            if lower != ownID, !hiddenSet.contains(lower), seen.insert(lower).inserted {
                combined.append(app)
            }
        }
        return combined.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
