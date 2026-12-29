import SwiftUI
import AppKit
@preconcurrency import AVFoundation
import ImageIO
import Localization

private struct CardPosterBox: @unchecked Sendable {
    let image: CGImage?
}

@MainActor
final class SavedClipCardModel: ObservableObject {
    @Published private(set) var url: URL?
    @Published private(set) var poster: NSImage?
    @Published private(set) var duration: Double?
    @Published var isHovered = false
    @Published var showsCopied = false
    private var loadTask: Task<Void, Never>?

    static func isGIF(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "gif"
    }

    static func isScreenshot(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ext == "png" || ext == "jpg" || ext == "jpeg" || ext == "heic"
    }

    var isGIF: Bool {
        url.map(Self.isGIF) ?? false
    }

    var isScreenshot: Bool {
        url.map(Self.isScreenshot) ?? false
    }

    var canTrim: Bool {
        url != nil && !isGIF && !isScreenshot
    }

    var badgeText: String? {
        if isGIF { return "GIF" }
        if isScreenshot { return "PNG" }
        return duration.map(MenuBarState.formattedDuration)
    }

    func load(_ url: URL) {
        loadTask?.cancel()
        self.url = url
        poster = nil
        duration = nil
        showsCopied = false
        loadTask = Task { [weak self] in
            if Self.isGIF(url) || Self.isScreenshot(url) {
                let box = await Task.detached(priority: .userInitiated) {
                    Self.loadImagePoster(from: url)
                }.value
                guard !Task.isCancelled, let image = box.image else { return }
                self?.poster = NSImage(cgImage: image, size: .zero)
                return
            }

            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }

            let asset = AVURLAsset(url: url)
            let loaded = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
            let seconds = loaded.isFinite ? max(loaded, 0) : 0
            guard !Task.isCancelled else { return }
            self?.duration = seconds > 0 ? seconds : nil

            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 520, height: 520)
            // Replay saves end on the moment that was clipped, so show a frame near the end.
            let time = CMTime(seconds: max(0, seconds - 1), preferredTimescale: 600)
            guard let image = try? await generator.image(at: time).image, !Task.isCancelled else { return }
            self?.poster = NSImage(cgImage: image, size: .zero)
        }
    }

    private nonisolated static func loadImagePoster(from url: URL) -> CardPosterBox {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return CardPosterBox(image: nil)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 520,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(source, 0, nil)
        return CardPosterBox(image: image)
    }

    func reset() {
        loadTask?.cancel()
        url = nil
        poster = nil
        duration = nil
        isHovered = false
        showsCopied = false
    }
}

struct SavedClipCard: View {
    @ObservedObject var model: SavedClipCardModel
    let onClose: () -> Void
    let onReveal: (URL) -> Void
    let onCopy: (URL) -> Void
    let onTrim: (URL) -> Void

    private let shape = RoundedRectangle(cornerRadius: AppTheme.cornerRadiusLarge, style: .continuous)

    var body: some View {
        ZStack {
            poster
            if model.isHovered || model.showsCopied {
                Color.black.opacity(0.35)
                centerActions
            }
        }
        .overlay(alignment: .topLeading) {
            if model.isHovered {
                cornerButton("xmark", help: String(localized: "Close", bundle: .localization), action: onClose)
            }
        }
        .overlay(alignment: .topTrailing) {
            if model.isHovered, let url = model.url {
                cornerButton("folder", help: String(localized: "Show in Finder", bundle: .localization)) { onReveal(url) }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let badge = model.badgeText {
                Text(badge)
                    .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(8)
            }
        }
        .frame(width: ClipThumbnailPanelController.cardSize.width,
               height: ClipThumbnailPanelController.cardSize.height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(AppTheme.cardBorderColor, lineWidth: 1))
        .animation(.easeOut(duration: 0.15), value: model.isHovered)
        .onDrag {
            guard let url = model.url else { return NSItemProvider() }
            return NSItemProvider(contentsOf: url) ?? NSItemProvider()
        }
    }

    @ViewBuilder
    private var poster: some View {
        if let image = model.poster {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: ClipThumbnailPanelController.cardSize.width,
                       height: ClipThumbnailPanelController.cardSize.height)
        } else {
            ZStack {
                AppTheme.backgroundSecondary
                Image(systemName: model.isScreenshot ? "photo" : (model.isGIF ? "photo.stack" : "film"))
                    .font(.system(size: 28))
                    .foregroundStyle(AppTheme.textSecondary)
            }
        }
    }

    @ViewBuilder
    private var centerActions: some View {
        if model.showsCopied {
            Label(String(localized: "Copied", bundle: .localization), systemImage: "checkmark")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
                .background(.regularMaterial, in: Capsule())
        } else if let url = model.url {
            VStack(spacing: 8) {
                pillButton(String(localized: "Copy", bundle: .localization)) { onCopy(url) }
                if model.canTrim {
                    pillButton(String(localized: "Trim", bundle: .localization)) { onTrim(url) }
                }
            }
        }
    }

    private func pillButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .frame(minWidth: 64)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func cornerButton(_ systemImage: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .bold))
                .frame(width: 24, height: 24)
                .background(.regularMaterial, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .padding(8)
    }
}
