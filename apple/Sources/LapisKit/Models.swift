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

public struct AttentionRequestInfo: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let summary: String
    public let command: String
    public let cwd: String
    public let reason: String
    public let options: [String]

    public init(
        id: String,
        summary: String,
        command: String = "",
        cwd: String = "",
        reason: String = "",
        options: [String] = []
    ) {
        self.id = id
        self.summary = summary
        self.command = command
        self.cwd = cwd
        self.reason = reason
        self.options = options
    }
}

public struct CategoryMeta: Codable, Identifiable, Equatable, Sendable {
    public var id: String { name }
    public let name: String
    public let color: String

    public init(name: String, color: String) {
        self.name = name
        self.color = color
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
    public var model: String
    public var effort: String
    public var viewMode: String
    public var status: String
    public var needsMe: Bool
    public var unseen: Bool
    public let judgeReason: String
    public let conversationPath: String
    public let remoteHost: String
    public let contextTokens: UInt64
    public let contextWindow: UInt64
    public let mirrored: Bool
    public var offer: OfferInfo?
    public let attentionRequests: [AttentionRequestInfo]
    public let turnStartedAtMs: UInt64
    public let queueMode: String

    public init(
        id: String,
        title: String,
        category: String = "general",
        categoryColor: String = "#6fa6ff",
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
        offer: OfferInfo? = nil,
        attentionRequests: [AttentionRequestInfo] = [],
        turnStartedAtMs: UInt64 = 0,
        queueMode: String = "queue"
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
        self.attentionRequests = attentionRequests
        self.turnStartedAtMs = turnStartedAtMs
        self.queueMode = queueMode
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? "general"
        categoryColor = try c.decodeIfPresent(String.self, forKey: .categoryColor) ?? "#6fa6ff"
        harness = try c.decodeIfPresent(String.self, forKey: .harness) ?? "shell"
        program = try c.decodeIfPresent(String.self, forKey: .program) ?? ""
        cwd = try c.decodeIfPresent(String.self, forKey: .cwd) ?? ""
        cols = try c.decodeIfPresent(UInt16.self, forKey: .cols) ?? 100
        rows = try c.decodeIfPresent(UInt16.self, forKey: .rows) ?? 32
        alive = try c.decodeIfPresent(Bool.self, forKey: .alive) ?? true
        pid = try c.decodeIfPresent(UInt32.self, forKey: .pid) ?? 0
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        effort = try c.decodeIfPresent(String.self, forKey: .effort) ?? ""
        viewMode = try c.decodeIfPresent(String.self, forKey: .viewMode) ?? "thread"
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "idle"
        needsMe = try c.decodeIfPresent(Bool.self, forKey: .needsMe) ?? false
        unseen = try c.decodeIfPresent(Bool.self, forKey: .unseen) ?? false
        judgeReason = try c.decodeIfPresent(String.self, forKey: .judgeReason) ?? ""
        conversationPath = try c.decodeIfPresent(String.self, forKey: .conversationPath) ?? ""
        remoteHost = try c.decodeIfPresent(String.self, forKey: .remoteHost) ?? ""
        contextTokens = try c.decodeIfPresent(UInt64.self, forKey: .contextTokens) ?? 0
        contextWindow = try c.decodeIfPresent(UInt64.self, forKey: .contextWindow) ?? 0
        mirrored = try c.decodeIfPresent(Bool.self, forKey: .mirrored) ?? false
        offer = try c.decodeIfPresent(OfferInfo.self, forKey: .offer)
        attentionRequests = try c.decodeIfPresent([AttentionRequestInfo].self, forKey: .attentionRequests) ?? []
        turnStartedAtMs = try c.decodeIfPresent(UInt64.self, forKey: .turnStartedAtMs) ?? 0
        queueMode = try c.decodeIfPresent(String.self, forKey: .queueMode) ?? "queue"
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
    public let durationMs: UInt64
    public let addedLines: UInt32
    public let removedLines: UInt32
    public let isPeer: Bool
    public let peerFrom: String
    public let steered: Bool
    public let toolName: String
    public let diffPreview: String
    public let status: String

    public init(
        id: String,
        kind: TranscriptKind,
        title: String,
        text: String,
        mediaPath: String? = nil,
        timestamp: String? = nil,
        durationMs: UInt64 = 0,
        addedLines: UInt32 = 0,
        removedLines: UInt32 = 0,
        isPeer: Bool = false,
        peerFrom: String = "",
        steered: Bool = false,
        toolName: String = "",
        diffPreview: String = "",
        status: String = "done"
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.text = text
        self.mediaPath = mediaPath
        self.timestamp = timestamp
        self.durationMs = durationMs
        self.addedLines = addedLines
        self.removedLines = removedLines
        self.isPeer = isPeer
        self.peerFrom = peerFrom
        self.steered = steered
        self.toolName = toolName
        self.diffPreview = diffPreview
        self.status = status
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decode(TranscriptKind.self, forKey: .kind)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        mediaPath = try c.decodeIfPresent(String.self, forKey: .mediaPath)
        timestamp = try c.decodeIfPresent(String.self, forKey: .timestamp)
        durationMs = try c.decodeIfPresent(UInt64.self, forKey: .durationMs) ?? 0
        addedLines = try c.decodeIfPresent(UInt32.self, forKey: .addedLines) ?? 0
        removedLines = try c.decodeIfPresent(UInt32.self, forKey: .removedLines) ?? 0
        isPeer = try c.decodeIfPresent(Bool.self, forKey: .isPeer) ?? false
        peerFrom = try c.decodeIfPresent(String.self, forKey: .peerFrom) ?? ""
        steered = try c.decodeIfPresent(Bool.self, forKey: .steered) ?? false
        toolName = try c.decodeIfPresent(String.self, forKey: .toolName) ?? ""
        diffPreview = try c.decodeIfPresent(String.self, forKey: .diffPreview) ?? ""
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "done"
    }
}

public struct RunningTaskInfo: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: String // "subagent" | "monitor" | "background"
    public let title: String
    public let subtitle: String
    public let model: String
    public let startedAtMs: UInt64
    public let stepCount: UInt32
    public let status: String

    public init(
        id: String,
        kind: String,
        title: String,
        subtitle: String = "",
        model: String = "",
        startedAtMs: UInt64 = 0,
        stepCount: UInt32 = 0,
        status: String = "running"
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.model = model
        self.startedAtMs = startedAtMs
        self.stepCount = stepCount
        self.status = status
    }
}

public struct TranscriptResponse: Sendable, Equatable {
    public let id: String
    public let model: String
    public let effort: String
    public let items: [TranscriptItem]
    public let totalItems: Int
    public let runningTasks: [RunningTaskInfo]
    public let terminalError: String
    public let liveThought: String
    public let workStartedAtMs: UInt64
    public let activeStepCount: UInt32
    public let queueMode: String

    public init(
        id: String,
        model: String,
        effort: String,
        items: [TranscriptItem],
        totalItems: Int? = nil,
        runningTasks: [RunningTaskInfo] = [],
        terminalError: String = "",
        liveThought: String = "",
        workStartedAtMs: UInt64 = 0,
        activeStepCount: UInt32 = 0,
        queueMode: String = "queue"
    ) {
        self.id = id
        self.model = model
        self.effort = effort
        self.items = items
        self.totalItems = max(items.count, totalItems ?? items.count)
        self.runningTasks = runningTasks
        self.terminalError = terminalError
        self.liveThought = liveThought
        self.workStartedAtMs = workStartedAtMs
        self.activeStepCount = activeStepCount
        self.queueMode = queueMode
    }
}

public struct ConversationSummary: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let harness: String
    public let title: String
    public let cwd: String
    public let path: String
    public let updatedAtMs: UInt64
    public let model: String
}

public struct ToolStatusInfo: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let state: String
    public let command: String
    public let detail: String
    public let checkedAtMs: UInt64
}

public struct HarnessModelEntry: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let efforts: [String]
    public let defaultEffort: String
}

public struct HarnessCatalogEntry: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let installed: Bool
    public let models: [HarnessModelEntry]
    public let modes: [String]
}

public struct SlashCommandInfo: Codable, Identifiable, Equatable, Sendable {
    public var id: String { "\(source):\(name)" }
    public let name: String
    public let description: String
    public let source: String
    public let opensTerminal: Bool
}

public struct DailyUsagePoint: Codable, Identifiable, Equatable, Sendable {
    public var id: String { date }
    public let date: String
    public let tokens: UInt64
}

public struct ModelUsageRow: Codable, Identifiable, Equatable, Sendable {
    public var id: String { model }
    public let model: String
    public let tokens: UInt64
}

public struct ProviderUsageInfo: Codable, Identifiable, Equatable, Sendable {
    public var id: String { provider }
    public let provider: String
    public let todayTokens: UInt64
    public let monthTokens: UInt64
    public let sessionsCount: UInt32
    public let topModels: [ModelUsageRow]
}

public struct UsageSummary: Codable, Equatable, Sendable {
    public let todayTokens: UInt64
    public let monthTokens: UInt64
    public let daily: [DailyUsagePoint]
    public let providers: [ProviderUsageInfo]
    public let updatedAtMs: UInt64
}

public struct SearchHit: Codable, Identifiable, Equatable, Sendable {
    public var id: String { "\(sessionId):\(matchSource):\(snippet.prefix(24))" }
    public let sessionId: String
    public let title: String
    public let category: String
    public let harness: String
    public let cwd: String
    public let snippet: String
    public let matchSource: String
}

public struct LapisConfig: Codable, Equatable, Sendable {
    public var windowTheme: String
    public var visualTheme: String
    public var darkVisualTheme: String
    public var lightVisualTheme: String
    public var appearance: String
    public var density: String
    public var sidebarVisible: Bool
    public var sidebarWidth: UInt16
    public var previewsVisible: Bool
    public var readingFont: String
    public var codeFont: String
    public var readingSize: UInt16
    public var readingWidth: UInt16
    public var visualAll: Bool
    public var terminalFontFamily: String
    public var terminalFontSize: UInt16
    public var scrollToBottomOnTyping: Bool
    public var editor: String
    public var alertSound: Bool
    public var finishSound: Bool
    public var notify: Bool
    public var keepAwake: Bool
    public var guessNextPrompt: Bool
    public var defaultHarness: String
    public var defaultMode: String
    public var defaultFolder: String
    public var overdueHours: UInt16
    public var configPath: String
    public var categoryColors: [String: String]

    public static let `default` = LapisConfig(
        windowTheme: "amber",
        visualTheme: "claude",
        darkVisualTheme: "claude",
        lightVisualTheme: "claude-light",
        appearance: "dark",
        density: "comfortable",
        sidebarVisible: true,
        sidebarWidth: 268,
        previewsVisible: false,
        readingFont: "system",
        codeFont: "system",
        readingSize: 15,
        readingWidth: 74,
        visualAll: true,
        terminalFontFamily: "SF Mono",
        terminalFontSize: 14,
        scrollToBottomOnTyping: true,
        editor: "Visual Studio Code",
        alertSound: false,
        finishSound: false,
        notify: false,
        keepAwake: true,
        guessNextPrompt: true,
        defaultHarness: "agy",
        defaultMode: "full",
        defaultFolder: "",
        overdueHours: 12,
        configPath: "",
        categoryColors: [:]
    )

    public init(
        windowTheme: String,
        visualTheme: String,
        darkVisualTheme: String,
        lightVisualTheme: String,
        appearance: String,
        density: String,
        sidebarVisible: Bool,
        sidebarWidth: UInt16,
        previewsVisible: Bool,
        readingFont: String,
        codeFont: String,
        readingSize: UInt16,
        readingWidth: UInt16,
        visualAll: Bool,
        terminalFontFamily: String,
        terminalFontSize: UInt16,
        scrollToBottomOnTyping: Bool,
        editor: String,
        alertSound: Bool,
        finishSound: Bool,
        notify: Bool,
        keepAwake: Bool,
        guessNextPrompt: Bool,
        defaultHarness: String,
        defaultMode: String,
        defaultFolder: String,
        overdueHours: UInt16,
        configPath: String,
        categoryColors: [String: String]
    ) {
        self.windowTheme = windowTheme
        self.visualTheme = visualTheme
        self.darkVisualTheme = darkVisualTheme
        self.lightVisualTheme = lightVisualTheme
        self.appearance = appearance
        self.density = density
        self.sidebarVisible = sidebarVisible
        self.sidebarWidth = sidebarWidth
        self.previewsVisible = previewsVisible
        self.readingFont = readingFont
        self.codeFont = codeFont
        self.readingSize = readingSize
        self.readingWidth = readingWidth
        self.visualAll = visualAll
        self.terminalFontFamily = terminalFontFamily
        self.terminalFontSize = terminalFontSize
        self.scrollToBottomOnTyping = scrollToBottomOnTyping
        self.editor = editor
        self.alertSound = alertSound
        self.finishSound = finishSound
        self.notify = notify
        self.keepAwake = keepAwake
        self.guessNextPrompt = guessNextPrompt
        self.defaultHarness = defaultHarness
        self.defaultMode = defaultMode
        self.defaultFolder = defaultFolder
        self.overdueHours = overdueHours
        self.configPath = configPath
        self.categoryColors = categoryColors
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

    public var moonshotDarkHex: String {
        switch self {
        case .low: return "#8e98aa"
        case .medium: return "#74b0e0"
        case .high: return "#e5b063"
        case .xhigh: return "#e8865e"
        case .max: return "#cf8aeb"
        }
    }

    public var moonshotLightHex: String {
        switch self {
        case .low: return "#5c6678"
        case .medium: return "#256399"
        case .high: return "#9c6312"
        case .xhigh: return "#b54720"
        case .max: return "#7e34a8"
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

    public static func from(_ effort: String) -> EffortTone? {
        switch effort.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "low", "minimal": return .low
        case "medium": return .medium
        case "high": return .high
        case "xhigh", "extra_high", "extra high": return .xhigh
        case "max": return .max
        default: return nil
        }
    }
}

public struct SessionsSnapshot: Sendable, Equatable {
    public let sessions: [SessionInfo]
    public let categories: [CategoryMeta]
    public let focusedId: String?
    public let browserUrl: String?
    public let closedCount: Int

    public init(
        sessions: [SessionInfo],
        categories: [CategoryMeta] = [],
        focusedId: String? = nil,
        browserUrl: String? = nil,
        closedCount: Int = 0
    ) {
        self.sessions = sessions
        self.categories = categories
        self.focusedId = focusedId
        self.browserUrl = browserUrl
        self.closedCount = closedCount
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
    case connectFailed(String)
    case ioFailed(String)
    case protocolError(String)
    case serverError(String)

    public var errorDescription: String? {
        switch self {
        case .connectFailed(let s), .ioFailed(let s), .protocolError(let s), .serverError(let s):
            return s
        }
    }
}
