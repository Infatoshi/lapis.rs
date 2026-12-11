import AppKit
import LapisKit
import SwiftUI
import UniformTypeIdentifiers

/// Matte, whisper-minimal prompt composer matching real live Lapis (`overnight/moonshot-20261124`).
struct ComposerView: View {
    let session: SessionInfo
    let promptHistory: [String]
    let slashCommands: [SlashCommandInfo]
    let harnessCatalog: [HarnessCatalogEntry]
    let onSendPrompt: (String, Bool) -> Void // (text, sendNow)
    let onAcceptOffer: (Bool) -> Void
    let onJumpNextAttention: () -> Void
    let onToggleView: () -> Void
    let onSelectModel: (String, String) -> Void
    let onSwitchHarness: (String, String, String) -> Void
    let onStop: () -> Void
    var isActiveSession: Bool = true

    @Environment(PhononVoiceController.self) private var phononVoice: PhononVoiceController?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var draft: String = ""
    @State private var filledOfferText: String?
    @State private var attachments: [String] = []
    @State private var isFocused: Bool = false
    @State private var isDropTargeted: Bool = false
    @State private var editorHeight: CGFloat = 40
    @State private var isAttachHovered: Bool = false
    @State private var isOfferTagHovered: Bool = false
    @State private var isActionHovered: Bool = false
    @State private var completionSelectedIndex: Int = 0
    @State private var completionDismissed: Bool = false
    @State private var historyCursor: Int?
    @State private var stashedDraft: String = ""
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

    private struct SlashItem: Identifiable, Equatable {
        let id: String
        let command: String
        let description: String
        let source: String
        let opensTerminal: Bool
    }

    private static let fallbackSlashCommands: [SlashItem] = [
        SlashItem(id: "builtin:/model", command: "/model", description: "Switch active model", source: "builtin", opensTerminal: false),
        SlashItem(id: "builtin:/effort", command: "/effort", description: "Set thinking depth (low, medium, high, xhigh, max)", source: "builtin", opensTerminal: false),
        SlashItem(id: "builtin:/compact", command: "/compact", description: "Compact context window", source: "builtin", opensTerminal: false),
        SlashItem(id: "builtin:/clear", command: "/clear", description: "Clear current conversation", source: "builtin", opensTerminal: false),
        SlashItem(id: "builtin:/status", command: "/status", description: "Show session status & context", source: "builtin", opensTerminal: false),
    ]

    private enum CompletionMode: Equatable {
        case slash([SlashItem])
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

    private var mergedSlashCommands: [SlashItem] {
        var items: [SlashItem] = []
        var seen: Set<String> = []

        for cmd in slashCommands {
            let trimmed = cmd.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let normalized = trimmed.hasPrefix("/") ? trimmed : "/\(trimmed)"
            let key = normalized.lowercased()
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            items.append(
                SlashItem(
                    id: cmd.id,
                    command: normalized,
                    description: cmd.description,
                    source: cmd.source.isEmpty ? "builtin" : cmd.source,
                    opensTerminal: cmd.opensTerminal
                )
            )
        }

        for fallback in Self.fallbackSlashCommands where !seen.contains(fallback.command.lowercased()) {
            seen.insert(fallback.command.lowercased())
            items.append(fallback)
        }

        return items
    }

    private var activeCompletion: CompletionMode? {
        guard !completionDismissed else { return nil }

        if draft.hasPrefix("/"), !draft.contains(" "), !draft.contains("\n") {
            let query = String(draft.dropFirst()).lowercased()
            let matches = mergedSlashCommands.filter { item in
                query.isEmpty
                    || item.command.dropFirst().lowercased().contains(query)
                    || item.description.lowercased().contains(query)
            }
            return matches.isEmpty ? nil : .slash(Array(matches.prefix(10)))
        }

        if let (range, _) = activeAtQuery(in: draft), !fileMatches.isEmpty {
            return .file(range: range, paths: fileMatches)
        }

        return nil
    }

    private var hasUnreadOfferReady: Bool {
        guard let offer = session.offer else { return false }
        return !offer.seen && draft.isEmpty
    }

    private var cardFillColor: Color {
        LapisTheme.isLight ? LapisTheme.cardBg : LapisTheme.codeBg
    }

    private var cardBorderColor: Color {
        if isFocused || isAgentBusy || isDropTargeted {
            return LapisTheme.accent.opacity(0.65)
        }
        if hasUnreadOfferReady {
            return LapisTheme.accent.opacity(0.40)
        }
        return LapisTheme.hairline
    }

    private var placeholderColor: Color {
        LapisTheme.isLight
            ? LapisTheme.textTertiary.opacity(0.75)
            : LapisTheme.color(hex: "#A6A39A").opacity(0.60)
    }

    private var invertedInk: Color {
        LapisTheme.isLight ? LapisTheme.cardBg : LapisTheme.stageBg
    }

    private var activePhononPhase: PhononPillPhase {
        guard isActiveSession, let voice = phononVoice else { return .idle }
        return voice.phase
    }

    private var isPhononVoiceLive: Bool {
        switch activePhononPhase {
        case .listening, .routing:
            return true
        case .idle, .reply:
            return false
        }
    }

    var body: some View {
        composerCard
            .overlay(alignment: .topLeading) {
                if let completion = activeCompletion {
                    completionPopover(completion)
                        .alignmentGuide(.top) { d in d[.bottom] + 8 }
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .overlay(alignment: .top) {
                if case .reply(let message) = activePhononPhase, !message.isEmpty {
                    Text(message)
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundStyle(LapisTheme.textPrimary.opacity(0.94))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.black.opacity(0.84))
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .stroke(
                                    PhononPillTint.glow(command: phononVoice?.isCommandTint ?? false).opacity(0.45),
                                    lineWidth: 0.9
                                )
                        )
                        .shadow(color: Color.black.opacity(0.35), radius: 8, y: 2)
                        .alignmentGuide(.top) { d in d[.bottom] + 8 }
                        .onTapGesture { phononVoice?.dismiss() }
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .onAppear {
            if isActiveSession {
                focusRequestToken &+= 1
            }
        }
        .onChange(of: session.id) { _, _ in
            draft = ""
            filledOfferText = nil
            isOfferTagHovered = false
            attachments = []
            completionSelectedIndex = 0
            completionDismissed = false
            historyCursor = nil
            stashedDraft = ""
            fileMatches = []
            cachedCwd = ""
            cachedFiles = []
            fileIndexTask?.cancel()
            fileIndexTask = nil
            if isActiveSession {
                focusRequestToken &+= 1
            }
        }
        .onChange(of: isActiveSession) { _, active in
            if active {
                focusRequestToken &+= 1
            }
        }
        .onChange(of: session.offer?.key) { _, _ in
            if session.offer == nil {
                filledOfferText = nil
                isOfferTagHovered = false
            }
        }
        .onChange(of: draft) { _, newValue in
            completionDismissed = false
            completionSelectedIndex = 0
            if let cursor = historyCursor,
               promptHistory.indices.contains(cursor),
               newValue != promptHistory[cursor]
            {
                historyCursor = nil
            }
            if filledOfferText != nil && newValue != filledOfferText && newValue.isEmpty {
                filledOfferText = nil
            }
            refreshFileMatches(for: newValue)
        }
    }

    private var composerCard: some View {
        let voiceLive = isPhononVoiceLive
        let phononPartial = (isActiveSession ? phononVoice?.partialText : nil) ?? ""

        return VStack(alignment: .leading, spacing: 8) {
            if !attachments.isEmpty {
                attachmentsStrip
            }

            ZStack(alignment: .topLeading) {
                if draft.isEmpty {
                    if voiceLive {
                        let trimmedPartial = phononPartial.trimmingCharacters(in: .whitespacesAndNewlines)
                        let voicePlaceholder: String = {
                            if !trimmedPartial.isEmpty { return trimmedPartial }
                            switch activePhononPhase {
                            case .listening(.middleMouse): return "Listening for command…"
                            case .listening(.fnKey): return "Listening…"
                            case .routing: return "Transcribing…"
                            default: return "Message the agent"
                            }
                        }()
                        Text(voicePlaceholder)
                            .font(.system(size: LapisTheme.store.composerFontSize))
                            .foregroundStyle(
                                trimmedPartial.isEmpty
                                    ? placeholderColor
                                    : LapisTheme.textPrimary.opacity(0.88)
                            )
                            .multilineTextAlignment(.leading)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 4)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .allowsHitTesting(false)
                    } else if let offer = session.offer {
                        FlowingTabOfferPreview(
                            text: offer.text,
                            fontSize: LapisTheme.store.composerFontSize,
                            baseColor: placeholderColor
                        )
                        .padding(.horizontal, 5)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .allowsHitTesting(false)
                    } else {
                        Text("Message the agent")
                            .font(.system(size: LapisTheme.store.composerFontSize))
                            .foregroundStyle(placeholderColor)
                            .multilineTextAlignment(.leading)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 4)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .allowsHitTesting(false)
                    }
                }

                // Permanent stable view identity: never wrapped in if/else or TimelineView so
                // firstResponder focus stays intact across Fn hold/release and Phonon Cmd+V always lands.
                ComposerTextEditor(
                    text: $draft,
                    isFocused: $isFocused,
                    measuredHeight: $editorHeight,
                    focusRequestToken: focusRequestToken,
                    fontSize: LapisTheme.store.composerFontSize,
                    textColor: NSColor(LapisTheme.textPrimary),
                    insertionColor: NSColor(LapisTheme.textPrimary),
                    onSubmit: { sendNow in
                        handleReturnSubmit(sendNow: sendNow)
                    },
                    onTabKey: { handleTabKey() },
                    onEscapeKey: { handleEscapeKey() },
                    onUpArrow: { handleUpArrow() },
                    onDownArrow: { handleDownArrow() },
                    onBackspaceEmpty: { handleBackspaceOnEmpty() },
                    onDropFilePaths: { addAttachments($0) }
                )
                .frame(height: editorHeight)
            }

            bottomToolbar(voiceLive: voiceLive)
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(
            PhononPromptAuraBackground(
                baseFill: cardFillColor,
                voiceLive: voiceLive,
                phononVoice: isActiveSession ? phononVoice : nil
            )
        )
        .overlay(
            PhononPromptAuraBorder(
                defaultBorder: cardBorderColor,
                voiceLive: voiceLive,
                phononVoice: isActiveSession ? phononVoice : nil
            )
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleSwiftUIDrop(providers)
        }
        .animation(.easeOut(duration: 0.12), value: isFocused)
        .animation(.easeOut(duration: 0.12), value: isAgentBusy)
        .animation(.easeOut(duration: 0.12), value: hasUnreadOfferReady)
        .animation(.easeOut(duration: 0.12), value: isDropTargeted)
        .animation(.spring(response: 0.22, dampingFraction: 0.86), value: voiceLive)
    }

    private var attachmentsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(attachments, id: \.self) { path in
                    attachmentChip(path)
                }
            }
            .padding(.horizontal, 2)
        }
    }

    private func attachmentChip(_ path: String) -> some View {
        let url = URL(fileURLWithPath: path)
        let ext = url.pathExtension.lowercased()
        let isImage = ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "svg"].contains(ext)

        return HStack(spacing: 5) {
            Image(systemName: isImage ? "photo" : "doc")
                .font(.system(size: 10.5))
                .foregroundStyle(LapisTheme.textSecondary)

            Text(url.lastPathComponent)
                .font(.system(size: 11.5))
                .foregroundStyle(LapisTheme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 200, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)

            Button {
                attachments.removeAll { $0 == path }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(LapisTheme.textTertiary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(LapisTheme.textPrimary.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(LapisTheme.hairline, lineWidth: 1)
        )
        .help(path)
    }

    private func bottomToolbar(voiceLive: Bool) -> some View {
        HStack(spacing: 10) {
            attachButton

            ModelFlyoutPicker(
                sessionId: session.id,
                currentHarness: session.harness,
                currentModel: session.model,
                currentEffort: session.effort,
                harnessCatalog: harnessCatalog,
                onSelectModel: onSelectModel,
                onSwitchHarness: onSwitchHarness,
                onDismissRestoreFocus: {
                    focusRequestToken &+= 1
                }
            )

            ViewKnob(
                isThread: session.viewMode == "thread",
                onToggle: onToggleView
            )

            if !voiceLive,
               let offer = session.offer,
               !offer.author.isEmpty,
               draft.isEmpty || draft == filledOfferText
            {
                Button {
                    acceptOrSendOffer(focusEditor: true)
                } label: {
                    TabOfferAttributionBadge(
                        author: offer.author,
                        isHovered: isOfferTagHovered
                    )
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    isOfferTagHovered = hovering
                }
                .help("Tab autocomplete predicted by \(offer.author)")
            }

            Spacer(minLength: 6)

            if voiceLive, let voice = phononVoice {
                PhononPromptWaveHost(phononVoice: voice)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }

            ContextRingView(tokens: session.contextTokens, window: session.contextWindow)

            actionCircleButton
        }
    }

    private var attachButton: some View {
        Button {
            openFilePanel()
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(isAttachHovered ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isAttachHovered ? LapisTheme.textPrimary.opacity(0.08) : .clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isAttachHovered = hovering
        }
        .help("Attach files or images")
    }

    private var actionCircleButton: some View {
        Group {
            if isAgentBusy && !hasPayload {
                Button {
                    onStop()
                } label: {
                    ZStack {
                        Circle()
                            .fill(isActionHovered ? LapisTheme.textPrimary.opacity(0.85) : LapisTheme.textPrimary)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(invertedInk)
                            .frame(width: 8.5, height: 8.5)
                    }
                    .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    isActionHovered = hovering
                }
                .help("Stop agent (Esc)")
            } else {
                Button {
                    handleReturnSubmit(sendNow: false)
                } label: {
                    ZStack {
                        Circle()
                            .fill(
                                hasPayload
                                    ? (isActionHovered ? LapisTheme.textPrimary.opacity(0.85) : LapisTheme.textPrimary)
                                    : LapisTheme.textPrimary.opacity(0.18)
                            )
                        Image(systemName: "arrow.up")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(hasPayload ? invertedInk : LapisTheme.textTertiary)
                    }
                    .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .disabled(!hasPayload)
                .onHover { hovering in
                    isActionHovered = hovering
                }
                .help(isAgentBusy ? "Queue prompt (Return) · Send now (⌘-Return)" : "Send prompt (Return)")
            }
        }
    }

    private func completionPopover(_ completion: CompletionMode) -> some View {
        ScrollView {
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
                                    .foregroundStyle(LapisTheme.accent)
                                    .frame(minWidth: 82, alignment: .leading)

                                Text(item.description)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(isSelected ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                                    .lineLimit(1)

                                Spacer(minLength: 8)

                                Text(item.source)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(LapisTheme.textTertiary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 4)
                                            .fill(LapisTheme.textPrimary.opacity(0.06))
                                    )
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
                                    .foregroundStyle(LapisTheme.textSecondary)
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
        }
        .frame(minWidth: 340, maxWidth: 520, maxHeight: 220)
        .fixedSize(horizontal: false, vertical: true)
        .background(LapisTheme.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(LapisTheme.hairline, lineWidth: 1)
        )
    }

    // MARK: - Actions & Key Handling

    private func handleReturnSubmit(sendNow: Bool) {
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

    private func sendCurrentPayload(sendNow: Bool) {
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
            sendCurrentPayload(sendNow: false)
            return true
        }

        return false
    }

    private func handleEscapeKey() -> Bool {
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

    private func handleUpArrow() -> Bool {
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

    private func handleDownArrow() -> Bool {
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

    private func handleBackspaceOnEmpty() -> Bool {
        guard draft.isEmpty, !attachments.isEmpty else { return false }
        attachments.removeLast()
        return true
    }

    private func applyCompletion(_ completion: CompletionMode, index: Int) {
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
}

// MARK: - AppKit NSTextView Wrapper

struct ComposerTextEditor: NSViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    @Binding var measuredHeight: CGFloat
    let focusRequestToken: Int
    let fontSize: CGFloat
    let textColor: NSColor
    let insertionColor: NSColor
    let onSubmit: (Bool) -> Void // sendNow
    let onTabKey: () -> Bool
    let onEscapeKey: () -> Bool
    let onUpArrow: () -> Bool
    let onDownArrow: () -> Bool
    let onBackspaceEmpty: () -> Bool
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
        textView.font = NSFont.systemFont(ofSize: fontSize)
        textView.textColor = textColor
        textView.insertionPointColor = insertionColor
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
        if textView.font?.pointSize != fontSize {
            textView.font = NSFont.systemFont(ofSize: fontSize)
            context.coordinator.recalculateHeight()
        }
        if textView.textColor != textColor {
            textView.textColor = textColor
        }
        if textView.insertionPointColor != insertionColor {
            textView.insertionPointColor = insertionColor
        }

        if textView.string != text && !textView.hasMarkedText() {
            textView.string = text
            textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
            context.coordinator.recalculateHeight()
        }

        if context.coordinator.lastFocusToken != focusRequestToken {
            context.coordinator.lastFocusToken = focusRequestToken
            Task { @MainActor in
                if textView.window?.firstResponder !== textView {
                    textView.window?.makeFirstResponder(textView)
                }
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
            textView.onBackspaceEmpty = editor.onBackspaceEmpty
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
    var onSubmit: ((Bool) -> Void)?
    var onTabKey: (() -> Bool)?
    var onEscapeKey: (() -> Bool)?
    var onUpArrow: (() -> Bool)?
    var onDownArrow: (() -> Bool)?
    var onBackspaceEmpty: (() -> Bool)?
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

    override func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        let fileOptions: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: fileOptions) as? [URL] {
            let paths = urls.filter(\.isFileURL).map(\.path)
            if !paths.isEmpty {
                onDropFilePaths?(paths)
                return
            }
        }
        if let pngData = pb.data(forType: .png) {
            let outPath = "/tmp/lapis-paste-\(UUID().uuidString).png"
            if (try? pngData.write(to: URL(fileURLWithPath: outPath))) != nil {
                onDropFilePaths?([outPath])
                return
            }
        }
        if let images = pb.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
           let image = images.first,
           let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let pngData = rep.representation(using: .png, properties: [:])
        {
            let outPath = "/tmp/lapis-paste-\(UUID().uuidString).png"
            if (try? pngData.write(to: URL(fileURLWithPath: outPath))) != nil {
                onDropFilePaths?([outPath])
                return
            }
        }
        super.paste(sender)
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
                if modifiers == .command {
                    onSubmit?(true)
                    return
                }
                if modifiers.isEmpty {
                    onSubmit?(false)
                    return
                }
            case 48: // Tab
                if modifiers.isEmpty, onTabKey?() == true {
                    return
                }
            case 51: // Backspace
                if modifiers.isEmpty, string.isEmpty, onBackspaceEmpty?() == true {
                    return
                }
            case 53: // Escape
                if modifiers.isEmpty, onEscapeKey?() == true {
                    return
                }
            case 126: // Up arrow
                if modifiers.isEmpty, isCursorOnFirstVisualLine(), onUpArrow?() == true {
                    return
                }
            case 125: // Down arrow
                if modifiers.isEmpty, isCursorOnLastVisualLine(), onDownArrow?() == true {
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

    private func isCursorOnFirstVisualLine() -> Bool {
        let sel = selectedRange()
        guard sel.length == 0 else { return false }
        let len = (string as NSString).length
        if len == 0 || sel.location == 0 { return true }
        if sel.location == len && string.hasSuffix("\n") { return false }
        guard let layoutManager, let textContainer else {
            return !(string as NSString).substring(to: sel.location).contains("\n")
        }
        layoutManager.ensureLayout(for: textContainer)
        let glyphCount = layoutManager.numberOfGlyphs
        guard glyphCount > 0 else { return true }
        let firstRect = layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        let glyphIdx = layoutManager.glyphIndexForCharacter(at: min(sel.location, len - 1))
        let curRect = layoutManager.lineFragmentRect(forGlyphAt: min(glyphIdx, glyphCount - 1), effectiveRange: nil)
        return abs(curRect.minY - firstRect.minY) < 1.0
    }

    private func isCursorOnLastVisualLine() -> Bool {
        let sel = selectedRange()
        guard sel.length == 0 else { return false }
        let len = (string as NSString).length
        if len == 0 || sel.location >= len { return true }
        if string.hasSuffix("\n") { return false }
        guard let layoutManager, let textContainer else {
            return !(string as NSString).substring(from: sel.location).contains("\n")
        }
        layoutManager.ensureLayout(for: textContainer)
        let glyphCount = layoutManager.numberOfGlyphs
        guard glyphCount > 0 else { return true }
        let lastRect = layoutManager.lineFragmentRect(forGlyphAt: glyphCount - 1, effectiveRange: nil)
        let glyphIdx = layoutManager.glyphIndexForCharacter(at: min(sel.location, len - 1))
        let curRect = layoutManager.lineFragmentRect(forGlyphAt: min(glyphIdx, glyphCount - 1), effectiveRange: nil)
        return abs(curRect.minY - lastRect.minY) < 1.0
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

// MARK: - Animated Flowing Tab Prediction & Model Attribution

/// Renders a Tab-predicted next prompt with a subtle flowing `Tab` capsule and a smooth
/// luminous gradient wave sweeping through the predicted text.
struct FlowingTabOfferPreview: View {
    let text: String
    let fontSize: CGFloat
    let baseColor: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
            let cycle = 2.6
            let t = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: cycle) / cycle
            let sweep = reduceMotion ? 0.45 : (-0.32 + t * 1.65)

            HStack(alignment: .firstTextBaseline, spacing: 9) {
                sculptedTabKeycap(t: reduceMotion ? 0.25 : t, sweep: sweep)

                Text(text)
                    .font(.system(size: fontSize))
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(baseColor)
                    .overlay {
                        GeometryReader { geo in
                            let w = max(geo.size.width, 1)
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: max(0, min(1, sweep - 0.20))),
                                    .init(color: LapisTheme.textPrimary.opacity(0.76), location: max(0, min(1, sweep))),
                                    .init(color: LapisTheme.accent.opacity(0.62), location: max(0, min(1, sweep + 0.06))),
                                    .init(color: .clear, location: max(0, min(1, sweep + 0.24))),
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: w, height: geo.size.height)
                            .mask(
                                Text(text)
                                    .font(.system(size: fontSize))
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            )
                        }
                    }
            }
        }
    }

    private func sculptedTabKeycap(t: Double, sweep: Double) -> some View {
        // Keycap fires a subtle tactile press + luminous rim surge right as the text wave launches.
        let launchWindow = max(0, min(1, t / 0.26))
        let surge = launchWindow < 1 ? sin(launchWindow * .pi) : 0
        let sheenPos = max(-0.4, min(1.4, (t / 0.34) * 1.8 - 0.4))
        let pressDrop = CGFloat(surge) * 1.15
        let keyRadius: CGFloat = 5.5

        let capTop = LapisTheme.isLight
            ? Color.white.opacity(0.95)
            : Color(white: 0.21)
        let capBottom = LapisTheme.isLight
            ? Color(white: 0.88)
            : Color(white: 0.13)
        let skirtColor = LapisTheme.isLight
            ? Color.black.opacity(0.24)
            : Color.black.opacity(0.85)

        return ZStack {
            // Physical 3D keycap base / skirt
            RoundedRectangle(cornerRadius: keyRadius, style: .continuous)
                .fill(skirtColor)
                .overlay(
                    RoundedRectangle(cornerRadius: keyRadius, style: .continuous)
                        .stroke(LapisTheme.accent.opacity(0.16 + 0.30 * surge), lineWidth: 0.7)
                )
                .offset(y: 2.2)

            // Sculpted keycap face
            HStack(spacing: 4) {
                Text("tab")
                    .font(.system(size: max(10.5, fontSize - 5.0), weight: .semibold, design: .rounded))
                    .tracking(0.2)
                Image(systemName: "arrow.right.to.line")
                    .font(.system(size: max(9, fontSize - 6.5), weight: .bold))
                    .offset(x: CGFloat(surge) * 1.8)
            }
            .foregroundStyle(
                LapisTheme.textPrimary.opacity(0.74 + 0.26 * surge)
            )
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: keyRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [capTop, capBottom],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                    // Ember / accent energy surge inside keycap face
                    RoundedRectangle(cornerRadius: keyRadius, style: .continuous)
                        .fill(LapisTheme.accent.opacity(0.08 + 0.22 * surge))

                    // Specular diagonal sheen gliding across the keycap
                    RoundedRectangle(cornerRadius: keyRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: max(0, min(1, sheenPos - 0.25))),
                                    .init(color: Color.white.opacity(LapisTheme.isLight ? 0.55 : 0.24), location: max(0, min(1, sheenPos))),
                                    .init(color: LapisTheme.accent.opacity(0.26), location: max(0, min(1, sheenPos + 0.08))),
                                    .init(color: .clear, location: max(0, min(1, sheenPos + 0.28))),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
            )
            .overlay(
                // Top bevel highlight + reactive glowing rim
                RoundedRectangle(cornerRadius: keyRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity((LapisTheme.isLight ? 0.70 : 0.28) + 0.22 * surge),
                                LapisTheme.accent.opacity(0.32 + 0.58 * surge),
                                Color.black.opacity(0.30),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.95
                    )
            )
            .offset(y: pressDrop)
        }
        .shadow(
            color: LapisTheme.accent.opacity(0.10 + 0.36 * surge),
            radius: 3 + 5 * surge,
            y: 1
        )
        .fixedSize()
        .padding(.bottom, 2)
    }
}

/// Clearly labels the Tab autocomplete predictor model (`Tab · <Model> · <thinking>`).
struct TabOfferAttributionBadge: View {
    let author: String
    let isHovered: Bool

    private var parsed: (model: String, thinking: String) {
        var cleaned = author.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.lowercased().hasPrefix("from ") {
            cleaned = String(cleaned.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let separators = [" · ", " • ", " - "]
        for sep in separators {
            if let range = cleaned.range(of: sep) {
                let modelPart = String(cleaned[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let effortPart = String(cleaned[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                return (modelPart, effortPart)
            }
        }
        return (cleaned, "")
    }

    var body: some View {
        let info = parsed
        HStack(spacing: 5) {
            Text("Tab")
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .foregroundStyle(LapisTheme.accent.opacity(isHovered ? 1.0 : 0.88))

            Text("·")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(LapisTheme.textTertiary.opacity(0.8))

            if !info.thinking.isEmpty {
                EffortAuraText(
                    "\(info.model) · \(info.thinking)",
                    effort: info.thinking,
                    fontSize: 13,
                    weight: .medium
                )
            } else {
                Text(info.model)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isHovered ? LapisTheme.textPrimary : LapisTheme.textSecondary)
            }
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 9)
        .padding(.vertical, 3.5)
        .background(
            Capsule(style: .continuous)
                .fill(isHovered ? LapisTheme.accent.opacity(0.14) : LapisTheme.textPrimary.opacity(0.05))
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(
                    isHovered ? LapisTheme.accent.opacity(0.45) : LapisTheme.hairline.opacity(0.9),
                    lineWidth: 0.75
                )
        )
    }
}

// MARK: - Leaf Phonon Prompt-Bar Visual Layers (Keep ComposerTextEditor Identity Stable)

private struct PhononPromptAuraBackground: View {
    let baseFill: Color
    let voiceLive: Bool
    let phononVoice: PhononVoiceController?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 13)
                .fill(baseFill)

            if voiceLive, let voice = phononVoice {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { context in
                    let energy = voice.visualEnergy(at: context.date, reduceMotion: reduceMotion)
                    let boost = pow(min(1.0, max(0.0, energy)), 1.15)
                    let isCommand = voice.isCommandTint
                    let emberCore = PhononPillTint.core(command: isCommand)
                    let emberGlow = PhononPillTint.glow(command: isCommand)

                    ZStack(alignment: .bottom) {
                        // Subtle obsidian-to-ember wash: stays calm dark at silence, warms gently with voice RMS.
                        RoundedRectangle(cornerRadius: 13)
                            .fill(
                                LinearGradient(
                                    stops: [
                                        .init(color: Color.black.opacity(0.10 + 0.08 * boost), location: 0),
                                        .init(color: emberCore.opacity(0.05 + 0.24 * boost), location: 0.5),
                                        .init(color: Color.black.opacity(0.10 + 0.08 * boost), location: 1),
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )

                        // Bottom-center ember horizon glow echoing Phonon's capsule melted into the prompt bar.
                        GeometryReader { geo in
                            let span = geo.size.width * (0.28 + 0.44 * boost)
                            Capsule(style: .continuous)
                                .fill(
                                    LinearGradient(
                                        stops: [
                                            .init(color: .clear, location: 0),
                                            .init(color: emberGlow.opacity(0.24 + 0.52 * boost), location: 0.5),
                                            .init(color: .clear, location: 1),
                                        ],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: span, height: 2 + 1.5 * boost)
                                .blur(radius: 1.5 + 2.5 * boost)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 13))
                    }
                    .allowsHitTesting(false)
                }
            }
        }
    }
}

private struct PhononPromptAuraBorder: View {
    let defaultBorder: Color
    let voiceLive: Bool
    let phononVoice: PhononVoiceController?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if voiceLive, let voice = phononVoice {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { context in
                let energy = voice.visualEnergy(at: context.date, reduceMotion: reduceMotion)
                let boost = pow(min(1.0, max(0.0, energy)), 1.15)
                let isCommand = voice.isCommandTint
                let emberGlow = PhononPillTint.glow(command: isCommand)

                RoundedRectangle(cornerRadius: 13)
                    .stroke(
                        LinearGradient(
                            stops: [
                                .init(color: defaultBorder.opacity(0.75), location: 0),
                                .init(color: emberGlow.opacity(0.24 + 0.48 * boost), location: 0.5),
                                .init(color: defaultBorder.opacity(0.75), location: 1),
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        lineWidth: 1.0 + 0.35 * boost
                    )
                    .shadow(
                        color: emberGlow.opacity(0.08 + 0.20 * boost),
                        radius: 4 + 6 * boost,
                        y: 1
                    )
                    .allowsHitTesting(false)
            }
        } else {
            RoundedRectangle(cornerRadius: 13)
                .stroke(defaultBorder, lineWidth: 1)
                .allowsHitTesting(false)
        }
    }
}

private struct PhononPromptWaveHost: View {
    let phononVoice: PhononVoiceController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { context in
            let energy = phononVoice.visualEnergy(at: context.date, reduceMotion: reduceMotion)
            PhononPromptBarWave(
                energy: energy,
                isCommand: phononVoice.isCommandTint,
                isRouting: phononVoice.phase == .routing,
                time: context.date.timeIntervalSinceReferenceDate
            )
        }
    }
}
