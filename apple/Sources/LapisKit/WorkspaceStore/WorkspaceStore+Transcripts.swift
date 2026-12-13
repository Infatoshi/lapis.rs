import Foundation

extension WorkspaceStore {
    public func loadEarlierTranscriptItems(loadAll: Bool = false) {
        guard let id = selectedSessionId else { return }
        if loadAll {
            transcriptPageLimit[id] = 0
        } else {
            let current = transcriptPageLimit[id] ?? Self.defaultTranscriptLimit
            if current > 0 {
                transcriptPageLimit[id] = current + 300
            }
        }
        fetchTranscriptAsync(id: id)
    }

    func appendOptimisticPrompt(sessionId: String, text: String) {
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

    func mergedItemsWithOptimistic(_ baseItems: [TranscriptItem], sessionId: String) -> [TranscriptItem] {
        guard let opts = pendingOptimisticPrompts[sessionId], !opts.isEmpty else {
            return baseItems
        }
        return baseItems + opts.map(\.item)
    }

    func reconcilePendingPrompts(for sessionId: String, incomingItems: [TranscriptItem], isWorking: Bool) {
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

    func schedulePostSendRefresh(sessionId: String) {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(160))
            guard let self, self.selectedSessionId == sessionId else { return }
            self.fetchTranscriptAsync(id: sessionId, forceRestart: true)
            try? await Task.sleep(for: .milliseconds(500))
            guard self.selectedSessionId == sessionId else { return }
            self.fetchTranscriptAsync(id: sessionId, forceRestart: true)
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

    func applyCachedTranscript(_ cached: CachedTranscriptState, sessionId: String) {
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

    func fetchTranscriptAsync(id: String, forceRestart: Bool = false) {
        let limit = transcriptPageLimit[id] ?? Self.defaultTranscriptLimit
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

    func captureRenderAsync(sessionId: String, sinceRevision: UInt64?) {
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

    func refreshAsync() {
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

    func prewarmTranscriptsInBackground() {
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

    func startPolling() {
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
