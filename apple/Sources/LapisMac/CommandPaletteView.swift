import LapisKit
import SwiftUI

enum PaletteAction: String, CaseIterable, Identifiable {
    case newAgent, toggleViewMode, toggleBrowser, toggleSidebar, syncMirror, nextAttention
    var id: String { rawValue }

    var title: String {
        switch self {
        case .newAgent: return "New Agent"
        case .toggleViewMode: return "Toggle Thread / Terminal"
        case .toggleBrowser: return "Toggle Browser Pane"
        case .toggleSidebar: return "Toggle Sidebar"
        case .syncMirror: return "Sync Live Lapis Workspace"
        case .nextAttention: return "Jump to Next Attention"
        }
    }

    var shortcut: String? {
        switch self {
        case .newAgent: return "⌘N"
        case .toggleViewMode: return "Esc"
        case .toggleBrowser: return "⌘⇧B"
        case .toggleSidebar: return "⌘B"
        case .syncMirror: return nil
        case .nextAttention: return "Tab"
        }
    }

    var symbolName: String {
        switch self {
        case .newAgent: return "plus.circle"
        case .toggleViewMode: return "arrow.left.arrow.right"
        case .toggleBrowser: return "globe"
        case .toggleSidebar: return "sidebar.left"
        case .syncMirror: return "arrow.triangle.2.circlepath"
        case .nextAttention: return "bell.badge"
        }
    }

    var searchKeywords: String {
        switch self {
        case .newAgent: return "spawn create launch agent session"
        case .toggleViewMode: return "thread terminal switch mode"
        case .toggleBrowser: return "web preview browser pane"
        case .toggleSidebar: return "sidebar panel toggle hide show"
        case .syncMirror: return "sync mirror live lapis workspace refresh"
        case .nextAttention: return "attention needs me jump next tab"
        }
    }
}

struct CommandPaletteView: View {
    let sessions: [SessionInfo]
    let onSelectSession: (String) -> Void
    let onAction: (PaletteAction) -> Void
    let onDismiss: () -> Void

    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @State private var hoveredId: String?
    @FocusState private var isSearchFocused: Bool

    private enum PaletteEntry: Identifiable {
        case session(SessionInfo)
        case action(PaletteAction)

        var id: String {
            switch self {
            case .session(let s): return "session:\(s.id)"
            case .action(let a): return "action:\(a.id)"
            }
        }
    }

    private var filteredEntries: [PaletteEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            let sessionEntries = sessions.map { PaletteEntry.session($0) }
            let actionEntries = PaletteAction.allCases.map { PaletteEntry.action($0) }
            return sessionEntries + actionEntries
        }

        var scored: [(score: Int, priority: Int, entry: PaletteEntry)] = []
        for session in sessions {
            let haystack = "\(session.title) \(session.category) \(session.harness) \(session.model) \(session.effort) \(session.remoteHost)"
            if let s = Self.fuzzyScore(query: trimmed, target: haystack) {
                let titleBonus = Self.fuzzyScore(query: trimmed, target: session.title) != nil ? 40 : 0
                let attnBonus = session.needsMe ? 15 : 0
                scored.append((s + titleBonus + attnBonus, 1, .session(session)))
            }
        }

        for action in PaletteAction.allCases {
            let haystack = "\(action.title) \(action.searchKeywords)"
            if let s = Self.fuzzyScore(query: trimmed, target: haystack) {
                let titleBonus = Self.fuzzyScore(query: trimmed, target: action.title) != nil ? 40 : 0
                scored.append((s + titleBonus, 0, .action(action)))
            }
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.priority > rhs.priority
        }
        return scored.map(\.entry)
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    onDismiss()
                }

            VStack(spacing: 0) {
                searchHeader
                Divider().overlay(LapisTheme.hairline)
                resultsList
                Divider().overlay(LapisTheme.hairline)
                footerBar
            }
            .frame(width: 560)
            .frame(maxHeight: 440)
            .background(LapisTheme.cardElevated)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(LapisTheme.hairlineBright, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.55), radius: 28, x: 0, y: 16)
            .padding(.top, 72)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .onAppear {
            selectedIndex = 0
            isSearchFocused = true
        }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
        }
        .onKeyPress(.upArrow) {
            moveSelection(-1)
            return .handled
        }
        .onKeyPress(.downArrow) {
            moveSelection(1)
            return .handled
        }
        .onKeyPress(.escape) {
            onDismiss()
            return .handled
        }
    }

    private var searchHeader: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(LapisTheme.textSecondary)

            TextField("Jump to agent or run command…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 14.5))
                .foregroundStyle(LapisTheme.textPrimary)
                .focused($isSearchFocused)
                .onSubmit {
                    executeSelected()
                }
                .onKeyPress(.upArrow) {
                    moveSelection(-1)
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    moveSelection(1)
                    return .handled
                }
                .onKeyPress(.escape) {
                    onDismiss()
                    return .handled
                }

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(LapisTheme.textTertiary)
                }
                .buttonStyle(.plain)
            }

            keycapBadge("ESC")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(LapisTheme.cardBg)
    }

    private var resultsList: some View {
        let entries = filteredEntries
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if entries.isEmpty {
                        HStack {
                            Spacer()
                            Text("No matching agents or commands")
                                .font(.system(size: 13))
                                .foregroundStyle(LapisTheme.textTertiary)
                                .padding(.vertical, 28)
                            Spacer()
                        }
                    } else {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { idx, entry in
                            entryRow(entry, isSelected: idx == clampedIndex(entries.count))
                                .id(entry.id)
                                .onTapGesture {
                                    execute(entry)
                                }
                                .onHover { inside in
                                    hoveredId = inside ? entry.id : (hoveredId == entry.id ? nil : hoveredId)
                                }
                        }
                    }
                }
                .padding(6)
            }
            .onChange(of: selectedIndex) { _, _ in
                let idx = clampedIndex(entries.count)
                if idx >= 0 && idx < entries.count {
                    proxy.scrollTo(entries[idx].id, anchor: .center)
                }
            }
        }
    }

    @ViewBuilder
    private func entryRow(_ entry: PaletteEntry, isSelected: Bool) -> some View {
        let isHovered = hoveredId == entry.id
        let rowBg: Color = isSelected ? LapisTheme.selectedBg : (isHovered ? LapisTheme.hoverBg : .clear)

        HStack(spacing: 10) {
            switch entry {
            case .session(let session):
                HarnessMark(
                    harness: session.harness,
                    size: 14,
                    tint: session.needsMe ? LapisTheme.accentAmber : LapisTheme.textSecondary
                )
                .frame(width: 18)

                Text(session.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LapisTheme.textPrimary)
                    .lineLimit(1)

                Text(session.category)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(LapisTheme.textSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(LapisTheme.cardBg)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(LapisTheme.hairline, lineWidth: 1))

                if !session.remoteHost.isEmpty {
                    Text(session.remoteHost)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(LapisTheme.textTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if !session.model.isEmpty {
                    let subtitle = session.effort.isEmpty
                        ? session.model
                        : "\(session.model) · \(session.effort)"
                    Text(subtitle)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(LapisTheme.effortColor(session.effort))
                        .lineLimit(1)
                }

                if session.needsMe {
                    Circle()
                        .fill(LapisTheme.accentAmber)
                        .frame(width: 6, height: 6)
                }

            case .action(let action):
                Image(systemName: action.symbolName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LapisTheme.accentTeal)
                    .frame(width: 18)

                Text(action.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LapisTheme.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                if let shortcut = action.shortcut {
                    keycapBadge(shortcut)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(rowBg)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(isSelected ? LapisTheme.hairlineBright : .clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
    }

    private var footerBar: some View {
        let count = filteredEntries.count
        return HStack(spacing: 14) {
            Text("↑↓ Navigate")
            Text("↵ Execute")
            Text("Esc Close")
            Spacer()
            Text("\(count) \(count == 1 ? "result" : "results")")
        }
        .font(.system(size: 11))
        .foregroundStyle(LapisTheme.textTertiary)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(LapisTheme.cardBg)
    }

    private func keycapBadge(_ label: String) -> some View {
        Text(label)
            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
            .foregroundStyle(LapisTheme.textTertiary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(LapisTheme.cardBg)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .stroke(LapisTheme.hairline, lineWidth: 1)
            )
    }

    private func clampedIndex(_ count: Int) -> Int {
        guard count > 0 else { return 0 }
        return max(0, min(count - 1, selectedIndex))
    }

    private func moveSelection(_ delta: Int) {
        let count = filteredEntries.count
        guard count > 0 else { return }
        selectedIndex = (clampedIndex(count) + delta + count) % count
    }

    private func executeSelected() {
        let entries = filteredEntries
        guard !entries.isEmpty else { return }
        let idx = clampedIndex(entries.count)
        execute(entries[idx])
    }

    private func execute(_ entry: PaletteEntry) {
        onDismiss()
        switch entry {
        case .session(let session):
            onSelectSession(session.id)
        case .action(let action):
            onAction(action)
        }
    }

    private static func fuzzyScore(query: String, target: String) -> Int? {
        let qChars = Array(query.lowercased())
        let tChars = Array(target.lowercased())
        guard !qChars.isEmpty else { return 0 }
        guard !tChars.isEmpty else { return nil }

        var score = 0
        if target.localizedCaseInsensitiveContains(query) {
            score += 30
            if target.lowercased().hasPrefix(query.lowercased()) {
                score += 50
            }
        }

        var qIdx = 0
        var lastMatchIdx = -2
        for (tIdx, ch) in tChars.enumerated() {
            if ch == qChars[qIdx] {
                score += 10
                if tIdx == lastMatchIdx + 1 {
                    score += 8
                }
                if tIdx == 0 || tChars[tIdx - 1] == " " || tChars[tIdx - 1] == "-" || tChars[tIdx - 1] == "_" || tChars[tIdx - 1] == "/" {
                    score += 12
                }
                lastMatchIdx = tIdx
                qIdx += 1
                if qIdx == qChars.count {
                    return score
                }
            }
        }
        return nil
    }
}
