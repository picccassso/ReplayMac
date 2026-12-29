import AppKit
import Branding
import CompanionServer
import Localization
import SwiftUI

public struct MainWindowView: View {
    @ObservedObject private var state: MainWindowState
    @ObservedObject private var exports: ClipExportCoordinator
    @ObservedObject private var companionServer = CompanionServer.shared
    @ObservedObject private var themeController = ThemeController.shared
    private let menuBar: MenuBarState
    @Environment(\.accessibilityShowBorders) private var showBorders
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    public init(state: MainWindowState, menuBar: MenuBarState) {
        self.state = state
        self.exports = state.exports
        self.menuBar = menuBar
    }

    public var body: some View {
        let _ = themeController.revision
        // The sidebar is always shown at a fixed width; it cannot be collapsed
        // or resized, so its layout never needs adjusting.
        NavigationSplitView(columnVisibility: .constant(.all)) {
            sidebar
                .navigationSplitViewColumnWidth(Self.sidebarWidth)
                .background(SidebarWidthLock(width: Self.sidebarWidth))
                .toolbar(removing: .sidebarToggle)
        } detail: {
            detail
                .navigationTitle(pageTitle)
                .toolbar { detailToolbar }
        }
        .themedWindowRoot()
        .sheet(isPresented: $state.isPresentingFeatureCustomiser) {
            FeatureCustomiserSheet()
        }
        .sheet(isPresented: $state.isPresentingScreenshotFolderPrompt) {
            ScreenshotFolderPromptSheet()
        }
    }

    // MARK: Sidebar

    private static let sidebarWidth: CGFloat = 220

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The app's own icon, so each edition shows its own artwork. The
            // icon's built-in margin keeps the name aligned with the row labels.
            HStack(spacing: 6) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 26, height: 26)
                Text(AppBranding.name)
                    .font(.system(size: 17, weight: .bold, design: .rounded))
            }
            .padding(.leading, 10)
            .padding(.trailing, 12)
            // Clears the traffic lights, which full screen hides.
            .padding(.top, state.isFullScreen ? 20 : 52)
            .padding(.bottom, 22)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(AppBranding.name)

            ForEach([MainWindowPage.home, .library]) { page in
                sidebarRow(page.title, icon: page.icon,
                           isSelected: state.page == page) { state.select(page) }
            }

            Text("SETTINGS", bundle: .localization)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
                .padding(.top, 24)
                .padding(.bottom, 8)
                .accessibilityAddTraits(.isHeader)
            ForEach(state.visibleSettingsPages) { page in
                let isCompanionConnected = page == .companion && companionServer.connectedClientsCount > 0
                sidebarRow(page.title, icon: page.icon,
                           isIndicatorActive: isCompanionConnected,
                           isSelected: state.page == page) { state.select(page) }
            }
            Spacer(minLength: 0)
            sidebarFooter
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(sidebarBackdrop)
        .ignoresSafeArea(.container, edges: .top)
    }

    private var sidebarBackdrop: Color {
        switch AppTheme.surfaceStyle {
        case .matte:
            return AppTheme.backgroundPrimary
        case .tintedGlass:
            return AppTheme.atmosphere == .native
                ? AppTheme.accent.opacity(0.05)
                : AppTheme.backgroundPrimary.opacity(0.75)
        case .glass:
            return AppTheme.atmosphere == .native
                ? .clear
                : AppTheme.backgroundPrimary.opacity(0.45)
        }
    }

    private var sidebarFooter: some View {
        Button {
            state.isPresentingFeatureCustomiser = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: AppSettings.experiencePreset.icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 1) {
                    Text("\(AppSettings.experiencePreset.title) Mode", bundle: .localization)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("Customise…", bundle: .localization)
                        .font(.system(size: 9, design: .rounded))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(AppTheme.accent.opacity(0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(AppTheme.accent.opacity(0.18), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
        .padding(.bottom, 12)
        .help(String(localized: "Choose experience preset or customise feature modules", bundle: .localization))
        .accessibilityLabel(String(localized: "App experience: \(AppSettings.experiencePreset.title) Mode, click to customise", bundle: .localization))
    }

    private func sidebarRow(_ title: String, detail: String? = nil, icon: String,
                            isIndicatorActive: Bool = false,
                            isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    if let detail {
                        Text(detail)
                            .font(.system(size: 10, design: .rounded))
                            .foregroundStyle(.secondary)
                            .truncationMode(.middle)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if isIndicatorActive {
                    Circle()
                        .fill(AppTheme.success)
                        .frame(width: 6, height: 6)
                }
            }
            .font(.system(size: 13, weight: isSelected ? .semibold : .medium, design: .rounded))
            .foregroundStyle(isSelected ? AppTheme.accent : AppTheme.textPrimary)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
            .background(isSelected ? AppTheme.accent.opacity(contrast == .increased ? 0.25 : 0.15) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                if showBorders || (contrast == .increased && isSelected) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.primary, lineWidth: 1)
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.vertical, 2)
        .accessibilityLabel(
            detail.map { "\(title), \($0)" }
                ?? (isIndicatorActive
                    ? String(localized: "\(title), connected", bundle: .localization)
                    : title)
        )
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: Detail

    private var detail: some View {
        ZStack {
            ClipLibraryView(windowState: state)
                .opacity(state.isLibraryFrontmost ? 1 : 0)
                .allowsHitTesting(state.isLibraryFrontmost)
                .disabled(!state.isLibraryFrontmost)
                .accessibilityHidden(!state.isLibraryFrontmost)
            if state.isLibraryFrontmost {
                // Search and library actions live in the window toolbar, so they
                // are attached only while the library is the visible page.
                ClipLibraryToolbarHost(state: state.library)
            }
            if state.hasVisitedSettings {
                SettingsView(selectedTab: $state.settingsTab,
                             isPresentingCustomiser: $state.isPresentingFeatureCustomiser,
                             isPresentingManageProfiles: $state.isPresentingManageProfiles,
                             isVisible: state.isSettingsPage && state.isWindowVisible)
                    .opacity(state.isSettingsPage ? 1 : 0)
                    .allowsHitTesting(state.isSettingsPage)
                    .disabled(!state.isSettingsPage)
                    .accessibilityHidden(!state.isSettingsPage)
            }
            if state.page == .home && state.isWindowVisible {
                HomeView(windowState: state, menuBar: menuBar)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            (AppTheme.atmosphere == .native && AppTheme.surfaceStyle == .glass)
                ? Color.clear
                : AppTheme.backgroundPrimary
        )
        .overlay(alignment: .topTrailing) { statusToast }
    }

    private var pageTitle: String { state.page.title }

    @ToolbarContentBuilder
    private var detailToolbar: some ToolbarContent {
        // A persistent toolbar item ensures macOS keeps the window toolbar
        // at the exact same height across all pages without collapsing.
        ToolbarItem(placement: .automatic) {
            Color.clear.frame(width: 0, height: 0)
        }
    }

    // MARK: Floating status

    private var toastAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.28, dampingFraction: 0.86)
    }

    private var statusToast: some View {
        Group {
            if state.showsMainWindowExportStatus {
                GlassGroup(spacing: 8) {
                    exportStatus
                }
                .frame(maxWidth: 540, alignment: .trailing)
                .padding(.top, 12)
                .padding(.horizontal, 16)
                .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(toastAnimation, value: state.showsMainWindowExportStatus)
        .animation(toastAnimation, value: exports.isBusy)
    }

    private var exportCompleteLabel: String {
        if let filename = exports.completedURL?.lastPathComponent, !filename.isEmpty {
            return String(localized: "Exported \(filename)", bundle: .localization)
        }
        return String(localized: "Export complete", bundle: .localization)
    }

    private var exportStatus: some View {
        HStack(spacing: 10) {
            if exports.isBusy {
                if let progress = exports.progress {
                    ProgressView(value: progress).frame(width: 84)
                } else {
                    ProgressView().controlSize(.small)
                }
                Text(exports.title)
                    .fontWeight(.medium)
                    .fixedSize()
                if let source = exports.sourceURL {
                    Text(source.lastPathComponent)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Button(String(localized: "Cancel", bundle: .localization)) { exports.cancel() }
                    .fixedSize()
                    .help(String(localized: "Cancel Export", bundle: .localization))
                    .accessibilityLabel(String(localized: "Cancel Export", bundle: .localization))
            } else {
                let isError = exports.errorMessage != nil
                Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(isError ? .orange : AppTheme.success)
                if let errorMessage = exports.errorMessage {
                    Text(errorMessage)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                } else {
                    Text(exportCompleteLabel)
                        .fontWeight(.medium)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if let url = exports.completedURL {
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
                    .fixedSize()
                    .help(String(localized: "Copy exported file to clipboard", bundle: .localization))

                    Button(String(localized: "Show in Finder", bundle: .localization)) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                        exports.dismissResult()
                    }
                    .fixedSize()
                }
                Button { exports.dismissResult() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .fixedSize()
                    .help(String(localized: "Dismiss export result", bundle: .localization))
                    .accessibilityLabel(String(localized: "Dismiss export result", bundle: .localization))
            }
        }
        .floatingPill()
        .onHover { exports.setAutoDismissPaused($0, source: ClipExportCoordinator.mainWindowPauseSource) }
        .onDisappear { exports.setAutoDismissPaused(false, source: ClipExportCoordinator.mainWindowPauseSource) }
    }
}

/// Pins the sidebar's split view item to a fixed width. On macOS, SwiftUI's
/// `navigationSplitViewColumnWidth(min:ideal:max:)` leaves the AppKit item
/// resizable, so the limits are set on the item itself, and reapplied on
/// layout in case SwiftUI resets them.
private struct SidebarWidthLock: NSViewRepresentable {
    let width: CGFloat

    func makeNSView(context: Context) -> LockView {
        let view = LockView()
        view.width = width
        return view
    }

    func updateNSView(_ view: LockView, context: Context) {
        view.width = width
        view.needsLayout = true
    }

    final class LockView: NSView {
        var width: CGFloat = 0

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyLock()
        }

        override func layout() {
            super.layout()
            applyLock()
        }

        private func applyLock() {
            var ancestor = superview
            while let view = ancestor, !(view is NSSplitView) { ancestor = view.superview }
            guard let splitView = ancestor as? NSSplitView,
                  let controller = splitView.delegate as? NSSplitViewController,
                  let item = controller.splitViewItems.first,
                  item.minimumThickness != width || item.maximumThickness != width || item.canCollapse
            else { return }
            item.minimumThickness = width
            item.maximumThickness = width
            item.canCollapse = false
        }
    }
}
