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
                Button("New Chat…") {
                    if case .newAgent = activeModal {
                        activeModal = nil
                    } else {
                        activeModal = .newAgent(category: store.activeCategoryName)
                    }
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
