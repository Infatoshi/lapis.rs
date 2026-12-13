import Foundation
import Observation

@MainActor
@Observable
public final class WorkspaceStore {
    public var sessions: [SessionInfo] = []
    public var categoryMetas: [CategoryMeta] = []
    public var closedCount: Int = 0
    public var selectedSessionId: String? {
        didSet {
            if selectedSessionId != oldValue {
                frameRevision = nil
                renderFrame = nil
                transcriptFetchTask?.cancel()
                transcriptFetchTarget = nil
                if let id = selectedSessionId {
                    if let cached = transcriptCache[id] {
                        applyCachedTranscript(cached, sessionId: id)
                    } else {
                        clearDisplayedTranscript()
                    }
                    if let idx = sessions.firstIndex(where: { $0.id == id }),
                       sessions[idx].needsMe || sessions[idx].unseen
                    {
                        sessions[idx].needsMe = false
                        sessions[idx].unseen = false
                    }
                    let cli = client
                    Task.detached(priority: .userInitiated) {
                        try? cli.focusAgent(id: id)
                    }
                    refreshSlashCommandsForSelected()
                    fetchTranscriptAsync(id: id)
                } else {
                    clearDisplayedTranscript()
                }
            }
        }
    }
    public var renderFrame: RenderFrame?
    public var sideTerminalSessionId: String?
    public var sideTerminalFrame: RenderFrame?
    public var sideTerminalOpen: Bool = false
    public var previewFrames: [String: RenderFrame] = [:]

    public var transcriptItems: [TranscriptItem] = []
    public var parsedTranscript: ParsedThreadTranscript = ParsedThreadTranscript(rows: [], trailingActiveSteps: [])
    public var totalTranscriptItems: Int = 0
    public var runningTasks: [RunningTaskInfo] = []
    public var terminalError: String = ""
    public var liveThought: String = ""
    public var workStartedAtMs: UInt64 = 0
    public var activeStepCount: UInt32 = 0
    public var queueMode: String = "queue"
    public var pendingQueuedPrompts: [String: [String]] = [:]
    public var scrollToBottomToken: Int = 0

    public var hasEarlierTranscriptItems: Bool {
        totalTranscriptItems > transcriptItems.count
    }

    public var browserURL: String?
    public var daemonPid: UInt32 = 0
    public var lastError: String?

    public var config: LapisConfig = .default
    public var conversations: [ConversationSummary] = []
    public var hotFolders: [String] = []
    public var toolStatuses: [ToolStatusInfo] = []
    public var harnessCatalog: [HarnessCatalogEntry] = []
    public var sshHosts: [String] = []
    public var slashCommands: [SlashCommandInfo] = []
    public var usageSummary: UsageSummary?
    public var searchHits: [SearchHit] = []
    public var promptHistory: [String: [String]] = [:]
    public var dismissedTerminalErrors: Set<String> = []

    // Multi-select in sidebar for batch category moves
    public var selectedAgentIds: Set<String> = []

    struct CachedTranscriptState {
        let response: TranscriptResponse
        let parsed: ParsedThreadTranscript
        let isWorking: Bool
    }

    struct OptimisticPrompt {
        let item: TranscriptItem
        let normalizedText: String
        let sentAt: Date
        let baselinePromptCount: Int
    }

    static let defaultTranscriptLimit = 150

    let client: DaemonClient
    var frameRevision: UInt64?
    var sideFrameRevision: UInt64?
    var pollTask: Task<Void, Never>?
    var transcriptCache: [String: CachedTranscriptState] = [:]
    var transcriptPageLimit: [String: Int] = [:]
    var pendingOptimisticPrompts: [String: [OptimisticPrompt]] = [:]
    var transcriptFetchTask: Task<Void, Never>?
    var transcriptFetchTarget: (id: String, limit: Int)? = nil
    var refreshInFlight: Bool = false
    var captureInFlight: Bool = false
    var prewarmStarted: Bool = false

    static func isWorkingStatus(_ status: String) -> Bool {
        switch status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "working", "running", "busy", "thinking", "streaming":
            return true
        default:
            return false
        }
    }

    nonisolated public static func normalizePromptText(_ text: String) -> String {
        text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    public init(client: DaemonClient = DaemonClient()) {
        self.client = client
    }

    func clearDisplayedTranscript() {
        transcriptItems = []
        parsedTranscript = ParsedThreadTranscript(rows: [], trailingActiveSteps: [])
        totalTranscriptItems = 0
        runningTasks = []
        terminalError = ""
        liveThought = ""
        workStartedAtMs = 0
        activeStepCount = 0
    }

    public var selectedSession: SessionInfo? {
        sessions.first { $0.id == selectedSessionId }
    }

    public var activeCategoryName: String? {
        selectedSession?.category ?? categories.first
    }

    public var categories: [String] {
        var seen = Set<String>()
        var ordered: [String] = []
        for meta in categoryMetas {
            if seen.insert(meta.name).inserted {
                ordered.append(meta.name)
            }
        }
        for s in sessions {
            if seen.insert(s.category).inserted {
                ordered.append(s.category)
            }
        }
        return ordered
    }

    public func categoryColorHex(for category: String) -> String {
        if let custom = config.categoryColors[category], !custom.isEmpty {
            return custom
        }
        if let meta = categoryMetas.first(where: { $0.name == category }), !meta.color.isEmpty {
            return meta.color
        }
        if let s = sessions.first(where: { $0.category == category && !$0.categoryColor.isEmpty }) {
            return s.categoryColor
        }
        let cycle = ["#6fa6ff", "#71cf8a", "#b69cff", "#e6c36a", "#56d0e0", "#f29ac6", "#f2777e", "#9ba5b2"]
        let idx = categories.firstIndex(of: category) ?? 0
        return cycle[idx % cycle.count]
    }

    public func sessions(in category: String) -> [SessionInfo] {
        sessions.filter { $0.category == category && $0.id != sideTerminalSessionId }
    }

    /// Disambiguates duplicate folder-based titles in the same category (`~`, `~ · 2`, `~ · 3`).
    public func displayTitle(for session: SessionInfo) -> String {
        let base = baseDisplayTitle(for: session)
        let peers = sessions(in: session.category)
        let matching = peers.filter { baseDisplayTitle(for: $0) == base }
        guard matching.count > 1, let idx = matching.firstIndex(where: { $0.id == session.id }) else {
            return base
        }
        return idx == 0 ? base : "\(base) · \(idx + 1)"
    }

    private func baseDisplayTitle(for session: SessionInfo) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let homeLeaf = (home as NSString).lastPathComponent
        let trimmed = session.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == homeLeaf && (session.cwd == home || session.cwd == "\(home)/" || session.cwd == "~") {
            return "~"
        }
        if trimmed.isEmpty {
            if session.cwd == home { return "~" }
            return (session.cwd as NSString).lastPathComponent
        }
        return trimmed
    }

    #if os(macOS)
    public func bootstrap(daemonBinary: String, gatewayAddr: String? = "127.0.0.1:7350") {
        do {
            try client.ensureDaemonRunning(daemonBinary: daemonBinary, gatewayAddr: gatewayAddr)
            let pong = try client.ping()
            daemonPid = pong.pid
            if let cfg = try? client.getConfig() {
                config = cfg
            }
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
            refreshCatalogInBackground()
            prewarmTranscriptsInBackground()
            startPolling()
        } catch {
            lastError = error.localizedDescription
        }
    }
    #endif

    public func refresh() throws {
        let snap = try client.listSnapshot()
        sessions = snap.sessions
        categoryMetas = snap.categories
        closedCount = snap.closedCount
        if let url = snap.browserUrl, !url.isEmpty {
            browserURL = url
        }
        if let sel = selectedSessionId, !sessions.contains(where: { $0.id == sel }) {
            selectedSessionId = sessions.first(where: { $0.id != sideTerminalSessionId })?.id
        }
        lastError = nil
    }

    public func saveConfig(_ next: LapisConfig) {
        config = next
        let cli = client
        Task.detached(priority: .userInitiated) { [weak self] in
            if let saved = try? cli.updateConfig(next) {
                await MainActor.run { [weak self] in
                    self?.config = saved
                }
            }
        }
    }
}
