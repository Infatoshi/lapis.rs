import Foundation

public struct SessionInfo: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let program: String
    public let cwd: String
    public let cols: UInt16
    public let rows: UInt16
    public let alive: Bool
    public let pid: UInt32
    public let model: String
    public let effort: String

    public init(
        id: String,
        title: String,
        program: String,
        cwd: String,
        cols: UInt16,
        rows: UInt16,
        alive: Bool,
        pid: UInt32,
        model: String = "",
        effort: String = ""
    ) {
        self.id = id
        self.title = title
        self.program = program
        self.cwd = cwd
        self.cols = cols
        self.rows = rows
        self.alive = alive
        self.pid = pid
        self.model = model
        self.effort = effort
    }
}

public enum EffortTone: String, CaseIterable, Sendable {
    case low
    case medium
    case high
    case xhigh
    case max

    /// Hex RGB for the shared Mac + iOS thinking-depth aura palette.
    public var hexRGB: String {
        switch self {
        case .low: return "#9CA3AF"
        case .medium: return "#38BDF8"
        case .high: return "#EAB308"
        case .xhigh: return "#F97316"
        case .max: return "#A855F7"
        }
    }

    public static func from(_ raw: String) -> EffortTone? {
        EffortTone(rawValue: raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }
}

public struct DaemonPong: Sendable, Equatable {
    public let version: UInt32
    public let pid: UInt32
    public let sessions: Int
}

public struct CapturedScreen: Sendable, Equatable {
    public let id: String
    public let text: String
    public let alive: Bool
}

public enum DaemonError: Error, LocalizedError, Sendable {
    case socketPathTooLong
    case connectFailed(String)
    case ioFailed(String)
    case protocolError(String)
    case serverError(String)

    public var errorDescription: String? {
        switch self {
        case .socketPathTooLong: return "Unix socket path exceeds sun_path limit"
        case .connectFailed(let msg): return "Failed to connect to lapisd: \(msg)"
        case .ioFailed(let msg): return "Socket I/O error: \(msg)"
        case .protocolError(let msg): return "Protocol error: \(msg)"
        case .serverError(let msg): return "Daemon error: \(msg)"
        }
    }
}
