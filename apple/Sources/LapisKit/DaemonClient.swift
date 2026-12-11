import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Synchronous Unix-domain-socket client for `lapisd.sock` (NDJSON protocol v1).
public struct DaemonClient: Sendable {
    public let socketPath: String

    public init(socketPath: String? = nil) {
        if let socketPath {
            self.socketPath = socketPath
        } else {
            self.socketPath = Self.defaultSocketPath()
        }
    }

    public static func defaultSocketPath() -> String {
        let env = ProcessInfo.processInfo.environment
        if let custom = env["LAPIS_NEXT_HOME"], !custom.isEmpty {
            return (custom as NSString).appendingPathComponent("runtime/lapisd.sock")
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return (home as NSString).appendingPathComponent(".lapis-next/runtime/lapisd.sock")
    }

    public func ping() throws -> DaemonPong {
        let obj = try call(["op": "ping"])
        guard obj["kind"] as? String == "pong" else {
            throw DaemonError.protocolError("expected pong")
        }
        return DaemonPong(
            version: UInt32((obj["version"] as? Int) ?? 0),
            pid: UInt32((obj["pid"] as? Int) ?? 0),
            sessions: (obj["sessions"] as? Int) ?? 0
        )
    }

    public func listSnapshot() throws -> SessionsSnapshot {
        let data = try callRaw(["op": "list"])
        struct Wrapper: Decodable {
            let kind: String
            let sessions: [SessionInfo]?
            let categories: [CategoryMeta]?
            let focusedId: String?
            let browserUrl: String?
            let closedCount: Int?
            let error: String?

            enum CodingKeys: String, CodingKey {
                case kind, sessions, categories, error
                case focusedId = "focused_id"
                case browserUrl = "browser_url"
                case closedCount = "closed_count"
            }
        }
        let decoded = try JSONDecoder().decode(Wrapper.self, from: data)
        if let err = decoded.error {
            throw DaemonError.serverError(err)
        }
        return SessionsSnapshot(
            sessions: decoded.sessions ?? [],
            categories: decoded.categories ?? [],
            focusedId: decoded.focusedId,
            browserUrl: decoded.browserUrl,
            closedCount: decoded.closedCount ?? 0
        )
    }

    public func listSessions() throws -> [SessionInfo] {
        try listSnapshot().sessions
    }

    public func spawn(
        title: String? = nil,
        category: String? = nil,
        harness: String? = nil,
        program: String? = nil,
        args: [String]? = nil,
        cwd: String? = nil,
        cols: UInt16 = 100,
        rows: UInt16 = 32,
        model: String? = nil,
        effort: String? = nil,
        conversationPath: String? = nil,
        remoteHost: String? = nil,
        mode: String? = nil
    ) throws -> SessionInfo {
        var req: [String: Any] = ["op": "spawn", "cols": Int(cols), "rows": Int(rows)]
        if let title { req["title"] = title }
        if let category { req["category"] = category }
        if let harness { req["harness"] = harness }
        if let program { req["program"] = program }
        if let args { req["args"] = args }
        if let cwd { req["cwd"] = cwd }
        if let model { req["model"] = model }
        if let effort { req["effort"] = effort }
        if let conversationPath { req["conversation_path"] = conversationPath }
        if let remoteHost { req["remote_host"] = remoteHost }
        if let mode { req["mode"] = mode }
        return try decodeSpawned(try callRaw(req))
    }

    public func send(id: String, text: String) throws {
        _ = try call(["op": "send", "id": id, "text": text])
    }

    public func draftPrompt(id: String, text: String) throws -> String {
        let obj = try call(["op": "draftPrompt", "id": id, "text": text])
        return (obj["sha256"] as? String) ?? ""
    }

    public func sendPrompt(id: String, text: String) throws -> String {
        let obj = try call(["op": "sendPrompt", "id": id, "text": text])
        return (obj["sha256"] as? String) ?? ""
    }

    public func sendNow(id: String, text: String) throws -> String {
        let obj = try call(["op": "sendNow", "id": id, "text": text])
        return (obj["sha256"] as? String) ?? ""
    }

    public func interrupt(id: String) throws {
        _ = try call(["op": "interrupt", "id": id])
    }

    public func focusAgent(id: String) throws {
        _ = try call(["op": "focusAgent", "id": id])
    }

    public func markAllSeen() throws {
        _ = try call(["op": "markAllSeen"])
    }

    public func setViewMode(id: String, mode: String) throws {
        _ = try call(["op": "setViewMode", "id": id, "mode": mode])
    }

    public func setModel(id: String, model: String, effort: String) throws {
        _ = try call(["op": "setModel", "id": id, "model": model, "effort": effort])
    }

    public func browserOpen(url: String) throws {
        _ = try call(["op": "browserOpen", "url": url])
    }

    public func transcript(id: String, maxItems: Int = 0) throws -> TranscriptResponse {
        let data = try callRaw(["op": "transcript", "id": id, "max_items": maxItems])
        struct Wrapper: Decodable {
            let kind: String
            let id: String?
            let model: String?
            let effort: String?
            let items: [TranscriptItem]?
            let totalItems: Int?
            let runningTasks: [RunningTaskInfo]?
            let terminalError: String?
            let liveThought: String?
            let workStartedAtMs: UInt64?
            let activeStepCount: UInt32?
            let queueMode: String?
            let error: String?

            enum CodingKeys: String, CodingKey {
                case kind, id, model, effort, items, error
                case totalItems = "total_items"
                case runningTasks = "running_tasks"
                case terminalError = "terminal_error"
                case liveThought = "live_thought"
                case workStartedAtMs = "work_started_at_ms"
                case activeStepCount = "active_step_count"
                case queueMode = "queue_mode"
            }
        }
        let decoded = try JSONDecoder().decode(Wrapper.self, from: data)
        if let err = decoded.error {
            throw DaemonError.serverError(err)
        }
        let items = decoded.items ?? []
        return TranscriptResponse(
            id: decoded.id ?? id,
            model: decoded.model ?? "",
            effort: decoded.effort ?? "",
            items: items,
            totalItems: decoded.totalItems ?? items.count,
            runningTasks: decoded.runningTasks ?? [],
            terminalError: decoded.terminalError ?? "",
            liveThought: decoded.liveThought ?? "",
            workStartedAtMs: decoded.workStartedAtMs ?? 0,
            activeStepCount: decoded.activeStepCount ?? 0,
            queueMode: decoded.queueMode ?? "queue"
        )
    }

    public func capture(id: String) throws -> CapturedScreen {
        let obj = try call(["op": "capture", "id": id])
        guard obj["kind"] as? String == "captured" else {
            throw DaemonError.protocolError("expected captured response")
        }
        return CapturedScreen(
            id: (obj["id"] as? String) ?? id,
            text: (obj["text"] as? String) ?? "",
            alive: (obj["alive"] as? Bool) ?? false
        )
    }

    public func render(id: String, sinceRevision: UInt64? = nil) throws -> RenderedResponse {
        var req: [String: Any] = ["op": "render", "id": id]
        if let sinceRevision {
            req["since_revision"] = NSNumber(value: sinceRevision)
        }
        let data = try callRaw(req)
        struct Wrapper: Decodable {
            let kind: String
            let id: String?
            let revision: UInt64?
            let unchanged: Bool?
            let alive: Bool?
            let frame: RenderFrame?
            let error: String?
        }
        let decoded = try JSONDecoder().decode(Wrapper.self, from: data)
        if let err = decoded.error {
            throw DaemonError.serverError(err)
        }
        guard decoded.kind == "rendered" else {
            throw DaemonError.protocolError("expected rendered response")
        }
        return RenderedResponse(
            id: decoded.id ?? id,
            revision: decoded.revision ?? 0,
            unchanged: decoded.unchanged ?? false,
            alive: decoded.alive ?? false,
            frame: decoded.frame
        )
    }

    public func resize(id: String, cols: UInt16, rows: UInt16) throws {
        _ = try call(["op": "resize", "id": id, "cols": Int(cols), "rows": Int(rows)])
    }

    public func scroll(id: String, delta: Int32) throws {
        _ = try call(["op": "scroll", "id": id, "delta": Int(delta)])
    }

    public func syncMirror() throws {
        _ = try call(["op": "syncMirror"])
    }

    public func markOfferSeen(id: String, key: String) throws {
        _ = try call(["op": "markOfferSeen", "id": id, "key": key])
    }

    public func useOffer(id: String, key: String, send: Bool) throws {
        _ = try call(["op": "useOffer", "id": id, "key": key, "send": send])
    }

    // MARK: - Category & Session Mutations

    public func createCategory(name: String, color: String? = nil) throws {
        var req: [String: Any] = ["op": "createCategory", "name": name]
        if let color { req["color"] = color }
        _ = try call(req)
    }

    public func renameCategory(oldName: String, newName: String) throws {
        _ = try call(["op": "renameCategory", "old_name": oldName, "new_name": newName])
    }

    public func setCategoryColor(name: String, color: String) throws {
        _ = try call(["op": "setCategoryColor", "name": name, "color": color])
    }

    public func removeCategory(name: String) throws {
        _ = try call(["op": "removeCategory", "name": name])
    }

    public func reorderCategory(name: String, index: Int) throws {
        _ = try call(["op": "reorderCategory", "name": name, "index": index])
    }

    public func renameSession(id: String, title: String) throws {
        _ = try call(["op": "renameSession", "id": id, "title": title])
    }

    public func moveSession(id: String, category: String, index: Int? = nil) throws {
        var req: [String: Any] = ["op": "moveSession", "id": id, "category": category]
        if let index { req["index"] = index }
        _ = try call(req)
    }

    public func restartSession(id: String) throws -> SessionInfo {
        try decodeSpawned(try callRaw(["op": "restartSession", "id": id]))
    }

    public func reopenClosed() throws -> SessionInfo {
        try decodeSpawned(try callRaw(["op": "reopenClosed"]))
    }

    public func switchHarness(
        id: String,
        harness: String,
        model: String? = nil,
        effort: String? = nil,
        carryContext: Bool = true
    ) throws -> SessionInfo {
        var req: [String: Any] = [
            "op": "switchHarness",
            "id": id,
            "harness": harness,
            "carry_context": carryContext,
        ]
        if let model { req["model"] = model }
        if let effort { req["effort"] = effort }
        return try decodeSpawned(try callRaw(req))
    }

    // MARK: - Resume, Tools, Models, Slash Commands, Usage, Search, Config, Chime, Side Terminal

    public func listConversations(query: String? = nil, limit: Int = 60) throws -> (items: [ConversationSummary], hotFolders: [String]) {
        var req: [String: Any] = ["op": "listConversations", "limit": limit]
        if let query, !query.isEmpty { req["query"] = query }
        let data = try callRaw(req)
        struct Wrapper: Decodable {
            let kind: String
            let items: [ConversationSummary]?
            let hotFolders: [String]?
            let error: String?

            enum CodingKeys: String, CodingKey {
                case kind, items, error
                case hotFolders = "hot_folders"
            }
        }
        let decoded = try JSONDecoder().decode(Wrapper.self, from: data)
        if let err = decoded.error { throw DaemonError.serverError(err) }
        return (decoded.items ?? [], decoded.hotFolders ?? [])
    }

    public func resumeConversation(
        harness: String,
        conversationId: String,
        conversationPath: String,
        cwd: String,
        title: String,
        category: String? = nil
    ) throws -> SessionInfo {
        var req: [String: Any] = [
            "op": "resumeConversation",
            "harness": harness,
            "conversation_id": conversationId,
            "conversation_path": conversationPath,
            "cwd": cwd,
            "title": title,
        ]
        if let category { req["category"] = category }
        return try decodeSpawned(try callRaw(req))
    }

    public func probeTools(force: Bool = false) throws -> [ToolStatusInfo] {
        let data = try callRaw(["op": "probeTools", "force": force])
        struct Wrapper: Decodable {
            let kind: String
            let tools: [ToolStatusInfo]?
            let error: String?
        }
        let decoded = try JSONDecoder().decode(Wrapper.self, from: data)
        if let err = decoded.error { throw DaemonError.serverError(err) }
        return decoded.tools ?? []
    }

    public func listHarnessModels() throws -> (harnesses: [HarnessCatalogEntry], sshHosts: [String]) {
        let data = try callRaw(["op": "listHarnessModels"])
        struct Wrapper: Decodable {
            let kind: String
            let harnesses: [HarnessCatalogEntry]?
            let sshHosts: [String]?
            let error: String?

            enum CodingKeys: String, CodingKey {
                case kind, harnesses, error
                case sshHosts = "ssh_hosts"
            }
        }
        let decoded = try JSONDecoder().decode(Wrapper.self, from: data)
        if let err = decoded.error { throw DaemonError.serverError(err) }
        return (decoded.harnesses ?? [], decoded.sshHosts ?? [])
    }

    public func listSlashCommands(harness: String, cwd: String) throws -> [SlashCommandInfo] {
        let data = try callRaw(["op": "listSlashCommands", "harness": harness, "cwd": cwd])
        struct Wrapper: Decodable {
            let kind: String
            let commands: [SlashCommandInfo]?
            let error: String?
        }
        let decoded = try JSONDecoder().decode(Wrapper.self, from: data)
        if let err = decoded.error { throw DaemonError.serverError(err) }
        return decoded.commands ?? []
    }

    public func getUsage() throws -> UsageSummary {
        let data = try callRaw(["op": "getUsage"])
        struct Wrapper: Decodable {
            let kind: String
            let summary: UsageSummary?
            let error: String?
        }
        let decoded = try JSONDecoder().decode(Wrapper.self, from: data)
        if let err = decoded.error { throw DaemonError.serverError(err) }
        guard let summary = decoded.summary else {
            throw DaemonError.protocolError("missing usage summary")
        }
        return summary
    }

    public func searchSessions(query: String) throws -> [SearchHit] {
        let data = try callRaw(["op": "searchSessions", "query": query])
        struct Wrapper: Decodable {
            let kind: String
            let hits: [SearchHit]?
            let error: String?
        }
        let decoded = try JSONDecoder().decode(Wrapper.self, from: data)
        if let err = decoded.error { throw DaemonError.serverError(err) }
        return decoded.hits ?? []
    }

    public func getConfig() throws -> LapisConfig {
        let data = try callRaw(["op": "getConfig"])
        struct Wrapper: Decodable {
            let kind: String
            let config: LapisConfig?
            let error: String?
        }
        let decoded = try JSONDecoder().decode(Wrapper.self, from: data)
        if let err = decoded.error { throw DaemonError.serverError(err) }
        return decoded.config ?? .default
    }

    public func updateConfig(_ config: LapisConfig) throws -> LapisConfig {
        struct UpdateReq: Encodable {
            let op: String = "updateConfig"
            let config: LapisConfig
        }
        let reqData = try JSONEncoder().encode(UpdateReq(config: config))
        let data = try callRawData(reqData)
        struct Wrapper: Decodable {
            let kind: String
            let config: LapisConfig?
            let error: String?
        }
        let decoded = try JSONDecoder().decode(Wrapper.self, from: data)
        if let err = decoded.error { throw DaemonError.serverError(err) }
        return decoded.config ?? config
    }

    public func playChime(kind: String = "finished") throws {
        _ = try call(["op": "playChime", "kind": kind])
    }

    public func openSideTerminal(remoteHost: String? = nil, cwd: String? = nil) throws -> SessionInfo {
        var req: [String: Any] = ["op": "openSideTerminal"]
        if let remoteHost, !remoteHost.isEmpty { req["remote_host"] = remoteHost }
        if let cwd, !cwd.isEmpty { req["cwd"] = cwd }
        return try decodeSpawned(try callRaw(req))
    }

    public func kill(id: String) throws {
        _ = try call(["op": "kill", "id": id])
    }

    public func shutdown() throws {
        _ = try call(["op": "shutdown"])
    }

    #if os(macOS)
    /// Ensures `lapisd` is running at `socketPath`, spawning `daemonBinary` if needed.
    public func ensureDaemonRunning(daemonBinary: String, gatewayAddr: String? = nil) throws {
        if (try? ping()) != nil {
            return
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: daemonBinary)
        var args = ["--socket", socketPath]
        if let gatewayAddr, !gatewayAddr.isEmpty {
            args += ["--gateway", gatewayAddr]
        }
        args.append("daemon")
        proc.arguments = args
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        for _ in 0..<40 {
            if (try? ping()) != nil {
                return
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        throw DaemonError.connectFailed("lapisd did not become ready at \(socketPath)")
    }
    #endif

    private func decodeSpawned(_ data: Data) throws -> SessionInfo {
        struct Wrapper: Decodable {
            let kind: String
            let session: SessionInfo?
            let error: String?
        }
        let decoded = try JSONDecoder().decode(Wrapper.self, from: data)
        if let err = decoded.error {
            throw DaemonError.serverError(err)
        }
        guard let session = decoded.session else {
            throw DaemonError.protocolError("missing spawned session")
        }
        return session
    }

    private func call(_ payload: [String: Any]) throws -> [String: Any] {
        let data = try callRaw(payload)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw DaemonError.protocolError("response is not a JSON object")
        }
        if obj["kind"] as? String == "error", let err = obj["error"] as? String {
            throw DaemonError.serverError(err)
        }
        return obj
    }

    private func callRaw(_ payload: [String: Any]) throws -> Data {
        let encoded = try JSONSerialization.data(withJSONObject: payload)
        return try callRawData(encoded)
    }

    private func callRawData(_ encoded: Data) throws -> Data {
        #if canImport(Darwin)
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw DaemonError.connectFailed("socket() failed: \(errno)")
        }
        defer { Darwin.close(fd) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = socketPath.utf8CString
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxLen else {
            throw DaemonError.connectFailed("socket path too long: \(socketPath)")
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (idx, byte) in pathBytes.enumerated() {
                raw[idx] = UInt8(bitPattern: byte)
            }
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let rc = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, addrLen)
            }
        }
        guard rc == 0 else {
            throw DaemonError.connectFailed("connect(\(socketPath)) failed: \(errno)")
        }

        var packet = encoded
        packet.append(0x0A)
        try packet.withUnsafeBytes { raw in
            var sent = 0
            while sent < raw.count {
                let n = Darwin.write(fd, raw.baseAddress!.advanced(by: sent), raw.count - sent)
                if n <= 0 {
                    throw DaemonError.ioFailed("write() failed: \(errno)")
                }
                sent += n
            }
        }

        var response = Data()
        var buf = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = Darwin.read(fd, &buf, buf.count)
            if n < 0 {
                throw DaemonError.ioFailed("read() failed: \(errno)")
            }
            if n == 0 { break }
            if let nl = buf[0..<n].firstIndex(of: 0x0A) {
                response.append(contentsOf: buf[0..<nl])
                break
            }
            response.append(contentsOf: buf[0..<n])
        }
        guard !response.isEmpty else {
            throw DaemonError.protocolError("empty daemon response")
        }
        return response
        #else
        throw DaemonError.connectFailed("Unix sockets unavailable on this platform")
        #endif
    }
}
