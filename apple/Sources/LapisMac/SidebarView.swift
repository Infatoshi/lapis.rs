import AppKit
import LapisKit
import SwiftUI

/// Bespoke dark OLED command-deck sidebar with category-colored rails, vector harness marks, and effort auras.
struct SidebarView: View {
    @Bindable var store: WorkspaceStore
    var onOpenPalette: () -> Void = {}
    var onNewAgent: () -> Void = {}
    var onToggleBrowser: (() -> Void)? = nil

    @State private var filterText: String = ""
    @State private var syncPulse: Bool = false
    @FocusState private var filterFocused: Bool

    private var trimmedFilter: String {
        filterText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredCategories: [(name: String, color: Color, sessions: [SessionInfo])] {
        let query = trimmedFilter.lowercased()
        return store.categories.compactMap { category in
            let allInCat = store.sessions(in: category)
            let catHex = allInCat.first(where: { !$0.categoryColor.isEmpty })?.categoryColor ?? "#E59B4B"
            let catColor = LapisTheme.color(hex: catHex)
            let matching = query.isEmpty ? allInCat : allInCat.filter { sessionMatches($0, query: query) }
            guard !matching.isEmpty else { return nil }
            return (name: category, color: catColor, sessions: matching)
        }
    }

    private var workingCount: Int {
        store.sessions.filter { $0.status == "working" }.count
    }

    private var attentionCount: Int {
        store.sessions.filter { $0.needsMe }.count
    }

    private var isBrowserOpen: Bool {
        !(store.browserURL?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    var body: some View {
        VStack(spacing: 0) {
            topCommandBar
            hairlineDivider

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 11) {
                    if filteredCategories.isEmpty {
                        emptyStateView
                    } else {
                        ForEach(filteredCategories, id: \.name) { group in
                            categorySection(name: group.name, color: group.color, sessions: group.sessions)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
            }

            hairlineDivider
            footerBar
        }
        .background(LapisTheme.sidebarBg)
    }

    // MARK: - Top Search & Command Bar

    private var topCommandBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                CommandPaletteButton(action: onOpenPalette)
                    .keyboardShortcut("k", modifiers: .command)

                Spacer(minLength: 4)

                sessionCounterPill

                SyncMirrorButton(isSpinning: syncPulse) {
                    withAnimation(.easeInOut(duration: 0.45)) {
                        syncPulse.toggle()
                    }
                    store.syncWorkspaceMirror()
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(filterFocused ? LapisTheme.accentAmber : LapisTheme.textTertiary)

                TextField("Filter sessions...", text: $filterText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(LapisTheme.textPrimary)
                    .focused($filterFocused)

                if !filterText.isEmpty {
                    Button {
                        filterText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(LapisTheme.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear filter")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(LapisTheme.windowBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        filterFocused ? LapisTheme.hairlineBright : LapisTheme.hairline,
                        lineWidth: 1
                    )
            )
        }
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 9)
        .background(LapisTheme.sidebarBg)
    }

    private var sessionCounterPill: some View {
        HStack(spacing: 5) {
            if workingCount > 0 {
                Circle()
                    .fill(LapisTheme.workingBlue)
                    .frame(width: 5, height: 5)
            }
            Text("\(store.sessions.count)")
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(LapisTheme.textSecondary)
                .monospacedDigit()
            if attentionCount > 0 {
                Text("· \(attentionCount)◆")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(LapisTheme.accentAmber)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(
            Capsule(style: .continuous)
                .fill(LapisTheme.cardBg)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(LapisTheme.hairline, lineWidth: 1)
        )
        .help("\(store.sessions.count) active sessions, \(workingCount) working, \(attentionCount) needing attention")
    }

    // MARK: - Category Groups & 2px Rail

    private func categorySection(name: String, color: Color, sessions: [SessionInfo]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(name.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(1.35)
                    .foregroundStyle(color.opacity(0.92))
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text("\(sessions.count)")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(LapisTheme.textTertiary)
                    .monospacedDigit()
            }
            .padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 2) {
                ForEach(sessions) { session in
                    SessionSidebarRow(
                        session: session,
                        isSelected: store.selectedSessionId == session.id,
                        onSelect: {
                            store.selectedSessionId = session.id
                        },
                        onToggleViewMode: {
                            store.selectedSessionId = session.id
                            store.toggleViewMode()
                        },
                        onKill: {
                            store.selectedSessionId = session.id
                            store.killSelected()
                        },
                        onCopyId: {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(session.id, forType: .string)
                        }
                    )
                }
            }
            .padding(.leading, 9)
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [color.opacity(0.9), color.opacity(0.45)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 2)
                    .padding(.vertical, 2)
            }
        }
    }

    // MARK: - Empty State

    private var emptyStateView: some View {
        VStack(spacing: 8) {
            if trimmedFilter.isEmpty {
                Text("No active sessions")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LapisTheme.textSecondary)
                Button {
                    onNewAgent()
                } label: {
                    Text("+ Spawn Agent")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(LapisTheme.accentAmber)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(LapisTheme.cardBg)
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(LapisTheme.hairlineBright, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            } else {
                Text("No sessions match \"\(trimmedFilter)\"")
                    .font(.system(size: 11.5))
                    .foregroundStyle(LapisTheme.textTertiary)
                    .multilineTextAlignment(.center)
                Button {
                    filterText = ""
                } label: {
                    Text("Clear filter")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(LapisTheme.textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
    }

    // MARK: - Bottom Footer Bar

    private var footerBar: some View {
        HStack(spacing: 4) {
            FooterActionButton(action: onNewAgent) {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(LapisTheme.accentAmber)
                    Text("New")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(LapisTheme.textPrimary)
                        .lineLimit(1)
                    Text("⌘N")
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(LapisTheme.textTertiary)
                        .lineLimit(1)
                }
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            }
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .keyboardShortcut("n", modifiers: .command)

            FooterIconButton(isActive: isBrowserOpen) {
                if let onToggleBrowser {
                    onToggleBrowser()
                } else if isBrowserOpen {
                    store.openBrowser("")
                } else {
                    store.openBrowser("https://localhost:3000")
                }
            } label: {
                Image(systemName: "globe")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isBrowserOpen ? LapisTheme.accentTeal : LapisTheme.textSecondary)
            }
            .keyboardShortcut("b", modifiers: [.command, .shift])
            .help("Toggle Browser (⌘⇧B)")

            Spacer(minLength: 0)

            daemonHealthPill
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background(LapisTheme.windowBg.opacity(0.65))
    }

    private var daemonHealthPill: some View {
        let online = store.daemonPid > 0
        return HStack(spacing: 5) {
            Circle()
                .fill(online ? LapisTheme.accentTeal : LapisTheme.attentionCoral)
                .frame(width: 5.5, height: 5.5)
                .shadow(
                    color: (online ? LapisTheme.accentTeal : LapisTheme.attentionCoral).opacity(0.6),
                    radius: 3
                )
            Text(online ? "lapisd \(String(store.daemonPid))" : "offline")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(LapisTheme.textTertiary)
                .monospacedDigit()
                .lineLimit(1)
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            Capsule(style: .continuous)
                .fill(LapisTheme.cardBg)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(LapisTheme.hairline, lineWidth: 1)
        )
        .help(online ? "Connected to lapisd PID \(String(store.daemonPid))" : "Daemon disconnected")
    }

    private var hairlineDivider: some View {
        Rectangle()
            .fill(LapisTheme.hairline)
            .frame(height: 1)
    }

    private func sessionMatches(_ session: SessionInfo, query: String) -> Bool {
        session.title.lowercased().contains(query)
            || session.category.lowercased().contains(query)
            || session.harness.lowercased().contains(query)
            || session.model.lowercased().contains(query)
            || session.remoteHost.lowercased().contains(query)
            || session.cwd.lowercased().contains(query)
    }
}

// MARK: - Session Row

struct SessionSidebarRow: View {
    let session: SessionInfo
    let isSelected: Bool
    let onSelect: () -> Void
    let onToggleViewMode: () -> Void
    let onKill: () -> Void
    let onCopyId: () -> Void

    @State private var isHovered: Bool = false

    private var isWorking: Bool {
        session.status == "working"
    }

    private var displayModel: String {
        LapisTheme.displayModelName(session.model)
    }

    private var hasSecondaryMeta: Bool {
        !session.remoteHost.isEmpty
    }

    private var rowTooltip: String {
        var parts: [String] = []
        if session.mirrored {
            parts.append("Live mirrored session")
        }
        if !session.remoteHost.isEmpty {
            parts.append("ssh:\(session.remoteHost)")
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 8) {
                WorkingStatusMark(
                    harness: session.harness,
                    isWorking: isWorking,
                    isSelected: isSelected,
                    alive: session.alive
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(session.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(session.alive ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if !session.remoteHost.isEmpty {
                        Text(session.remoteHost)
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(LapisTheme.textSecondary)
                            .lineLimit(1)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(LapisTheme.cardElevated)
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(LapisTheme.hairline, lineWidth: 0.75)
                            )
                    }
                }

                Spacer(minLength: 4)

                if !displayModel.isEmpty {
                    EffortAuraText(displayModel, effort: session.effort, fontSize: 11, weight: .medium)
                }

                statusBeacon
            }
            .padding(.horizontal, 9)
            .padding(.vertical, hasSecondaryMeta ? 5 : 5.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(rowBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(rowBorder, lineWidth: 1)
            )
            .overlay(alignment: .leading) {
                if isSelected {
                    RoundedRectangle(cornerRadius: 0.5, style: .continuous)
                        .fill(LapisTheme.accentAmber)
                        .frame(width: 1.5)
                        .padding(.vertical, 5)
                        .padding(.leading, 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(rowTooltip)
        .onHover { hovering in
            isHovered = hovering
        }
        .contextMenu {
            Button {
                onToggleViewMode()
            } label: {
                Label(
                    session.viewMode == "thread" ? "Switch to Terminal" : "Switch to Thread",
                    systemImage: session.viewMode == "thread" ? "terminal" : "text.bubble"
                )
            }

            Button {
                onCopyId()
            } label: {
                Label("Copy Session ID", systemImage: "doc.on.doc")
            }

            Divider()

            Button(role: .destructive) {
                onKill()
            } label: {
                Label("Kill Session", systemImage: "xmark.circle")
            }
        }
    }

    private var rowBackground: Color {
        if isSelected { return LapisTheme.selectedBg }
        if isHovered { return LapisTheme.hoverBg }
        return .clear
    }

    private var rowBorder: Color {
        if isSelected { return LapisTheme.hairlineBright }
        if isHovered { return LapisTheme.hairline.opacity(0.7) }
        return .clear
    }

    @ViewBuilder
    private var statusBeacon: some View {
        if session.needsMe {
            Text("◆")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(LapisTheme.accentAmber)
                .shadow(color: LapisTheme.accentAmber.opacity(0.65), radius: 4)
                .help(session.judgeReason.isEmpty ? "Needs your attention" : session.judgeReason)
        } else if session.unseen {
            Circle()
                .fill(LapisTheme.workingBlue)
                .frame(width: 5.5, height: 5.5)
                .shadow(color: LapisTheme.workingBlue.opacity(0.55), radius: 2.5)
                .help("New unread output")
        }
    }
}

// MARK: - Working Pulse & Chrome Controls

private struct WorkingStatusMark: View {
    let harness: String
    let isWorking: Bool
    let isSelected: Bool
    let alive: Bool

    @State private var pulse: Bool = false

    private var tint: Color {
        if !alive { return LapisTheme.textTertiary }
        if isSelected { return LapisTheme.textPrimary }
        return LapisTheme.textSecondary
    }

    var body: some View {
        ZStack {
            if isWorking {
                Circle()
                    .stroke(LapisTheme.workingBlue.opacity(pulse ? 0.15 : 0.65), lineWidth: 1.25)
                    .frame(width: 20, height: 20)
                    .scaleEffect(pulse ? 1.18 : 0.94)
            }

            HarnessMark(harness: harness, size: 14, tint: tint)

            if isWorking {
                Circle()
                    .fill(LapisTheme.workingBlue)
                    .frame(width: 4.5, height: 4.5)
                    .shadow(color: LapisTheme.workingBlue.opacity(0.85), radius: 3)
                    .offset(x: 6.5, y: 6.5)
            }
        }
        .frame(width: 18, height: 18)
        .onAppear {
            if isWorking {
                startPulse()
            }
        }
        .onChange(of: isWorking) { _, active in
            if active {
                startPulse()
            } else {
                pulse = false
            }
        }
    }

    private func startPulse() {
        pulse = false
        withAnimation(.easeInOut(duration: 1.15).repeatForever(autoreverses: true)) {
            pulse = true
        }
    }
}

private struct CommandPaletteButton: View {
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(isHovered ? LapisTheme.accentAmber : LapisTheme.textSecondary)
                Text("Jump")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(LapisTheme.textPrimary)
                Text("⌘K")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(LapisTheme.textTertiary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .fill(LapisTheme.windowBg)
                    )
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(isHovered ? LapisTheme.cardElevated : LapisTheme.cardBg)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(isHovered ? LapisTheme.hairlineBright : LapisTheme.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("Open Command Palette (⌘K)")
    }
}

private struct SyncMirrorButton: View {
    let isSpinning: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isHovered ? LapisTheme.accentTeal : LapisTheme.textSecondary)
                .rotationEffect(.degrees(isSpinning ? 180 : 0))
                .frame(width: 24, height: 24)
                .background(
                    Circle()
                        .fill(isHovered ? LapisTheme.cardElevated : LapisTheme.cardBg)
                )
                .overlay(
                    Circle()
                        .strokeBorder(isHovered ? LapisTheme.hairlineBright : LapisTheme.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("Sync workspace mirror")
    }
}

private struct FooterActionButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            label()
                .padding(.horizontal, 6.5)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isHovered ? LapisTheme.cardElevated : LapisTheme.cardBg)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(isHovered ? LapisTheme.hairlineBright : LapisTheme.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct FooterIconButton<Label: View>: View {
    let isActive: Bool
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            label()
                .frame(width: 26, height: 25)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isActive || isHovered ? LapisTheme.cardElevated : LapisTheme.cardBg)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(
                            isActive ? LapisTheme.accentTeal.opacity(0.45) : (isHovered ? LapisTheme.hairlineBright : LapisTheme.hairline),
                            lineWidth: 1
                        )
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
