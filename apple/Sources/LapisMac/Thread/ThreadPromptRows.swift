import AppKit
import LapisKit
import SwiftUI

// MARK: - User Prompt Bubble

struct UserPromptBubble: View {
    let text: String
    let steered: Bool
    let maxWidth: CGFloat

    @State private var isHovered = false
    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    private var fontSize: CGFloat {
        LapisThemeStore.shared.effectiveReadingSize
    }

    var body: some View {
        HStack {
            Spacer(minLength: 32)

            VStack(alignment: .trailing, spacing: 4) {
                ZStack(alignment: .topTrailing) {
                    Text(text)
                        .font(LapisTheme.readingFont(size: fontSize, weight: .regular))
                        .foregroundStyle(LapisTheme.textPrimary)
                        .lineSpacing(6)
                        .textSelection(.enabled)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(LapisTheme.cardBg)
                        .clipShape(RoundedRectangle(cornerRadius: 15))
                        .frame(maxWidth: maxWidth, alignment: .trailing)

                    if isHovered || copied {
                        Button {
                            copyText()
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 9.5, weight: .medium))
                                if copied {
                                    Text("Copied")
                                        .font(.system(size: 10, weight: .medium))
                                }
                            }
                            .foregroundStyle(copied ? LapisTheme.added : LapisTheme.textSecondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(LapisTheme.stageBg.opacity(0.9))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay(
                                RoundedRectangle(cornerRadius: 4)
                                    .stroke(LapisTheme.hairline, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .offset(x: -6, y: 6)
                        .transition(.opacity)
                    }
                }
                .onHover { hovering in
                    withAnimation(.easeInOut(duration: 0.14)) {
                        isHovered = hovering
                    }
                }

                if steered {
                    Text("Steered")
                        .font(LapisTheme.readingFont(size: 13, weight: .regular))
                        .foregroundStyle(LapisTheme.textTertiary)
                        .padding(.trailing, 6)
                }
            }
        }
    }

    private func copyText() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)

        resetTask?.cancel()
        withAnimation(.easeOut(duration: 0.14)) {
            copied = true
        }
        resetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.18)) {
                copied = false
            }
        }
    }
}

struct QueuedPromptRow: View {
    let text: String
    let maxBubbleWidth: CGFloat
    let onSendNow: () -> Void

    private var fontSize: CGFloat {
        LapisThemeStore.shared.effectiveReadingSize
    }

    var body: some View {
        HStack {
            Spacer(minLength: 32)

            VStack(alignment: .trailing, spacing: 4) {
                Text(text)
                    .font(LapisTheme.readingFont(size: fontSize, weight: .regular))
                    .foregroundStyle(LapisTheme.textPrimary)
                    .lineSpacing(6)
                    .textSelection(.enabled)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(LapisTheme.cardBg)
                    .clipShape(RoundedRectangle(cornerRadius: 15))
                    .opacity(0.6)
                    .frame(maxWidth: maxBubbleWidth, alignment: .trailing)

                Button {
                    onSendNow()
                } label: {
                    Text("Queued · Send now")
                        .font(LapisTheme.readingFont(size: 13.5, weight: .medium))
                        .foregroundStyle(LapisTheme.accent)
                }
                .buttonStyle(.plain)
                .padding(.trailing, 6)
            }
        }
    }
}

// MARK: - Peer Turn Folding

struct PeerTurnFoldView: View {
    let group: PeerTurnGroup
    let colWidth: CGFloat
    let isExpanded: Bool
    @Binding var expandedWorkBlocks: Set<String>
    @Binding var expandedSteps: Set<String>
    let onToggle: () -> Void

    private var innerRows: [ThreadRow] {
        buildThreadRows(items: group.items, isSessionWorking: false).rows
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onToggle) {
                HStack(spacing: 6) {
                    Text("From \(group.from)")
                        .font(LapisTheme.readingFont(size: 14.5, weight: .medium))
                        .foregroundStyle(LapisTheme.textSecondary)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .foregroundStyle(LapisTheme.textTertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                HStack(alignment: .top, spacing: 12) {
                    Rectangle()
                        .fill(LapisTheme.hairline)
                        .frame(width: 1)

                    VStack(alignment: .leading, spacing: 14) {
                        if let prompt = group.prompt {
                            Text(prompt.text)
                                .font(LapisTheme.readingFont(size: 15.5, weight: .regular))
                                .foregroundStyle(LapisTheme.textSecondary)
                                .lineSpacing(5.5)
                                .textSelection(.enabled)
                                .frame(maxWidth: colWidth - 16, alignment: .leading)
                        }

                        ForEach(innerRows) { row in
                            switch row {
                            case .prompt(let item):
                                Text(item.text)
                                    .font(LapisTheme.readingFont(size: 15.5, weight: .regular))
                                    .foregroundStyle(LapisTheme.textSecondary)
                                    .textSelection(.enabled)
                            case .workBlock(let work):
                                WorkBlockFoldView(
                                    group: work,
                                    isExpanded: expandedWorkBlocks.contains(work.id),
                                    expandedSteps: $expandedSteps,
                                    onToggle: {
                                        withAnimation(.easeOut(duration: 0.16)) {
                                            if expandedWorkBlocks.contains(work.id) {
                                                expandedWorkBlocks.remove(work.id)
                                            } else {
                                                expandedWorkBlocks.insert(work.id)
                                            }
                                        }
                                    }
                                )
                            case .reply(let item):
                                MarkdownContentView(text: item.text)
                            case .media(let item):
                                if let path = item.mediaPath, !path.isEmpty {
                                    MediaPlaybackView(path: path, caption: item.text)
                                }
                            case .error(let item):
                                FaultCalloutBar(
                                    title: item.title.isEmpty ? nil : item.title,
                                    message: item.text,
                                    onDismiss: nil
                                )
                            case .peerTurn:
                                EmptyView()
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, 4)
            }
        }
    }
}
