import AppKit
import LapisKit
import SwiftUI

/// Search and resume a past conversation from local CLI history.
struct ResumeModalView: View {
    @Bindable var store: WorkspaceStore
    var onDismiss: () -> Void = {}

    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        LapisModalShell(width: 680, height: 520, onDismiss: closeModal) {
            HStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LapisTheme.accent)
                Text("Resume a Conversation")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(LapisTheme.textPrimary)
            }
        } content: {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13))
                        .foregroundStyle(LapisTheme.textTertiary)
                    TextField("Filter by title, folder, or CLI…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(LapisTheme.textPrimary)
                        .focused($isSearchFocused)
                        .onSubmit {
                            resumeSelected()
                        }
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(LapisTheme.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(LapisTheme.cardBg)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(LapisTheme.hairline, lineWidth: 1)
                )
                .padding(14)

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            if store.conversations.isEmpty {
                                Text("No matching conversations")
                                    .font(.system(size: 13))
                                    .foregroundStyle(LapisTheme.textTertiary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 44)
                            } else {
                                ForEach(Array(store.conversations.enumerated()), id: \.element.id) { idx, conv in
                                    let active = idx == clampedIndex
                                    Button {
                                        resume(conv)
                                    } label: {
                                        HStack(spacing: 10) {
                                            HarnessMark(
                                                harness: conv.harness,
                                                size: 16,
                                                tint: active ? LapisTheme.accent : LapisTheme.textSecondary
                                            )
                                            .frame(width: 20)

                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(conv.title.isEmpty ? (conv.cwd as NSString).lastPathComponent : conv.title)
                                                    .font(.system(size: 13, weight: .medium))
                                                    .foregroundStyle(LapisTheme.textPrimary)
                                                    .lineLimit(1)

                                                Text(ModalFormatters.shortenedPath(conv.cwd))
                                                    .font(.system(size: 11, design: .monospaced))
                                                    .foregroundStyle(LapisTheme.textSecondary)
                                                    .lineLimit(1)
                                            }

                                            Spacer(minLength: 8)

                                            if !conv.model.isEmpty {
                                                Text(LapisTheme.displayModelName(conv.model))
                                                    .font(.system(size: 10.5, weight: .medium))
                                                    .foregroundStyle(LapisTheme.textSecondary)
                                                    .padding(.horizontal, 7)
                                                    .padding(.vertical, 2)
                                                    .background(Capsule().fill(LapisTheme.cardBg))
                                                    .overlay(Capsule().stroke(LapisTheme.hairline, lineWidth: 1))
                                            }

                                            Text(ModalFormatters.relativeTime(fromMs: conv.updatedAtMs))
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundStyle(LapisTheme.textTertiary)
                                                .frame(width: 56, alignment: .trailing)
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 8)
                                        .background(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .fill(active ? LapisTheme.selectedBg : Color.clear)
                                        )
                                        .overlay(alignment: .leading) {
                                            if active {
                                                RoundedRectangle(cornerRadius: 1)
                                                    .fill(LapisTheme.accent)
                                                    .frame(width: 2, height: 20)
                                                    .padding(.leading, 2)
                                            }
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .id(conv.id)
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 12)
                    }
                    .onChange(of: selectedIndex) { _, _ in
                        if !store.conversations.isEmpty {
                            proxy.scrollTo(store.conversations[clampedIndex].id, anchor: .center)
                        }
                    }
                }
            }
        } footer: {
            HStack {
                Text("↑↓ Navigate   ↵ Resume   Esc Close")
                    .font(.system(size: 11))
                    .foregroundStyle(LapisTheme.textTertiary)
                Spacer()
                Text("\(store.conversations.count) conversations")
                    .font(.system(size: 11))
                    .foregroundStyle(LapisTheme.textTertiary)
            }
        }
        .onAppear {
            selectedIndex = 0
            isSearchFocused = true
            store.refreshConversations(query: "")
        }
        .onChange(of: query) { _, next in
            selectedIndex = 0
            store.refreshConversations(query: next)
        }
        .onKeyPress(.upArrow) {
            moveSelection(-1)
            return .handled
        }
        .onKeyPress(.downArrow) {
            moveSelection(1)
            return .handled
        }
    }

    private var clampedIndex: Int {
        guard !store.conversations.isEmpty else { return 0 }
        return max(0, min(store.conversations.count - 1, selectedIndex))
    }

    private func moveSelection(_ delta: Int) {
        let count = store.conversations.count
        guard count > 0 else { return }
        selectedIndex = (clampedIndex + delta + count) % count
    }

    private func resumeSelected() {
        guard !store.conversations.isEmpty else { return }
        resume(store.conversations[clampedIndex])
    }

    private func resume(_ conv: ConversationSummary) {
        store.resumeConversation(conv)
        closeModal()
    }

    private func closeModal() {
        onDismiss()
    }
}

// MARK: - 3. SearchAgentsModalView (⌘K, 640×480)
