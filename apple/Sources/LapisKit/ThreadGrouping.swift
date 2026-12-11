import Foundation

// MARK: - Grouping, Work Summary & Duration Helpers

public enum ThreadRow: Identifiable, Equatable, Sendable {
    case prompt(TranscriptItem)
    case workBlock(WorkBlockGroup)
    case reply(TranscriptItem)
    case media(TranscriptItem)
    case error(TranscriptItem)
    case peerTurn(PeerTurnGroup)

    public var id: String {
        switch self {
        case .prompt(let item): return "prompt-\(item.id)"
        case .workBlock(let group): return "work-\(group.id)"
        case .reply(let item): return "reply-\(item.id)"
        case .media(let item): return "media-\(item.id)"
        case .error(let item): return "error-\(item.id)"
        case .peerTurn(let peer): return "peer-\(peer.id)"
        }
    }
}

public struct WorkBlockGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public let steps: [TranscriptItem]
    public let summary: String
    public let totalDurationMs: UInt64

    public init(id: String, steps: [TranscriptItem], summary: String, totalDurationMs: UInt64) {
        self.id = id
        self.steps = steps
        self.summary = summary
        self.totalDurationMs = totalDurationMs
    }
}

public struct PeerTurnGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public let from: String
    public let prompt: TranscriptItem?
    public let items: [TranscriptItem]

    public init(id: String, from: String, prompt: TranscriptItem?, items: [TranscriptItem]) {
        self.id = id
        self.from = from
        self.prompt = prompt
        self.items = items
    }
}

public struct ParsedThreadTranscript: Equatable, Sendable {
    public let rows: [ThreadRow]
    public let trailingActiveSteps: [TranscriptItem]

    public init(rows: [ThreadRow], trailingActiveSteps: [TranscriptItem]) {
        self.rows = rows
        self.trailingActiveSteps = trailingActiveSteps
    }
}

public func buildThreadRows(items: [TranscriptItem], isSessionWorking: Bool) -> ParsedThreadTranscript {
    var rows: [ThreadRow] = []
    var stepBatch: [TranscriptItem] = []

    func flushFinishedWorkBlock() {
        guard !stepBatch.isEmpty else { return }
        let totalMs = stepBatch.reduce(UInt64(0)) { $0 + $1.durationMs }
        let group = WorkBlockGroup(
            id: stepBatch[0].id,
            steps: stepBatch,
            summary: workSummary(stepBatch),
            totalDurationMs: totalMs
        )
        rows.append(.workBlock(group))
        stepBatch.removeAll(keepingCapacity: true)
    }

    var idx = 0
    while idx < items.count {
        let item = items[idx]

        if item.isPeer {
            flushFinishedWorkBlock()
            let sender = item.peerFrom.trimmingCharacters(in: .whitespacesAndNewlines)
            let fromLabel = sender.isEmpty ? "Peer" : sender
            var following: [TranscriptItem] = []
            var scan = idx + 1
            if item.kind == .prompt {
                while scan < items.count && items[scan].kind != .prompt {
                    following.append(items[scan])
                    scan += 1
                }
                rows.append(.peerTurn(PeerTurnGroup(id: item.id, from: fromLabel, prompt: item, items: following)))
            } else {
                following.append(item)
                while scan < items.count && items[scan].isPeer && items[scan].kind != .prompt {
                    following.append(items[scan])
                    scan += 1
                }
                rows.append(.peerTurn(PeerTurnGroup(id: item.id, from: fromLabel, prompt: nil, items: following)))
            }
            idx = scan
            continue
        }

        switch item.kind {
        case .thinking, .tool:
            stepBatch.append(item)
        case .prompt:
            flushFinishedWorkBlock()
            rows.append(.prompt(item))
        case .reply:
            flushFinishedWorkBlock()
            rows.append(.reply(item))
        case .media:
            flushFinishedWorkBlock()
            rows.append(.media(item))
        case .error:
            flushFinishedWorkBlock()
            rows.append(.error(item))
        }

        idx += 1
    }

    let hasRunningStep = stepBatch.contains {
        let st = $0.status.lowercased()
        return st == "running" || st == "working"
    }

    if !stepBatch.isEmpty && (isSessionWorking || hasRunningStep) {
        return ParsedThreadTranscript(rows: rows, trailingActiveSteps: stepBatch)
    }

    flushFinishedWorkBlock()
    return ParsedThreadTranscript(rows: rows, trailingActiveSteps: [])
}

public enum StepCategory: Equatable, Sendable {
    case thinking
    case command
    case edit
    case read
    case search
    case web
    case subagent
    case tool
}

public func classifyStep(_ item: TranscriptItem) -> StepCategory {
    if item.kind == .thinking {
        return .thinking
    }
    if item.addedLines > 0 || item.removedLines > 0 {
        return .edit
    }
    let key = (item.toolName.isEmpty ? item.title : item.toolName).lowercased()

    if key.contains("edit") || key.contains("write") || key.contains("patch")
        || key.contains("replace") || key.contains("create_file")
    {
        return .edit
    }
    if key.contains("bash") || key.contains("shell") || key.contains("exec")
        || key.contains("run_command") || key.contains("command") || key == "run"
        || key.contains("terminal") || key == "zsh" || key == "sh"
    {
        return .command
    }
    if key.contains("read") || key.contains("view_file") || key == "view"
        || key.contains("cat") || key.contains("inspect")
    {
        return .read
    }
    if key.contains("grep") || key.contains("glob") || key.contains("search")
        || key.contains("find") || key == "rg" || key.contains("list_dir")
    {
        return .search
    }
    if key.contains("web") || key.contains("fetch") || key.contains("curl")
        || key.contains("http") || key.contains("browser") || key.contains("url")
    {
        return .web
    }
    if key.contains("subagent") || key.contains("agent") || key.contains("spawn")
        || key.contains("delegate") || key.contains("task")
    {
        return .subagent
    }
    return .tool
}

public func workSummary(_ steps: [TranscriptItem]) -> String {
    var commands = 0
    var edits = 0
    var reads = 0
    var searches = 0
    var webCalls = 0
    var subagents = 0
    var tools = 0
    var thoughts = 0

    for step in steps {
        switch classifyStep(step) {
        case .thinking: thoughts += 1
        case .command: commands += 1
        case .edit: edits += 1
        case .read: reads += 1
        case .search: searches += 1
        case .web: webCalls += 1
        case .subagent: subagents += 1
        case .tool: tools += 1
        }
    }

    var parts: [String] = []
    if commands > 0 {
        parts.append(commands == 1 ? "ran 1 command" : "ran \(commands) commands")
    }
    if edits > 0 {
        parts.append(edits == 1 ? "edited 1 file" : "edited \(edits) files")
    }
    if reads > 0 {
        parts.append(reads == 1 ? "read 1 file" : "read \(reads) files")
    }
    if searches > 0 {
        parts.append(searches == 1 ? "1 search" : "\(searches) searches")
    }
    if webCalls > 0 {
        parts.append(webCalls == 1 ? "1 web call" : "\(webCalls) web calls")
    }
    if subagents > 0 {
        parts.append(subagents == 1 ? "started 1 subagent" : "started \(subagents) subagents")
    }
    if tools > 0 {
        parts.append(tools == 1 ? "called 1 tool" : "called \(tools) tools")
    }
    if parts.isEmpty && thoughts > 0 {
        parts.append(thoughts == 1 ? "thought" : "\(thoughts) thoughts")
    }

    return parts.joined(separator: ", ")
}

public func elapsedSeconds(sinceMs: UInt64, now: Date) -> Int? {
    guard sinceMs > 0 else { return nil }
    let nowMs = UInt64(max(0, now.timeIntervalSince1970 * 1000.0))
    guard nowMs >= sinceMs else { return 0 }
    return Int((nowMs - sinceMs) / 1000)
}

public func formatDurationSeconds(_ seconds: Int) -> String {
    let s = max(0, seconds)
    if s < 60 {
        return "\(s)s"
    }
    let mins = s / 60
    let rem = s % 60
    if mins < 60 {
        return rem == 0 ? "\(mins)m" : "\(mins)m \(rem)s"
    }
    let hours = mins / 60
    let remMins = mins % 60
    return remMins == 0 ? "\(hours)h" : "\(hours)h \(remMins)m"
}

public func formatDurationMs(_ ms: UInt64) -> String {
    if ms < 1000 {
        return "\(ms)ms"
    }
    return formatDurationSeconds(Int(ms / 1000))
}
