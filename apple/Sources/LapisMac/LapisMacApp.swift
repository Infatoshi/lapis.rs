import AppKit
import LapisKit
import SwiftUI

@main
struct LapisMacApp: App {
    @State private var store = WorkspaceStore()
    @State private var showCommandPalette = false
    @State private var showNewSheet = false
    @State private var showSidebar = true

    var body: some Scene {
        WindowGroup("Lapis Next") {
            ContentView(
                store: store,
                showCommandPalette: $showCommandPalette,
                showNewSheet: $showNewSheet,
                showSidebar: $showSidebar
            )
            .preferredColorScheme(.dark)
            .background(WindowChromeConfigurator())
            .onAppear {
                store.bootstrap(daemonBinary: resolveDaemonBinary())
            }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1380, height: 860)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Agent") {
                    showNewSheet = true
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("New Terminal") {
                    store.spawnAgent(
                        title: "zsh",
                        category: store.selectedSession?.category ?? "general",
                        harness: "shell"
                    )
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            }
            CommandMenu("Navigate") {
                Button("Command Palette") {
                    withAnimation(.easeOut(duration: 0.14)) {
                        showCommandPalette.toggle()
                    }
                }
                .keyboardShortcut("k", modifiers: .command)

                Button("Command Palette (Alt)") {
                    withAnimation(.easeOut(duration: 0.14)) {
                        showCommandPalette.toggle()
                    }
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])

                Button("Toggle Sidebar") {
                    withAnimation(.easeOut(duration: 0.16)) {
                        showSidebar.toggle()
                    }
                }
                .keyboardShortcut("b", modifiers: .command)

                Button("Toggle Browser Pane") {
                    toggleBrowser()
                }
                .keyboardShortcut("b", modifiers: [.command, .shift])

                Button("Toggle Thread / Terminal") {
                    store.toggleViewMode()
                }
                .keyboardShortcut("t", modifiers: [.command, .shift])

                Button("Jump to Next Attention") {
                    store.jumpToNextAttention()
                }
                .keyboardShortcut("j", modifiers: .command)

                Divider()

                Button("Previous Session") {
                    stepSession(delta: -1)
                }
                .keyboardShortcut("[", modifiers: .command)

                Button("Next Session") {
                    stepSession(delta: 1)
                }
                .keyboardShortcut("]", modifiers: .command)

                Button("Sync Live Workspace Mirror") {
                    store.syncWorkspaceMirror()
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])

                Divider()

                ForEach(1...9, id: \.self) { num in
                    Button("Session \(num)") {
                        let idx = num - 1
                        if idx < store.sessions.count {
                            store.selectedSessionId = store.sessions[idx].id
                        }
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(num)")), modifiers: .command)
                }
            }
        }
    }

    private func toggleBrowser() {
        if let url = store.browserURL, !url.isEmpty {
            store.openBrowser("")
        } else {
            store.openBrowser("https://localhost:3000")
        }
    }

    private func stepSession(delta: Int) {
        guard !store.sessions.isEmpty else { return }
        let currentIdx = store.sessions.firstIndex { $0.id == store.selectedSessionId } ?? 0
        let nextIdx = (currentIdx + delta + store.sessions.count) % store.sessions.count
        store.selectedSessionId = store.sessions[nextIdx].id
    }

    private func resolveDaemonBinary() -> String {
        if let bundled = Bundle.main.executableURL?
            .deletingLastPathComponent()
            .appendingPathComponent("lapisd").path,
           FileManager.default.isExecutableFile(atPath: bundled)
        {
            return bundled
        }
        if let override = ProcessInfo.processInfo.environment["LAPIS_DAEMON_BIN"],
           FileManager.default.isExecutableFile(atPath: override)
        {
            return override
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for rel in ["dev/lapis-swift/core/target/release/lapisd", "dev/lapis-swift/core/target/debug/lapisd"] {
            let candidate = (home as NSString).appendingPathComponent(rel)
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return "lapisd"
    }
}

// MARK: - Frameless OLED Window Chrome Configurator

private struct WindowChromeConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            configure(view.window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            configure(nsView.window)
        }
    }

    @MainActor
    private func configure(_ window: NSWindow?) {
        guard let window else { return }
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        window.isOpaque = true
        window.backgroundColor = NSColor(srgbRed: 0.031, green: 0.039, blue: 0.055, alpha: 1.0)
        window.appearance = NSAppearance(named: .darkAqua)
        window.isMovableByWindowBackground = false
        window.toolbar = nil
    }
}

/// Invisible AppKit drag area inside the 38pt top titlebar chrome so dragging the top bar moves the window.
private struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> DragRegionNSView {
        DragRegionNSView(frame: .zero)
    }

    func updateNSView(_ nsView: DragRegionNSView, context: Context) {}

    final class DragRegionNSView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

// MARK: - Root Command Deck Layout

struct ContentView: View {
    @Bindable var store: WorkspaceStore
    @Binding var showCommandPalette: Bool
    @Binding var showNewSheet: Bool
    @Binding var showSidebar: Bool

    @State private var sidebarWidth: CGFloat = 282
    @State private var dragStartWidth: CGFloat? = nil
    @State private var browserWidth: CGFloat = 440
    @State private var browserDragStartWidth: CGFloat? = nil

    private var isBrowserOpen: Bool {
        !(store.browserURL?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    private var attentionCount: Int {
        store.sessions.filter { $0.needsMe }.count
    }

    var body: some View {
        ZStack {
            LapisTheme.windowBg
                .ignoresSafeArea()

            HStack(spacing: 0) {
                if showSidebar {
                    VStack(spacing: 0) {
                        sidebarBrandStrip
                        SidebarView(
                            store: store,
                            onOpenPalette: {
                                withAnimation(.easeOut(duration: 0.14)) {
                                    showCommandPalette = true
                                }
                            },
                            onNewAgent: { showNewSheet = true },
                            onToggleBrowser: { toggleBrowser() }
                        )
                    }
                    .frame(width: sidebarWidth)
                    .background(LapisTheme.sidebarBg)

                    DraggableBarrier(
                        onDragStart: { dragStartWidth = sidebarWidth },
                        onDragDelta: { dx in
                            let base = dragStartWidth ?? sidebarWidth
                            sidebarWidth = min(430, max(224, base + dx))
                        },
                        onDragEnd: { dragStartWidth = nil }
                    )
                }

                stagePane
                    .frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)

                if isBrowserOpen {
                    DraggableBarrier(
                        onDragStart: { browserDragStartWidth = browserWidth },
                        onDragDelta: { dx in
                            let base = browserDragStartWidth ?? browserWidth
                            browserWidth = min(760, max(320, base - dx))
                        },
                        onDragEnd: { browserDragStartWidth = nil }
                    )

                    BrowserPaneView(
                        urlString: Binding(
                            get: { store.browserURL ?? "" },
                            set: { store.openBrowser($0) }
                        ),
                        onClose: { store.openBrowser("") }
                    )
                    .frame(width: browserWidth)
                }
            }
            .ignoresSafeArea(.container, edges: .top)

            if showCommandPalette {
                Color.black.opacity(0.54)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.12)) {
                            showCommandPalette = false
                        }
                    }

                VStack {
                    CommandPaletteView(
                        sessions: store.sessions,
                        onSelectSession: { id in
                            store.selectedSessionId = id
                            withAnimation(.easeOut(duration: 0.12)) {
                                showCommandPalette = false
                            }
                        },
                        onAction: { action in
                            withAnimation(.easeOut(duration: 0.12)) {
                                showCommandPalette = false
                            }
                            runPaletteAction(action)
                        },
                        onDismiss: {
                            withAnimation(.easeOut(duration: 0.12)) {
                                showCommandPalette = false
                            }
                        }
                    )
                    .padding(.top, 72)
                    Spacer()
                }
                .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                .zIndex(50)
            }
        }
        .sheet(isPresented: $showNewSheet) {
            NewAgentModalView(
                defaultCategory: store.selectedSession?.category ?? "general",
                onCancel: { showNewSheet = false },
                onLaunch: { title, category, harness, model, effort, cwd, remoteHost in
                    let program: String? = switch harness {
                    case "agy": "agy"
                    case "claude": "claude"
                    case "codex": "codex"
                    case "omp": "omp"
                    default: nil
                    }
                    store.spawnAgent(
                        title: title,
                        category: category,
                        harness: harness,
                        program: program,
                        cwd: cwd.isEmpty ? nil : cwd,
                        model: model.isEmpty ? nil : model,
                        effort: effort.isEmpty ? nil : effort,
                        remoteHost: remoteHost.isEmpty ? nil : remoteHost
                    )
                    showNewSheet = false
                }
            )
        }
    }

    // MARK: - Top Brand Strip (Traffic Lights Clearance)

    private var sidebarBrandStrip: some View {
        ZStack {
            WindowDragHandle()
            HStack(spacing: 6) {
                Spacer()
                Circle()
                    .fill(LapisTheme.accentAmber)
                    .frame(width: 6, height: 6)
                    .shadow(color: LapisTheme.accentAmber.opacity(0.75), radius: 4)
                Text("LAPIS")
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .tracking(2.0)
                    .foregroundStyle(LapisTheme.textSecondary)
                Text("NEXT")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .tracking(1.2)
                    .foregroundStyle(LapisTheme.accentAmber.opacity(0.9))
                Spacer().frame(width: 6)
            }
            .padding(.leading, 72)
            .padding(.trailing, 8)
        }
        .frame(height: 38)
        .background(LapisTheme.sidebarBg)
    }

    // MARK: - Stage Pane

    private var stagePane: some View {
        VStack(spacing: 0) {
            stageHeaderBar

            Rectangle()
                .fill(LapisTheme.hairline)
                .frame(height: 1)

            if let session = store.selectedSession, session.viewMode == "thread" {
                ThreadView(
                    session: session,
                    items: store.transcriptItems,
                    onSendPrompt: { store.sendPrompt($0) },
                    onAcceptOffer: { send in store.acceptOffer(send: send) },
                    onJumpNextAttention: { store.jumpToNextAttention() },
                    onToggleView: { store.toggleViewMode() },
                    onSelectModel: { model, effort in store.selectModel(model, effort: effort) },
                    onStop: { store.stopSelected() }
                )
            } else {
                TerminalCanvasView(
                    frameModel: store.renderFrame,
                    onSendInput: { store.sendRaw($0) },
                    onResizeGrid: { cols, rows in store.resizeSelected(cols: cols, rows: rows) },
                    onScrollWheel: { delta in store.scrollSelected(delta: delta) }
                )
                .clipped()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(LapisTheme.stageBg)
            }

            if let err = store.lastError, !err.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(LapisTheme.attentionCoral)
                    Text(err)
                        .font(.system(size: 11.5))
                        .foregroundStyle(LapisTheme.attentionCoral)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        store.lastError = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(LapisTheme.textTertiary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(LapisTheme.attentionCoral.opacity(0.09))
                .overlay(alignment: .top) {
                    Rectangle().fill(LapisTheme.attentionCoral.opacity(0.28)).frame(height: 1)
                }
            }
        }
        .background(LapisTheme.stageBg)
    }

    private var stageHeaderBar: some View {
        ZStack {
            WindowDragHandle()

            HStack(spacing: 10) {
                if !showSidebar {
                    Spacer().frame(width: 68)
                    HeaderIconPill(symbol: "sidebar.left", active: false, helpText: "Show Sidebar (⌘B)") {
                        withAnimation(.easeOut(duration: 0.16)) {
                            showSidebar = true
                        }
                    }
                } else {
                    HeaderIconPill(symbol: "sidebar.left", active: true, helpText: "Hide Sidebar (⌘B)") {
                        withAnimation(.easeOut(duration: 0.16)) {
                            showSidebar = false
                        }
                    }
                }

                if let session = store.selectedSession {
                    let catColor = LapisTheme.color(hex: session.categoryColor.isEmpty ? "#E59B4B" : session.categoryColor)

                    HStack(spacing: 7) {
                        HarnessMark(
                            harness: session.harness,
                            size: 14,
                            tint: session.status == "working" ? LapisTheme.workingBlue : LapisTheme.textSecondary
                        )

                        Text(session.title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(LapisTheme.textPrimary)
                            .lineLimit(1)

                        HStack(spacing: 4) {
                            Circle()
                                .fill(catColor)
                                .frame(width: 5, height: 5)
                            Text(session.category)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(LapisTheme.textSecondary)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(catColor.opacity(0.11))
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(catColor.opacity(0.24), lineWidth: 1)
                        )

                        if !session.cwd.isEmpty {
                            let cwdName = URL(fileURLWithPath: session.cwd).lastPathComponent
                            if !cwdName.isEmpty {
                                Text(cwdName)
                                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(LapisTheme.textTertiary)
                                    .lineLimit(1)
                                    .padding(.horizontal, 6.5)
                                    .padding(.vertical, 2.5)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(LapisTheme.cardBg)
                                    )
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .strokeBorder(LapisTheme.hairline, lineWidth: 1)
                                    )
                                    .help(session.cwd)
                            }
                        }

                        if !session.model.isEmpty {
                            EffortAuraText(
                                text: LapisTheme.displayModelName(session.model),
                                effort: session.effort,
                                fontSize: 11.5
                            )
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(LapisTheme.cardBg)
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(LapisTheme.hairline, lineWidth: 1)
                            )
                        }

                        if session.mirrored {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(LapisTheme.accentTeal)
                                    .frame(width: 5, height: 5)
                                Text("LIVE")
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(LapisTheme.accentTeal)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(LapisTheme.accentTeal.opacity(0.1))
                            )
                            .help("Read-only mirror of live Lapis session (prompts forward via workspace-control.sock)")
                        }

                        if !session.remoteHost.isEmpty {
                            Text("ssh:\(session.remoteHost)")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(LapisTheme.accentAmber)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(LapisTheme.accentAmber.opacity(0.11))
                                )
                        }
                    }
                } else {
                    Text("No Session Selected")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(LapisTheme.textTertiary)
                }

                Spacer(minLength: 8)

                if attentionCount > 0 {
                    Button {
                        store.jumpToNextAttention()
                    } label: {
                        HStack(spacing: 4) {
                            Text("◆")
                                .font(.system(size: 9))
                                .foregroundStyle(LapisTheme.accentAmber)
                            Text("\(attentionCount) needs you")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(LapisTheme.accentAmber)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(LapisTheme.accentAmber.opacity(0.13))
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(LapisTheme.accentAmber.opacity(0.35), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .help("Jump to next session needing attention (⌘J)")
                }

                if let session = store.selectedSession {
                    if session.viewMode != "thread", session.contextTokens > 0 && session.contextWindow > 0 {
                        ContextRingView(tokens: session.contextTokens, window: session.contextWindow)
                    }

                    ObsidianModeToggle(
                        mode: session.viewMode,
                        onSelect: { target in
                            if target != session.viewMode {
                                store.toggleViewMode()
                            }
                        }
                    )
                }

                HeaderIconPill(symbol: "globe", active: isBrowserOpen, helpText: "Toggle Browser Pane (⌘⇧B)") {
                    toggleBrowser()
                }
            }
            .padding(.horizontal, 14)
        }
        .frame(height: 38)
        .background(LapisTheme.sidebarBg)
    }

    private func toggleBrowser() {
        if isBrowserOpen {
            store.openBrowser("")
        } else {
            store.openBrowser("https://localhost:3000")
        }
    }

    private func runPaletteAction(_ action: PaletteAction) {
        switch action {
        case .newAgent:
            showNewSheet = true
        case .toggleViewMode:
            store.toggleViewMode()
        case .toggleBrowser:
            toggleBrowser()
        case .toggleSidebar:
            withAnimation(.easeOut(duration: 0.16)) {
                showSidebar.toggle()
            }
        case .syncMirror:
            store.syncWorkspaceMirror()
        case .nextAttention:
            store.jumpToNextAttention()
        }
    }
}

// MARK: - Bespoke Chrome Controls

private struct HeaderIconPill: View {
    let symbol: String
    let active: Bool
    let helpText: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(active ? LapisTheme.accentAmber : (hovered ? LapisTheme.textPrimary : LapisTheme.textSecondary))
                .frame(width: 26, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(hovered || active ? LapisTheme.cardElevated : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(active ? LapisTheme.hairlineBright : Color.clear, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(helpText)
    }
}

private struct ObsidianModeToggle: View {
    let mode: String
    let onSelect: (String) -> Void

    var body: some View {
        HStack(spacing: 2) {
            modeChip(title: "Thread", tag: "thread", icon: "text.bubble")
            modeChip(title: "Terminal", tag: "terminal", icon: "terminal")
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(LapisTheme.windowBg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(LapisTheme.hairline, lineWidth: 1)
        )
    }

    private func modeChip(title: String, tag: String, icon: String) -> some View {
        let selected = mode == tag
        return Button {
            onSelect(tag)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(selected ? LapisTheme.textPrimary : LapisTheme.textTertiary)
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(selected ? LapisTheme.cardElevated : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(selected ? LapisTheme.hairlineBright : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

private struct DraggableBarrier: View {
    let onDragStart: () -> Void
    let onDragDelta: (CGFloat) -> Void
    let onDragEnd: () -> Void

    @State private var hovered = false
    @State private var dragging = false

    var body: some View {
        ZStack {
            Color.clear
                .frame(width: 7)
                .contentShape(Rectangle())
            Rectangle()
                .fill(dragging ? LapisTheme.accentAmber : (hovered ? LapisTheme.hairlineBright : LapisTheme.hairline))
                .frame(width: dragging || hovered ? 2 : 1)
        }
        .frame(width: 7)
        .padding(.horizontal, -3)
        .zIndex(10)
        .onHover { isOver in
            hovered = isOver
            if isOver {
                NSCursor.resizeLeftRight.push()
            } else {
                NSCursor.pop()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { value in
                    if !dragging {
                        dragging = true
                        onDragStart()
                    }
                    onDragDelta(value.translation.width)
                }
                .onEnded { _ in
                    dragging = false
                    onDragEnd()
                }
        )
    }
}

// MARK: - Obsidian New Agent Sheet

private struct NewAgentModalView: View {
    let defaultCategory: String
    let onCancel: () -> Void
    let onLaunch: (String, String, String, String, String, String, String) -> Void

    @State private var title = ""
    @State private var category = ""
    @State private var harness = "agy"
    @State private var model = "gemini-4-neon-high"
    @State private var effort = "high"
    @State private var cwd = ""
    @State private var remoteHost = ""

    private let harnesses: [(id: String, name: String, defaultModel: String)] = [
        ("agy", "Antigravity", "gemini-4-neon-high"),
        ("claude", "Claude", "claude-opus-5-5"),
        ("codex", "Codex", "gpt-6.2-astra"),
        ("omp", "OMP", "claude-fable-5-2[1m]"),
        ("shell", "Shell", ""),
    ]

    private let efforts = ["low", "medium", "high", "xhigh", "max"]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                HStack(spacing: 8) {
                    HarnessMark(harness: harness, size: 16, tint: LapisTheme.accentAmber)
                    Text("Launch Native Agent")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(LapisTheme.textPrimary)
                }
                Spacer()
                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(LapisTheme.textTertiary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 6) {
                ForEach(harnesses, id: \.id) { item in
                    let active = harness == item.id
                    Button {
                        harness = item.id
                        model = item.defaultModel
                    } label: {
                        HStack(spacing: 5) {
                            HarnessMark(harness: item.id, size: 12, tint: active ? LapisTheme.accentAmber : LapisTheme.textSecondary)
                            Text(item.name)
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(active ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(active ? LapisTheme.selectedBg : LapisTheme.cardBg)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(active ? LapisTheme.accentAmber.opacity(0.6) : LapisTheme.hairline, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                modalField("Session Title", placeholder: "e.g. kernel-bench", text: $title)
                HStack(spacing: 10) {
                    modalField("Category", placeholder: defaultCategory, text: $category)
                    modalField("Model", placeholder: "optional", text: $model)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("EFFORT")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(LapisTheme.textTertiary)
                    HStack(spacing: 6) {
                        ForEach(efforts, id: \.self) { level in
                            let selected = effort == level
                            let color = LapisTheme.effortColor(level)
                            Button {
                                effort = level
                            } label: {
                                Text(level)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(selected ? color : LapisTheme.textSecondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(selected ? color.opacity(0.16) : LapisTheme.cardBg)
                                    )
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .strokeBorder(selected ? color.opacity(0.5) : LapisTheme.hairline, lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                HStack(spacing: 10) {
                    modalField("Working Directory", placeholder: FileManager.default.homeDirectoryForCurrentUser.path, text: $cwd)
                    modalField("SSH Remote Host", placeholder: "optional", text: $remoteHost)
                }
            }

            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LapisTheme.textSecondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)

                Button {
                    let finalTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
                    let finalCat = category.trimmingCharacters(in: .whitespacesAndNewlines)
                    onLaunch(
                        finalTitle.isEmpty ? harness : finalTitle,
                        finalCat.isEmpty ? defaultCategory : finalCat,
                        harness,
                        model.trimmingCharacters(in: .whitespacesAndNewlines),
                        effort,
                        cwd.trimmingCharacters(in: .whitespacesAndNewlines),
                        remoteHost.trimmingCharacters(in: .whitespacesAndNewlines)
                    )
                } label: {
                    Text("Launch Session")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(LapisTheme.accentAmber)
                        )
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(22)
        .frame(width: 490)
        .background(LapisTheme.sidebarBg)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(LapisTheme.hairlineBright, lineWidth: 1)
        )
        .onAppear {
            category = defaultCategory
        }
    }

    private func modalField(_ label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased())
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(LapisTheme.textTertiary)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(LapisTheme.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(LapisTheme.cardBg)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(LapisTheme.hairline, lineWidth: 1)
                )
        }
    }
}
