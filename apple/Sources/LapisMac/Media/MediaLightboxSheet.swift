import AppKit
import Foundation
import SwiftUI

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
