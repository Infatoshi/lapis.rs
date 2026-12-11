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
                        transcriptItems = []
                        parsedTranscript = ParsedThreadTranscript(rows: [], trailingActiveSteps: [])
                        totalTranscriptItems = 0
                        runningTasks = []
                        terminalError = ""
                        liveThought = ""
                        workStartedAtMs = 0
                        activeStepCount = 0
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
                    transcriptItems = []
                    parsedTranscript = ParsedThreadTranscript(rows: [], trailingActiveSteps: [])
                    totalTranscriptItems = 0
                    runningTasks = []
                    terminalError = ""
                    liveThought = ""
                    workStartedAtMs = 0
                    activeStepCount = 0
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

    private struct CachedTranscriptState {
        let response: TranscriptResponse
        let parsed: ParsedThreadTranscript
        let isWorking: Bool
    }

    private struct OptimisticPrompt {
        let item: TranscriptItem
        let normalizedText: String
        let sentAt: Date
        let baselinePromptCount: Int
    }

    private static let defaultTranscriptLimit = 500

    private let client: DaemonClient
    private var frameRevision: UInt64?
    private var sideFrameRevision: UInt64?
    private var pollTask: Task<Void, Never>?
    private var transcriptCache: [String: CachedTranscriptState] = [:]
    private var transcriptPageLimit: [String: Int] = [:]
    private var pendingOptimisticPrompts: [String: [OptimisticPrompt]] = [:]
    private var transcriptFetchTask: Task<Void, Never>?
    private var transcriptFetchTarget: (id: String, limit: Int)? = nil
    private var refreshInFlight: Bool = false
    private var captureInFlight: Bool = false
    private var prewarmStarted: Bool = false

    private static func isWorkingStatus(_ status: String) -> Bool {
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

    public func loadEarlierTranscriptItems(loadAll: Bool = false) {
        guard let id = selectedSessionId else { return }
        if loadAll {
            transcriptPageLimit[id] = 0
        } else {
            let current = transcriptPageLimit[id] ?? Self.defaultTranscriptLimit
            if current > 0 {
                transcriptPageLimit[id] = current + 1200
            }
        }
        fetchTranscriptAsync(id: id)
    }

    public init(client: DaemonClient = DaemonClient()) {
        self.client = client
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

    public func refreshCatalogInBackground() {
        let cli = client
        Task.detached(priority: .utility) {
            let cat = try? cli.listHarnessModels()
            let convs = try? cli.listConversations(query: nil, limit: 80)
            await MainActor.run { [weak self] in
                guard let self else { return }
                if let cat {
                    self.harnessCatalog = cat.harnesses
                    self.sshHosts = cat.sshHosts
                }
                if let convs {
                    self.conversations = convs.items
                    self.hotFolders = convs.hotFolders
                }
            }
        }
    }

    public func refreshSlashCommandsForSelected() {
        guard let session = selectedSession else {
            slashCommands = []
            return
        }
        let harness = session.harness
        let cwd = session.cwd
        let cli = client
        Task.detached(priority: .utility) {
            let cmds = (try? cli.listSlashCommands(harness: harness, cwd: cwd)) ?? []
            await MainActor.run { [weak self] in
                self?.slashCommands = cmds
            }
        }
    }

    public func refreshConversations(query: String = "") {
        let cli = client
        Task.detached(priority: .userInitiated) {
            if let res = try? cli.listConversations(query: query.isEmpty ? nil : query, limit: 80) {
                await MainActor.run { [weak self] in
                    self?.conversations = res.items
                    self?.hotFolders = res.hotFolders
                }
            }
        }
    }

    public func resumeConversation(_ conv: ConversationSummary, category: String? = nil) {
        do {
            let session = try client.resumeConversation(
                harness: conv.harness,
                conversationId: conv.id,
                conversationPath: conv.path,
                cwd: conv.cwd,
                title: conv.title,
                category: category ?? activeCategoryName
            )
            try refresh()
            selectedSessionId = session.id
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func probeTools(force: Bool = false) {
        let cli = client
        Task.detached(priority: .userInitiated) {
            if let tools = try? cli.probeTools(force: force) {
                await MainActor.run { [weak self] in
                    self?.toolStatuses = tools
                }
            }
        }
    }

    public func refreshUsage() {
        let cli = client
        Task.detached(priority: .userInitiated) {
            if let summary = try? cli.getUsage() {
                await MainActor.run { [weak self] in
                    self?.usageSummary = summary
                }
            }
        }
    }

    public func searchAllSessions(query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            searchHits = sessions.filter { $0.id != sideTerminalSessionId }.map { s in
                SearchHit(
                    sessionId: s.id,
                    title: displayTitle(for: s),
                    category: s.category,
                    harness: s.harness,
                    cwd: s.cwd,
                    snippet: s.judgeReason.isEmpty ? s.model : s.judgeReason,
                    matchSource: "meta"
                )
            }
            return
        }
        let cli = client
        Task.detached(priority: .userInitiated) {
            let hits = (try? cli.searchSessions(query: trimmed)) ?? []
            await MainActor.run { [weak self] in
                self?.searchHits = hits
            }
        }
    }

    public func playChime(kind: String = "finished") {
        try? client.playChime(kind: kind)
    }

    // MARK: - Category & Session Mutations

    public func createCategory(name: String, color: String? = nil) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try client.createCategory(name: trimmed, color: color)
            try refresh()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func renameCategory(oldName: String, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != oldName else { return }
        do {
            try client.renameCategory(oldName: oldName, newName: trimmed)
            try refresh()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func setCategoryColor(name: String, color: String) {
        do {
            try client.setCategoryColor(name: name, color: color)
            var nextCfg = config
            nextCfg.categoryColors[name] = color
            saveConfig(nextCfg)
            try refresh()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func removeCategory(name: String) {
        do {
            try client.removeCategory(name: name)
            try refresh()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func reorderCategory(name: String, to index: Int) {
        do {
            try client.reorderCategory(name: name, index: index)
            try refresh()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func renameSession(id: String, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try client.renameSession(id: id, title: trimmed)
            try refresh()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func moveSession(id: String, toCategory category: String, index: Int? = nil) {
        do {
            try client.moveSession(id: id, category: category, index: index)
            try refresh()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func restartSession(id: String) {
        do {
            let restarted = try client.restartSession(id: id)
            try refresh()
            selectedSessionId = restarted.id
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func reopenClosedSession() {
        do {
            let reopened = try client.reopenClosed()
            try refresh()
            selectedSessionId = reopened.id
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func switchHarness(id: String, harness: String, model: String? = nil, effort: String? = nil, carryContext: Bool = true) {
        do {
            let created = try client.switchHarness(id: id, harness: harness, model: model, effort: effort, carryContext: carryContext)
            try refresh()
            selectedSessionId = created.id
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func toggleSideTerminal(remoteHost: String? = nil) {
        if sideTerminalOpen && remoteHost == nil {
            sideTerminalOpen = false
            return
        }
        if sideTerminalSessionId == nil || remoteHost != nil {
            do {
                let sess = try client.openSideTerminal(remoteHost: remoteHost, cwd: selectedSession?.cwd)
                sideTerminalSessionId = sess.id
                sideFrameRevision = nil
                try refresh()
            } catch {
                lastError = error.localizedDescription
                return
            }
        }
        sideTerminalOpen = true
        captureSideTerminal()
    }

    public func sendSideTerminalRaw(_ text: String) {
        guard let id = sideTerminalSessionId, !text.isEmpty else { return }
        try? client.send(id: id, text: text)
        captureSideTerminal()
    }

    public func resizeSideTerminal(cols: UInt16, rows: UInt16) {
        guard let id = sideTerminalSessionId, cols >= 4, rows >= 2 else { return }
        try? client.resize(id: id, cols: cols, rows: rows)
        sideFrameRevision = nil
        captureSideTerminal()
    }

    public func scrollSideTerminal(delta: Int32) {
        guard let id = sideTerminalSessionId, delta != 0 else { return }
        try? client.scroll(id: id, delta: delta)
        sideFrameRevision = nil
        captureSideTerminal()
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
        remoteHost: String? = nil,
        mode: String? = nil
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
                remoteHost: remoteHost,
                mode: mode
            )
            try refresh()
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

    private func appendOptimisticPrompt(sessionId: String, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let baseItems = transcriptCache[sessionId]?.response.items ?? (selectedSessionId == sessionId ? transcriptItems.filter { !$0.id.hasPrefix("optimistic-") } : [])
        let baselinePrompts = baseItems.reduce(0) { $0 + ($1.kind == .prompt ? 1 : 0) }
        let optItem = TranscriptItem(
            id: "optimistic-\(UUID().uuidString)",
            kind: .prompt,
            title: "You",
            text: trimmed,
            status: "done"
        )
        let entry = OptimisticPrompt(
            item: optItem,
            normalizedText: Self.normalizePromptText(trimmed),
            sentAt: Date(),
            baselinePromptCount: baselinePrompts
        )
        pendingOptimisticPrompts[sessionId, default: []].append(entry)

        if selectedSessionId == sessionId {
            let merged = mergedItemsWithOptimistic(baseItems, sessionId: sessionId)
            let working = Self.isWorkingStatus(selectedSession?.status ?? "working")
            transcriptItems = merged
            parsedTranscript = buildThreadRows(items: merged, isSessionWorking: working)
            scrollToBottomToken &+= 1
        }
    }

    private func mergedItemsWithOptimistic(_ baseItems: [TranscriptItem], sessionId: String) -> [TranscriptItem] {
        guard let opts = pendingOptimisticPrompts[sessionId], !opts.isEmpty else {
            return baseItems
        }
        return baseItems + opts.map(\.item)
    }

    private func reconcilePendingPrompts(for sessionId: String, incomingItems: [TranscriptItem], isWorking: Bool) {
        let allPromptItems = incomingItems.filter { $0.kind == .prompt }
        let totalPromptCount = allPromptItems.count
        let recentPromptNormalized = Set(allPromptItems.suffix(12).map { Self.normalizePromptText($0.text) })

        if var opts = pendingOptimisticPrompts[sessionId], !opts.isEmpty {
            let now = Date()
            opts.removeAll { opt in
                let newPromptsSlice = allPromptItems.dropFirst(min(opt.baselinePromptCount, totalPromptCount))
                if newPromptsSlice.contains(where: { Self.normalizePromptText($0.text) == opt.normalizedText }) {
                    return true
                }
                if recentPromptNormalized.contains(opt.normalizedText) && now.timeIntervalSince(opt.sentAt) > 0.25 {
                    return true
                }
                if !isWorking && now.timeIntervalSince(opt.sentAt) > 6.0 {
                    return true
                }
                if now.timeIntervalSince(opt.sentAt) > 35.0 {
                    return true
                }
                return false
            }
            if opts.isEmpty {
                pendingOptimisticPrompts.removeValue(forKey: sessionId)
            } else {
                pendingOptimisticPrompts[sessionId] = opts
            }
        }

        if var queued = pendingQueuedPrompts[sessionId], !queued.isEmpty {
            if !isWorking {
                pendingQueuedPrompts.removeValue(forKey: sessionId)
            } else {
                queued.removeAll { q in
                    recentPromptNormalized.contains(Self.normalizePromptText(q))
                }
                if queued.isEmpty {
                    pendingQueuedPrompts.removeValue(forKey: sessionId)
                } else {
                    pendingQueuedPrompts[sessionId] = queued
                }
            }
        }
    }

    private func schedulePostSendRefresh(sessionId: String) {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(160))
            guard let self, self.selectedSessionId == sessionId else { return }
            self.fetchTranscriptAsync(id: sessionId, forceRestart: true)
            try? await Task.sleep(for: .milliseconds(500))
            guard self.selectedSessionId == sessionId else { return }
            self.fetchTranscriptAsync(id: sessionId, forceRestart: true)
        }
    }

    public func sendPrompt(_ text: String, sendNow: Bool = false) {
        guard let id = selectedSessionId else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var hist = promptHistory[id] ?? []
        if hist.last != trimmed {
            hist.append(trimmed)
            if hist.count > 100 { hist.removeFirst(hist.count - 100) }
            promptHistory[id] = hist
        }
        let wasWorking = Self.isWorkingStatus(selectedSession?.status ?? "")
        if sendNow {
            pendingQueuedPrompts[id]?.removeAll()
        } else if wasWorking && queueMode == "turn-end" {
            pendingQueuedPrompts[id, default: []].append(trimmed)
        }
        if let idx = sessions.firstIndex(where: { $0.id == id }) {
            sessions[idx].offer = nil
            sessions[idx].status = "working"
            sessions[idx].needsMe = false
            sessions[idx].unseen = false
        }
        // Immediately echo the prompt in the thread and scroll to bottom (zero perceived send latency),
        // unless it is explicitly shown in the turn-end queued strip.
        if sendNow || !wasWorking || queueMode != "turn-end" {
            appendOptimisticPrompt(sessionId: id, text: trimmed)
        } else {
            scrollToBottomToken &+= 1
        }
        lastError = nil

        let cli = client
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                if sendNow {
                    _ = try cli.sendNow(id: id, text: text)
                } else {
                    _ = try cli.sendPrompt(id: id, text: text)
                }
                await MainActor.run { [weak self] in
                    self?.schedulePostSendRefresh(sessionId: id)
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.lastError = error.localizedDescription
                }
            }
        }
    }

    public func toggleViewMode() {
        guard let session = selectedSession else { return }
        let next = session.viewMode == "thread" ? "terminal" : "thread"
        let id = session.id
        if let idx = sessions.firstIndex(where: { $0.id == id }) {
            sessions[idx].viewMode = next
        }
        captureSelected(forceTranscript: next == "thread")
        let cli = client
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                try cli.setViewMode(id: id, mode: next)
                await MainActor.run { [weak self] in
                    self?.refreshAsync()
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.lastError = error.localizedDescription
                }
            }
        }
    }

    public func selectModel(_ model: String, effort: String) {
        guard let id = selectedSessionId else { return }
        if let idx = sessions.firstIndex(where: { $0.id == id }) {
            sessions[idx].model = model
            sessions[idx].effort = effort
        }
        let cli = client
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                try cli.setModel(id: id, model: model, effort: effort)
                await MainActor.run { [weak self] in
                    self?.refreshAsync()
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.lastError = error.localizedDescription
                }
            }
        }
    }

    public func openBrowser(_ url: String) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        browserURL = trimmed.isEmpty ? nil : trimmed
        let cli = client
        Task.detached(priority: .userInitiated) {
            try? cli.browserOpen(url: trimmed)
        }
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

    public func markAllSeen() {
        for idx in sessions.indices {
            sessions[idx].needsMe = false
            sessions[idx].unseen = false
        }
        let cli = client
        Task.detached(priority: .userInitiated) { [weak self] in
            try? cli.markAllSeen()
            await MainActor.run { [weak self] in
                self?.refreshAsync()
            }
        }
    }

    public func syncWorkspaceMirror() {
        let cli = client
        Task.detached(priority: .userInitiated) { [weak self] in
            try? cli.syncMirror()
            await MainActor.run { [weak self] in
                self?.refreshAsync()
                self?.captureSelected(forceTranscript: true)
            }
        }
    }

    public func acceptOffer(send: Bool) {
        guard let session = selectedSession, let offer = session.offer else { return }
        let id = session.id
        let offerKey = offer.key
        let offerText = offer.text
        if send {
            if let idx = sessions.firstIndex(where: { $0.id == id }) {
                sessions[idx].offer = nil
                sessions[idx].status = "working"
                sessions[idx].needsMe = false
                sessions[idx].unseen = false
            }
            appendOptimisticPrompt(sessionId: id, text: offerText)
        }
        let cli = client
        Task.detached(priority: .userInitiated) { [weak self] in
            try? cli.useOffer(id: id, key: offerKey, send: send)
            await MainActor.run { [weak self] in
                self?.refreshAsync()
                if send {
                    self?.schedulePostSendRefresh(sessionId: id)
                }
            }
        }
    }

    public func jumpToNextAttention() {
        let visible = sessions.filter { $0.id != sideTerminalSessionId }
        guard !visible.isEmpty else { return }
        let ordered: [SessionInfo]
        if let currentIdx = visible.firstIndex(where: { $0.id == selectedSessionId }) {
            ordered = Array(visible[(currentIdx + 1)...]) + Array(visible[..<currentIdx])
        } else {
            ordered = visible.filter { $0.id != selectedSessionId }
        }
        let candidates = ordered.filter {
            !$0.attentionRequests.isEmpty
                || ($0.status != "working" && ($0.needsMe || $0.unseen || $0.offer != nil))
        }
        if let priority = candidates.first(where: { !$0.attentionRequests.isEmpty })
            ?? candidates.first(where: { $0.needsMe })
            ?? candidates.first(where: { $0.unseen })
            ?? candidates.first
        {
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
        let cli = client
        Task.detached(priority: .userInitiated) {
            try? cli.interrupt(id: id)
        }
    }

    public func captureSideTerminal() {
        guard sideTerminalOpen, let id = sideTerminalSessionId else { return }
        if let rendered = try? client.render(id: id, sinceRevision: sideFrameRevision) {
            sideFrameRevision = rendered.revision
            if !rendered.unchanged, let frame = rendered.frame {
                sideTerminalFrame = frame
            }
        }
    }

    public func captureSelected(forceTranscript: Bool = false) {
        guard let session = selectedSession else {
            renderFrame = nil
            transcriptItems = []
            runningTasks = []
            terminalError = ""
            liveThought = ""
            return
        }
        if session.viewMode == "thread" {
            if forceTranscript && !session.conversationPath.isEmpty {
                fetchTranscriptAsync(id: session.id)
            }
        } else {
            captureRenderAsync(sessionId: session.id, sinceRevision: frameRevision)
        }
    }

    private func applyCachedTranscript(_ cached: CachedTranscriptState, sessionId: String) {
        let t = cached.response
        let isWorking = Self.isWorkingStatus(selectedSession?.status ?? "")
        reconcilePendingPrompts(for: sessionId, incomingItems: t.items, isWorking: isWorking)

        let merged = mergedItemsWithOptimistic(t.items, sessionId: sessionId)
        let hasOptimistic = merged.count != t.items.count
        let resolvedParsed: ParsedThreadTranscript
        if !hasOptimistic && cached.isWorking == isWorking {
            resolvedParsed = cached.parsed
        } else {
            resolvedParsed = buildThreadRows(items: merged, isSessionWorking: isWorking)
        }

        if merged != transcriptItems {
            transcriptItems = merged
        }
        if resolvedParsed != parsedTranscript {
            parsedTranscript = resolvedParsed
        }
        if t.totalItems != totalTranscriptItems {
            totalTranscriptItems = t.totalItems
        }
        if t.runningTasks != runningTasks {
            runningTasks = t.runningTasks
        }
        let nextErr = dismissedTerminalErrors.contains("\(sessionId):\(t.terminalError)") ? "" : t.terminalError
        if nextErr != terminalError {
            terminalError = nextErr
        }
        if t.liveThought != liveThought {
            liveThought = t.liveThought
        }
        if t.workStartedAtMs != workStartedAtMs {
            workStartedAtMs = t.workStartedAtMs
        }
        if t.activeStepCount != activeStepCount {
            activeStepCount = t.activeStepCount
        }
        if !t.queueMode.isEmpty && t.queueMode != queueMode {
            queueMode = t.queueMode
        }
    }

    private func fetchTranscriptAsync(id: String, forceRestart: Bool = false) {
        let limit = transcriptPageLimit[id] ?? Self.defaultTranscriptLimit
        // Never cancel an already-in-flight fetch for the same (session, limit) on routine polling;
        // otherwise a slow cold parse gets starved forever and leaves the chat blank.
        if !forceRestart,
           let target = transcriptFetchTarget,
           target.id == id,
           target.limit == limit,
           transcriptFetchTask != nil
        {
            return
        }
        transcriptFetchTask?.cancel()
        transcriptFetchTarget = (id, limit)
        let cli = client
        let sessionStatus = sessions.first(where: { $0.id == id })?.status ?? ""
        let workingHint = Self.isWorkingStatus(sessionStatus)
        transcriptFetchTask = Task.detached(priority: .userInitiated) { [weak self] in
            let result: Result<TranscriptResponse, Error>
            do {
                result = .success(try cli.transcript(id: id, maxItems: limit))
            } catch {
                result = .failure(error)
            }
            if Task.isCancelled { return }
            switch result {
            case .failure(let error):
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if self.transcriptFetchTarget?.id == id {
                        self.transcriptFetchTarget = nil
                        self.transcriptFetchTask = nil
                    }
                    if self.selectedSessionId == id {
                        self.lastError = error.localizedDescription
                    }
                }
            case .success(let t):
                let parsed = buildThreadRows(items: t.items, isSessionWorking: workingHint)
                if Task.isCancelled { return }
                let entry = CachedTranscriptState(response: t, parsed: parsed, isWorking: workingHint)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if self.transcriptFetchTarget?.id == id {
                        self.transcriptFetchTarget = nil
                        self.transcriptFetchTask = nil
                    }
                    let prev = self.transcriptCache[id]
                    self.transcriptCache[id] = entry
                    guard self.selectedSessionId == id else { return }
                    let hasPending = !(self.pendingOptimisticPrompts[id]?.isEmpty ?? true)
                        || !(self.pendingQueuedPrompts[id]?.isEmpty ?? true)
                    // Only skip applying when BOTH the cache AND the currently displayed state match!
                    // Otherwise a background prewarm populating transcriptCache right before this returns
                    // would leave transcriptItems empty forever.
                    if !hasPending,
                       let prev,
                       prev.response == t,
                       prev.isWorking == workingHint,
                       self.transcriptItems == t.items,
                       self.parsedTranscript == entry.parsed
                    {
                        return
                    }
                    self.applyCachedTranscript(entry, sessionId: id)
                    self.lastError = nil
                }
            }
        }
    }

    private func captureRenderAsync(sessionId: String, sinceRevision: UInt64?) {
        guard !captureInFlight else { return }
        captureInFlight = true
        let cli = client
        Task.detached(priority: .userInitiated) { [weak self] in
            let rendered = try? cli.render(id: sessionId, sinceRevision: sinceRevision)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.captureInFlight = false
                guard self.selectedSessionId == sessionId, let rendered else { return }
                self.frameRevision = rendered.revision
                if !rendered.unchanged, let frame = rendered.frame {
                    self.renderFrame = frame
                }
            }
        }
    }

    private func refreshAsync() {
        guard !refreshInFlight else { return }
        refreshInFlight = true
        let cli = client
        Task.detached(priority: .utility) { [weak self] in
            let snap = try? cli.listSnapshot()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.refreshInFlight = false
                guard let snap else { return }
                if snap.sessions != self.sessions {
                    self.sessions = snap.sessions
                }
                if snap.categories != self.categoryMetas {
                    self.categoryMetas = snap.categories
                }
                if snap.closedCount != self.closedCount {
                    self.closedCount = snap.closedCount
                }
                if let url = snap.browserUrl, !url.isEmpty, url != self.browserURL {
                    self.browserURL = url
                }
                if let sel = self.selectedSessionId, !self.sessions.contains(where: { $0.id == sel }) {
                    self.selectedSessionId = self.sessions.first(where: { $0.id != self.sideTerminalSessionId })?.id
                }
                self.lastError = nil
            }
        }
    }

    private func prewarmTranscriptsInBackground() {
        guard !prewarmStarted else { return }
        prewarmStarted = true
        let candidates = sessions
            .filter { $0.id != selectedSessionId && $0.viewMode == "thread" && !$0.conversationPath.isEmpty }
            .map { ($0.id, Self.isWorkingStatus($0.status)) }
        let cli = client
        let limit = Self.defaultTranscriptLimit
        Task.detached(priority: .utility) { [weak self] in
            for (sid, isWorking) in candidates {
                if Task.isCancelled { return }
                if let t = try? cli.transcript(id: sid, maxItems: limit) {
                    let parsed = buildThreadRows(items: t.items, isSessionWorking: isWorking)
                    let entry = CachedTranscriptState(response: t, parsed: parsed, isWorking: isWorking)
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        self.transcriptCache[sid] = entry
                        if self.selectedSessionId == sid && self.transcriptItems.isEmpty && !t.items.isEmpty {
                            self.applyCachedTranscript(entry, sessionId: sid)
                        }
                    }
                }
            }
        }
    }

    public func dismissTerminalError() {
        guard let id = selectedSessionId, !terminalError.isEmpty else { return }
        dismissedTerminalErrors.insert("\(id):\(terminalError)")
        terminalError = ""
    }

    public func renderFrame(for sessionId: String) -> RenderFrame? {
        if sessionId == selectedSessionId, let frame = renderFrame {
            return frame
        }
        if let cached = previewFrames[sessionId] {
            return cached
        }
        if let rendered = try? client.render(id: sessionId, sinceRevision: nil), let frame = rendered.frame {
            previewFrames[sessionId] = frame
            return frame
        }
        return nil
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            var lastListRefresh = Date.distantPast
            var lastTranscriptRefresh = Date.distantPast
            while !Task.isCancelled {
                let needsHighRate = self.map { store in
                    store.sideTerminalOpen || (store.selectedSession?.viewMode != "thread")
                } ?? false
                let sleepMs: Int = needsHighRate ? 33 : 500
                try? await Task.sleep(for: .milliseconds(sleepMs))
                guard let self else { break }

                let now = Date()
                if now.timeIntervalSince(lastListRefresh) >= 1.2 {
                    lastListRefresh = now
                    self.refreshAsync()
                }
                let isWorking = Self.isWorkingStatus(self.selectedSession?.status ?? "")
                let transcriptInterval: TimeInterval = isWorking ? 0.5 : 1.2
                let shouldRefreshTranscript = now.timeIntervalSince(lastTranscriptRefresh) >= transcriptInterval
                if shouldRefreshTranscript {
                    lastTranscriptRefresh = now
                }
                self.captureSelected(forceTranscript: shouldRefreshTranscript)
                if self.sideTerminalOpen {
                    self.captureSideTerminal()
                }
            }
        }
    }
}
