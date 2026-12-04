import Foundation

public struct OfferInfo: Codable, Equatable, Sendable {
    public let key: String
    public let text: String
    public let author: String
    public let seen: Bool

    public init(key: String, text: String, author: String, seen: Bool) {
        self.key = key
        self.text = text
        self.author = author
        self.seen = seen
    }
}

public struct SessionInfo: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let category: String
    public let categoryColor: String
    public let harness: String
    public let program: String
    public let cwd: String
    public let cols: UInt16
    public let rows: UInt16
    public let alive: Bool
    public let pid: UInt32
    public let model: String
    public let effort: String
    public let viewMode: String
    public let status: String
    public let needsMe: Bool
    public let unseen: Bool
    public let judgeReason: String
    public let conversationPath: String
    public let remoteHost: String
    public let contextTokens: UInt64
    public let contextWindow: UInt64
    public let mirrored: Bool
    public let offer: OfferInfo?

    public init(
        id: String,
        title: String,
        category: String = "general",
        categoryColor: String = "#E59B4B",
        harness: String = "shell",
        program: String,
        cwd: String,
        cols: UInt16,
        rows: UInt16,
        alive: Bool,
        pid: UInt32,
        model: String = "",
        effort: String = "",
        viewMode: String = "terminal",
        status: String = "idle",
        needsMe: Bool = false,
        unseen: Bool = false,
        judgeReason: String = "",
        conversationPath: String = "",
        remoteHost: String = "",
        contextTokens: UInt64 = 0,
        contextWindow: UInt64 = 0,
        mirrored: Bool = false,
        offer: OfferInfo? = nil
    ) {
        self.id = id
        self.title = title
        self.category = category
        self.categoryColor = categoryColor
        self.harness = harness
        self.program = program
        self.cwd = cwd
        self.cols = cols
        self.rows = rows
        self.alive = alive
        self.pid = pid
        self.model = model
        self.effort = effort
        self.viewMode = viewMode
        self.status = status
        self.needsMe = needsMe
        self.unseen = unseen
        self.judgeReason = judgeReason
        self.conversationPath = conversationPath
        self.remoteHost = remoteHost
        self.contextTokens = contextTokens
        self.contextWindow = contextWindow
        self.mirrored = mirrored
        self.offer = offer
    }
}

public enum TranscriptKind: String, Codable, Sendable {
    case prompt
    case thinking
    case tool
    case reply
    case media
    case error
}

public struct TranscriptItem: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: TranscriptKind
    public let title: String
    public let text: String
    public let mediaPath: String?
    public let timestamp: String?

    public init(
        id: String,
        kind: TranscriptKind,
        title: String,
        text: String,
        mediaPath: String? = nil,
        timestamp: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.text = text
        self.mediaPath = mediaPath
        self.timestamp = timestamp
    }
}

public struct TranscriptResponse: Sendable, Equatable {
    public let id: String
    public let model: String
    public let effort: String
    public let items: [TranscriptItem]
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

    public var rgbComponents: (Double, Double, Double) {
        switch self {
        case .low: return (0.612, 0.639, 0.686)
        case .medium: return (0.220, 0.741, 0.973)
        case .high: return (0.918, 0.702, 0.031)
        case .xhigh: return (0.976, 0.451, 0.086)
        case .max: return (0.659, 0.333, 0.969)
        }
    }

    public static func from(_ raw: String) -> EffortTone? {
        EffortTone(rawValue: raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }
}

public struct SessionsSnapshot: Sendable, Equatable {
    public let sessions: [SessionInfo]
    public let focusedId: String?
    public let browserUrl: String?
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
    public let cursorShape: UInt8
    public let bracketedPaste: Bool
    public let appCursorKeys: Bool
    public let scrollTotal: UInt64
    public let scrollOffset: UInt64
    public let scrollLen: UInt64
    public let defaultFg: UInt32
    public let defaultBg: UInt32
    public let lines: [[StyledRun]]

    public init(
        cols: UInt16,
        rows: UInt16,
        cursorCol: UInt16,
        cursorRow: UInt16,
        cursorVisible: Bool,
        cursorShape: UInt8 = 0,
        bracketedPaste: Bool = false,
        appCursorKeys: Bool = false,
        scrollTotal: UInt64 = 0,
        scrollOffset: UInt64 = 0,
        scrollLen: UInt64 = 0,
        defaultFg: UInt32,
        defaultBg: UInt32,
        lines: [[StyledRun]]
    ) {
        self.cols = cols
        self.rows = rows
        self.cursorCol = cursorCol
        self.cursorRow = cursorRow
        self.cursorVisible = cursorVisible
        self.cursorShape = cursorShape
        self.bracketedPaste = bracketedPaste
        self.appCursorKeys = appCursorKeys
        self.scrollTotal = scrollTotal
        self.scrollOffset = scrollOffset
        self.scrollLen = scrollLen
        self.defaultFg = defaultFg
        self.defaultBg = defaultBg
        self.lines = lines
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cols = try c.decode(UInt16.self, forKey: .cols)
        rows = try c.decode(UInt16.self, forKey: .rows)
        cursorCol = try c.decode(UInt16.self, forKey: .cursorCol)
        cursorRow = try c.decode(UInt16.self, forKey: .cursorRow)
        cursorVisible = try c.decode(Bool.self, forKey: .cursorVisible)
        cursorShape = try c.decodeIfPresent(UInt8.self, forKey: .cursorShape) ?? 0
        bracketedPaste = try c.decodeIfPresent(Bool.self, forKey: .bracketedPaste) ?? false
        appCursorKeys = try c.decodeIfPresent(Bool.self, forKey: .appCursorKeys) ?? false
        scrollTotal = try c.decodeIfPresent(UInt64.self, forKey: .scrollTotal) ?? 0
        scrollOffset = try c.decodeIfPresent(UInt64.self, forKey: .scrollOffset) ?? 0
        scrollLen = try c.decodeIfPresent(UInt64.self, forKey: .scrollLen) ?? 0
        defaultFg = try c.decode(UInt32.self, forKey: .defaultFg)
        defaultBg = try c.decode(UInt32.self, forKey: .defaultBg)
        lines = try c.decode([[StyledRun]].self, forKey: .lines)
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
