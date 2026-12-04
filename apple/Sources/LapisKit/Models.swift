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

public struct StyledRun: Codable, Sendable, Equatable {
    public let text: String
    public let fg: UInt32
    public let bg: UInt32
    public let flags: UInt8

    public init(text: String, fg: UInt32, bg: UInt32, flags: UInt8) {
        self.text = text
        self.fg = fg
        self.bg = bg
        self.flags = flags
    }

    public var isBold: Bool { (flags & 1) != 0 }
    public var isItalic: Bool { (flags & 2) != 0 }
    public var isUnderline: Bool { (flags & 4) != 0 }
    public var isFaint: Bool { (flags & 16) != 0 }
}

public struct RenderFrame: Codable, Sendable, Equatable {
    public let cols: UInt16
    public let rows: UInt16
    public let cursorCol: UInt16
    public let cursorRow: UInt16
    public let cursorVisible: Bool
    public let defaultFg: UInt32
    public let defaultBg: UInt32
    public let lines: [[StyledRun]]

    public init(
        cols: UInt16,
        rows: UInt16,
        cursorCol: UInt16,
        cursorRow: UInt16,
        cursorVisible: Bool,
        defaultFg: UInt32,
        defaultBg: UInt32,
        lines: [[StyledRun]]
    ) {
        self.cols = cols
        self.rows = rows
        self.cursorCol = cursorCol
        self.cursorRow = cursorRow
        self.cursorVisible = cursorVisible
        self.defaultFg = defaultFg
        self.defaultBg = defaultBg
        self.lines = lines
    }
}

public struct RenderedResponse: Sendable, Equatable {
    public let id: String
    public let revision: UInt64
    public let unchanged: Bool
    public let alive: Bool
    public let frame: RenderFrame?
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
