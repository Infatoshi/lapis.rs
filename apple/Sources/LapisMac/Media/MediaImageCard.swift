import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Inline Image / GIF / SVG Card

struct InlineImageCard: View {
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
func saveImageCopy(from sourceURL: URL, fallbackImage: NSImage) {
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
