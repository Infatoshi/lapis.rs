import AppKit
import AVFoundation
import AVKit
import Foundation
import SwiftUI

// MARK: - Inline Video Player

struct InlineVideoPlayerCard: View {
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

struct InlineFileCard: View {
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
