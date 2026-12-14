import LapisKit
import SwiftUI

enum PaletteAction: String, CaseIterable, Identifiable {
    case newAgent
    case newTerminal
    case newCategory
    case resumeConversation
    case searchAgents
    case toggleViewMode
    case toggleSidebar
    case togglePreviews
    case toggleSideTerminal
    case pickTerminalMachine
    case splitRight
    case splitDown
    case zoomTile
    case findInTerminal
    case reopenClosed
    case openSettings
    case openTools
    case openUsage
    case openAttention
    case toggleBrowser
    case switchModel
    case nextAttention
    case clearPings
    case syncMirror
    case textBigger
    case textSmaller
    case textReset

    var id: String { rawValue }

    var title: String {
        switch self {
        case .newAgent: return "New Agent"
        case .newTerminal: return "New Terminal"
        case .newCategory: return "New Category"
        case .resumeConversation: return "Resume Conversation"
        case .searchAgents: return "Search Agents & Transcripts"
        case .toggleViewMode: return "Toggle Thread / Terminal"
        case .toggleSidebar: return "Toggle Sidebar"
        case .togglePreviews: return "Toggle Bottom Previews"
        case .toggleSideTerminal: return "Toggle Side Terminal"
        case .pickTerminalMachine: return "Pick Side Terminal Machine"
        case .splitRight: return "Split Right"
        case .splitDown: return "Split Down"
        case .zoomTile: return "Zoom Terminal Tile"
        case .findInTerminal: return "Find in Terminal"
        case .reopenClosed: return "Reopen Closed Session"
        case .openSettings: return "Settings"
        case .openTools: return "Tools Status"
        case .openUsage: return "Usage Summary"
        case .openAttention: return "Attention Requests"
        case .toggleBrowser: return "Toggle Browser Pane"
        case .switchModel: return "Switch Model & Thinking"
        case .nextAttention: return "Jump to Next Attention"
        case .clearPings: return "Clear All Notifications"
        case .syncMirror: return "Sync Live Lapis Workspace"
        case .textBigger: return "Text Size Bigger"
        case .textSmaller: return "Text Size Smaller"
        case .textReset: return "Reset Text Size"
        }
    }

    var shortcut: String? {
        switch self {
        case .newAgent: return "⌘T"
        case .newTerminal: return "⌘⇧N"
        case .newCategory: return "⌘N"
        case .resumeConversation: return "⌘O"
        case .searchAgents: return "⌘K"
        case .toggleViewMode: return "Esc"
        case .toggleSidebar: return "⌘B"
        case .togglePreviews: return nil
        case .toggleSideTerminal: return "⌘`"
        case .pickTerminalMachine: return "⌘~"
        case .splitRight: return "⌘D"
        case .splitDown: return "⌘⇧D"
        case .zoomTile: return "⌘⇧↩"
        case .findInTerminal: return "⌘F"
        case .reopenClosed: return "⌘⇧T"
        case .openSettings: return "⌘,"
        case .openTools: return nil
        case .openUsage: return nil
        case .openAttention: return nil
        case .toggleBrowser: return "⌘⇧B"
        case .switchModel: return "⌘J"
        case .nextAttention: return "⌘⌥J"
        case .clearPings: return nil
        case .syncMirror: return "⌘⇧R"
        case .textBigger: return "⌘="
        case .textSmaller: return "⌘-"
        case .textReset: return "⌘0"
        }
    }

    var symbolName: String {
        switch self {
        case .newAgent: return "plus.circle"
        case .newTerminal: return "terminal"
        case .newCategory: return "folder.badge.plus"
        case .resumeConversation: return "clock.arrow.circlepath"
        case .searchAgents: return "magnifyingglass"
        case .toggleViewMode: return "arrow.left.arrow.right"
        case .toggleSidebar: return "sidebar.left"
        case .togglePreviews: return "rectangle.grid.3x2"
        case .toggleSideTerminal: return "rectangle.righthalf.inset.filled"
        case .pickTerminalMachine: return "server.rack"
        case .splitRight: return "rectangle.split.2x1"
        case .splitDown: return "rectangle.split.1x2"
        case .zoomTile: return "arrow.up.left.and.arrow.down.right"
        case .findInTerminal: return "doc.text.magnifyingglass"
        case .reopenClosed: return "arrow.uturn.backward.circle"
        case .openSettings: return "gearshape"
        case .openTools: return "wrench.and.screwdriver"
        case .openUsage: return "chart.bar"
        case .openAttention: return "bell.badge"
        case .toggleBrowser: return "globe"
        case .switchModel: return "cpu"
        case .nextAttention: return "arrow.forward.circle"
        case .clearPings: return "checkmark.circle"
        case .syncMirror: return "arrow.triangle.2.circlepath"
        case .textBigger: return "textformat.size.larger"
        case .textSmaller: return "textformat.size.smaller"
        case .textReset: return "textformat.size"
        }
    }

    var searchKeywords: String {
        switch self {
        case .newAgent: return "spawn create launch wizard agent session"
        case .newTerminal: return "zsh shell terminal tab new"
        case .newCategory: return "category folder group create"
        case .resumeConversation: return "resume history claude codex conversation"
        case .searchAgents: return "search find transcript folder agents"
        case .toggleViewMode: return "thread terminal switch reading view mode"
        case .toggleSidebar: return "sidebar panel rail toggle hide show"
        case .togglePreviews: return "previews bottom tiles strip"
        case .toggleSideTerminal: return "side terminal quick drawer right"
        case .pickTerminalMachine: return "ssh host machine remote side terminal"
        case .splitRight: return "split pane right horizontal tile"
        case .splitDown: return "split pane down vertical tile"
        case .zoomTile: return "zoom maximize focus tile pane"
        case .findInTerminal: return "find search terminal buffer"
        case .reopenClosed: return "reopen undo restore closed session"
        case .openSettings: return "settings preferences themes fonts config"
        case .openTools: return "tools cli probe version status"
        case .openUsage: return "usage tokens billing daily sparkline"
        case .openAttention: return "attention requests approvals waiting"
        case .toggleBrowser: return "web preview browser pane"
        case .switchModel: return "model harness thinking effort reasoning slider switch"
        case .nextAttention: return "attention needs me jump next"
        case .clearPings: return "clear notifications pings unseen seen mark all read"
        case .syncMirror: return "sync mirror live lapis workspace refresh"
        case .textBigger: return "font zoom larger bigger increase text size"
        case .textSmaller: return "font zoom smaller decrease text size"
        case .textReset: return "font zoom reset default text size"
        }
    }
}

/// Full `⌘⇧P` Commands & Session switcher palette using calm matte `LapisTheme` tokens.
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
            let actionEntries = PaletteAction.allCases.map { PaletteEntry.action($0) }
            let sessionEntries = sessions.map { PaletteEntry.session($0) }
            return actionEntries + sessionEntries
        }

        var scored: [(score: Int, priority: Int, entry: PaletteEntry)] = []
        for action in PaletteAction.allCases {
            let haystack = "\(action.title) \(action.shortcut ?? "") \(action.searchKeywords)"
            if let s = Self.fuzzyScore(query: trimmed, target: haystack) {
                let titleBonus = Self.fuzzyScore(query: trimmed, target: action.title) != nil ? 45 : 0
                scored.append((s + titleBonus, 2, .action(action)))
            }
        }

        for session in sessions {
            let haystack = "\(session.title) \(session.category) \(session.harness) \(session.model) \(session.effort) \(session.remoteHost) \(session.cwd)"
            if let s = Self.fuzzyScore(query: trimmed, target: haystack) {
                let titleBonus = Self.fuzzyScore(query: trimmed, target: session.title) != nil ? 40 : 0
                let attnBonus = session.needsMe ? 15 : 0
                scored.append((s + titleBonus + attnBonus, 1, .session(session)))
            }
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.priority > rhs.priority
        }
        return scored.map(\.entry)
    }

    var body: some View {
        VStack(spacing: 0) {
            searchHeader
            LapisTheme.hairline.frame(height: 0.5)
            resultsList
            LapisTheme.hairline.frame(height: 0.5)
            footerBar
        }
        .frame(maxWidth: 610, maxHeight: 480)
        .background(LapisTheme.sidebarBg)
        .lapisPanelFrame()
        .padding(.top, 72)
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear {
            selectedIndex = 0
            isSearchFocused = true
        }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
        }
        .resultNavigation(move: moveSelection)
        .onKeyPress(.escape) {
            onDismiss()
            return .handled
        }
    }

    private var searchHeader: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(LapisTheme.textSecondary)

            TextField(lapisPlaceholder: "Run command or jump to agent…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 17))
                .foregroundStyle(LapisTheme.textPrimary)
                .focused($isSearchFocused)
                .onSubmit {
                    executeSelected()
                }

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(LapisTheme.textTertiary)
                }
                .buttonStyle(.plain)
            }

            ShortcutKeycap(label: "esc")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 15)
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
                            Text("No matching commands or agents")
                                .font(.system(size: 13))
                                .foregroundStyle(LapisTheme.textTertiary)
                                .padding(.vertical, 32)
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
                .padding(8)
                .quietScrollbars()
            }
            .background(LapisTheme.stageBg)
            .onChange(of: selectedIndex) { _, _ in
                let idx = clampedIndex(entries.count)
                if idx >= 0 && idx < entries.count {
                    proxy.scrollTo(entries[idx].id)
                }
            }
        }
    }

    @ViewBuilder
    private func entryRow(_ entry: PaletteEntry, isSelected: Bool) -> some View {
        let isHovered = hoveredId == entry.id

        HStack(spacing: 10) {
            switch entry {
            case .action(let action):
                Image(systemName: action.symbolName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isSelected ? LapisTheme.accent : LapisTheme.textSecondary)
                    .frame(width: 18)

                Text(action.title)
                    .font(.system(size: 15, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(LapisTheme.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                if let shortcut = action.shortcut {
                    ShortcutKeycap(label: shortcut)
                }

            case .session(let session):
                HarnessMark(
                    harness: session.harness,
                    size: 14,
                    tint: session.needsMe ? LapisTheme.accentAmber : (isSelected ? LapisTheme.accent : LapisTheme.textSecondary)
                )
                .frame(width: 18)

                Text(session.title)
                    .font(.system(size: 15, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(LapisTheme.textPrimary)
                    .lineLimit(1)

                Text(session.category)
                    .font(.system(size: 13))
                    .foregroundStyle(LapisTheme.textSecondary)
                    .lineLimit(1)

                if !session.remoteHost.isEmpty {
                    Text(session.remoteHost)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(LapisTheme.textTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if !session.model.isEmpty {
                    let display = LapisTheme.displayModelName(session.model)
                    let subtitle = session.effort.isEmpty ? display : "\(display) · \(session.effort)"
                    Text(subtitle)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(LapisTheme.effortColor(session.effort))
                        .lineLimit(1)
                }

                if session.needsMe {
                    Circle()
                        .fill(LapisTheme.accentAmber)
                        .frame(width: 6, height: 6)
                }
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .padding(.vertical, 9)
        .lapisRowSelection(isSelected, hovered: isHovered)
        .contentShape(Rectangle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var footerBar: some View {
        let count = filteredEntries.count
        return HStack(spacing: 14) {
            Text("↑↓ or Tab to navigate")
            Text("↵ Execute")
            Spacer()
            Text("\(count) \(count == 1 ? "result" : "results")")
        }
        .font(.system(size: 13))
        .foregroundStyle(LapisTheme.textTertiary)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(LapisTheme.cardBg)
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
