import AppKit
import LapisKit
import SwiftUI

/// Live full-text search across active sessions, folders, categories, terminals, and transcripts.
struct SearchAgentsModalView: View {
    @Bindable var store: WorkspaceStore
    var onDismiss: () -> Void = {}

    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        LapisModalShell(width: 640, height: 480, onDismiss: closeModal) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LapisTheme.accent)
                Text("Search Agents & Transcripts")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(LapisTheme.textPrimary)
            }
        } content: {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13))
                        .foregroundStyle(LapisTheme.textTertiary)
                    TextField("Search titles, folders, categories, terminal & transcript output…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(LapisTheme.textPrimary)
                        .focused($isSearchFocused)
                        .onSubmit {
                            jumpToSelected()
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
                        LazyVStack(spacing: 4) {
                            if store.searchHits.isEmpty {
                                Text("No matching sessions or transcripts")
                                    .font(.system(size: 13))
                                    .foregroundStyle(LapisTheme.textTertiary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 44)
                            } else {
                                ForEach(Array(store.searchHits.enumerated()), id: \.element.id) { idx, hit in
                                    let active = idx == clampedIndex
                                    Button {
                                        jump(to: hit)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 4) {
                                            HStack(spacing: 8) {
                                                HarnessMark(
                                                    harness: hit.harness,
                                                    size: 15,
                                                    tint: active ? LapisTheme.accent : LapisTheme.textSecondary
                                                )
                                                Text(hit.title)
                                                    .font(.system(size: 13, weight: .semibold))
                                                    .foregroundStyle(LapisTheme.textPrimary)
                                                    .lineLimit(1)

                                                Text("\(hit.category) · \(ModalFormatters.shortenedPath(hit.cwd))")
                                                    .font(.system(size: 11, design: .monospaced))
                                                    .foregroundStyle(LapisTheme.textSecondary)
                                                    .lineLimit(1)

                                                Spacer(minLength: 8)

                                                if !hit.matchSource.isEmpty {
                                                    Text(hit.matchSource)
                                                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                                                        .foregroundStyle(LapisTheme.textTertiary)
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 2)
                                                        .background(
                                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                                .fill(LapisTheme.cardBg)
                                                        )
                                                        .overlay(
                                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                                .stroke(LapisTheme.hairline, lineWidth: 1)
                                                        )
                                                }
                                            }

                                            if !hit.snippet.isEmpty {
                                                Text(ModalFormatters.highlightedSnippet(hit.snippet, query: query))
                                                    .font(.system(size: 11.5))
                                                    .foregroundStyle(LapisTheme.textSecondary)
                                                    .lineLimit(2)
                                                    .padding(.leading, 23)
                                            }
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
                                                    .frame(width: 2, height: 24)
                                                    .padding(.leading, 2)
                                            }
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .id(hit.id)
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 12)
                    }
                    .onChange(of: selectedIndex) { _, _ in
                        if !store.searchHits.isEmpty {
                            proxy.scrollTo(store.searchHits[clampedIndex].id, anchor: .center)
                        }
                    }
                }
            }
        } footer: {
            HStack {
                Text("↑↓ Navigate   ↵ Jump to Session   Esc Close")
                    .font(.system(size: 11))
                    .foregroundStyle(LapisTheme.textTertiary)
                Spacer()
                Text("\(store.searchHits.count) hits")
                    .font(.system(size: 11))
                    .foregroundStyle(LapisTheme.textTertiary)
            }
        }
        .onAppear {
            selectedIndex = 0
            isSearchFocused = true
            store.searchAllSessions(query: "")
        }
        .onChange(of: query) { _, next in
            selectedIndex = 0
            store.searchAllSessions(query: next)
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
        guard !store.searchHits.isEmpty else { return 0 }
        return max(0, min(store.searchHits.count - 1, selectedIndex))
    }

    private func moveSelection(_ delta: Int) {
        let count = store.searchHits.count
        guard count > 0 else { return }
        selectedIndex = (clampedIndex + delta + count) % count
    }

    private func jumpToSelected() {
        guard !store.searchHits.isEmpty else { return }
        jump(to: store.searchHits[clampedIndex])
    }

    private func jump(to hit: SearchHit) {
        store.selectedSessionId = hit.sessionId
        closeModal()
    }

    private func closeModal() {
        onDismiss()
    }
}

// MARK: - 4. ToolsModalView (640×540)
