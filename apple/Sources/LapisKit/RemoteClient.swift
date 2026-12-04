import Foundation

/// Cross-platform (macOS + iOS) HTTP+JSON client for `lapisd --gateway`.
public struct RemoteGatewayClient: Sendable {
    public let baseURL: URL
    public let token: String?

    public init(baseURL: URL, token: String? = nil) {
        self.baseURL = baseURL
        self.token = token
    }

    public func fetchSessions() async throws -> [SessionInfo] {
        let data = try await request(path: "/api/sessions", method: "GET")
        struct Wrapper: Decodable {
            let sessions: [SessionInfo]?
        }
        return try JSONDecoder().decode(Wrapper.self, from: data).sessions ?? []
    }

    public func fetchTranscript(id: String) async throws -> [TranscriptItem] {
        let data = try await request(path: "/api/transcript/\(id)", method: "GET")
        struct Wrapper: Decodable {
            let items: [TranscriptItem]?
        }
        return try JSONDecoder().decode(Wrapper.self, from: data).items ?? []
    }

    public func sendPrompt(id: String, text: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["text": text])
        _ = try await request(path: "/api/send/\(id)", method: "POST", body: body)
    }

    private func request(path: String, method: String, body: Data? = nil) async throws -> Data {
        guard let url = URL(string: path, relativeTo: baseURL) else {
            throw DaemonError.protocolError("invalid gateway path \(path)")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        if let token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw DaemonError.serverError("HTTP \(http.statusCode)")
        }
        return data
    }
}
