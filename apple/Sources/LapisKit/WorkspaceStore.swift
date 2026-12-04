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
                transcriptItems = []
                if let id = selectedSessionId {
                    try? client.focusAgent(id: id)
                }
                captureSelected(forceTranscript: true)
            }
        }
    }
    public var renderFrame: RenderFrame?
    public var transcriptItems: [TranscriptItem] = []
    public var browserURL: String?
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

    public var categories: [String] {
        var seen = Set<String>()
        var ordered: [String] = []
        for s in sessions {
            if seen.insert(s.category).inserted {
                ordered.append(s.category)
            }
        }
        return ordered
    }

    public func sessions(in category: String) -> [SessionInfo] {
        sessions.filter { $0.category == category }
    }

    #if os(macOS)
    public func bootstrap(daemonBinary: String, gatewayAddr: String? = "127.0.0.1:7350") {
        do {
            try client.ensureDaemonRunning(daemonBinary: daemonBinary, gatewayAddr: gatewayAddr)
            let pong = try client.ping()
            daemonPid = pong.pid
            try refresh()
            if sessions.isEmpty {
                let created = try client.spawn(title: "shell", category: "general", harness: "shell")
                sessions = [created]
                selectedSessionId = created.id
            } else if selectedSessionId == nil {
                selectedSessionId = sessions.first(where: { $0.viewMode == "thread" && !$0.conversationPath.isEmpty && $0.offer != nil && $0.needsMe })?.id
                    ?? sessions.first(where: { $0.viewMode == "thread" && !$0.conversationPath.isEmpty && $0.needsMe })?.id
                    ?? sessions.first(where: { $0.viewMode == "thread" && !$0.conversationPath.isEmpty })?.id
                    ?? sessions.first?.id
            }
            captureSelected(forceTranscript: true)
            startPolling()
        } catch {
            lastError = error.localizedDescription
        }
    }
    #endif

    public func refresh() throws {
        let snap = try client.listSnapshot()
        sessions = snap.sessions
        if let url = snap.browserUrl, !url.isEmpty {
            browserURL = url
        }
        if let sel = selectedSessionId, !sessions.contains(where: { $0.id == sel }) {
            selectedSessionId = sessions.first?.id
        }
        lastError = nil
    }

    public func spawnAgent(
        title: String,
        category: String = "general",
        harness: String = "shell",
        program: String? = nil,
        args: [String]? = nil,
        cwd: String? = nil,
        model: String? = nil,
        effort: String? = nil,
        remoteHost: String? = nil
    ) {
        do {
            let session = try client.spawn(
                title: title,
                category: category,
                harness: harness,
                program: program,
                args: args,
                cwd: cwd,
                model: model,
                effort: effort,
                remoteHost: remoteHost
            )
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

    public func sendPrompt(_ text: String) {
        guard let id = selectedSessionId, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        do {
            _ = try client.sendPrompt(id: id, text: text)
            captureSelected(forceTranscript: true)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func toggleViewMode() {
        guard let session = selectedSession else { return }
        let next = session.viewMode == "thread" ? "terminal" : "thread"
        do {
            try client.setViewMode(id: session.id, mode: next)
            try refresh()
            captureSelected(forceTranscript: true)
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func selectModel(_ model: String, effort: String) {
        guard let id = selectedSessionId else { return }
        do {
            try client.setModel(id: id, model: model, effort: effort)
            try refresh()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func openBrowser(_ url: String) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        browserURL = trimmed.isEmpty ? nil : trimmed
        try? client.browserOpen(url: trimmed)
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

    public func scrollSelected(delta: Int32) {
        guard let id = selectedSessionId, delta != 0 else { return }
        try? client.scroll(id: id, delta: delta)
        frameRevision = nil
        captureSelected()
    }

    public func syncWorkspaceMirror() {
        try? client.syncMirror()
        _ = try? refresh()
        captureSelected(forceTranscript: true)
    }

    public func acceptOffer(send: Bool) {
        guard let session = selectedSession, let offer = session.offer else { return }
        try? client.useOffer(id: session.id, key: offer.key, send: send)
        _ = try? refresh()
        captureSelected(forceTranscript: true)
    }

    public func jumpToNextAttention() {
        let candidates = sessions.filter { $0.id != selectedSessionId && ($0.needsMe || $0.offer != nil || $0.unseen) }
        if let priority = candidates.first(where: { $0.needsMe }) ?? candidates.first {
            selectedSessionId = priority.id
        }
    }

    public func killSession(id: String) {
        do {
            try client.kill(id: id)
            try refresh()
            frameRevision = nil
            captureSelected(forceTranscript: true)
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func killSelected() {
        guard let id = selectedSessionId else { return }
        killSession(id: id)
    }

    public func stopSelected() {
        guard let id = selectedSessionId else { return }
        try? client.send(id: id, text: "\u{03}")
    }

    public func captureSelected(forceTranscript: Bool = false) {
        guard let session = selectedSession else {
            renderFrame = nil
            transcriptItems = []
            return
        }
        do {
            if session.viewMode == "thread" {
                if forceTranscript && !session.conversationPath.isEmpty {
                    let t = try client.transcript(id: session.id, maxItems: 200)
                    if t.items != transcriptItems {
                        transcriptItems = t.items
                    }
                }
            } else {
                let rendered = try client.render(id: session.id, sinceRevision: frameRevision)
                frameRevision = rendered.revision
                if !rendered.unchanged, let frame = rendered.frame {
                    renderFrame = frame
                }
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
                let shouldRefreshList = (tick % 30 == 0)
                if shouldRefreshList {
                    _ = try? self.refresh()
                }
                self.captureSelected(forceTranscript: shouldRefreshList)
            }
        }
    }
}
