import AppKit
import LapisKit
import SwiftUI

// MARK: - Binary Split Tree Model

enum TileSplitAxis: String, Equatable, Sendable {
    case horizontal
    case vertical
}

indirect enum TileNode: Equatable, Sendable {
    case leaf(sessionId: String)
    case split(axis: TileSplitAxis, ratio: CGFloat, first: TileNode, second: TileNode)

    var allSessionIds: [String] {
        switch self {
        case .leaf(let id):
            return [id]
        case .split(_, _, let first, let second):
            return first.allSessionIds + second.allSessionIds
        }
    }

    var isSingleLeaf: Bool {
        if case .leaf = self { return true }
        return false
    }

    func contains(sessionId: String) -> Bool {
        switch self {
        case .leaf(let id):
            return id == sessionId
        case .split(_, _, let first, let second):
            return first.contains(sessionId: sessionId) || second.contains(sessionId: sessionId)
        }
    }

    func splitting(targetId: String, with newSessionId: String, axis: TileSplitAxis) -> TileNode {
        switch self {
        case .leaf(let id):
            if id == targetId {
                return .split(
                    axis: axis,
                    ratio: 0.5,
                    first: .leaf(sessionId: id),
                    second: .leaf(sessionId: newSessionId)
                )
            }
            return self
        case .split(let currentAxis, let ratio, let first, let second):
            return .split(
                axis: currentAxis,
                ratio: ratio,
                first: first.splitting(targetId: targetId, with: newSessionId, axis: axis),
                second: second.splitting(targetId: targetId, with: newSessionId, axis: axis)
            )
        }
    }

    func removing(sessionId: String) -> TileNode? {
        switch self {
        case .leaf(let id):
            return id == sessionId ? nil : self
        case .split(let axis, let ratio, let first, let second):
            let nextFirst = first.removing(sessionId: sessionId)
            let nextSecond = second.removing(sessionId: sessionId)
            switch (nextFirst, nextSecond) {
            case (nil, nil):
                return nil
            case (let remaining?, nil):
                return remaining
            case (nil, let remaining?):
                return remaining
            case (let f?, let s?):
                return .split(axis: axis, ratio: ratio, first: f, second: s)
            }
        }
    }

    func updatingRatio(at path: [Int], ratio: CGFloat) -> TileNode {
        let clamped = min(0.85, max(0.15, ratio))
        switch self {
        case .leaf:
            return self
        case .split(let axis, let currentRatio, let first, let second):
            guard let branch = path.first else {
                return .split(axis: axis, ratio: clamped, first: first, second: second)
            }
            let tail = Array(path.dropFirst())
            if branch == 0 {
                return .split(
                    axis: axis,
                    ratio: currentRatio,
                    first: first.updatingRatio(at: tail, ratio: clamped),
                    second: second
                )
            } else {
                return .split(
                    axis: axis,
                    ratio: currentRatio,
                    first: first,
                    second: second.updatingRatio(at: tail, ratio: clamped)
                )
            }
        }
    }
}

// MARK: - In-Terminal Find Bar

struct TerminalFindBar: View {
    @Binding var query: String
    let matchCount: Int
    let activeIndex: Int
    let onPrev: () -> Void
    let onNext: () -> Void
    let onClose: () -> Void

    @FocusState private var isFieldFocused: Bool

    private var counterLabel: String {
        if query.isEmpty {
            return ""
        }
        if matchCount == 0 {
            return "No matches"
        }
        let displayIndex = ((activeIndex % matchCount) + matchCount) % matchCount + 1
        return "\(displayIndex) / \(matchCount)"
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(LapisTheme.textTertiary)

            TextField("Find in terminal...", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(LapisTheme.textPrimary)
                .focused($isFieldFocused)
                .onKeyPress(keys: [.return]) { press in
                    if press.modifiers.contains(.shift) {
                        onPrev()
                    } else {
                        onNext()
                    }
                    return .handled
                }
                .onKeyPress(.escape) {
                    onClose()
                    return .handled
                }

            if !counterLabel.isEmpty {
                Text(counterLabel)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(matchCount == 0 ? LapisTheme.fault : LapisTheme.textSecondary)
                    .fixedSize()
            }

            Divider()
                .frame(height: 14)

            Button(action: onPrev) {
                Image(systemName: "chevron.up")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(matchCount > 0 ? LapisTheme.textSecondary : LapisTheme.textTertiary.opacity(0.45))
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .disabled(matchCount == 0)
            .help("Previous match (⇧Return)")

            Button(action: onNext) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(matchCount > 0 ? LapisTheme.textSecondary : LapisTheme.textTertiary.opacity(0.45))
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .disabled(matchCount == 0)
            .help("Next match (Return)")

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(LapisTheme.textTertiary)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help("Close (Esc)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: 340)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(LapisTheme.cardBg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(LapisTheme.hairline, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(LapisTheme.isLight ? 0.12 : 0.45), radius: 10, y: 4)
        .onAppear {
            isFieldFocused = true
        }
    }
}

// MARK: - Split Stage View

struct TileStageView: View {
    @Bindable var store: WorkspaceStore
    @Binding var tileRoot: TileNode
    @Binding var isZoomed: Bool
    @Binding var showTerminalFind: Bool

    @State private var findQuery: String = ""
    @State private var activeMatchIndex: Int = 0
    @State private var findMatchCount: Int = 0

    private var themeStore: LapisThemeStore {
        LapisThemeStore.shared
    }

    private var isSingleFullBleed: Bool {
        tileRoot.isSingleLeaf || isZoomed
    }

    private var singleFullBleedSessionId: String? {
        if isZoomed, let selected = store.selectedSessionId, tileRoot.contains(sessionId: selected) {
            return selected
        }
        return tileRoot.allSessionIds.first ?? store.selectedSessionId
    }

    var body: some View {
        Group {
            if isSingleFullBleed {
                if let sessionId = singleFullBleedSessionId {
                    tileLeafBody(sessionId: sessionId, isSplitTile: false)
                } else {
                    emptyStageView
                }
            } else {
                tileSubtree(node: tileRoot, path: [])
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LapisTheme.stageBg)
        .onChange(of: findQuery) { _, _ in
            activeMatchIndex = 0
        }
        .onChange(of: store.selectedSessionId) { _, _ in
            activeMatchIndex = 0
            findMatchCount = 0
        }
        .onChange(of: showTerminalFind) { _, visible in
            if !visible {
                findQuery = ""
                activeMatchIndex = 0
                findMatchCount = 0
            }
        }
    }

    private func tileSubtree(node: TileNode, path: [Int]) -> AnyView {
        switch node {
        case .leaf(let sessionId):
            return AnyView(
                VStack(spacing: 0) {
                    tileHeader(sessionId: sessionId)
                    Rectangle()
                        .fill(LapisTheme.hairline)
                        .frame(height: 1)
                    tileLeafBody(sessionId: sessionId, isSplitTile: true)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            )

        case .split(let axis, let ratio, let first, let second):
            let clampedRatio = min(0.85, max(0.15, ratio))
            return AnyView(
                GeometryReader { geo in
                    switch axis {
                    case .horizontal:
                        let totalW = max(1, geo.size.width)
                        let firstW = max(80, totalW * clampedRatio)
                        let secondW = max(80, totalW - firstW)
                        HStack(spacing: 0) {
                            tileSubtree(node: first, path: path + [0])
                                .frame(width: firstW, height: geo.size.height)
                            TileSplitDivider(
                                axis: .horizontal,
                                ratio: clampedRatio,
                                totalSpan: totalW,
                                onUpdateRatio: { nextRatio in
                                    tileRoot = tileRoot.updatingRatio(at: path, ratio: nextRatio)
                                }
                            )
                            tileSubtree(node: second, path: path + [1])
                                .frame(width: secondW, height: geo.size.height)
                        }

                    case .vertical:
                        let totalH = max(1, geo.size.height)
                        let firstH = max(60, totalH * clampedRatio)
                        let secondH = max(60, totalH - firstH)
                        VStack(spacing: 0) {
                            tileSubtree(node: first, path: path + [0])
                                .frame(width: geo.size.width, height: firstH)
                            TileSplitDivider(
                                axis: .vertical,
                                ratio: clampedRatio,
                                totalSpan: totalH,
                                onUpdateRatio: { nextRatio in
                                    tileRoot = tileRoot.updatingRatio(at: path, ratio: nextRatio)
                                }
                            )
                            tileSubtree(node: second, path: path + [1])
                                .frame(width: geo.size.width, height: secondH)
                        }
                    }
                }
            )
        }
    }

    @ViewBuilder
    private func tileHeader(sessionId: String) -> some View {
        let session = store.sessions.first { $0.id == sessionId }
        let isSelected = store.selectedSessionId == sessionId

        HStack(spacing: 6) {
            HarnessMark(
                harness: session?.harness ?? "shell",
                size: 12,
                tint: isSelected ? LapisTheme.accent : LapisTheme.textSecondary
            )

            Text(session.map { store.displayTitle(for: $0) } ?? sessionId)
                .font(.system(size: 11, weight: isSelected ? .semibold : .medium, design: .monospaced))
                .foregroundStyle(isSelected ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                .lineLimit(1)

            if let host = session?.remoteHost, !host.isEmpty {
                Text("ssh:\(host)")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(LapisTheme.accent)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                untile(sessionId: sessionId)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(LapisTheme.textTertiary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Close split tile")
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(isSelected ? LapisTheme.selectedBg : LapisTheme.cardBg)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            store.selectedSessionId = sessionId
            isZoomed.toggle()
        }
        .onTapGesture {
            store.selectedSessionId = sessionId
        }
    }

    @ViewBuilder
    private func tileLeafBody(sessionId: String, isSplitTile: Bool) -> some View {
        if let session = store.sessions.first(where: { $0.id == sessionId }) {
            let isSelected = store.selectedSessionId == session.id
            if session.viewMode == "thread" {
                ThreadView(
                    session: session,
                    items: isSelected ? store.transcriptItems : [],
                    parsedTranscriptOverride: isSelected ? store.parsedTranscript : nil,
                    totalItems: isSelected ? store.totalTranscriptItems : 0,
                    scrollToBottomToken: isSelected ? store.scrollToBottomToken : 0,
                    onLoadEarlier: isSelected ? { loadAll in store.loadEarlierTranscriptItems(loadAll: loadAll) } : nil,
                    runningTasks: isSelected ? store.runningTasks : [],
                    terminalError: isSelected ? store.terminalError : "",
                    liveThought: isSelected ? store.liveThought : "",
                    workStartedAtMs: isSelected ? store.workStartedAtMs : 0,
                    activeStepCount: isSelected ? store.activeStepCount : 0,
                    queuedPrompts: store.pendingQueuedPrompts[session.id] ?? [],
                    promptHistory: store.promptHistory[session.id] ?? [],
                    slashCommands: isSelected ? store.slashCommands : [],
                    harnessCatalog: store.harnessCatalog,
                    onSendPrompt: { prompt, sendNow in
                        if store.selectedSessionId != session.id {
                            store.selectedSessionId = session.id
                        }
                        store.sendPrompt(prompt, sendNow: sendNow)
                    },
                    onAcceptOffer: { send in
                        if store.selectedSessionId != session.id {
                            store.selectedSessionId = session.id
                        }
                        store.acceptOffer(send: send)
                    },
                    onJumpNextAttention: { store.jumpToNextAttention() },
                    onToggleView: {
                        if store.selectedSessionId != session.id {
                            store.selectedSessionId = session.id
                        }
                        store.toggleViewMode()
                    },
                    onSelectModel: { model, effort in
                        if store.selectedSessionId != session.id {
                            store.selectedSessionId = session.id
                        }
                        store.selectModel(model, effort: effort)
                    },
                    onSwitchHarness: { h, m, e in
                        store.switchHarness(id: session.id, harness: h, model: m, effort: e)
                    },
                    onStop: {
                        if store.selectedSessionId != session.id {
                            store.selectedSessionId = session.id
                        }
                        store.stopSelected()
                    },
                    onDismissError: {
                        store.dismissTerminalError()
                    },
                    isActiveSession: isSelected
                )
                .simultaneousGesture(
                    TapGesture().onEnded {
                        if isSplitTile, store.selectedSessionId != session.id {
                            store.selectedSessionId = session.id
                        }
                    }
                )
            } else {
                let frame = isSelected ? store.renderFrame : store.renderFrame(for: session.id)
                let showFindHere = showTerminalFind && (!isSplitTile || isSelected)

                TerminalCanvasView(
                    frameModel: frame,
                    onSendInput: { text in
                        if store.selectedSessionId != session.id {
                            store.selectedSessionId = session.id
                        }
                        store.sendRaw(text)
                    },
                    onResizeGrid: { cols, rows in
                        if store.selectedSessionId == session.id {
                            store.resizeSelected(cols: cols, rows: rows)
                        }
                    },
                    onScrollWheel: { delta in
                        if store.selectedSessionId != session.id {
                            store.selectedSessionId = session.id
                        }
                        store.scrollSelected(delta: delta)
                    },
                    fontFamily: themeStore.terminalFontFamily,
                    fontSize: themeStore.terminalFontSize,
                    findQuery: showFindHere ? findQuery : "",
                    activeMatchIndex: activeMatchIndex,
                    onMatchCountChange: { count in
                        if showFindHere {
                            findMatchCount = count
                            if count > 0 && activeMatchIndex >= count {
                                activeMatchIndex = 0
                            }
                        }
                    },
                    onActivate: {
                        if store.selectedSessionId != session.id {
                            store.selectedSessionId = session.id
                        }
                    }
                )
                .clipped()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottomTrailing) {
                    ViewKnob(isThread: false, floatingStyle: true) {
                        if store.selectedSessionId != session.id {
                            store.selectedSessionId = session.id
                        }
                        store.toggleViewMode()
                    }
                    .padding(8)
                }
                .overlay(alignment: .topTrailing) {
                    if showFindHere {
                        TerminalFindBar(
                            query: $findQuery,
                            matchCount: findMatchCount,
                            activeIndex: activeMatchIndex,
                            onPrev: { stepFindMatch(delta: -1) },
                            onNext: { stepFindMatch(delta: 1) },
                            onClose: { showTerminalFind = false }
                        )
                        .padding(10)
                    }
                }
            }
        } else {
            emptyStageView
        }
    }

    private var emptyStageView: some View {
        VStack(spacing: 8) {
            Image(systemName: "terminal")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(LapisTheme.textTertiary)
            Text("No Session Selected")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(LapisTheme.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LapisTheme.stageBg)
    }

    private func stepFindMatch(delta: Int) {
        guard findMatchCount > 0 else { return }
        activeMatchIndex = (activeMatchIndex + delta + findMatchCount) % findMatchCount
    }

    private func untile(sessionId: String) {
        if let next = tileRoot.removing(sessionId: sessionId) {
            tileRoot = next
            if store.selectedSessionId == sessionId {
                store.selectedSessionId = next.allSessionIds.first
            }
        }
        if tileRoot.isSingleLeaf {
            isZoomed = false
        }
    }
}

// MARK: - Split Divider

private struct TileSplitDivider: View {
    let axis: TileSplitAxis
    let ratio: CGFloat
    let totalSpan: CGFloat
    let onUpdateRatio: (CGFloat) -> Void

    @State private var isHovered = false
    @State private var isDragging = false
    @State private var dragStartRatio: CGFloat?
    @State private var cursorPushed = false

    private var isActive: Bool { isHovered || isDragging }

    var body: some View {
        ZStack {
            Color.clear
                .frame(
                    width: axis == .horizontal ? 8 : nil,
                    height: axis == .vertical ? 8 : nil
                )
                .contentShape(Rectangle())

            Rectangle()
                .fill(isActive ? LapisTheme.accent : LapisTheme.hairline)
                .frame(
                    width: axis == .horizontal ? (isActive ? 2 : 1) : nil,
                    height: axis == .vertical ? (isActive ? 2 : 1) : nil
                )
        }
        .frame(
            width: axis == .horizontal ? 8 : nil,
            height: axis == .vertical ? 8 : nil
        )
        .padding(axis == .horizontal ? .horizontal : .vertical, -4)
        .zIndex(10)
        .onHover { hovering in
            isHovered = hovering
            if hovering && !cursorPushed {
                cursorPushed = true
                if axis == .horizontal {
                    NSCursor.resizeLeftRight.push()
                } else {
                    NSCursor.resizeUpDown.push()
                }
            } else if !hovering && cursorPushed {
                cursorPushed = false
                NSCursor.pop()
            }
        }
        .onDisappear {
            if cursorPushed {
                cursorPushed = false
                NSCursor.pop()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { value in
                    if !isDragging {
                        isDragging = true
                        dragStartRatio = ratio
                    }
                    let baseRatio = dragStartRatio ?? ratio
                    let delta = axis == .horizontal ? value.translation.width : value.translation.height
                    let next = baseRatio + delta / max(1, totalSpan)
                    onUpdateRatio(min(0.85, max(0.15, next)))
                }
                .onEnded { _ in
                    isDragging = false
                    dragStartRatio = nil
                }
        )
    }
}

// MARK: - Slide-Out Side Terminal Drawer

struct SideTerminalDrawer: View {
    @Bindable var store: WorkspaceStore
    let stageWidth: CGFloat
    var onClose: (() -> Void)? = nil

    private var drawerWidth: CGFloat {
        min(920, max(360, stageWidth * 0.5))
    }

    private var activeSession: SessionInfo? {
        store.sessions.first { $0.id == store.sideTerminalSessionId }
    }

    private var activeHost: String {
        activeSession?.remoteHost ?? ""
    }

    private var hostDisplayLabel: String {
        activeHost.isEmpty ? "This Mac" : "ssh:\(activeHost)"
    }

    private var themeStore: LapisThemeStore {
        LapisThemeStore.shared
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Text(">_")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(LapisTheme.accent)
                    Text("Side Terminal")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(LapisTheme.textPrimary)
                }

                Spacer(minLength: 6)

                Menu {
                    Button {
                        store.toggleSideTerminal(remoteHost: "")
                    } label: {
                        HStack {
                            Text("This Mac")
                            if activeHost.isEmpty {
                                Image(systemName: "checkmark")
                            }
                        }
                    }

                    if !store.sshHosts.isEmpty {
                        Divider()
                        ForEach(store.sshHosts, id: \.self) { host in
                            Button {
                                store.toggleSideTerminal(remoteHost: host)
                            } label: {
                                HStack {
                                    Text("ssh:\(host)")
                                    if activeHost == host {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: activeHost.isEmpty ? "desktopcomputer" : "network")
                            .font(.system(size: 9.5, weight: .medium))
                        Text(hostDisplayLabel)
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                    }
                    .foregroundStyle(activeHost.isEmpty ? LapisTheme.textSecondary : LapisTheme.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(LapisTheme.cardBg)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(LapisTheme.hairline, lineWidth: 1)
                    )
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Switch Side Terminal host (⌘~)")

                Button {
                    if let onClose {
                        onClose()
                    } else {
                        store.toggleSideTerminal()
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(LapisTheme.textTertiary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close Side Terminal (⌘`)")
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(LapisTheme.cardBg)

            Rectangle()
                .fill(LapisTheme.hairline)
                .frame(height: 1)

            TerminalCanvasView(
                frameModel: store.sideTerminalFrame,
                onSendInput: { store.sendSideTerminalRaw($0) },
                onResizeGrid: { cols, rows in store.resizeSideTerminal(cols: cols, rows: rows) },
                onScrollWheel: { delta in store.scrollSideTerminal(delta: delta) },
                fontFamily: themeStore.terminalFontFamily,
                fontSize: themeStore.terminalFontSize
            )
            .clipped()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: drawerWidth)
        .frame(maxHeight: .infinity)
        .background(LapisTheme.codeBg)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(LapisTheme.hairline)
                .frame(width: 1)
        }
    }
}
