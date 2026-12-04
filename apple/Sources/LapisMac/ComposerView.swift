import AppKit
import LapisKit
import SwiftUI
import UniformTypeIdentifiers

struct ComposerView: View {
    let session: SessionInfo
    let onSendPrompt: (String) -> Void
    let onAcceptOffer: (Bool) -> Void
    let onJumpNextAttention: () -> Void
    let onToggleView: () -> Void
    let onSelectModel: (String, String) -> Void
    let onStop: () -> Void

    @State private var draft: String = ""
    @State private var filledOfferText: String?
    @State private var attachments: [String] = []
    @State private var isFocused: Bool = false
    @State private var isDropTargeted: Bool = false
    @State private var editorHeight: CGFloat = 40
    @State private var isOfferPillHovered: Bool = false
    @State private var completionSelectedIndex: Int = 0
    @State private var completionDismissed: Bool = false
    @State private var fileMatches: [String] = []
    @State private var cachedCwd: String = ""
    @State private var cachedFiles: [String] = []
    @State private var fileIndexTask: Task<Void, Never>?
    @State private var focusRequestToken: Int = 0
    @State private var dropBox = DropBox()

    @MainActor
    private final class DropBox {
        var onPaths: (([String]) -> Void)?
    }

    private static let cardObsidian = Color(red: 0x12 / 255.0, green: 0x17 / 255.0, blue: 0x21 / 255.0)
    private static let popoverBorder = Color(red: 0x2A / 255.0, green: 0x36 / 255.0, blue: 0x4B / 255.0)
    private static let footerMuted = LapisTheme.color(hex: "#64748B")

    private struct SlashCommand: Identifiable, Equatable {
        let id: String
        let command: String
        let description: String
        let insertText: String
    }

    private static let slashCommands: [SlashCommand] = [
        SlashCommand(id: "model", command: "/model", description: "Switch active model", insertText: "/model "),
        SlashCommand(id: "effort", command: "/effort", description: "Set thinking depth (low, medium, high, xhigh, max)", insertText: "/effort "),
        SlashCommand(id: "clear", command: "/clear", description: "Clear current conversation", insertText: "/clear"),
        SlashCommand(id: "compact", command: "/compact", description: "Compact context window", insertText: "/compact"),
        SlashCommand(id: "status", command: "/status", description: "Show session status & context", insertText: "/status"),
    ]

    private enum CompletionMode: Equatable {
        case slash([SlashCommand])
        case file(range: Range<String.Index>, paths: [String])

        var count: Int {
            switch self {
            case .slash(let cmds): return cmds.count
            case .file(_, let paths): return paths.count
            }
        }
    }

    private var hasPayload: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty
    }

    private var isAgentBusy: Bool {
        switch session.status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "working", "running", "busy", "thinking", "streaming":
            return true
        default:
            return false
        }
    }

    private var activeCompletion: CompletionMode? {
        guard !completionDismissed else { return nil }

        if draft.hasPrefix("/"), !draft.contains(" "), !draft.contains("\n") {
            let query = String(draft.dropFirst()).lowercased()
            let matches = Self.slashCommands.filter {
                query.isEmpty || $0.command.dropFirst().lowercased().contains(query)
            }
            return matches.isEmpty ? nil : .slash(matches)
        }

        if let (range, _) = activeAtQuery(in: draft), !fileMatches.isEmpty {
            return .file(range: range, paths: fileMatches)
        }

        return nil
    }

    private var hasReadyOfferBorder: Bool {
        session.offer != nil && draft.isEmpty
    }

    private var cardBorderColor: Color {
        if isDropTargeted {
            return LapisTheme.accentTeal.opacity(0.9)
        }
        if isFocused {
            return effortAccent.opacity(0.55)
        }
        if hasReadyOfferBorder {
            return LapisTheme.accentAmber.opacity(0.32)
        }
        return LapisTheme.hairlineBright.opacity(0.75)
    }

    private var effortAccent: Color {
        session.effort.isEmpty ? LapisTheme.accentAmber : LapisTheme.effortColor(session.effort)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            floatingCard
                .overlay(alignment: .topLeading) {
                    if let completion = activeCompletion {
                        completionPopover(completion)
                            .alignmentGuide(.top) { d in d[.bottom] + 8 }
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }

            Text("Return to send · Shift-Return for newline · Tab to autocomplete or jump · Esc for terminal")
                .font(.system(size: 11))
                .foregroundStyle(Self.footerMuted)
                .lineLimit(1)
                .padding(.top, 5)
                .padding(.horizontal, 6)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .onChange(of: session.id) { _, _ in
            draft = ""
            filledOfferText = nil
            isOfferPillHovered = false
            attachments = []
            completionSelectedIndex = 0
            completionDismissed = false
            fileMatches = []
            cachedCwd = ""
            cachedFiles = []
            fileIndexTask?.cancel()
            fileIndexTask = nil
        }
        .onChange(of: session.offer?.key) { _, _ in
            if session.offer == nil {
                filledOfferText = nil
                isOfferPillHovered = false
            }
        }
        .onChange(of: draft) { _, newValue in
            completionDismissed = false
            completionSelectedIndex = 0
            if filledOfferText != nil && newValue != filledOfferText {
                // User edited the accepted suggestion; keep draft but clear exact-match state
                if newValue.isEmpty {
                    filledOfferText = nil
                }
            }
            refreshFileMatches(for: newValue)
        }
    }

    private var floatingCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !attachments.isEmpty {
                attachmentsStrip
            }

            ZStack(alignment: .topLeading) {
                if draft.isEmpty {
                    if let offer = session.offer {
                        Text(offer.text)
                            .font(.system(size: 13.5))
                            .foregroundStyle(LapisTheme.textTertiary)
                            .multilineTextAlignment(.leading)
                            .padding(.leading, 5)
                            .padding(.trailing, 5)
                            .padding(.top, 4)
                            .padding(.bottom, 4)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .allowsHitTesting(false)
                    } else {
                        Text("Message \(session.title.isEmpty ? "agent" : session.title)...")
                            .font(.system(size: 13.5))
                            .foregroundStyle(LapisTheme.textTertiary.opacity(0.75))
                            .multilineTextAlignment(.leading)
                            .padding(.leading, 5)
                            .padding(.trailing, 5)
                            .padding(.top, 4)
                            .padding(.bottom, 4)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .allowsHitTesting(false)
                    }
                }

                ComposerTextEditor(
                    text: $draft,
                    isFocused: $isFocused,
                    measuredHeight: $editorHeight,
                    focusRequestToken: focusRequestToken,
                    onSubmit: { handleReturnSubmit() },
                    onTabKey: { handleTabKey() },
                    onEscapeKey: { handleEscapeKey() },
                    onUpArrow: { moveCompletionSelection(-1) },
                    onDownArrow: { moveCompletionSelection(1) },
                    onDropFilePaths: { addAttachments($0) }
                )
                .frame(height: editorHeight)
            }

            bottomToolbar
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 9)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Self.cardObsidian)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(cardBorderColor, lineWidth: 1.2)
        )
        .shadow(
            color: isFocused ? effortAccent.opacity(0.13) : .black.opacity(0.42),
            radius: isFocused ? 18 : 14,
            y: 6
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleSwiftUIDrop(providers)
        }
        .animation(.easeOut(duration: 0.14), value: isFocused)
        .animation(.easeOut(duration: 0.14), value: hasReadyOfferBorder)
        .animation(.easeOut(duration: 0.12), value: isDropTargeted)
    }

    private var attachmentsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(attachments, id: \.self) { path in
                    attachmentPill(path)
                }
            }
            .padding(.horizontal, 2)
        }
    }

    private func attachmentPill(_ path: String) -> some View {
        let url = URL(fileURLWithPath: path)
        let ext = url.pathExtension.lowercased()
        let isImage = ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "svg"].contains(ext)

        return HStack(spacing: 5) {
            Image(systemName: isImage ? "photo" : "doc")
                .font(.system(size: 10.5))
                .foregroundStyle(LapisTheme.accentTeal)

            Text(url.lastPathComponent)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(LapisTheme.textPrimary)
                .lineLimit(1)

            Button {
                attachments.removeAll { $0 == path }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(LapisTheme.textTertiary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule()
                .fill(LapisTheme.cardElevated)
        )
        .overlay(
            Capsule()
                .stroke(LapisTheme.hairline, lineWidth: 1)
        )
        .help(path)
    }

    private var bottomToolbar: some View {
        HStack(spacing: 7) {
            attachButton

            ModelFlyoutPicker(
                currentHarness: session.harness,
                currentModel: session.model,
                currentEffort: session.effort,
                onSelectModel: onSelectModel
            )

            effortPickerPill

            threadSwitchPill

            if let offer = session.offer, draft.isEmpty || draft == filledOfferText {
                if !offer.author.isEmpty {
                    Button {
                        acceptOrSendOffer(focusEditor: true)
                    } label: {
                        Text("from \(offer.author)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(LapisTheme.accentAmber)
                            .brightness(isOfferPillHovered ? 0.08 : 0)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                Capsule()
                                    .fill(LapisTheme.accentAmber.opacity(isOfferPillHovered ? 0.22 : 0.12))
                            )
                            .overlay(
                                Capsule()
                                    .stroke(LapisTheme.accentAmber.opacity(isOfferPillHovered ? 0.52 : 0.28), lineWidth: 1)
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        isOfferPillHovered = hovering
                    }
                    .animation(.easeOut(duration: 0.12), value: isOfferPillHovered)
                    .help("Click or press Tab to accept suggested prompt")
                }

                Text(draft.isEmpty ? "Tab to use · again to send" : "Tab or Return to send")
                    .font(.system(size: 11))
                    .foregroundStyle(LapisTheme.textTertiary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }

            Spacer(minLength: 6)

            ContextRingView(tokens: session.contextTokens, window: session.contextWindow)

            actionCircleButton
        }
    }

    private var attachButton: some View {
        Button {
            openFilePanel()
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(LapisTheme.textSecondary)
                .frame(width: 24, height: 24)
                .background(
                    Circle()
                        .fill(LapisTheme.cardElevated)
                )
                .overlay(
                    Circle()
                        .stroke(LapisTheme.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .help("Attach files or images")
    }

    private var effortPickerPill: some View {
        Menu {
            ForEach(EffortTone.allCases, id: \.self) { tone in
                Button {
                    onSelectModel(session.model, tone.rawValue)
                } label: {
                    HStack {
                        Text(Self.effortLabel(tone.rawValue))
                        if session.effort.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == tone.rawValue {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(effortAccent)
                    .frame(width: 6, height: 6)
                Text(session.effort.isEmpty ? "Effort" : Self.effortLabel(session.effort))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(LapisTheme.textSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4.5)
            .background(
                Capsule()
                    .fill(LapisTheme.cardElevated)
            )
            .overlay(
                Capsule()
                    .stroke(LapisTheme.hairline, lineWidth: 1)
            )
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private var threadSwitchPill: some View {
        let isThread = session.viewMode == "thread"

        return Button {
            onToggleView()
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(isThread ? LapisTheme.accentTeal : LapisTheme.textTertiary.opacity(0.6))
                    .frame(width: 6, height: 6)
                Text("Thread")
                    .font(.system(size: 11.5, weight: isThread ? .semibold : .medium))
                    .foregroundStyle(isThread ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(
                Capsule()
                    .fill(isThread ? LapisTheme.selectedBg : LapisTheme.cardElevated)
            )
            .overlay(
                Capsule()
                    .stroke(isThread ? LapisTheme.accentTeal.opacity(0.45) : LapisTheme.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Toggle between Thread and Terminal view")
    }

    private var actionCircleButton: some View {
        Group {
            if isAgentBusy && !hasPayload {
                Button {
                    onStop()
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(LapisTheme.attentionCoral)
                        .frame(width: 28, height: 28)
                        .background(
                            Circle()
                                .fill(LapisTheme.attentionCoral.opacity(0.18))
                        )
                        .overlay(
                            Circle()
                                .stroke(LapisTheme.attentionCoral.opacity(0.5), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .help("Stop agent")
            } else {
                Button {
                    handleReturnSubmit()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(hasPayload ? Color.black : LapisTheme.textTertiary)
                        .frame(width: 28, height: 28)
                        .background(
                            Circle()
                                .fill(hasPayload ? effortAccent : LapisTheme.cardElevated)
                        )
                        .overlay(
                            Circle()
                                .stroke(hasPayload ? .clear : LapisTheme.hairline, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .disabled(!hasPayload)
                .help("Send prompt (Return)")
            }
        }
    }

    private func completionPopover(_ completion: CompletionMode) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            switch completion {
            case .slash(let commands):
                ForEach(Array(commands.enumerated()), id: \.element.id) { idx, item in
                    let isSelected = idx == min(completionSelectedIndex, commands.count - 1)
                    Button {
                        applyCompletion(completion, index: idx)
                    } label: {
                        HStack(spacing: 10) {
                            Text(item.command)
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .foregroundStyle(LapisTheme.accentAmber)
                                .frame(width: 82, alignment: .leading)
                            Text(item.description)
                                .font(.system(size: 11.5))
                                .foregroundStyle(isSelected ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(isSelected ? LapisTheme.hoverBg : .clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

            case .file(_, let paths):
                ForEach(Array(paths.enumerated()), id: \.element) { idx, path in
                    let isSelected = idx == min(completionSelectedIndex, paths.count - 1)
                    Button {
                        applyCompletion(completion, index: idx)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "doc.text")
                                .font(.system(size: 11))
                                .foregroundStyle(LapisTheme.accentTeal)
                            Text(path)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(isSelected ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 8)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5.5)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(isSelected ? LapisTheme.hoverBg : .clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(5)
        .frame(minWidth: 320, maxWidth: 480)
        .background(Self.cardObsidian)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Self.popoverBorder, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.45), radius: 14, y: 4)
    }

    // MARK: - Actions & Key Handling

    private func handleReturnSubmit() {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !attachments.isEmpty else { return }

        let matchesFilledOffer = (filledOfferText != nil && draft == filledOfferText && attachments.isEmpty)
        sendCurrentPayload()
        if matchesFilledOffer {
            onAcceptOffer(true)
        }
    }

    private func sendCurrentPayload() {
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
        fileMatches = []
        onSendPrompt(payload)
    }

    private func handleTabKey() -> Bool {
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
    private func acceptOrSendOffer(focusEditor: Bool) -> Bool {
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
            sendCurrentPayload()
            onAcceptOffer(true)
            return true
        }

        return false
    }

    private func handleEscapeKey() -> Bool {
        if activeCompletion != nil {
            completionDismissed = true
            return true
        }
        onToggleView()
        return true
    }

    private func moveCompletionSelection(_ delta: Int) -> Bool {
        guard let completion = activeCompletion, completion.count > 0 else {
            return false
        }
        let count = completion.count
        completionSelectedIndex = (completionSelectedIndex + delta + count) % count
        return true
    }

    private func applyCompletion(_ completion: CompletionMode, index: Int) {
        switch completion {
        case .slash(let commands):
            guard commands.indices.contains(index) else { return }
            draft = commands[index].insertText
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

    private func openFilePanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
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

    private func addAttachments(_ paths: [String]) {
        for raw in paths {
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, !attachments.contains(clean) else { continue }
            attachments.append(clean)
        }
    }

    private func handleSwiftUIDrop(_ providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }

        let box = dropBox
        box.onPaths = { paths in
            addAttachments(paths)
        }

        for provider in fileProviders {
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
                let path = url.path
                Task { @MainActor in
                    box.onPaths?([path])
                }
            }
        }
        return true
    }

    private func activeAtQuery(in text: String) -> (Range<String.Index>, String)? {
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

    private func refreshFileMatches(for text: String) {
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

    private static func effortLabel(_ raw: String) -> String {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "low": return "Low"
        case "medium": return "Medium"
        case "high": return "High"
        case "xhigh": return "XHigh"
        case "max": return "Max"
        default: return raw.capitalized
        }
    }
}

// MARK: - AppKit NSTextView Wrapper

struct ComposerTextEditor: NSViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    @Binding var measuredHeight: CGFloat
    let focusRequestToken: Int
    let onSubmit: () -> Void
    let onTabKey: () -> Bool
    let onEscapeKey: () -> Bool
    let onUpArrow: () -> Bool
    let onDownArrow: () -> Bool
    let onDropFilePaths: ([String]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.autohidesScrollers = true

        let textView = ComposerNSTextView()
        textView.delegate = context.coordinator
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.usesRuler = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.allowsUndo = true
        textView.font = NSFont.systemFont(ofSize: 13.5)
        textView.textColor = NSColor(white: 0.94, alpha: 1.0)
        textView.insertionPointColor = NSColor.white
        textView.textContainerInset = NSSize(width: 2, height: 4)
        textView.textContainer?.lineFragmentPadding = 3
        textView.textContainer?.widthTracksTextView = true
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.registerForDraggedTypes([.fileURL])

        scrollView.documentView = textView
        context.coordinator.bind(textView: textView, scrollView: scrollView)
        context.coordinator.syncCallbacks(from: self)
        context.coordinator.lastFocusToken = focusRequestToken

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.syncCallbacks(from: self)

        guard let textView = scrollView.documentView as? ComposerNSTextView else { return }
        if textView.string != text && !textView.hasMarkedText() {
            textView.string = text
            textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
            context.coordinator.recalculateHeight()
        }

        if context.coordinator.lastFocusToken != focusRequestToken {
            context.coordinator.lastFocusToken = focusRequestToken
            Task { @MainActor in
                textView.window?.makeFirstResponder(textView)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerTextEditor
        weak var textView: ComposerNSTextView?
        weak var scrollView: NSScrollView?
        var lastFocusToken: Int = 0

        init(_ parent: ComposerTextEditor) {
            self.parent = parent
        }

        func bind(textView: ComposerNSTextView, scrollView: NSScrollView) {
            self.textView = textView
            self.scrollView = scrollView
            recalculateHeight()
        }

        func syncCallbacks(from editor: ComposerTextEditor) {
            guard let textView else { return }
            textView.onSubmit = editor.onSubmit
            textView.onTabKey = editor.onTabKey
            textView.onEscapeKey = editor.onEscapeKey
            textView.onUpArrow = editor.onUpArrow
            textView.onDownArrow = editor.onDownArrow
            textView.onDropFilePaths = editor.onDropFilePaths
            textView.onFocusChange = { [weak self] focused in
                Task { @MainActor [weak self] in
                    self?.parent.isFocused = focused
                }
            }
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            let current = textView.string
            if parent.text != current {
                parent.text = current
            }
            recalculateHeight()
        }

        func textDidBeginEditing(_ notification: Notification) {
            if !parent.isFocused {
                parent.isFocused = true
            }
        }

        func textDidEndEditing(_ notification: Notification) {
            if parent.isFocused {
                parent.isFocused = false
            }
        }

        func recalculateHeight() {
            guard let textView,
                  let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer
            else { return }

            let contentWidth = max(scrollView?.contentSize.width ?? textView.bounds.width, 120)
            let containerWidth = max(contentWidth - textView.textContainerInset.width * 2, 100)
            if abs(textContainer.containerSize.width - containerWidth) > 0.5 {
                textContainer.containerSize = NSSize(width: containerWidth, height: .greatestFiniteMagnitude)
            }
            layoutManager.ensureLayout(for: textContainer)

            let font = textView.font ?? NSFont.systemFont(ofSize: 13.5)
            let lineHeight = layoutManager.defaultLineHeight(for: font)
            let insetY = textView.textContainerInset.height * 2
            let minHeight = ceil(lineHeight * 2 + insetY)
            let maxHeight = ceil(lineHeight * 8 + insetY)

            let usedHeight = ceil(layoutManager.usedRect(for: textContainer).height + insetY)
            let clamped = min(max(usedHeight, minHeight), maxHeight)

            scrollView?.hasVerticalScroller = usedHeight > maxHeight + 1

            if abs(parent.measuredHeight - clamped) > 0.5 {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if abs(self.parent.measuredHeight - clamped) > 0.5 {
                        self.parent.measuredHeight = clamped
                    }
                }
            }
        }
    }
}

final class ComposerNSTextView: NSTextView {
    var onSubmit: (() -> Void)?
    var onTabKey: (() -> Bool)?
    var onEscapeKey: (() -> Bool)?
    var onUpArrow: (() -> Bool)?
    var onDownArrow: (() -> Bool)?
    var onFocusChange: ((Bool) -> Void)?
    var onDropFilePaths: (([String]) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            onFocusChange?(true)
        }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            onFocusChange?(false)
        }
        return resigned
    }

    override func keyDown(with event: NSEvent) {
        if !hasMarkedText() {
            let modifiers = event.modifierFlags.intersection([.shift, .command, .option, .control])
            switch event.keyCode {
            case 36, 76: // Return / Keypad Enter
                if modifiers == .shift {
                    insertNewline(nil)
                    return
                }
                if modifiers.isEmpty {
                    onSubmit?()
                    return
                }
            case 48: // Tab
                if modifiers.isEmpty, onTabKey?() == true {
                    return
                }
            case 53: // Escape
                if modifiers.isEmpty, onEscapeKey?() == true {
                    return
                }
            case 126: // Up arrow
                if modifiers.isEmpty, onUpArrow?() == true {
                    return
                }
            case 125: // Down arrow
                if modifiers.isEmpty, onDownArrow?() == true {
                    return
                }
            default:
                break
            }
        }
        super.keyDown(with: event)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if !extractDroppedFilePaths(from: sender).isEmpty {
            return .copy
        }
        return super.draggingEntered(sender)
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if !extractDroppedFilePaths(from: sender).isEmpty {
            return true
        }
        return super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let paths = extractDroppedFilePaths(from: sender)
        if !paths.isEmpty {
            onDropFilePaths?(paths)
            return true
        }
        return super.performDragOperation(sender)
    }

    private func extractDroppedFilePaths(from sender: any NSDraggingInfo) -> [String] {
        let pasteboard = sender.draggingPasteboard
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] else {
            return []
        }
        return urls.filter(\.isFileURL).map(\.path)
    }
}
