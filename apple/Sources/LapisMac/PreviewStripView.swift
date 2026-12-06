import LapisKit
import SwiftUI

struct PreviewStripView: View {
    @Bindable var store: WorkspaceStore
    var onSelectSession: ((String) -> Void)? = nil
    var onNewAgent: () -> Void = {}

    private var visibleSessions: [SessionInfo] {
        store.sessions.filter { $0.id != store.sideTerminalSessionId }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 8) {
                ForEach(visibleSessions) { session in
                    let isSelected = session.id == store.selectedSessionId
                    let cachedFrame = (isSelected ? store.renderFrame : nil) ?? store.previewFrames[session.id]

                    PreviewSessionCard(
                        session: session,
                        title: store.displayTitle(for: session),
                        isSelected: isSelected,
                        frame: cachedFrame,
                        transcriptItems: isSelected ? store.transcriptItems : [],
                        onSelect: {
                            if let onSelectSession {
                                onSelectSession(session.id)
                            } else {
                                store.selectedSessionId = session.id
                            }
                        }
                    )
                    .task(id: session.id) {
                        if !isSelected && store.previewFrames[session.id] == nil && session.viewMode != "thread" {
                            _ = store.renderFrame(for: session.id)
                        }
                    }
                }

                PreviewNewAgentButton(action: onNewAgent)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .frame(height: 120)
        .frame(maxWidth: .infinity)
        .background(LapisTheme.stageBg)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(LapisTheme.hairline)
                .frame(height: 1)
        }
    }
}

// MARK: - Preview Session Card

private struct PreviewSessionCard: View {
    let session: SessionInfo
    let title: String
    let isSelected: Bool
    let frame: RenderFrame?
    let transcriptItems: [TranscriptItem]
    let onSelect: () -> Void

    @State private var isHovered = false

    private var borderColor: Color {
        if isSelected { return LapisTheme.accent }
        if isHovered { return LapisTheme.textTertiary.opacity(0.6) }
        return LapisTheme.hairline
    }

    var body: some View {
        Button(action: onSelect) {
            VStack(spacing: 0) {
                // 1-row header
                HStack(spacing: 5) {
                    HarnessMark(
                        harness: session.harness,
                        size: 11,
                        tint: isSelected ? LapisTheme.accent : LapisTheme.textSecondary
                    )

                    PreviewStatusMark(session: session)

                    Text(title)
                        .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                        .lineLimit(1)

                    Spacer(minLength: 2)
                }
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(isSelected ? LapisTheme.selectedBg : LapisTheme.cardBg)

                Rectangle()
                    .fill(LapisTheme.hairline)
                    .frame(height: 1)

                // Miniature preview body
                miniatureBody
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(LapisTheme.codeBg)
            }
            .frame(width: 220, height: 104)
            .background(LapisTheme.cardBg)
            .clipShape(RoundedRectangle(cornerRadius: LapisTheme.chromeRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: LapisTheme.chromeRadius, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: isSelected ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }

    @ViewBuilder
    private var miniatureBody: some View {
        if session.viewMode == "thread" {
            if !transcriptItems.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(transcriptItems.suffix(3)) { item in
                        miniTranscriptRow(item)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    if !session.model.isEmpty {
                        Text(session.model)
                            .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(LapisTheme.accent)
                            .lineLimit(1)
                    }
                    let summary = session.judgeReason.isEmpty ? "Thread active" : session.judgeReason
                    Text(summary)
                        .font(.system(size: 8.5))
                        .foregroundStyle(LapisTheme.textSecondary)
                        .lineLimit(3)
                    if !session.cwd.isEmpty {
                        Text((session.cwd as NSString).lastPathComponent)
                            .font(.system(size: 8, design: .monospaced))
                            .foregroundStyle(LapisTheme.textTertiary)
                            .lineLimit(1)
                    }
                }
            }
        } else if let frame {
            let previewLines = tailPreviewLines(from: frame, maxCount: 7)
            if previewLines.isEmpty {
                Text("Shell ready")
                    .font(.system(size: 8, design: .monospaced))
                    .foregroundStyle(LapisTheme.textTertiary)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(previewLines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 6.8, design: .monospaced))
                            .lineLimit(1)
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 3) {
                Text(session.cwd.isEmpty ? "Terminal" : (session.cwd as NSString).lastPathComponent)
                    .font(.system(size: 8.5, design: .monospaced))
                    .foregroundStyle(LapisTheme.textTertiary)
                    .lineLimit(1)
                if !session.judgeReason.isEmpty {
                    Text(session.judgeReason)
                        .font(.system(size: 8))
                        .foregroundStyle(LapisTheme.textSecondary)
                        .lineLimit(2)
                }
            }
        }
    }

    @ViewBuilder
    private func miniTranscriptRow(_ item: TranscriptItem) -> some View {
        let previewText = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = previewText.isEmpty ? item.title : previewText
        switch item.kind {
        case .prompt:
            Text(label)
                .font(.system(size: 8, weight: .medium))
                .foregroundStyle(LapisTheme.textPrimary)
                .lineLimit(1)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(LapisTheme.accent.opacity(0.18))
                )
        case .tool:
            Text(item.toolName.isEmpty ? label : "\(item.toolName): \(label)")
                .font(.system(size: 7.5, design: .monospaced))
                .foregroundStyle(LapisTheme.textTertiary)
                .lineLimit(1)
        case .error:
            Text(label)
                .font(.system(size: 8))
                .foregroundStyle(LapisTheme.fault)
                .lineLimit(1)
        default:
            Text(label)
                .font(.system(size: 8))
                .foregroundStyle(LapisTheme.textSecondary)
                .lineLimit(2)
        }
    }

    private func tailPreviewLines(from frame: RenderFrame, maxCount: Int) -> [AttributedString] {
        var nonEmptyRows: [[StyledRun]] = []
        for runs in frame.lines {
            let joined = runs.map(\.text).joined()
            if joined.contains(where: { !$0.isWhitespace }) {
                nonEmptyRows.append(runs)
            }
        }
        let slice = nonEmptyRows.suffix(maxCount)
        return slice.map { runs in
            var out = AttributedString()
            for run in runs {
                var part = AttributedString(run.text)
                part.foregroundColor = colorFromRGB(run.fg, defaultFg: frame.defaultFg)
                out.append(part)
            }
            return out
        }
    }

    private func colorFromRGB(_ rgb: UInt32, defaultFg: UInt32) -> Color {
        if rgb == defaultFg && LapisTheme.isLight {
            return LapisTheme.textPrimary
        }
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        return Color(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
    }
}

// MARK: - Status Mark (Dot / Ring / Diamond)

private struct PreviewStatusMark: View {
    let session: SessionInfo

    var body: some View {
        if !session.attentionRequests.isEmpty {
            Rectangle()
                .fill(LapisTheme.attention)
                .frame(width: 5.5, height: 5.5)
                .rotationEffect(.degrees(45))
                .help(session.judgeReason.isEmpty ? "Needs attention" : session.judgeReason)
        } else if session.status == "working" {
            Circle()
                .stroke(LapisTheme.activity, lineWidth: 1.5)
                .frame(width: 6.5, height: 6.5)
                .help("Working")
        } else if !session.alive {
            Circle()
                .fill(LapisTheme.fault)
                .frame(width: 5.5, height: 5.5)
                .help("Exited")
        } else if session.unseen || session.needsMe {
            Circle()
                .fill(LapisTheme.activity)
                .frame(width: 5.5, height: 5.5)
                .help("Unread update")
        } else {
            Circle()
                .fill(LapisTheme.textTertiary.opacity(0.55))
                .frame(width: 4.5, height: 4.5)
        }
    }
}

// MARK: - Trailing New Agent Button

private struct PreviewNewAgentButton: View {
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isHovered ? LapisTheme.accent : LapisTheme.textSecondary)
            }
            .frame(width: 46, height: 104)
            .background(
                RoundedRectangle(cornerRadius: LapisTheme.chromeRadius, style: .continuous)
                    .fill(isHovered ? LapisTheme.hoverBg : LapisTheme.cardBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: LapisTheme.chromeRadius, style: .continuous)
                    .strokeBorder(
                        isHovered ? LapisTheme.accent.opacity(0.6) : LapisTheme.hairline,
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("New Agent (⌘N)")
    }
}
