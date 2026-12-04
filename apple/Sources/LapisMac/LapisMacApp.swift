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
        .defaultSize(width: 1120, height: 740)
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
    @State private var draft: String = ""

    var body: some View {
        NavigationSplitView {
            List(selection: $store.selectedSessionId) {
                Section("Sessions") {
                    ForEach(store.sessions) { session in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(session.alive ? Color.green : Color.secondary)
                                .frame(width: 7, height: 7)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(session.title)
                                    .font(.system(size: 13, weight: .medium))
                                Text("PID \(session.pid) · \(session.cols)x\(session.rows)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tag(session.id)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 380)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        store.spawnShell(title: "shell-\(store.sessions.count + 1)")
                    } label: {
                        Label("New Session", systemImage: "plus")
                    }
                }
            }
        } detail: {
            VStack(spacing: 0) {
                HStack {
                    if let session = store.selectedSession {
                        Text(session.title)
                            .font(.headline)
                        Text(session.cwd)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("No Session Selected")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if store.daemonPid > 0 {
                        Text("lapisd PID \(store.daemonPid)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color(nsColor: .windowBackgroundColor))

                Divider()

                ScrollView {
                    Text(store.screenText.isEmpty ? "(waiting for PTY output...)" : store.screenText)
                        .font(.system(size: 13, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(14)
                }
                .background(Color(red: 0.07, green: 0.07, blue: 0.08))

                if let err = store.lastError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Divider()

                HStack(spacing: 8) {
                    TextField("Send command to PTY...", text: $draft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, design: .monospaced))
                        .onSubmit {
                            let line = draft
                            draft = ""
                            store.sendCommand(line)
                        }
                    Button("Send") {
                        let line = draft
                        draft = ""
                        store.sendCommand(line)
                    }
                    .keyboardShortcut(.return, modifiers: [])
                }
                .padding(12)
                .background(Color(nsColor: .controlBackgroundColor))
            }
        }
    }
}
