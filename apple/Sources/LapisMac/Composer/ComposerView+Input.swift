import AppKit
import LapisKit
import SwiftUI
import UniformTypeIdentifiers

extension ComposerView {
    // MARK: - Actions & Key Handling

    func handleReturnSubmit(sendNow: Bool) {
        if !sendNow, let completion = activeCompletion, completion.count > 0 {
            let idx = min(max(completionSelectedIndex, 0), completion.count - 1)
            if case .slash(let commands) = completion,
               commands.indices.contains(idx),
               commands[idx].command.caseInsensitiveCompare(draft.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
            {
                // Exact slash command typed; submit directly.
            } else {
                applyCompletion(completion, index: idx)
                return
            }
        }

        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !attachments.isEmpty else { return }

        sendCurrentPayload(sendNow: sendNow)
    }

    func sendCurrentPayload(sendNow: Bool) {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = attachments.map { "@\($0)" }.joined(separator: " ")
        let payload: String
        switch (prefix.isEmpty, trimmed.isEmpty) {
        case (false, false):
            payload = "\(prefix) \(trimmed)"
        case (false, true):
            payload = prefix
        case (true, false):
            payload = trimmed
        case (true, true):
            return
        }

        draft = ""
        filledOfferText = nil
        attachments = []
        completionDismissed = false
        historyCursor = nil
        stashedDraft = ""
        fileMatches = []
        onSendPrompt(payload, sendNow)
    }

    func handleTabKey() -> Bool {
        if let completion = activeCompletion, completion.count > 0 {
            let idx = min(max(completionSelectedIndex, 0), completion.count - 1)
            applyCompletion(completion, index: idx)
            return true
        }

        if acceptOrSendOffer(focusEditor: false) {
            return true
        }

        if draft.isEmpty, session.offer == nil {
            onJumpNextAttention()
            return true
        }

        return true
    }

    @discardableResult
    func acceptOrSendOffer(focusEditor: Bool) -> Bool {
        if draft.isEmpty, let offer = session.offer {
            draft = offer.text
            filledOfferText = offer.text
            if focusEditor {
                focusRequestToken += 1
            }
            onAcceptOffer(false)
            return true
        }

        if let filled = filledOfferText, draft == filled, !draft.isEmpty {
            sendCurrentPayload(sendNow: false)
            return true
        }

        return false
    }

    func handleEscapeKey() -> Bool {
        if activeCompletion != nil {
            completionDismissed = true
            return true
        }
        if isAgentBusy && !hasPayload {
            onStop()
            return true
        }
        onToggleView()
        return true
    }

    func handleUpArrow() -> Bool {
        if let completion = activeCompletion, completion.count > 0 {
            let count = completion.count
            completionSelectedIndex = (completionSelectedIndex - 1 + count) % count
            return true
        }

        guard !promptHistory.isEmpty else { return false }
        if historyCursor == nil {
            stashedDraft = draft
            let idx = promptHistory.count - 1
            historyCursor = idx
            draft = promptHistory[idx]
            return true
        }
        if let current = historyCursor, current > 0 {
            let idx = current - 1
            historyCursor = idx
            draft = promptHistory[idx]
            return true
        }
        return true
    }

    func handleDownArrow() -> Bool {
        if let completion = activeCompletion, completion.count > 0 {
            let count = completion.count
            completionSelectedIndex = (completionSelectedIndex + 1) % count
            return true
        }

        guard let current = historyCursor else { return false }
        if current + 1 < promptHistory.count {
            let idx = current + 1
            historyCursor = idx
            draft = promptHistory[idx]
        } else {
            historyCursor = nil
            draft = stashedDraft
        }
        return true
    }

    func handleBackspaceOnEmpty() -> Bool {
        guard draft.isEmpty, !attachments.isEmpty else { return false }
        attachments.removeLast()
        return true
    }

    func applyCompletion(_ completion: CompletionMode, index: Int) {
        switch completion {
        case .slash(let commands):
            guard commands.indices.contains(index) else { return }
            let cmd = commands[index].command
            draft = (cmd == "/model" || cmd == "/effort") ? "\(cmd) " : cmd
            completionDismissed = true
        case .file(let range, let paths):
            guard paths.indices.contains(index) else { return }
            let replacement = "@\(paths[index]) "
            draft.replaceSubrange(range, with: replacement)
            fileMatches = []
            completionDismissed = true
        }
        focusRequestToken += 1
    }

    // MARK: - Files & Attachments

    func openFilePanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Attach"
        if !session.cwd.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: session.cwd)
        }
        if panel.runModal() == .OK {
            addAttachments(panel.urls.map(\.path))
            focusRequestToken += 1
        }
    }

    func addAttachments(_ paths: [String]) {
        for raw in paths {
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, !attachments.contains(clean) else { continue }
            attachments.append(clean)
        }
    }

    func handleSwiftUIDrop(_ providers: [NSItemProvider]) -> Bool {
        let box = dropBox
        box.onPaths = { paths in
            addAttachments(paths)
        }
        return Self.extractDroppedProviders(providers) { paths in
            Task { @MainActor in
                box.onPaths?(paths)
            }
        }
    }

    static func extractDroppedProviders(
        _ providers: [NSItemProvider],
        onResolved: @escaping @Sendable ([String]) -> Void
    ) -> Bool {
        var handled = false

        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                handled = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    let resolvedURL: URL?
                    if let data = item as? Data {
                        resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let url = item as? URL {
                        resolvedURL = url
                    } else if let str = item as? String {
                        resolvedURL = URL(string: str)
                    } else {
                        resolvedURL = nil
                    }
                    guard let url = resolvedURL, url.isFileURL else { return }
                    onResolved([url.path])
                }
                continue
            }

            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                handled = true
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data, !data.isEmpty else { return }
                    let uploadsDir = ComposerNSTextView.uploadsDirectoryURL()
                    let outURL: URL
                    if let image = NSImage(data: data),
                       let tiff = image.tiffRepresentation,
                       let rep = NSBitmapImageRep(data: tiff),
                       let png = rep.representation(using: .png, properties: [:])
                    {
                        outURL = uploadsDir.appendingPathComponent("drop-\(UUID().uuidString).png")
                        if (try? png.write(to: outURL, options: .atomic)) != nil {
                            onResolved([outURL.path])
                        }
                    } else {
                        outURL = uploadsDir.appendingPathComponent("drop-\(UUID().uuidString).png")
                        if (try? data.write(to: outURL, options: .atomic)) != nil {
                            onResolved([outURL.path])
                        }
                    }
                }
                continue
            }

            if provider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) {
                handled = true
                provider.loadFileRepresentation(forTypeIdentifier: UTType.pdf.identifier) { url, _ in
                    guard let url else { return }
                    let uploadsDir = ComposerNSTextView.uploadsDirectoryURL()
                    let name = url.lastPathComponent.isEmpty ? "drop-\(UUID().uuidString).pdf" : url.lastPathComponent
                    let dest = uploadsDir.appendingPathComponent("\(UUID().uuidString.prefix(8))-\(name)")
                    if (try? FileManager.default.copyItem(at: url, to: dest)) != nil {
                        onResolved([dest.path])
                    }
                }
            }
        }
        return handled
    }

    func activeAtQuery(in text: String) -> (Range<String.Index>, String)? {
        guard let atIdx = text.lastIndex(of: "@") else { return nil }
        if atIdx != text.startIndex {
            let prevIdx = text.index(before: atIdx)
            let prevChar = text[prevIdx]
            guard prevChar.isWhitespace || prevChar.isNewline else {
                return nil
            }
        }
        let queryStart = text.index(after: atIdx)
        let query = String(text[queryStart..<text.endIndex])
        if query.contains(where: { $0.isWhitespace || $0.isNewline }) {
            return nil
        }
        return (atIdx..<text.endIndex, query)
    }

    func refreshFileMatches(for text: String) {
        guard let (_, query) = activeAtQuery(in: text), !session.cwd.isEmpty else {
            fileMatches = []
            return
        }

        let cwd = session.cwd
        if cachedCwd == cwd && !cachedFiles.isEmpty {
            fileMatches = Self.filterFiles(cachedFiles, query: query)
            return
        }

        fileIndexTask?.cancel()
        fileIndexTask = Task { @MainActor in
            let indexed = await Task.detached(priority: .utility) {
                Self.scanWorkspaceFiles(root: cwd, limit: 300)
            }.value
            guard !Task.isCancelled, session.cwd == cwd else { return }
            cachedCwd = cwd
            cachedFiles = indexed
            if let (_, latestQuery) = activeAtQuery(in: draft) {
                fileMatches = Self.filterFiles(indexed, query: latestQuery)
            }
        }
    }

    private nonisolated static func scanWorkspaceFiles(root: String, limit: Int) -> [String] {
        let rootURL = URL(fileURLWithPath: root, isDirectory: true)
        let fm = FileManager.default
        let skipDirs: Set<String> = [".git", "node_modules", "target", ".build", "DerivedData", ".swiftpm", "__pycache__"]
        var results: [String] = []

        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let rootPrefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
        for case let fileURL as URL in enumerator {
            if results.count >= limit { break }
            let name = fileURL.lastPathComponent
            let isDir = (try? fileURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir {
                if skipDirs.contains(name) {
                    enumerator.skipDescendants()
                }
                continue
            }
            let path = fileURL.path
            let rel = path.hasPrefix(rootPrefix) ? String(path.dropFirst(rootPrefix.count)) : name
            if rel.split(separator: "/").count <= 5 {
                results.append(rel)
            }
        }
        return results.sorted()
    }

    private static func filterFiles(_ files: [String], query: String) -> [String] {
        if query.isEmpty {
            return Array(files.prefix(6))
        }
        let needle = query.lowercased()
        let matched = files.filter { $0.lowercased().contains(needle) }
        let sorted = matched.sorted { lhs, rhs in
            let lName = (lhs as NSString).lastPathComponent.lowercased()
            let rName = (rhs as NSString).lastPathComponent.lowercased()
            let lStarts = lName.hasPrefix(needle)
            let rStarts = rName.hasPrefix(needle)
            if lStarts != rStarts { return lStarts }
            return lhs.count < rhs.count
        }
        return Array(sorted.prefix(6))
    }
}
