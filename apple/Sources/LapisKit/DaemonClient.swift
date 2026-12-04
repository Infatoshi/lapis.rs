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
            let focusedId: String?
            let browserUrl: String?
            let error: String?
        }
        let decoded = try JSONDecoder().decode(Wrapper.self, from: data)
        if let err = decoded.error {
            throw DaemonError.serverError(err)
        }
        return SessionsSnapshot(
            sessions: decoded.sessions ?? [],
            focusedId: decoded.focusedId,
            browserUrl: decoded.browserUrl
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
        remoteHost: String? = nil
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
        let data = try callRaw(req)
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

    public func send(id: String, text: String) throws {
        _ = try call(["op": "send", "id": id, "text": text])
    }

    public func sendPrompt(id: String, text: String) throws -> String {
        let obj = try call(["op": "sendPrompt", "id": id, "text": text])
        return (obj["sha256"] as? String) ?? ""
    }

    public func focusAgent(id: String) throws {
        _ = try call(["op": "focusAgent", "id": id])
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

    public func transcript(id: String, maxItems: Int = 200) throws -> TranscriptResponse {
        let data = try callRaw(["op": "transcript", "id": id, "max_items": maxItems])
        struct Wrapper: Decodable {
            let kind: String
            let id: String?
            let model: String?
            let effort: String?
            let items: [TranscriptItem]?
            let error: String?
        }
        let decoded = try JSONDecoder().decode(Wrapper.self, from: data)
        if let err = decoded.error {
            throw DaemonError.serverError(err)
        }
        return TranscriptResponse(
            id: decoded.id ?? id,
            model: decoded.model ?? "",
            effort: decoded.effort ?? "",
            items: decoded.items ?? []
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
        var encoded = try JSONSerialization.data(withJSONObject: payload)
        encoded.append(0x0A)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw DaemonError.connectFailed(String(cString: strerror(errno)))
        }
        defer { close(fd) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8CString)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxLen else {
            throw DaemonError.socketPathTooLong
        }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dst in
                for i in 0..<pathBytes.count {
                    dst[i] = pathBytes[i]
                }
            }
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let rc = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                connect(fd, sa, addrLen)
            }
        }
        guard rc == 0 else {
            throw DaemonError.connectFailed(String(cString: strerror(errno)))
        }

        try encoded.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var sent = 0
            while sent < raw.count {
                let n = write(fd, base.advanced(by: sent), raw.count - sent)
                if n <= 0 {
                    throw DaemonError.ioFailed(String(cString: strerror(errno)))
                }
                sent += n
            }
        }

        var response = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = read(fd, &chunk, chunk.count)
            if n < 0 {
                throw DaemonError.ioFailed(String(cString: strerror(errno)))
            }
            if n == 0 {
                break
            }
            response.append(contentsOf: chunk[0..<n])
            if response.contains(0x0A) {
                break
            }
        }
        guard let nl = response.firstIndex(of: 0x0A) else {
            throw DaemonError.protocolError("incomplete response from lapisd")
        }
        return Data(response[..<nl])
    }
}
