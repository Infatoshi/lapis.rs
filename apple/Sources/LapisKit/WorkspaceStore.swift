import Foundation
import Observation

@MainActor
@Observable
public final class WorkspaceStore {
    public var sessions: [SessionInfo] = []
    public var selectedSessionId: String?
    public var screenText: String = ""
    public var daemonPid: UInt32 = 0
    public var lastError: String?

    private let client: DaemonClient
    private var pollTask: Task<Void, Never>?

    public init(client: DaemonClient = DaemonClient()) {
        self.client = client
    }

    public var selectedSession: SessionInfo? {
        sessions.first { $0.id == selectedSessionId }
    }

    #if os(macOS)
    public func bootstrap(daemonBinary: String) {
        do {
            try client.ensureDaemonRunning(daemonBinary: daemonBinary)
            let pong = try client.ping()
            daemonPid = pong.pid
            try refresh()
            if sessions.isEmpty {
                let created = try client.spawn(title: "shell")
                sessions = [created]
                selectedSessionId = created.id
            } else if selectedSessionId == nil {
                selectedSessionId = sessions.first?.id
            }
            captureSelected()
            startPolling()
        } catch {
            lastError = error.localizedDescription
        }
    }
    #endif

    public func refresh() throws {
        sessions = try client.listSessions()
        if let sel = selectedSessionId, !sessions.contains(where: { $0.id == sel }) {
            selectedSessionId = sessions.first?.id
        }
        lastError = nil
    }

    public func spawnShell(title: String = "shell") {
        do {
            let session = try client.spawn(title: title)
            sessions.append(session)
            selectedSessionId = session.id
            captureSelected()
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func sendCommand(_ text: String) {
        guard let id = selectedSessionId else { return }
        do {
            try client.send(id: id, text: text + "\n")
            captureSelected()
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func killSelected() {
        guard let id = selectedSessionId else { return }
        do {
            try client.kill(id: id)
            try refresh()
            captureSelected()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func captureSelected() {
        guard let id = selectedSessionId else {
            screenText = ""
            return
        }
        do {
            let cap = try client.capture(id: id)
            screenText = cap.text
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(150))
                guard let self else { break }
                _ = try? self.refresh()
                self.captureSelected()
            }
        }
    }
}
