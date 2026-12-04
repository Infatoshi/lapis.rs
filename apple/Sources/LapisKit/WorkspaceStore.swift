import Foundation
import Observation

@MainActor
@Observable
public final class WorkspaceStore {
    public var sessions: [SessionInfo] = []
    public var selectedSessionId: String? {
        didSet {
            if selectedSessionId != oldValue {
                frameRevision = nil
                renderFrame = nil
                captureSelected()
            }
        }
    }
    public var renderFrame: RenderFrame?
    public var screenText: String = ""
    public var daemonPid: UInt32 = 0
    public var lastError: String?

    private let client: DaemonClient
    private var frameRevision: UInt64?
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
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func sendRaw(_ text: String) {
        guard let id = selectedSessionId, !text.isEmpty else { return }
        do {
            try client.send(id: id, text: text)
            captureSelected()
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func sendCommand(_ text: String) {
        sendRaw(text + "\r")
    }

    public func resizeSelected(cols: UInt16, rows: UInt16) {
        guard let id = selectedSessionId, cols >= 4, rows >= 2 else { return }
        if let frame = renderFrame, frame.cols == cols, frame.rows == rows {
            return
        }
        do {
            try client.resize(id: id, cols: cols, rows: rows)
            frameRevision = nil
            captureSelected()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func killSelected() {
        guard let id = selectedSessionId else { return }
        do {
            try client.kill(id: id)
            try refresh()
            frameRevision = nil
            captureSelected()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func captureSelected() {
        guard let id = selectedSessionId else {
            renderFrame = nil
            screenText = ""
            return
        }
        do {
            let rendered = try client.render(id: id, sinceRevision: frameRevision)
            frameRevision = rendered.revision
            if !rendered.unchanged, let frame = rendered.frame {
                renderFrame = frame
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(33))
                guard let self else { break }
                tick += 1
                if tick % 15 == 0 {
                    _ = try? self.refresh()
                }
                self.captureSelected()
            }
        }
    }
}
