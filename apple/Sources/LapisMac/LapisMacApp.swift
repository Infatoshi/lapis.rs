import AppKit
import LapisKit
import SwiftUI

enum ActiveModal: Identifiable, Equatable {
    case commands
    case search
    case resume
    case settings
    case tools
    case usage
    case attention
    case newAgent(category: String?)
    case terminalPicker
    case categoryPrompt(CategoryPromptMode)

    var id: String {
        switch self {
        case .commands: return "commands"
        case .search: return "search"
        case .resume: return "resume"
        case .settings: return "settings"
        case .tools: return "tools"
        case .usage: return "usage"
        case .attention: return "attention"
        case .newAgent(let c): return "newAgent:\(c ?? "")"
        case .terminalPicker: return "terminalPicker"
        case .categoryPrompt: return "categoryPrompt"
        }
    }
}

@MainActor
final class LapisAppDelegate: NSObject, NSApplicationDelegate {
    var openMainWindow: (() -> Void)?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        sender.activate(ignoringOtherApps: true)
        if let mini = sender.windows.first(where: { $0.isMiniaturized && $0.canBecomeMain }) {
            mini.deminiaturize(nil)
            mini.makeKeyAndOrderFront(nil)
            return false
        }
        if !flag {
            openMainWindow?()
            if let win = sender.windows.first(where: { $0.canBecomeMain }) {
                win.makeKeyAndOrderFront(nil)
            }
            return false
        }
        if let visible = sender.windows.first(where: { $0.isVisible && $0.canBecomeMain }) {
            visible.makeKeyAndOrderFront(nil)
        }
        return true
    }
}

@main
struct LapisMacApp: App {
    @NSApplicationDelegateAdaptor(LapisAppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    @State private var store = WorkspaceStore()
    @State private var activeModal: ActiveModal? = nil
    @State private var showSidebar = true
    @State private var showTerminalFind = false
    @State private var tileRoot: TileNode = .leaf(sessionId: "")
    @State private var tileZoomed = false
    @State private var keepAwakeActivity: NSObjectProtocol?

    init() {
        // Match WebKit -webkit-font-smoothing: antialiased on dark backgrounds (no CoreText fake-bolding).
        UserDefaults.standard.set(0, forKey: "AppleFontSmoothing")
        Self.handleHeadlessSnapIfRequested()
    }

    private static func handleHeadlessSnapIfRequested() {
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: "--snap-ui"), idx + 1 < args.count else { return }
        let outPath = args[idx + 1]
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            let theme = LapisThemeStore.shared
            let cfgPath = "\(NSHomeDirectory())/.lapis-next/lapis.json"
            if let data = try? Data(contentsOf: URL(fileURLWithPath: cfgPath)),
               let cfg = try? JSONDecoder().decode(LapisConfig.self, from: data)
            {
                theme.apply(config: cfg)
            }

            let sampleSession = SessionInfo(
                id: "snap-1",
                title: "lapis",
                category: "apps",
                categoryColor: "#b69cff",
                harness: "agy",
                program: "/Users/infatoshi/.local/bin/agy",
                cwd: "/Users/infatoshi/dev/lapis.rs",
                cols: 100,
                rows: 32,
                alive: true,
                pid: 0,
                model: "Neon",
                effort: "high",
                viewMode: "thread",
                status: "idle",
                needsMe: false,
                unseen: false,
                judgeReason: "",
                conversationPath: "",
                remoteHost: "",
                contextTokens: 263_517,
                contextWindow: 1_048_576,
                mirrored: true,
                offer: OfferInfo(
                    key: "snap-offer",
                    text: "Run the offscreen check and verify the hover context ring and flowing Tab chip.",
                    author: "GPT-6.2 Astra · high",
                    seen: false
                ),
                attentionRequests: [],
                turnStartedAtMs: 0,
                queueMode: "immediate"
            )
            let sidebarSessions: [(String, String, String, Bool, Bool)] = [
                ("apps", "lapis", "idle", true, false),
                ("apps", "phonon", "working", false, false),
                ("apps", "lapis-studio", "idle", false, true),
                ("infinity", "brrr", "idle", false, true),
                ("infinity", "main", "idle", false, false),
                ("minecraft", "cs", "idle", false, true),
                ("minecraft", "mkw/nsmbw", "idle", false, false),
                ("quick Qs", "SI", "idle", false, true),
                ("quick Qs", "taxes", "idle", false, true),
            ]
            let samplePhonon = PhononVoiceController()
            samplePhonon.phase = .listening(trigger: .fnKey)
            samplePhonon.liveLevel = 0.55
            samplePhonon.hasLiveLevel = true
            samplePhonon.activeTrigger = .fnKey

            let preview = HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(["apps", "infinity", "minecraft", "quick Qs"], id: \.self) { cat in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(cat)
                                .font(.system(size: LapisTheme.store.sidebarCategoryFontSize, weight: .semibold))
                                .foregroundStyle(LapisTheme.textTertiary)
                                .padding(.horizontal, 16)
                                .padding(.bottom, 2)
                            ForEach(sidebarSessions.filter { $0.0 == cat }, id: \.1) { row in
                                HStack(spacing: 8) {
                                    HarnessMark(harness: "agy", size: 15.5, tint: row.3 ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                                    Text(row.1)
                                        .font(.system(size: LapisTheme.store.sidebarFontSize, weight: row.3 ? .medium : .regular))
                                        .foregroundStyle(row.3 ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                                    Spacer()
                                    if row.2 == "working" {
                                        Circle().fill(LapisTheme.activity).frame(width: 5.5, height: 5.5)
                                    } else if row.4 {
                                        Circle().fill(LapisTheme.accent).frame(width: 5.5, height: 5.5)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .frame(height: LapisTheme.store.sidebarRowHeight)
                                .background(RoundedRectangle(cornerRadius: 6).fill(row.3 ? LapisTheme.selectedBg : .clear))
                                .padding(.horizontal, 8)
                            }
                        }
                    }
                    Spacer()
                }
                .padding(.top, 42)
                .frame(width: 260, alignment: .topLeading)
                .background(LapisTheme.sidebarBg)

                VStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 28) {
                        Text("How clean is the updated Lapis layout with hover-only context and flowing Tab?")
                            .font(.system(size: 19))
                            .lineSpacing(6)
                            .foregroundStyle(LapisTheme.textPrimary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .background(RoundedRectangle(cornerRadius: 12).fill(LapisTheme.cardBg))
                        VStack(alignment: .leading, spacing: 20) {
                            Text("Sidebar text is larger, viewer spacing gives paragraphs and turns room to breathe, and the sculpted macOS tab keycap pulses with the luminous wave.")
                                .font(.system(size: 19))
                                .lineSpacing(7.5)
                                .foregroundStyle(LapisTheme.textPrimary)
                            Text("When you hold Fn or Middle Mouse to voice type, the obsidian ember Phonon aura and live 30 Hz audio wave animate directly inside the prompt bar.")
                                .font(.system(size: 19))
                                .lineSpacing(7.5)
                                .foregroundStyle(LapisTheme.textPrimary)
                        }
                    }
                    .frame(maxWidth: 740, alignment: .leading)
                    .padding(.top, 56)

                    Spacer()

                    VStack(spacing: 14) {
                        ComposerView(
                            session: sampleSession,
                            promptHistory: [],
                            slashCommands: [],
                            harnessCatalog: [],
                            onSendPrompt: { _, _ in },
                            onAcceptOffer: { _ in },
                            onJumpNextAttention: {},
                            onToggleView: {},
                            onSelectModel: { _, _ in },
                            onSwitchHarness: { _, _, _ in },
                            onStop: {}
                        )
                        .frame(maxWidth: 740)

                        ComposerView(
                            session: sampleSession,
                            promptHistory: [],
                            slashCommands: [],
                            harnessCatalog: [],
                            onSendPrompt: { _, _ in },
                            onAcceptOffer: { _ in },
                            onJumpNextAttention: {},
                            onToggleView: {},
                            onSelectModel: { _, _ in },
                            onSwitchHarness: { _, _, _ in },
                            onStop: {}
                        )
                        .environment(samplePhonon)
                        .frame(maxWidth: 740)
                    }
                    .padding(.bottom, 26)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(LapisTheme.stageBg)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(LapisTheme.hairline, lineWidth: 1))
                .padding(EdgeInsets(top: 14, leading: 0, bottom: 8, trailing: 8))
                .background(LapisTheme.sidebarBg)
            }
            .frame(width: 1440, height: 900)
            .preferredColorScheme(.dark)

            let host = NSHostingView(rootView: preview)
            host.appearance = NSAppearance(named: .darkAqua)
            host.frame = NSRect(x: 0, y: 0, width: 1440, height: 900)
            host.layoutSubtreeIfNeeded()
            if let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: 2880,
                pixelsHigh: 1800,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) {
                rep.size = NSSize(width: 1440, height: 900)
                host.cacheDisplay(in: host.bounds, to: rep)
                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: outPath))
                    print("snap-ui \(outPath) \(rep.pixelsWide)x\(rep.pixelsHigh) \(png.count) bytes")
                    exit(0)
                }
            }
            exit(1)
        }
    }

    private var shouldHoldKeepAwake: Bool {
        store.config.keepAwake && store.sessions.contains(where: { $0.status.lowercased() == "working" })
    }

    private var themeStore: LapisThemeStore {
        LapisThemeStore.shared
    }

    var body: some Scene {
        Window("lapis", id: "main") {
            ContentView(
                store: store,
                activeModal: $activeModal,
                showSidebar: $showSidebar,
                showTerminalFind: $showTerminalFind,
                tileRoot: $tileRoot,
                tileZoomed: $tileZoomed
            )
            .preferredColorScheme(LapisTheme.isLight ? .light : .dark)
            .background(WindowChromeConfigurator(isLight: LapisTheme.isLight, panelColor: LapisTheme.sidebarBg))
            .onAppear {
                appDelegate.openMainWindow = { [openWindow] in
                    openWindow(id: "main")
                }
                store.bootstrap(daemonBinary: resolveDaemonBinary())
                LapisThemeStore.shared.apply(config: store.config)
                showSidebar = store.config.sidebarVisible
                syncKeepAwake()
                if let sel = store.selectedSessionId {
                    tileRoot = .leaf(sessionId: sel)
                }
            }
            .onChange(of: store.config) { _, newConfig in
                LapisThemeStore.shared.apply(config: newConfig)
                showSidebar = newConfig.sidebarVisible
                syncKeepAwake()
            }
            .onChange(of: shouldHoldKeepAwake) { _, _ in
                syncKeepAwake()
            }
            .onChange(of: store.selectedSessionId) { _, newId in
                guard let newId else { return }
                if !tileRoot.contains(sessionId: newId) {
                    tileRoot = .leaf(sessionId: newId)
                    tileZoomed = false
                }
            }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1400, height: 920)
        .commands {
            CommandGroup(after: .windowList) {
                Button("Show lapis") {
                    openWindow(id: "main")
                }
                .keyboardShortcut("0", modifiers: [.command, .shift])
            }

            CommandGroup(replacing: .appSettings) {
                Button("Settings...") {
                    activeModal = .settings
                }
                .keyboardShortcut(",", modifiers: .command)
            }

            CommandGroup(replacing: .newItem) {
                Button("New Agent...") {
                    activeModal = .newAgent(category: store.activeCategoryName)
                }
                .keyboardShortcut("t", modifiers: .command)

                Button("New Category...") {
                    activeModal = .categoryPrompt(.createCategory(agentIdsToMove: []))
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("New Terminal") {
                    store.spawnAgent(
                        title: "zsh",
                        category: store.activeCategoryName ?? "general",
                        harness: "shell"
                    )
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Button("Resume Conversation...") {
                    activeModal = .resume
                }
                .keyboardShortcut("o", modifiers: .command)

                Divider()

                Button("Close Agent") {
                    if let id = store.selectedSessionId {
                        if let next = tileRoot.removing(sessionId: id) {
                            tileRoot = next
                        }
                        store.killSession(id: id)
                    }
                }
                .keyboardShortcut("w", modifiers: .command)

                Button("Reopen Closed Agent") {
                    store.reopenClosedSession()
                }
                .keyboardShortcut("t", modifiers: [.command, .shift])
            }

            CommandMenu("Navigate") {
                Button("Search Agents...") {
                    activeModal = activeModal == .search ? nil : .search
                }
                .keyboardShortcut("k", modifiers: .command)

                Button("Commands Palette...") {
                    activeModal = activeModal == .commands ? nil : .commands
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])

                Button("Find in Terminal") {
                    if store.selectedSession?.viewMode == "thread" {
                        store.toggleViewMode()
                    }
                    showTerminalFind.toggle()
                }
                .keyboardShortcut("f", modifiers: .command)

                Divider()

                Button("Toggle Sidebar") {
                    withAnimation(.easeOut(duration: 0.14)) {
                        showSidebar.toggle()
                    }
                    var cfg = store.config
                    cfg.sidebarVisible = showSidebar
                    store.saveConfig(cfg)
                }
                .keyboardShortcut("b", modifiers: .command)

                Button("Toggle Bottom Previews") {
                    var cfg = store.config
                    cfg.previewsVisible.toggle()
                    store.saveConfig(cfg)
                }

                Button("Toggle Side Terminal") {
                    store.toggleSideTerminal()
                }
                .keyboardShortcut("`", modifiers: .command)

                Button("Choose Side Terminal Machine...") {
                    activeModal = .terminalPicker
                }
                .keyboardShortcut("~", modifiers: .command)

                Button("Toggle Browser Pane") {
                    toggleBrowser()
                }
                .keyboardShortcut("b", modifiers: [.command, .shift])

                Divider()

                Button("Split Right") {
                    splitCurrent(axis: .horizontal)
                }
                .keyboardShortcut("d", modifiers: .command)

                Button("Split Down") {
                    splitCurrent(axis: .vertical)
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])

                Button("Zoom Active Tile") {
                    tileZoomed.toggle()
                }
                .keyboardShortcut(.return, modifiers: [.command, .shift])

                Divider()

                Button("Switch Model & Thinking") {
                    activeModal = nil
                    NotificationCenter.default.post(
                        name: .lapisToggleModelPicker,
                        object: store.selectedSessionId
                    )
                }
                .keyboardShortcut("j", modifiers: .command)

                Button("Jump to Next Attention") {
                    store.jumpToNextAttention()
                }
                .keyboardShortcut("j", modifiers: [.command, .option])

                Button("Previous Category") {
                    stepCategory(delta: -1)
                }
                .keyboardShortcut("[", modifiers: .command)

                Button("Next Category") {
                    stepCategory(delta: 1)
                }
                .keyboardShortcut("]", modifiers: .command)

                Button("Previous Agent") {
                    stepSession(delta: -1)
                }
                .keyboardShortcut("[", modifiers: [.command, .shift])

                Button("Next Agent") {
                    stepSession(delta: 1)
                }
                .keyboardShortcut("]", modifiers: [.command, .shift])

                ForEach(1...9, id: \.self) { num in
                    Button("Category \(num)") {
                        let cats = store.categories
                        if num - 1 < cats.count, let first = store.sessions(in: cats[num - 1]).first {
                            store.selectedSessionId = first.id
                        }
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(num)")), modifiers: .command)
                }
            }

            CommandMenu("View") {
                Button("Text Bigger") {
                    adjustFontSize(delta: 1)
                }
                .keyboardShortcut("=", modifiers: .command)

                Button("Text Smaller") {
                    adjustFontSize(delta: -1)
                }
                .keyboardShortcut("-", modifiers: .command)

                Button("Reset Text Size") {
                    var cfg = store.config
                    cfg.readingSize = 15
                    cfg.terminalFontSize = 14
                    store.saveConfig(cfg)
                }
                .keyboardShortcut("0", modifiers: .command)

                Divider()

                Button("Tools Health...") {
                    activeModal = .tools
                }

                Button("Usage & Limits...") {
                    activeModal = .usage
                }

                Button("Attention Queue...") {
                    activeModal = .attention
                }

                Button("Sync Live Workspace Mirror") {
                    store.syncWorkspaceMirror()
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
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

    private func splitCurrent(axis: TileSplitAxis) {
        guard let currentId = store.selectedSessionId else { return }
        let sibling = store.sessions.first {
            $0.id != currentId && $0.id != store.sideTerminalSessionId && !tileRoot.contains(sessionId: $0.id)
        }
        if let sibling {
            tileRoot = tileRoot.splitting(targetId: currentId, with: sibling.id, axis: axis)
            tileZoomed = false
        } else {
            store.spawnAgent(
                title: "zsh",
                category: store.activeCategoryName ?? "general",
                harness: "shell"
            )
            if let spawnedId = store.selectedSessionId, spawnedId != currentId {
                tileRoot = tileRoot.splitting(targetId: currentId, with: spawnedId, axis: axis)
                tileZoomed = false
            }
        }
    }

    private func stepCategory(delta: Int) {
        let cats = store.categories
        guard !cats.isEmpty else { return }
        let idx = cats.firstIndex(of: store.activeCategoryName ?? "") ?? 0
        let next = cats[(idx + delta + cats.count) % cats.count]
        if let first = store.sessions(in: next).first {
            store.selectedSessionId = first.id
        }
    }

    private func stepSession(delta: Int) {
        let visible = store.sessions.filter { $0.id != store.sideTerminalSessionId }
        guard !visible.isEmpty else { return }
        let currentIdx = visible.firstIndex { $0.id == store.selectedSessionId } ?? 0
        let nextIdx = (currentIdx + delta + visible.count) % visible.count
        store.selectedSessionId = visible[nextIdx].id
    }

    private func adjustFontSize(delta: Int) {
        var cfg = store.config
        let nextRead = max(10, min(32, Int(cfg.readingSize) + delta))
        let nextTerm = max(10, min(32, Int(cfg.terminalFontSize) + delta))
        cfg.readingSize = UInt16(nextRead)
        cfg.terminalFontSize = UInt16(nextTerm)
        store.saveConfig(cfg)
    }

    private func syncKeepAwake() {
        if shouldHoldKeepAwake {
            if keepAwakeActivity == nil {
                keepAwakeActivity = ProcessInfo.processInfo.beginActivity(
                    options: .idleSystemSleepDisabled,
                    reason: "lapis active agent sessions (keepAwake)"
                )
            }
        } else if let activity = keepAwakeActivity {
            ProcessInfo.processInfo.endActivity(activity)
            keepAwakeActivity = nil
        }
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
        for rel in ["dev/lapis.rs/core/target/release/lapisd", "dev/lapis.rs/core/target/debug/lapisd"] {
            let candidate = (home as NSString).appendingPathComponent(rel)
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return "lapisd"
    }
}

// MARK: - Frameless Window Chrome Configurator

private struct WindowChromeConfigurator: NSViewRepresentable {
    let isLight: Bool
    let panelColor: Color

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
        window.backgroundColor = NSColor(panelColor)
        window.appearance = NSAppearance(named: isLight ? .aqua : .darkAqua)
        window.isMovableByWindowBackground = false
        window.toolbar = nil
        QuietScrollbarsStyler.apply(in: window, isLight: isLight)
    }
}

private struct WindowDragRegion: NSViewRepresentable {
    func makeNSView(context: Context) -> DragNSView {
        DragNSView(frame: .zero)
    }

    func updateNSView(_ nsView: DragNSView, context: Context) {}

    final class DragNSView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

// MARK: - Root Calm Architectural Layout (Zero Top Header Bar!)

struct ContentView: View {
    @Bindable var store: WorkspaceStore
    @Binding var activeModal: ActiveModal?
    @Binding var showSidebar: Bool
    @Binding var showTerminalFind: Bool
    @Binding var tileRoot: TileNode
    @Binding var tileZoomed: Bool

    @State private var sidebarWidth: CGFloat = 264
    @State private var dragStartWidth: CGFloat? = nil
    @State private var browserWidth: CGFloat = 440
    @State private var browserDragStartWidth: CGFloat? = nil
    @State private var showTerminalModelPicker: Bool = false
    @State private var phononVoice = PhononVoiceController()

    private var themeStore: LapisThemeStore {
        LapisThemeStore.shared
    }

    private var isBrowserOpen: Bool {
        !(store.browserURL?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    var body: some View {
        ZStack {
            LapisTheme.sidebarBg
                .ignoresSafeArea()

            HStack(spacing: 0) {
                if showSidebar {
                    ZStack(alignment: .top) {
                        SidebarView(
                            store: store,
                            onNewAgent: { cat in
                                activeModal = .newAgent(category: cat)
                            },
                            onNewCategory: { moveIds in
                                activeModal = .categoryPrompt(.createCategory(agentIdsToMove: moveIds))
                            },
                            onOpenSettings: {
                                activeModal = .settings
                            },
                            onOpenCommands: {
                                activeModal = .commands
                            }
                        )

                        // Invisible top drag bar behind traffic lights so dragging moves window
                        WindowDragRegion()
                            .frame(height: 34)
                    }
                    .frame(width: sidebarWidth)
                    .background(LapisTheme.sidebarBg)

                    DraggableBarrier(
                        onDragStart: { dragStartWidth = sidebarWidth },
                        onDragDelta: { dx in
                            let base = dragStartWidth ?? sidebarWidth
                            sidebarWidth = min(460, max(180, base + dx))
                        },
                        onDragEnd: {
                            dragStartWidth = nil
                            var cfg = store.config
                            cfg.sidebarWidth = UInt16(sidebarWidth)
                            store.saveConfig(cfg)
                        },
                        onDoubleClickReset: {
                            withAnimation(.easeOut(duration: 0.14)) {
                                sidebarWidth = 264
                            }
                            var cfg = store.config
                            cfg.sidebarWidth = 264
                            store.saveConfig(cfg)
                        }
                    )
                }

                // Right Stage Region: calm inset matte card with 1px hairline border & ZERO top header bar!
                VStack(spacing: 0) {
                    WindowDragRegion()
                        .frame(height: showSidebar ? 14 : 34)

                    GeometryReader { stageGeo in
                        ZStack(alignment: .trailing) {
                            HStack(spacing: 0) {
                                VStack(spacing: 0) {
                                    stageCardContent
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                                    if let err = store.lastError, !err.isEmpty {
                                        errorStrip(err)
                                    }
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(LapisTheme.stageBg)
                                .clipShape(RoundedRectangle(cornerRadius: max(4, LapisTheme.chromeRadius), style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: max(4, LapisTheme.chromeRadius), style: .continuous)
                                        .strokeBorder(LapisTheme.hairline, lineWidth: 1)
                                )

                                if isBrowserOpen {
                                    DraggableBarrier(
                                        onDragStart: { browserDragStartWidth = browserWidth },
                                        onDragDelta: { dx in
                                            let base = browserDragStartWidth ?? browserWidth
                                            browserWidth = min(780, max(320, base - dx))
                                        },
                                        onDragEnd: { browserDragStartWidth = nil },
                                        onDoubleClickReset: { browserWidth = 440 }
                                    )

                                    BrowserPaneView(
                                        urlString: Binding(
                                            get: { store.browserURL ?? "" },
                                            set: { store.openBrowser($0) }
                                        ),
                                        onClose: { store.openBrowser("") }
                                    )
                                    .frame(width: browserWidth)
                                    .clipShape(RoundedRectangle(cornerRadius: max(4, LapisTheme.chromeRadius), style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: max(4, LapisTheme.chromeRadius), style: .continuous)
                                            .strokeBorder(LapisTheme.hairline, lineWidth: 1)
                                    )
                                }
                            }

                            if store.sideTerminalOpen {
                                SideTerminalDrawer(
                                    store: store,
                                    stageWidth: stageGeo.size.width,
                                    onClose: { store.toggleSideTerminal() }
                                )
                                .clipShape(RoundedRectangle(cornerRadius: max(4, LapisTheme.chromeRadius), style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: max(4, LapisTheme.chromeRadius), style: .continuous)
                                        .strokeBorder(LapisTheme.hairline, lineWidth: 1)
                                )
                                .transition(.move(edge: .trailing))
                                .zIndex(30)
                            }
                        }
                    }
                    .padding(.trailing, 8)
                    .padding(.leading, showSidebar ? 0 : 8)
                    .padding(.bottom, store.config.previewsVisible ? 6 : 8)

                    if store.config.previewsVisible {
                        PreviewStripView(
                            store: store,
                            onSelectSession: { id in store.selectedSessionId = id },
                            onNewAgent: { activeModal = .newAgent(category: store.activeCategoryName) }
                        )
                        .clipShape(RoundedRectangle(cornerRadius: max(4, LapisTheme.chromeRadius), style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: max(4, LapisTheme.chromeRadius), style: .continuous)
                                .strokeBorder(LapisTheme.hairline, lineWidth: 1)
                        )
                        .padding(.trailing, 8)
                        .padding(.leading, showSidebar ? 0 : 8)
                        .padding(.bottom, 8)
                    }
                }
                .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
            }
            .ignoresSafeArea(.container, edges: .top)

            if let modal = activeModal {
                modalOverlay(for: modal)
                    .zIndex(80)
            }

            if showTerminalModelPicker, let session = store.selectedSession {
                ZStack(alignment: .bottomLeading) {
                    Color.black.opacity(0.22)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            showTerminalModelPicker = false
                        }

                    HierarchicalModelPickerPanel(
                        currentHarness: session.harness,
                        currentModel: session.model,
                        currentEffort: session.effort,
                        harnessCatalog: store.harnessCatalog,
                        onSelectModel: { m, e in store.selectModel(m, effort: e) },
                        onSwitchHarness: { h, m, e in store.switchHarness(id: session.id, harness: h, model: m, effort: e) },
                        onDismiss: { showTerminalModelPicker = false }
                    )
                    .shadow(color: Color.black.opacity(0.42), radius: 18, y: 8)
                    .padding(.leading, showSidebar ? sidebarWidth + 16 : 20)
                    .padding(.bottom, store.config.previewsVisible ? 88 : 24)
                }
                .zIndex(75)
            }

            // In Thread view, Phonon effects live directly inside the prompt bar.
            // Keep the compact fallback capsule only in raw Terminal view where there is no prompt bar.
            if phononVoice.phase != .idle, store.selectedSession?.viewMode != "thread" {
                VStack {
                    Spacer()
                    PhononListeningPill(
                        phase: phononVoice.phase,
                        partialText: phononVoice.partialText,
                        liveLevel: phononVoice.liveLevel,
                        hasLiveLevel: phononVoice.hasLiveLevel,
                        activeTrigger: phononVoice.activeTrigger,
                        onDismiss: { phononVoice.dismiss() }
                    )
                    .padding(.leading, showSidebar ? sidebarWidth : 0)
                    .padding(.bottom, 14)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(true)
                .zIndex(90)
            }
        }
        .environment(phononVoice)
        .onReceive(NotificationCenter.default.publisher(for: .lapisToggleModelPicker)) { _ in
            if store.selectedSession?.viewMode != "thread" {
                showTerminalModelPicker.toggle()
            } else {
                showTerminalModelPicker = false
            }
        }
        .onChange(of: store.selectedSessionId) { _, _ in
            showTerminalModelPicker = false
        }
        .onAppear {
            if store.config.sidebarWidth >= 180 && store.config.sidebarWidth <= 460 {
                sidebarWidth = CGFloat(store.config.sidebarWidth)
            }
            phononVoice.attach(store: store)
        }
        .onDisappear {
            phononVoice.detach()
        }
        .onChange(of: store.config.sidebarWidth) { _, newW in
            if dragStartWidth == nil && newW >= 180 && newW <= 460 {
                sidebarWidth = CGFloat(newW)
            }
        }
    }

    @ViewBuilder
    private var stageCardContent: some View {
        if let session = store.selectedSession {
            if tileRoot.isSingleLeaf || tileZoomed {
                if session.viewMode == "thread" {
                    ThreadView(
                        session: session,
                        items: store.transcriptItems,
                        runningTasks: store.runningTasks,
                        terminalError: store.terminalError,
                        liveThought: store.liveThought,
                        workStartedAtMs: store.workStartedAtMs,
                        activeStepCount: store.activeStepCount,
                        queuedPrompts: store.pendingQueuedPrompts[session.id] ?? [],
                        promptHistory: store.promptHistory[session.id] ?? [],
                        slashCommands: store.slashCommands,
                        harnessCatalog: store.harnessCatalog,
                        onSendPrompt: { text, sendNow in store.sendPrompt(text, sendNow: sendNow) },
                        onAcceptOffer: { send in store.acceptOffer(send: send) },
                        onJumpNextAttention: { store.jumpToNextAttention() },
                        onToggleView: { store.toggleViewMode() },
                        onSelectModel: { m, e in store.selectModel(m, effort: e) },
                        onSwitchHarness: { h, m, e in store.switchHarness(id: session.id, harness: h, model: m, effort: e) },
                        onStop: { store.stopSelected() },
                        onDismissError: { store.dismissTerminalError() }
                    )
                } else {
                    TileStageView(
                        store: store,
                        tileRoot: $tileRoot,
                        isZoomed: $tileZoomed,
                        showTerminalFind: $showTerminalFind
                    )
                }
            } else {
                TileStageView(
                    store: store,
                    tileRoot: $tileRoot,
                    isZoomed: $tileZoomed,
                    showTerminalFind: $showTerminalFind
                )
            }
        } else {
            emptyHomePanel
        }
    }

    private var emptyHomePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Start a session")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(LapisTheme.textPrimary)

            VStack(spacing: 4) {
                homeActionRow("New agent", shortcut: "⌘T", icon: "plus") {
                    activeModal = .newAgent(category: store.activeCategoryName)
                }
                homeActionRow("Resume a conversation", shortcut: "⌘O", icon: "clock.arrow.circlepath") {
                    activeModal = .resume
                }
                homeActionRow("Open terminal", shortcut: "⌘⇧N", icon: "terminal") {
                    store.spawnAgent(title: "zsh", category: store.activeCategoryName ?? "general", harness: "shell")
                }
                if store.closedCount > 0 {
                    homeActionRow("Reopen closed agent", shortcut: "⌘⇧T", icon: "arrow.uturn.backward") {
                        store.reopenClosedSession()
                    }
                }
            }
        }
        .frame(maxWidth: 460)
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LapisTheme.stageBg)
    }

    private func homeActionRow(_ title: String, shortcut: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .foregroundStyle(LapisTheme.accent)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(LapisTheme.textPrimary)
                Spacer()
                Text(shortcut)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(LapisTheme.textTertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(LapisTheme.cardBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(LapisTheme.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func errorStrip(_ err: String) -> some View {
        HStack(spacing: 8) {
            Rectangle()
                .fill(LapisTheme.fault)
                .frame(width: 2, height: 14)
            Text(err)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(LapisTheme.fault)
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
        .background(LapisTheme.codeBg)
        .overlay(alignment: .top) {
            Rectangle().fill(LapisTheme.hairline).frame(height: 1)
        }
    }

    // MARK: - Modal Overlay Router

    @ViewBuilder
    private func modalOverlay(for modal: ActiveModal) -> some View {
        ZStack {
            Color.black.opacity(0.46)
                .ignoresSafeArea()
                .onTapGesture {
                    activeModal = nil
                }

            switch modal {
            case .commands:
                VStack {
                    CommandPaletteView(
                        sessions: store.sessions.filter { $0.id != store.sideTerminalSessionId },
                        onSelectSession: { id in
                            store.selectedSessionId = id
                            activeModal = nil
                        },
                        onAction: { action in
                            activeModal = nil
                            runPaletteAction(action)
                        },
                        onDismiss: { activeModal = nil }
                    )
                    .padding(.top, 64)
                    Spacer()
                }
            case .search:
                SearchAgentsModalView(store: store, onDismiss: { activeModal = nil })
            case .resume:
                ResumeModalView(store: store, onDismiss: { activeModal = nil })
            case .settings:
                SettingsModalView(store: store, onDismiss: { activeModal = nil })
            case .tools:
                ToolsModalView(store: store, onDismiss: { activeModal = nil })
            case .usage:
                UsageModalView(store: store, onDismiss: { activeModal = nil })
            case .attention:
                AttentionModalView(store: store, onDismiss: { activeModal = nil })
            case .newAgent(let cat):
                NewAgentWizardView(store: store, defaultCategory: cat, onDismiss: { activeModal = nil })
            case .terminalPicker:
                TerminalPickerModalView(store: store, onDismiss: { activeModal = nil })
            case .categoryPrompt(let mode):
                CategoryPromptModalView(store: store, mode: mode, onDismiss: { activeModal = nil })
            }
        }
    }

    private func runPaletteAction(_ action: PaletteAction) {
        switch action {
        case .newAgent:
            activeModal = .newAgent(category: store.activeCategoryName)
        case .newTerminal:
            store.spawnAgent(title: "zsh", category: store.activeCategoryName ?? "general", harness: "shell")
        case .newCategory:
            activeModal = .categoryPrompt(.createCategory(agentIdsToMove: []))
        case .resumeConversation:
            activeModal = .resume
        case .searchAgents:
            activeModal = .search
        case .toggleViewMode:
            store.toggleViewMode()
        case .toggleSidebar:
            withAnimation(.easeOut(duration: 0.14)) { showSidebar.toggle() }
            var cfg = store.config
            cfg.sidebarVisible = showSidebar
            store.saveConfig(cfg)
        case .togglePreviews:
            var cfg = store.config
            cfg.previewsVisible.toggle()
            store.saveConfig(cfg)
        case .toggleSideTerminal:
            store.toggleSideTerminal()
        case .pickTerminalMachine:
            activeModal = .terminalPicker
        case .splitRight:
            if let cur = store.selectedSessionId,
               let sib = store.sessions.first(where: { $0.id != cur && $0.id != store.sideTerminalSessionId })
            {
                tileRoot = tileRoot.splitting(targetId: cur, with: sib.id, axis: .horizontal)
                tileZoomed = false
            }
        case .splitDown:
            if let cur = store.selectedSessionId,
               let sib = store.sessions.first(where: { $0.id != cur && $0.id != store.sideTerminalSessionId })
            {
                tileRoot = tileRoot.splitting(targetId: cur, with: sib.id, axis: .vertical)
                tileZoomed = false
            }
        case .zoomTile:
            tileZoomed.toggle()
        case .findInTerminal:
            if store.selectedSession?.viewMode == "thread" { store.toggleViewMode() }
            showTerminalFind = true
        case .reopenClosed:
            store.reopenClosedSession()
        case .openSettings:
            activeModal = .settings
        case .openTools:
            activeModal = .tools
        case .openUsage:
            activeModal = .usage
        case .openAttention:
            activeModal = .attention
        case .toggleBrowser:
            if isBrowserOpen { store.openBrowser("") } else { store.openBrowser("https://localhost:3000") }
        case .switchModel:
            NotificationCenter.default.post(name: .lapisToggleModelPicker, object: store.selectedSessionId)
        case .nextAttention:
            store.jumpToNextAttention()
        case .clearPings:
            store.markAllSeen()
        case .syncMirror:
            store.syncWorkspaceMirror()
        case .textBigger:
            var cfg = store.config
            cfg.readingSize = min(32, cfg.readingSize + 1)
            cfg.terminalFontSize = min(32, cfg.terminalFontSize + 1)
            store.saveConfig(cfg)
        case .textSmaller:
            var cfg = store.config
            cfg.readingSize = max(10, cfg.readingSize - 1)
            cfg.terminalFontSize = max(10, cfg.terminalFontSize - 1)
            store.saveConfig(cfg)
        case .textReset:
            var cfg = store.config
            cfg.readingSize = 15
            cfg.terminalFontSize = 14
            store.saveConfig(cfg)
        }
    }
}

// MARK: - Subtle Real-Lapis Resize Barrier (8px hit target, 2px hover accent, double-click auto reset)

private struct DraggableBarrier: View {
    let onDragStart: () -> Void
    let onDragDelta: (CGFloat) -> Void
    let onDragEnd: () -> Void
    let onDoubleClickReset: () -> Void

    @State private var hovered = false
    @State private var dragging = false

    var body: some View {
        ZStack {
            Color.clear
                .frame(width: 8)
                .contentShape(Rectangle())
            if hovered || dragging {
                RoundedRectangle(cornerRadius: 1)
                    .fill(LapisTheme.accent.opacity(dragging ? 0.78 : 0.52))
                    .frame(width: 2)
                    .padding(.vertical, 14)
            }
        }
        .frame(width: 8)
        .zIndex(10)
        .onHover { isOver in
            hovered = isOver
            if isOver {
                NSCursor.resizeLeftRight.push()
            } else {
                NSCursor.pop()
            }
        }
        .onTapGesture(count: 2) {
            onDoubleClickReset()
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
