import AppKit
import LapisKit
import SwiftUI

// MARK: - User Prompt Bubble

private struct PromptCard: View {
    let text: String
    var queued = false

    var body: some View {
        Text(text)
            .font(LapisTheme.readingFont())
            .foregroundStyle(queued ? LapisTheme.textSecondary : LapisTheme.textPrimary)
            .lineSpacing(LapisTheme.store.paragraphLeading)
            .textSelection(.enabled)
            .padding(.horizontal, 19)
            .padding(.vertical, 14)
            .background(LapisTheme.cardBg, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    }
}

struct UserPromptBubble: View {
    let text: String
    let steered: Bool
    let maxWidth: CGFloat

    @State private var isHovered = false
    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)

            VStack(alignment: .trailing, spacing: 4) {
                HStack(alignment: .top, spacing: 6) {
                    Button(action: copyText) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(copied ? LapisTheme.added : LapisTheme.textSecondary)
                            .frame(width: 26, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(copied ? "Copied" : "Copy prompt")
                    .padding(.top, 10)
                    .opacity(isHovered || copied ? 1 : 0)

                    PromptCard(text: text)
                }
                .frame(maxWidth: maxWidth + 32, alignment: .trailing)
                .contentShape(Rectangle())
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

    var body: some View {
        HStack {
            Spacer(minLength: 32)

            VStack(alignment: .trailing, spacing: 4) {
                PromptCard(text: text, queued: true)
                    .frame(maxWidth: maxBubbleWidth, alignment: .trailing)

                Button {
                    onSendNow()
                } label: {
                    Text("Queued · Send now")
                        .font(LapisTheme.readingFont(size: 15, weight: .medium))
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
                        .font(LapisTheme.readingFont(size: LapisTheme.store.workDetailSize, weight: .medium))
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
