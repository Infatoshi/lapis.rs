import Foundation
import SwiftUI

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

struct MediaOverlayActionButton: View {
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
