import AppKit
import LapisKit
import SwiftUI

@main
struct LapisMacApp: App {
    @State private var store = WorkspaceStore()

    var body: some Scene {
        WindowGroup("Lapis Next") {
            ContentView(store: store)
                .preferredColorScheme(.dark)
                .onAppear {
                    store.bootstrap(daemonBinary: resolveDaemonBinary())
                }
        }
        .defaultSize(width: 1240, height: 780)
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

struct ContentView: View {
    @Bindable var store: WorkspaceStore
    @State private var showNewSheet = false
    @State private var newTitle = ""
    @State private var newCategory = "general"
    @State private var newHarness = "agy"
    @State private var newModel = "gemini-4-neon-high"
    @State private var newRemoteHost = ""

    var body: some View {
        NavigationSplitView {
            List(selection: $store.selectedSessionId) {
                ForEach(store.categories, id: \.self) { cat in
                    Section(cat.uppercased()) {
                        ForEach(store.sessions(in: cat)) { session in
                            sidebarRow(session)
                                .tag(session.id)
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 210, ideal: 260, max: 420)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        showNewSheet = true
                    } label: {
                        Label("New Agent", systemImage: "plus")
                    }
                    Button {
                        if store.browserURL == nil {
                            store.openBrowser("https://localhost:3000")
                        } else {
                            store.openBrowser("")
                        }
                    } label: {
                        Label("Browser", systemImage: "globe")
                    }
                }
            }
        } detail: {
            HSplitView {
                stagePane
                    .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
                if let url = store.browserURL, !url.isEmpty {
                    BrowserPaneView(
                        urlString: Binding(
                            get: { store.browserURL ?? "" },
                            set: { store.openBrowser($0) }
                        ),
                        onClose: { store.openBrowser("") }
                    )
                    .frame(minWidth: 320, idealWidth: 440, maxHeight: .infinity)
                }
            }
        }
        .sheet(isPresented: $showNewSheet) {
            newAgentSheet
        }
    }

    private func sidebarRow(_ session: SessionInfo) -> some View {
        HStack(spacing: 8) {
            Image(systemName: harnessSymbol(session.harness))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                if !session.remoteHost.isEmpty {
                    Text(session.remoteHost)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 4)
            if !session.model.isEmpty {
                Text(session.model)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(effortColor(session.effort))
            }
            if session.needsMe {
                Circle()
                    .fill(Color.orange)
                    .frame(width: 6, height: 6)
            }
        }
        .padding(.vertical, 2)
    }

    private var stagePane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if let session = store.selectedSession {
                    Text(session.title)
                        .font(.headline)
                    if !session.model.isEmpty {
                        Text(session.effort.isEmpty ? session.model : "\(session.model) · \(session.effort)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(effortColor(session.effort))
                    }
                    Spacer()
                    Picker("View", selection: Binding(
                        get: { session.viewMode },
                        set: { mode in
                            if mode != session.viewMode {
                                store.toggleViewMode()
                            }
                        }
                    )) {
                        Text("Thread").tag("thread")
                        Text("Terminal").tag("terminal")
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 148)
                } else {
                    Text("No Session Selected")
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                if store.daemonPid > 0 {
                    Text("lapisd \(String(store.daemonPid))")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            if let session = store.selectedSession, session.viewMode == "thread" {
                ThreadView(
                    session: session,
                    items: store.transcriptItems,
                    onSendPrompt: { store.sendPrompt($0) },
                    onToggleView: { store.toggleViewMode() },
                    onSelectModel: { m, e in store.selectModel(m, effort: e) }
                )
            } else {
                TerminalCanvasView(
                    frameModel: store.renderFrame,
                    onSendInput: { store.sendRaw($0) },
                    onResizeGrid: { cols, rows in store.resizeSelected(cols: cols, rows: rows) }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if let err = store.lastError {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var newAgentSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Session")
                .font(.headline)
            TextField("Title", text: $newTitle)
            TextField("Category", text: $newCategory)
            Picker("Harness", selection: $newHarness) {
                Text("Antigravity (agy)").tag("agy")
                Text("Claude").tag("claude")
                Text("Codex").tag("codex")
                Text("Shell").tag("shell")
            }
            TextField("Model (optional)", text: $newModel)
            TextField("Remote SSH host (optional)", text: $newRemoteHost)
            HStack {
                Spacer()
                Button("Cancel") { showNewSheet = false }
                Button("Launch") {
                    let program: String? = switch newHarness {
                    case "agy": "agy"
                    case "claude": "claude"
                    case "codex": "codex"
                    default: nil
                    }
                    store.spawnAgent(
                        title: newTitle.isEmpty ? newHarness : newTitle,
                        category: newCategory.isEmpty ? "general" : newCategory,
                        harness: newHarness,
                        program: program,
                        model: newModel.isEmpty ? nil : newModel,
                        remoteHost: newRemoteHost.isEmpty ? nil : newRemoteHost
                    )
                    showNewSheet = false
                }
                .keyboardShortcut(.return, modifiers: [])
            }
        }
        .padding(18)
        .frame(width: 340)
    }

    private func harnessSymbol(_ harness: String) -> String {
        switch harness {
        case "agy": return "sparkles"
        case "claude": return "sun.max"
        case "codex": return "cube"
        default: return "terminal"
        }
    }

    private func effortColor(_ effort: String) -> Color {
        guard let tone = EffortTone.from(effort) else { return .secondary }
        let (r, g, b) = tone.rgbComponents
        return Color(red: r, green: g, blue: b)
    }
}
