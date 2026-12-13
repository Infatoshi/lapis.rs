import Foundation

extension WorkspaceStore {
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

    public func openBrowser(_ url: String) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        browserURL = trimmed.isEmpty ? nil : trimmed
        let cli = client
        Task.detached(priority: .userInitiated) {
            try? cli.browserOpen(url: trimmed)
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
}
