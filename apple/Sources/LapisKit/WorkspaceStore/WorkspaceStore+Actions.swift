import Foundation

extension WorkspaceStore {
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

    // MARK: - Side Terminal & Agent Spawning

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

    // MARK: - Prompting, Model & Session Controls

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

    public func dismissTerminalError() {
        guard let id = selectedSessionId, !terminalError.isEmpty else { return }
        dismissedTerminalErrors.insert("\(id):\(terminalError)")
        terminalError = ""
    }
}
