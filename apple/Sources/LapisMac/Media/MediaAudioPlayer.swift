import AppKit
import AVFoundation
import Foundation
import SwiftUI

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

struct InlineAudioPlayerCard: View {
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
