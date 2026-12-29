import SwiftUI
import AppKit
@preconcurrency import AVFoundation
import AVKit
import Localization
import Save
import UniformTypeIdentifiers

struct ClipTrimView: View {
    /// Shown from the window's title bar, as it covers the whole editor.
    static var overviewHelp: String {
        String(localized: "Crop the picture, select a time range, then choose your export settings. Save exports an MP4; Export GIF creates a looping image without audio.", bundle: .localization)
    }

    @ObservedObject var session: ClipEditorSession
    @ObservedObject var exports: ClipExportCoordinator
    let onClose: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var showsExportResultBanner: Bool {
        !exports.isBusy
            && exports.resultOrigin == .editor
            && exports.resultSourceURL == ExternalVideoOpenPolicy.canonicalURL(for: session.url)
            && (exports.completedURL != nil || exports.errorMessage != nil)
    }

    private var exportBannerPauseSource: String {
        ClipExportCoordinator.editorPauseSource(for: session.url)
    }

    var body: some View {
        HStack(spacing: 0) {
            workspace
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Runs under the title bar with the sidebar's fill, so the line meets the top edge.
            Divider()
                .ignoresSafeArea(edges: .top)
            sidebar
                .frame(width: 352)
                .background(AppTheme.backgroundSecondary)
        }
        .tint(AppTheme.accent)
        .onAppear { session.isVisible = true }
        .onChange(of: session.selectedAudioTrackID) { _, newValue in
            ClipAudioTracks.apply(selection: newValue, choices: session.audioTrackChoices, to: session.player?.currentItem)
        }
        .onChange(of: session.cropAspect) { _, newValue in
            guard newValue != .free else { return }
            session.cropRect = newValue.cropRect(for: session.videoDisplaySize)
        }
        .onChange(of: session.exportResolution) { _, newValue in
            if newValue != .source && session.exportQuality == .source {
                session.exportQuality = .balanced
            }
        }
        .onChange(of: session.exportQuality) { _, newValue in
            if newValue == .source && session.exportResolution != .source {
                session.exportResolution = .source
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { notification in
            guard let endedItem = notification.object as? AVPlayerItem,
                  endedItem === session.player?.currentItem else {
                return
            }
            if !session.editingRange { session.loopSelectedPreview() }
        }
        .task(id: session.estimateRequest) {
            await session.updateGIFEstimate()
        }
        .onChange(of: session.isBusy) { _, busy in
            if busy { session.gifEstimateGeneration.invalidate() }
        }
        .onDisappear { session.pause() }
    }

    private var workspace: some View {
        // The window title and subtitle already name the editor and clip.
        VStack(spacing: 12) {
            cropControls
            GeometryReader { proxy in
                ZStack {
                    Color.black
                    if let player = session.player {
                        TrimPlayerView(player: player, cropEnabled: session.cropEnabled,
                                       cropRect: $session.cropRect, videoSize: session.videoDisplaySize,
                                       isBusy: session.isBusy, onManualChange: { session.cropAspect = .free })
                    } else if let loadError = session.loadErrorMessage {
                        VStack(spacing: 12) {
                            Image(systemName: "film.slash")
                                .font(.system(size: 32))
                                .foregroundStyle(.secondary)
                            Text("Unable to Open Video", bundle: .localization)
                                .font(.headline)
                                .foregroundStyle(.white)
                            Text(loadError)
                                .font(.system(size: 12))
                                .foregroundStyle(.white.opacity(0.75))
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 340)
                            Button(String(localized: "Close", bundle: .localization), action: onClose)
                                .controlSize(.regular)
                                .padding(.top, 4)
                        }
                        .padding(24)
                    } else {
                        ProgressView(String(localized: "Loading clip…", bundle: .localization))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipShape(RoundedRectangle(cornerRadius: AppTheme.cornerRadiusMedium))
            }
            TrimRangeSelector(start: $session.trimStart, end: $session.trimEnd,
                              bounds: 0...max(session.duration, 0.1),
                              onSeek: session.seek, onEditingChanged: session.rangeEditingChanged,
                              editableTimes: true)
                .padding(12)
                // The same Liquid Glass as the library's floating bars, following
                // the user's glass appearance setting.
                .glassPanel(cornerRadius: AppTheme.cornerRadiusMedium)
                .disabled(session.isBusy || session.duration <= 0)
        }
        .padding(16)
    }

    private var cropControls: some View {
        HStack(spacing: 8) {
            Toggle(String(localized: "Crop", bundle: .localization), isOn: $session.cropEnabled)
                .toggleStyle(.switch)
                .controlSize(.small)
                .fixedSize()
            TrimHelpButton(text: String(localized: "Crop both MP4 and GIF exports to the selected area. Drag the centre to move it and the edges to resize it. Turning Crop off retains your selection.", bundle: .localization),
                           arrowEdge: .bottom)
            if session.cropEnabled {
                Text("\(Int((session.cropRect.width * 100).rounded()))% × \(Int((session.cropRect.height * 100).rounded()))%")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Picker(String(localized: "Crop aspect ratio", bundle: .localization), selection: $session.cropAspect) {
                    ForEach(CropAspectPreset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: .infinity)
                Button(String(localized: "Reset", bundle: .localization), systemImage: "arrow.counterclockwise") {
                    session.cropAspect = .free
                    session.cropRect = NormalizedVideoCrop.fullFrame.rect
                }
                .controlSize(.small)
                .fixedSize()
                .help(String(localized: "Reset the crop to the full picture", bundle: .localization))
            } else {
                Spacer()
            }
        }
        .font(.system(size: 12))
        .disabled(session.isBusy || session.duration <= 0)
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        sectionHeading(String(localized: "Resolution", bundle: .localization), icon: "rectangle.arrowtriangle.2.outward",
                                       detail: "\(Int(session.exportOutputSize.width)) × \(Int(session.exportOutputSize.height))",
                                       help: String(localized: "Fit the video or crop within the selected resolution, preserving its aspect ratio. Smaller videos are never upscaled. Original retains the crop’s original dimensions.", bundle: .localization))
                        fittingPicker {
                            Picker(String(localized: "Export resolution", bundle: .localization), selection: $session.exportResolution) {
                                ForEach(TrimExportResolution.allCases) { resolution in
                                    Text(resolution.title).tag(resolution)
                                }
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        sectionHeading(String(localized: "Quality", bundle: .localization), icon: "slider.horizontal.3", detail: bitrateLabel,
                                       help: String(localized: "Source uses fast passthrough when possible. Cropping may require re-encoding. Compact, Balanced, and High export HEVC with increasing target bitrates. Choosing a smaller resolution selects Balanced when Source was selected.", bundle: .localization))
                        fittingPicker {
                            Picker(String(localized: "Export quality", bundle: .localization), selection: $session.exportQuality) {
                                ForEach(TrimExportQuality.allCases) { quality in
                                    Text(quality.title).tag(quality)
                                        .disabled(quality == .source && session.exportResolution != .source)
                                }
                            }
                        }
                    }
                    if !session.audioTrackChoices.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            sectionHeading(String(localized: "Audio", bundle: .localization), icon: "speaker.wave.2",
                                           help: String(localized: "Choose the tracks you hear in the preview and keep in the MP4. All Tracks retains every track. GIFs have no audio.", bundle: .localization))
                            Picker(String(localized: "Audio track", bundle: .localization), selection: $session.selectedAudioTrackID) {
                                Text("All Tracks", bundle: .localization).tag(AudioTrackChoice.allTracksID)
                                ForEach(session.audioTrackChoices) { choice in
                                    Text(choice.label).tag(choice.id)
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    Divider()
                    gifControls
                }
                .padding(16)
                .disabled(session.isBusy || session.duration <= 0)
            }
            VStack(alignment: .leading, spacing: 12) {
                if let errorMessage = session.errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                }
                if showsExportResultBanner {
                    exportResultBanner
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98)))
                }
                estimateSummary
                if session.isBusy, let progress = exports.progress {
                    ProgressView(value: progress)
                }
                Divider()
                HStack {
                    if session.isBusy {
                        Button(String(localized: "Cancel Export", bundle: .localization)) {
                            exports.cancel()
                        }
                        .controlSize(.small)
                    }
                    Spacer(minLength: 0)
                    Button(String(localized: "Done", bundle: .localization), action: onClose)
                        .disabled(session.isBusy)
                    Button {
                        session.exportTrimmedClip()
                    } label: {
                        if session.isExporting {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Save", bundle: .localization)
                        }
                    }
                    .buttonStyle(AccentButtonStyle())
                    .tint(AppTheme.accent)
                    .disabled(session.isBusy || session.duration <= 0 || session.trimEnd <= session.trimStart)
                    .keyboardShortcut(.defaultAction)
                    .help(String(localized: "Save the selected range as an MP4", bundle: .localization))
                }
            }
            .padding(16)
            .animation(reduceMotion ? .easeInOut(duration: 0.15) : .easeOut(duration: 0.2), value: showsExportResultBanner)
        }
        .tint(AppTheme.accent)
    }

    /// Segmented when it fits the sidebar, otherwise a pop-up menu. A segmented
    /// control cannot shrink below its labels, and one wider than the sidebar
    /// widens the whole scroll column, pushing the help buttons out of view.
    private func fittingPicker<Content: View>(@ViewBuilder _ picker: () -> Content) -> some View {
        let picker = picker()
        return ViewThatFits(in: .horizontal) {
            picker.pickerStyle(.segmented)
            picker.pickerStyle(.menu)
        }
        .labelsHidden()
    }

    private var bitrateLabel: String? {
        session.exportQuality.videoBitrateMbps(for: session.exportOutputSize)
            .map { "HEVC | \(String(format: "%.3g", $0)) Mbps" }
    }

    private func sectionHeading(_ title: String, icon: String, detail: String? = nil,
                                help: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).foregroundStyle(AppTheme.accent)
            Text(title).fontWeight(.medium)
            if let detail {
                Text(detail).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
            }
            Spacer(minLength: 0)
            TrimHelpButton(text: help, arrowEdge: .leading)
        }
        .font(.system(size: 11))
    }

    private var exportResultBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: exports.errorMessage == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(exports.errorMessage == nil ? AppTheme.success : .orange)
                if let errorMessage = exports.errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.orange)
                        .lineLimit(3)
                        .textSelection(.enabled)
                } else {
                    let label = exports.completedURL.map {
                        String(localized: "Exported \($0.lastPathComponent)", bundle: .localization)
                    } ?? String(localized: "Export complete", bundle: .localization)
                    Text(label)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Button { exports.dismissResult() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.borderless)
                .help(String(localized: "Dismiss export result", bundle: .localization))
                .accessibilityLabel(String(localized: "Dismiss export result", bundle: .localization))
            }
            if let completedURL = exports.completedURL {
                HStack(spacing: 8) {
                    Button {
                        exports.copyCompletedFile()
                    } label: {
                        Label(
                            exports.didCopyCompletedFile
                                ? String(localized: "Copied", bundle: .localization)
                                : String(localized: "Copy", bundle: .localization),
                            systemImage: exports.didCopyCompletedFile ? "checkmark" : "doc.on.doc"
                        )
                    }
                    .controlSize(.small)
                    .help(String(localized: "Copy exported file to clipboard", bundle: .localization))

                    Button(String(localized: "Show in Finder", bundle: .localization)) {
                        NSWorkspace.shared.activateFileViewerSelecting([completedURL])
                        exports.dismissResult()
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: AppTheme.cornerRadiusSmall)
                .fill(AppTheme.backgroundPrimary.opacity(0.6))
        )
        .onHover { exports.setAutoDismissPaused($0, source: exportBannerPauseSource) }
        .onDisappear { exports.setAutoDismissPaused(false, source: exportBannerPauseSource) }
    }

    private var estimateSummary: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionHeading(String(localized: "Estimated size", bundle: .localization), icon: "externaldrive",
                           help: String(localized: "This approximate MP4 size includes retained audio and container headroom. Source uses the original file’s average bitrate and may differ after cropping or selecting audio. The 100 MB marker is a reference, not a guaranteed upload limit.", bundle: .localization))
            if session.estimatedExportBytes > 0 {
                let fits = session.estimatedExportBytes <= TrimExportEstimate.discordLimitBytes
                Label(
                    fits
                        ? String(localized: "At or below 100 MB", bundle: .localization)
                        : String(localized: "Over 100 MB", bundle: .localization),
                    systemImage: fits ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                )
                    .font(.system(size: 11))
                    .foregroundStyle(fits ? Color.green : Color.orange)
                Text("~" + ByteCountFormatter.string(fromByteCount: session.estimatedExportBytes, countStyle: .decimal))
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(fits ? AppTheme.accent : .orange)
            } else {
                Text("Estimate unavailable", bundle: .localization).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
    }

    private var gifControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Button {
                    session.gifExpanded.toggle()
                } label: {
                    HStack {
                        Label {
                            Text("Export a GIF", bundle: .localization)
                        } icon: {
                            // Accent while expanded to show the GIF export is active.
                            Image(systemName: "photo.stack")
                                .foregroundStyle(session.gifExpanded ? AppTheme.accent : AppTheme.textSecondary)
                        }
                        Spacer()
                        Image(systemName: session.gifExpanded ? "chevron.up" : "chevron.down")
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Export a GIF", bundle: .localization))
                .accessibilityValue(
                    session.gifExpanded
                        ? String(localized: "Expanded", bundle: .localization)
                        : String(localized: "Collapsed", bundle: .localization)
                )
                TrimHelpButton(text: String(localized: "Export the selected range and crop as a looping GIF without audio. GIF size is independent of MP4 resolution and quality. The approximate estimate samples image content; the final file size can differ.", bundle: .localization),
                               arrowEdge: .leading)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(session.gifExpanded ? AppTheme.textPrimary : AppTheme.textSecondary)
            if session.gifExpanded {
                Picker(String(localized: "GIF size", bundle: .localization), selection: $session.gifWidth) {
                    ForEach(GIFWidth.allCases) { width in Text(width.title).tag(width) }
                }
                .labelsHidden()
                Text(session.gifEstimateLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(session.gifEstimateLabel)
                Button {
                    session.exportGIF()
                } label: {
                    HStack {
                        Spacer()
                        if session.isExportingGIF {
                            ProgressView().controlSize(.small)
                        } else {
                            Label(String(localized: "Export GIF", bundle: .localization), systemImage: "photo.stack")
                        }
                        Spacer()
                    }
                }
                .disabled(session.isBusy || session.trimEnd <= session.trimStart)
            }
        }
    }

}

struct TrimHelpButton: View {
    let text: String
    /// Where the popover opens. Buttons near a window edge open inwards.
    var arrowEdge: Edge = .top
    @State private var presented = false

    var body: some View {
        Button { presented.toggle() } label: {
            Image(systemName: "questionmark.circle")
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help(text)
        .accessibilityLabel(String(localized: "Help", bundle: .localization))
        .accessibilityHint(text)
        .popover(isPresented: $presented, arrowEdge: arrowEdge) {
            // Wrap at a fixed width before sizing, so the popover is never
            // narrower than its text, and draw an opaque background so the
            // controls underneath do not show through the help text.
            Text(text)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 260, alignment: .leading)
                .padding(14)
                .presentationBackground(Color(nsColor: .windowBackgroundColor))
        }
    }
}
