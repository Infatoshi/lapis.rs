import AppKit
import AVFoundation
import AVKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Media Kind Detection

enum MediaAttachmentKind: Sendable, Equatable {
    case image
    case animation
    case svg
    case audio
    case video
    case pdf
    case file

    static func detect(path: String) -> MediaAttachmentKind {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        switch ext {
        case "gif":
            return .animation
        case "svg":
            return .svg
        case "png", "jpg", "jpeg", "webp", "bmp", "tiff", "tif", "heic", "heif", "avif":
            return .image
        case "mp3", "wav", "m4a", "aac", "ogg", "flac", "opus", "aiff", "caf":
            return .audio
        case "mp4", "mov", "webm", "m4v", "mkv", "avi":
            return .video
        case "pdf":
            return .pdf
        default:
            return .file
        }
    }
}

enum ImageInkTone: Sendable, Equatable {
    case neutral
    case darkInk
    case lightInk
}

// MARK: - Main Media Attachment View

struct MediaPlaybackView: View {
    let path: String
    let caption: String

    @State private var lightboxTarget: MediaLightboxTarget?

    private var kind: MediaAttachmentKind {
        MediaAttachmentKind.detect(path: path)
    }

    var body: some View {
        Group {
            switch kind {
            case .image, .animation, .svg:
                InlineImageCard(
                    path: path,
                    caption: caption,
                    isAnimatedGIF: kind == .animation,
                    onOpenLightbox: {
                        lightboxTarget = MediaLightboxTarget(path: path, caption: caption)
                    }
                )
            case .audio:
                InlineAudioPlayerCard(path: path, caption: caption)
            case .video:
                InlineVideoPlayerCard(path: path, caption: caption)
            case .pdf, .file:
                InlineFileCard(path: path, caption: caption, isPDF: kind == .pdf)
            }
        }
        .sheet(item: $lightboxTarget) { target in
            MediaLightboxSheet(path: target.path, caption: target.caption)
        }
    }
}

private struct MediaLightboxTarget: Identifiable {
    let path: String
    let caption: String
    var id: String { path }
}

// MARK: - Inline Image / GIF / SVG Card

private struct InlineImageCard: View {
    let path: String
    let caption: String
    let isAnimatedGIF: Bool
    let onOpenLightbox: () -> Void

    @State private var image: NSImage?
    @State private var inkTone: ImageInkTone = .neutral
    @State private var isHovered = false
    @State private var copied = false
    @State private var copyResetTask: Task<Void, Never>?

    private var fileURL: URL {
        URL(fileURLWithPath: path)
    }

    private var filename: String {
        fileURL.lastPathComponent
    }

    private var adaptiveBackdrop: Color {
        switch inkTone {
        case .darkInk where !LapisTheme.isLight:
            return Color(.sRGB, red: 0xF3 / 255.0, green: 0xF2 / 255.0, blue: 0xEE / 255.0, opacity: 1.0)
        case .lightInk where LapisTheme.isLight:
            return Color(.sRGB, red: 0x26 / 255.0, green: 0x27 / 255.0, blue: 0x2B / 255.0, opacity: 1.0)
        default:
            return .clear
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let image {
                ZStack(alignment: .topTrailing) {
                    Group {
                        if isAnimatedGIF {
                            AnimatedGIFImageView(image: image)
                                .aspectRatio(contentMode: .fit)
                        } else {
                            Image(nsImage: image)
                                .resizable()
                                .scaledToFit()
                        }
                    }
                    .frame(maxWidth: 520, maxHeight: 340, alignment: .leading)
                    .background(adaptiveBackdrop)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(LapisTheme.hairline, lineWidth: 1)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 4))
                    .onTapGesture {
                        onOpenLightbox()
                    }

                    if isHovered {
                        HStack(spacing: 4) {
                            MediaOverlayActionButton(
                                title: copied ? "Copied" : "Copy Image",
                                systemImage: copied ? "checkmark" : "doc.on.doc",
                                tint: copied ? LapisTheme.added : LapisTheme.textPrimary
                            ) {
                                copyImage(image)
                            }

                            MediaOverlayActionButton(
                                title: "Save Copy...",
                                systemImage: "square.and.arrow.down"
                            ) {
                                saveImageCopy(from: fileURL, fallbackImage: image)
                            }

                            MediaOverlayActionButton(
                                title: "Open in Finder",
                                systemImage: "folder"
                            ) {
                                NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                            }
                        }
                        .padding(6)
                        .transition(.opacity)
                    }
                }
                .onHover { hovering in
                    withAnimation(.easeInOut(duration: 0.14)) {
                        isHovered = hovering
                    }
                }

                if !caption.isEmpty && caption != filename && caption != path {
                    Text(caption)
                        .font(LapisTheme.readingFont(size: 12, weight: .regular))
                        .foregroundStyle(LapisTheme.textTertiary)
                        .lineLimit(2)
                }
            } else {
                InlineFileCard(path: path, caption: caption, isPDF: false)
            }
        }
        .task(id: path) {
            let loaded = NSImage(contentsOfFile: path)
            image = loaded
            if let loaded {
                inkTone = computeImageInkTone(loaded)
            } else {
                inkTone = .neutral
            }
        }
    }

    private func copyImage(_ img: NSImage) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([img])

        copyResetTask?.cancel()
        withAnimation(.easeOut(duration: 0.14)) {
            copied = true
        }
        copyResetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.18)) {
                copied = false
            }
        }
    }
}

private struct MediaOverlayActionButton: View {
    let title: String
    let systemImage: String
    var tint: Color = LapisTheme.textPrimary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 10, weight: .medium))
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(LapisTheme.cardBg.opacity(0.92))
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .stroke(LapisTheme.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

private struct AnimatedGIFImageView: NSViewRepresentable {
    let image: NSImage

    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView()
        view.animates = true
        view.imageScaling = .scaleProportionallyDown
        view.imageAlignment = .alignLeft
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.image = image
        return view
    }

    func updateNSView(_ nsView: NSImageView, context: Context) {
        if nsView.image !== image {
            nsView.image = image
        }
        nsView.animates = true
    }
}

// MARK: - InkTone Sampling (32x32 Alpha-Weighted Luminance)

func computeImageInkTone(_ image: NSImage) -> ImageInkTone {
    let sampleSize = 32
    let bytesPerPixel = 4
    let bytesPerRow = sampleSize * bytesPerPixel
    var pixels = [UInt8](repeating: 0, count: sampleSize * bytesPerRow)

    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(
              data: &pixels,
              width: sampleSize,
              height: sampleSize,
              bitsPerComponent: 8,
              bytesPerRow: bytesPerRow,
              space: colorSpace,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          )
    else {
        return .neutral
    }

    ctx.clear(CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize))
    let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    image.draw(
        in: NSRect(x: 0, y: 0, width: sampleSize, height: sampleSize),
        from: .zero,
        operation: .copy,
        fraction: 1.0
    )
    NSGraphicsContext.restoreGraphicsState()

    var transparentPixels = 0
    var weightedLuminance = 0.0
    var totalAlpha = 0.0

    for i in stride(from: 0, to: pixels.count, by: 4) {
        let a = Double(pixels[i + 3]) / 255.0
        if a < 0.92 {
            transparentPixels += 1
        }
        if a < 0.05 {
            continue
        }
        let r = min(1.0, Double(pixels[i]) / 255.0 / a)
        let g = min(1.0, Double(pixels[i + 1]) / 255.0 / a)
        let b = min(1.0, Double(pixels[i + 2]) / 255.0 / a)
        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        weightedLuminance += luminance * a
        totalAlpha += a
    }

    guard transparentPixels >= 48, totalAlpha > 0.5 else {
        return .neutral
    }

    let avgLuminance = weightedLuminance / totalAlpha
    if avgLuminance < 0.36 {
        return .darkInk
    }
    if avgLuminance > 0.64 {
        return .lightInk
    }
    return .neutral
}

@MainActor
private func saveImageCopy(from sourceURL: URL, fallbackImage: NSImage) {
    let panel = NSSavePanel()
    panel.canCreateDirectories = true
    panel.nameFieldStringValue = sourceURL.lastPathComponent
    if let extType = UTType(filenameExtension: sourceURL.pathExtension) {
        panel.allowedContentTypes = [extType]
    }
    guard panel.runModal() == .OK, let destURL = panel.url else { return }

    if FileManager.default.fileExists(atPath: sourceURL.path) {
        do {
            if FileManager.default.fileExists(atPath: destURL.path) {
                try FileManager.default.removeItem(at: destURL)
            }
            try FileManager.default.copyItem(at: sourceURL, to: destURL)
            return
        } catch {
            // Fall through to PNG export
        }
    }

    if let tiff = fallbackImage.tiffRepresentation,
       let rep = NSBitmapImageRep(data: tiff),
       let png = rep.representation(using: .png, properties: [:])
    {
        try? png.write(to: destURL)
    }
}

// MARK: - Inline Audio Player (440x58 Matte Card)

@MainActor
@Observable
private final class AudioPlaybackController: NSObject, AVAudioPlayerDelegate {
    var isPlaying = false
    var currentTime: TimeInterval = 0
    var duration: TimeInterval = 0
    var loadError: String?

    private var audioPlayer: AVAudioPlayer?
    private var avPlayer: AVPlayer?
    private var avEndObserver: NSObjectProtocol?
    private var tickTask: Task<Void, Never>?
    private var loadedPath: String?

    func loadIfNeeded(path: String) {
        guard loadedPath != path else { return }
        stop()
        loadedPath = path
        loadError = nil
        currentTime = 0
        duration = 0

        guard FileManager.default.fileExists(atPath: path) else {
            loadError = "File not found"
            return
        }

        let url = URL(fileURLWithPath: path)
        if let player = try? AVAudioPlayer(contentsOf: url) {
            player.delegate = self
            player.prepareToPlay()
            audioPlayer = player
            duration = player.duration.isFinite ? player.duration : 0
            return
        }

        let item = AVPlayerItem(url: url)
        let fallback = AVPlayer(playerItem: item)
        avPlayer = fallback
        avEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isPlaying = false
                self.currentTime = 0
                self.avPlayer?.seek(to: .zero)
                self.stopTicker()
            }
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let cmDuration = try? await item.asset.load(.duration) {
                let secs = CMTimeGetSeconds(cmDuration)
                if secs.isFinite && secs > 0 {
                    self.duration = secs
                }
            }
        }
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    func play() {
        if let audioPlayer {
            if audioPlayer.currentTime >= audioPlayer.duration - 0.05 && audioPlayer.duration > 0 {
                audioPlayer.currentTime = 0
            }
            if audioPlayer.play() {
                isPlaying = true
                startTicker()
            }
            return
        }

        if let avPlayer {
            if duration > 0 && currentTime >= duration - 0.05 {
                avPlayer.seek(to: .zero)
            }
            avPlayer.play()
            isPlaying = true
            startTicker()
        }
    }

    func pause() {
        audioPlayer?.pause()
        avPlayer?.pause()
        isPlaying = false
        stopTicker()
    }

    func seek(to fraction: Double) {
        let clamped = max(0, min(1, fraction))
        guard duration > 0 else { return }
        let target = duration * clamped
        currentTime = target

        if let audioPlayer {
            audioPlayer.currentTime = target
        } else if let avPlayer {
            let cm = CMTime(seconds: target, preferredTimescale: 600)
            avPlayer.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    func stop() {
        stopTicker()
        audioPlayer?.stop()
        audioPlayer = nil
        avPlayer?.pause()
        avPlayer = nil
        if let observer = avEndObserver {
            NotificationCenter.default.removeObserver(observer)
            avEndObserver = nil
        }
        isPlaying = false
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isPlaying = false
            self.currentTime = 0
            self.stopTicker()
        }
    }

    private func startTicker() {
        stopTicker()
        tickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled, let self else { break }
                if let audioPlayer = self.audioPlayer {
                    self.currentTime = audioPlayer.currentTime
                    if !audioPlayer.isPlaying && self.isPlaying {
                        self.isPlaying = false
                        break
                    }
                } else if let avPlayer = self.avPlayer {
                    let secs = CMTimeGetSeconds(avPlayer.currentTime())
                    if secs.isFinite {
                        self.currentTime = secs
                    }
                    if let item = avPlayer.currentItem {
                        let dur = CMTimeGetSeconds(item.duration)
                        if dur.isFinite && dur > 0 {
                            self.duration = dur
                        }
                    }
                }
            }
        }
    }

    private func stopTicker() {
        tickTask?.cancel()
        tickTask = nil
    }
}

private struct InlineAudioPlayerCard: View {
    let path: String
    let caption: String

    @State private var controller = AudioPlaybackController()
    @State private var isDraggingScrubber = false
    @State private var dragFraction: Double = 0
    @State private var isHovered = false

    private var fileURL: URL {
        URL(fileURLWithPath: path)
    }

    private var filename: String {
        fileURL.lastPathComponent
    }

    private var displayedTime: TimeInterval {
        if isDraggingScrubber {
            return controller.duration * dragFraction
        }
        return controller.currentTime
    }

    private var progress: Double {
        if isDraggingScrubber {
            return dragFraction
        }
        guard controller.duration > 0 else { return 0 }
        return max(0, min(1, controller.currentTime / controller.duration))
    }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                controller.togglePlayPause()
            } label: {
                Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(controller.isPlaying ? LapisTheme.accent : LapisTheme.textPrimary)
                    .frame(width: 30, height: 30)
                    .background(
                        Circle()
                            .fill(controller.isPlaying ? LapisTheme.accent.opacity(0.14) : LapisTheme.hoverBg)
                    )
                    .overlay(
                        Circle()
                            .stroke(LapisTheme.hairline, lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .disabled(controller.loadError != nil)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(filename)
                        .font(LapisTheme.readingFont(size: 12.5, weight: .medium))
                        .foregroundStyle(LapisTheme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 8)

                    if let err = controller.loadError {
                        Text(err)
                            .font(LapisTheme.codeFont(size: 10.5, weight: .regular))
                            .foregroundStyle(LapisTheme.fault)
                    } else {
                        Text("\(formatAudioClock(displayedTime)) / \(formatAudioClock(controller.duration))")
                            .font(LapisTheme.codeFont(size: 11, weight: .regular))
                            .monospacedDigit()
                            .foregroundStyle(LapisTheme.textSecondary)
                    }
                }

                GeometryReader { geo in
                    let width = max(1, geo.size.width)
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(LapisTheme.hairline)
                            .frame(height: 3)

                        Capsule()
                            .fill(LapisTheme.accent)
                            .frame(width: width * progress, height: 3)

                        if isHovered || isDraggingScrubber {
                            Circle()
                                .fill(LapisTheme.textPrimary)
                                .frame(width: 9, height: 9)
                                .offset(x: max(0, min(width - 9, width * progress - 4.5)))
                        }
                    }
                    .frame(height: 12)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                isDraggingScrubber = true
                                dragFraction = max(0, min(1, Double(value.location.x / width)))
                            }
                            .onEnded { value in
                                let finalFraction = max(0, min(1, Double(value.location.x / width)))
                                isDraggingScrubber = false
                                controller.seek(to: finalFraction)
                            }
                    )
                }
                .frame(height: 12)
            }

            if isHovered {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 11.5))
                        .foregroundStyle(LapisTheme.textSecondary)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help("Open in Finder")
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 12)
        .frame(width: 440, height: 58)
        .background(LapisTheme.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(LapisTheme.hairline, lineWidth: 1)
        )
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
        .task(id: path) {
            controller.loadIfNeeded(path: path)
        }
        .onDisappear {
            controller.stop()
        }
    }
}

private func formatAudioClock(_ seconds: TimeInterval) -> String {
    guard seconds.isFinite && seconds >= 0 else { return "0:00" }
    let total = Int(seconds.rounded(.down))
    let mins = total / 60
    let secs = total % 60
    return String(format: "%d:%02d", mins, secs)
}

// MARK: - Inline Video Player

private struct InlineVideoPlayerCard: View {
    let path: String
    let caption: String

    @State private var player: AVPlayer?
    @State private var aspectRatio: CGFloat = 16.0 / 9.0
    @State private var isHovered = false

    private var fileURL: URL {
        URL(fileURLWithPath: path)
    }

    private var filename: String {
        fileURL.lastPathComponent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if FileManager.default.fileExists(atPath: path) {
                ZStack(alignment: .topTrailing) {
                    InlineAVPlayerView(player: player)
                        .aspectRatio(aspectRatio, contentMode: .fit)
                        .frame(maxWidth: 520, maxHeight: 340)
                        .background(Color.black)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(LapisTheme.hairline, lineWidth: 1)
                        )

                    if isHovered {
                        HStack(spacing: 4) {
                            MediaOverlayActionButton(
                                title: "Open externally",
                                systemImage: "arrow.up.right.square"
                            ) {
                                NSWorkspace.shared.open(fileURL)
                            }
                            MediaOverlayActionButton(
                                title: "Finder",
                                systemImage: "folder"
                            ) {
                                NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                            }
                        }
                        .padding(8)
                        .transition(.opacity)
                    }
                }
                .onHover { hovering in
                    withAnimation(.easeInOut(duration: 0.14)) {
                        isHovered = hovering
                    }
                }

                if !caption.isEmpty && caption != filename && caption != path {
                    Text(caption)
                        .font(LapisTheme.readingFont(size: 12, weight: .regular))
                        .foregroundStyle(LapisTheme.textTertiary)
                        .lineLimit(2)
                }
            } else {
                InlineFileCard(path: path, caption: caption, isPDF: false)
            }
        }
        .task(id: path) {
            player?.pause()
            guard FileManager.default.fileExists(atPath: path) else {
                player = nil
                return
            }
            let asset = AVURLAsset(url: fileURL)
            let item = AVPlayerItem(asset: asset)
            let newPlayer = AVPlayer(playerItem: item)
            player = newPlayer

            if let tracks = try? await asset.loadTracks(withMediaType: .video),
               let first = tracks.first,
               let size = try? await first.load(.naturalSize),
               let transform = try? await first.load(.preferredTransform)
            {
                let transformed = size.applying(transform)
                let w = abs(transformed.width)
                let h = abs(transformed.height)
                if w > 0, h > 0 {
                    aspectRatio = w / h
                }
            }
        }
        .onDisappear {
            player?.pause()
        }
    }
}

private struct InlineAVPlayerView: NSViewRepresentable {
    let player: AVPlayer?

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = true
        view.player = player
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
    }
}

// MARK: - Inline PDF / Generic File Card

private struct InlineFileCard: View {
    let path: String
    let caption: String
    let isPDF: Bool

    private var fileURL: URL {
        URL(fileURLWithPath: path)
    }

    private var filename: String {
        fileURL.lastPathComponent
    }

    private var fileExists: Bool {
        FileManager.default.fileExists(atPath: path)
    }

    private var fileSizeLabel: String? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let bytes = attrs[.size] as? Int64
        else {
            return nil
        }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isPDF ? "doc.richtext" : "doc")
                .font(.system(size: 14))
                .foregroundStyle(LapisTheme.textSecondary)

            VStack(alignment: .leading, spacing: 2) {
                Text(caption.isEmpty ? filename : caption)
                    .font(LapisTheme.readingFont(size: 12.5, weight: .medium))
                    .foregroundStyle(LapisTheme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if let fileSizeLabel {
                    Text(fileSizeLabel)
                        .font(LapisTheme.codeFont(size: 10.5, weight: .regular))
                        .foregroundStyle(LapisTheme.textTertiary)
                }
            }

            Spacer(minLength: 8)

            if fileExists {
                Button("Open") {
                    NSWorkspace.shared.open(fileURL)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(LapisTheme.accent)

                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 11.5))
                        .foregroundStyle(LapisTheme.textSecondary)
                }
                .buttonStyle(.plain)
                .help("Open in Finder")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: 440, alignment: .leading)
        .background(LapisTheme.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(LapisTheme.hairline, lineWidth: 1)
        )
    }
}

// MARK: - Lightbox Sheet

struct MediaLightboxSheet: View {
    let path: String
    let caption: String

    @Environment(\.dismiss) private var dismiss
    @State private var image: NSImage?
    @State private var inkTone: ImageInkTone = .neutral
    @State private var copied = false

    private var fileURL: URL {
        URL(fileURLWithPath: path)
    }

    private var adaptiveBackdrop: Color {
        switch inkTone {
        case .darkInk where !LapisTheme.isLight:
            return Color(.sRGB, red: 0xF3 / 255.0, green: 0xF2 / 255.0, blue: 0xEE / 255.0, opacity: 1.0)
        case .lightInk where LapisTheme.isLight:
            return Color(.sRGB, red: 0x26 / 255.0, green: 0x27 / 255.0, blue: 0x2B / 255.0, opacity: 1.0)
        default:
            return .clear
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "photo")
                    .font(.system(size: 12.5))
                    .foregroundStyle(LapisTheme.textSecondary)

                VStack(alignment: .leading, spacing: 1) {
                    Text(fileURL.lastPathComponent)
                        .font(LapisTheme.readingFont(size: 13, weight: .semibold))
                        .foregroundStyle(LapisTheme.textPrimary)
                        .lineLimit(1)

                    if !caption.isEmpty && caption != fileURL.lastPathComponent {
                        Text(caption)
                            .font(LapisTheme.readingFont(size: 11, weight: .regular))
                            .foregroundStyle(LapisTheme.textSecondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                if let image {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.writeObjects([image])
                        copied = true
                    } label: {
                        Label(copied ? "Copied" : "Copy Image", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(copied ? LapisTheme.added : LapisTheme.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(LapisTheme.hoverBg)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(LapisTheme.hairline, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)

                    Button {
                        saveImageCopy(from: fileURL, fallbackImage: image)
                    } label: {
                        Label("Save Copy...", systemImage: "square.and.arrow.down")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(LapisTheme.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(LapisTheme.hoverBg)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(LapisTheme.hairline, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                } label: {
                    Label("Open in Finder", systemImage: "folder")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(LapisTheme.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(LapisTheme.hoverBg)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(LapisTheme.hairline, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)

                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LapisTheme.textSecondary)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(LapisTheme.cardBg)

            Rectangle()
                .fill(LapisTheme.hairline)
                .frame(height: 1)

            ZStack {
                LapisTheme.stageBg

                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .padding(16)
                        .background(adaptiveBackdrop)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .padding(24)
                } else {
                    Text("Unable to load media at \(path)")
                        .font(LapisTheme.codeFont(size: 12.5, weight: .regular))
                        .foregroundStyle(LapisTheme.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 760, idealWidth: 960, minHeight: 540, idealHeight: 700)
        .preferredColorScheme(LapisTheme.isLight ? .light : .dark)
        .task(id: path) {
            let loaded = NSImage(contentsOfFile: path)
            image = loaded
            inkTone = loaded.map(computeImageInkTone) ?? .neutral
        }
    }
}
