import AppKit
import Localization
import SwiftUI

/// One Trim & Export window per clip. Closing the window ends that edit; an
/// export already running continues in the app-owned coordinator.
@MainActor
final class ClipEditorWindowController: NSWindowController, NSWindowDelegate {
    private static var windows: [URL: ClipEditorWindowController] = [:]
    private static let savedFrameName = "ReplayMacTrimExport"
    private let session: ClipEditorSession
    private weak var state: MainWindowState?
    private var fullScreenTransition = false

    static func show(session: ClipEditorSession, state: MainWindowState) {
        let key = ExternalVideoOpenPolicy.canonicalURL(for: session.url)
        let controller = windows[key] ?? {
            let controller = ClipEditorWindowController(session: session, state: state)
            windows[key] = controller
            return controller
        }()
        controller.window?.deminiaturize(nil)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    private init(session: ClipEditorSession, state: MainWindowState) {
        self.session = session
        self.state = state
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.title = String(localized: "Trim & Export — \(session.url.lastPathComponent)", bundle: .localization)
        // The translucent backdrop runs under the title bar, as in the main window.
        // A clear window background lets the backdrop show the desktop fully.
        window.titlebarAppearsTransparent = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.isReleasedWhenClosed = false
        let editor = ClipTrimView(session: session, exports: session.exports) { [weak self] in self?.close() }
            .background(ThemedEditorBackdrop().ignoresSafeArea())
            .themedWindowRoot()
        window.contentViewController = NSHostingController(rootView: editor)
        window.addTitlebarAccessoryViewController(Self.overviewHelpAccessory())
        let titleBarHeight = window.frame.height - window.contentRect(forFrameRect: window.frame).height
        let screen = NSScreen.main ?? NSScreen.screens.first
        if let visible = screen?.visibleFrame {
            window.setContentSize(NSSize(width: min(1280, visible.width * 0.9),
                                         height: min(800, visible.height * 0.9)))
        }
        window.center()
        _ = window.setFrameUsingName(Self.savedFrameName)
        let restoredScreen = NSScreen.screens.max { lhs, rhs in
            let left = window.frame.intersection(lhs.visibleFrame)
            let right = window.frame.intersection(rhs.visibleFrame)
            return (left.isNull ? 0 : left.width * left.height) < (right.isNull ? 0 : right.width * right.height)
        }
        let screenWithOverlap = restoredScreen.flatMap { window.frame.intersects($0.visibleFrame) ? $0 : nil }
        if let visible = (screenWithOverlap ?? screen)?.visibleFrame {
            window.contentMinSize = NSSize(width: min(960, visible.width),
                                           height: min(640, max(1, visible.height - titleBarHeight)))
            let targetFrame = Self.cascadedFrame(
                for: MainWindowGeometry.visibleFrame(window.frame, within: visible),
                within: visible
            )
            window.setFrame(targetFrame, display: false)
        }
        window.delegate = self
    }

    /// Offsets a newly opened editor window when another editor already sits at
    /// the exact same position (for example, opening multiple clips via Finder).
    private static func cascadedFrame(for initial: NSRect, within visible: NSRect) -> NSRect {
        let existingOrigins = windows.values.compactMap { $0.window?.frame.origin }
        var frame = initial
        let step: CGFloat = 24
        for _ in 0..<12 {
            let overlaps = existingOrigins.contains { origin in
                abs(origin.x - frame.origin.x) < 8 && abs(origin.y - frame.origin.y) < 8
            }
            guard overlaps else { break }
            frame.origin.x += step
            frame.origin.y -= step
            frame = MainWindowGeometry.visibleFrame(frame, within: visible)
        }
        return frame
    }

    required init?(coder: NSCoder) { nil }

    /// The editor-wide help sits at the trailing end of the title bar, beside
    /// the window's title, rather than in the crop controls.
    private static func overviewHelpAccessory() -> NSTitlebarAccessoryViewController {
        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .trailing
        let button = NSHostingView(rootView: TrimHelpButton(text: ClipTrimView.overviewHelp, arrowEdge: .bottom)
            .padding(.horizontal, 12)
            .frame(maxHeight: .infinity))
        button.frame = NSRect(origin: .zero, size: NSSize(width: button.fittingSize.width, height: 28))
        accessory.view = button
        return accessory
    }

    // A shared autosave name can belong to only one live NSWindow. Save explicitly
    // so every editor window remembers the last ordinary window frame.
    private func saveFrame() {
        guard !fullScreenTransition, let window,
              !window.styleMask.contains(.fullScreen) else { return }
        window.saveFrame(usingName: Self.savedFrameName)
    }

    func windowDidMove(_ notification: Notification) { saveFrame() }
    func windowDidResize(_ notification: Notification) { saveFrame() }
    func windowWillEnterFullScreen(_ notification: Notification) { fullScreenTransition = true }
    func windowDidExitFullScreen(_ notification: Notification) {
        fullScreenTransition = false
        saveFrame()
    }
    func windowDidMiniaturize(_ notification: Notification) { session.pause() }
    func windowDidDeminiaturize(_ notification: Notification) { session.isVisible = true }

    func windowWillClose(_ notification: Notification) {
        saveFrame()
        Self.windows.removeValue(forKey: ExternalVideoOpenPolicy.canonicalURL(for: session.url))
        state?.closeEditor(session.url)
        // Release the hosting view and its player even if an asynchronous callback still
        // retains the controller until the end of this run-loop iteration.
        window?.contentViewController = nil
    }
}

/// The translucent, desktop-tinted material behind the main window's sidebar.
/// It stays translucent while another app is in front, so the editor keeps its
/// look on a second screen. A system material, so Reduce Transparency and
/// Increase Contrast make it opaque automatically.
/// Renders either a solid themed canvas (when Solid Matte or a custom atmosphere is
/// active) or the translucent desktop-tinted sidebar material.
private struct ThemedEditorBackdrop: View {
    @ObservedObject private var themeController = ThemeController.shared

    var body: some View {
        let _ = themeController.revision
        if AppTheme.surfaceStyle == .matte {
            AppTheme.backgroundPrimary
        } else if AppTheme.atmosphere != .native {
            ZStack {
                WindowBackdrop()
                AppTheme.backgroundPrimary.opacity(AppTheme.surfaceStyle == .tintedGlass ? 0.82 : 0.6)
            }
        } else {
            WindowBackdrop()
        }
    }
}

private struct WindowBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
