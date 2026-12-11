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
    var externalDroppedPaths: [String] = []
    var onConsumeExternalDroppedPaths: (() -> Void)? = nil

    @Environment(PhononVoiceController.self) private var phononVoice: PhononVoiceController?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State var draft: String = ""
    @State var filledOfferText: String?
    @State var attachments: [String] = []
    @State var isFocused: Bool = false
    @State var isDropTargeted: Bool = false
    @State var editorHeight: CGFloat = 40
    @State var isAttachHovered: Bool = false
    @State var isOfferTagHovered: Bool = false
    @State var isActionHovered: Bool = false
    @State var completionSelectedIndex: Int = 0
    @State var completionDismissed: Bool = false
    @State var historyCursor: Int?
    @State var stashedDraft: String = ""
    @State var fileMatches: [String] = []
    @State var cachedCwd: String = ""
    @State var cachedFiles: [String] = []
    @State var fileIndexTask: Task<Void, Never>?
    @State var focusRequestToken: Int = 0
    @State var dropBox = DropBox()

    @MainActor
    final class DropBox {
        var onPaths: (([String]) -> Void)?
    }

    struct SlashItem: Identifiable, Equatable {
        let id: String
        let command: String
        let description: String
        let source: String
        let opensTerminal: Bool
    }

    static let fallbackSlashCommands: [SlashItem] = [
        SlashItem(id: "builtin:/model", command: "/model", description: "Switch active model", source: "builtin", opensTerminal: false),
        SlashItem(id: "builtin:/effort", command: "/effort", description: "Set thinking depth (low, medium, high, xhigh, max)", source: "builtin", opensTerminal: false),
        SlashItem(id: "builtin:/compact", command: "/compact", description: "Compact context window", source: "builtin", opensTerminal: false),
        SlashItem(id: "builtin:/clear", command: "/clear", description: "Clear current conversation", source: "builtin", opensTerminal: false),
        SlashItem(id: "builtin:/status", command: "/status", description: "Show session status & context", source: "builtin", opensTerminal: false),
    ]

    enum CompletionMode: Equatable {
        case slash([SlashItem])
        case file(range: Range<String.Index>, paths: [String])

        var count: Int {
            switch self {
            case .slash(let cmds): return cmds.count
            case .file(_, let paths): return paths.count
            }
        }
    }

    var hasPayload: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty
    }

    var isAgentBusy: Bool {
        switch session.status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "working", "running", "busy", "thinking", "streaming":
            return true
        default:
            return false
        }
    }

    var mergedSlashCommands: [SlashItem] {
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

    var activeCompletion: CompletionMode? {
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

    var hasUnreadOfferReady: Bool {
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

    var isPhononVoiceLive: Bool {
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
        .onChange(of: externalDroppedPaths) { _, paths in
            guard !paths.isEmpty else { return }
            addAttachments(paths)
            onConsumeExternalDroppedPaths?()
            focusRequestToken &+= 1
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
                            author: offer.author,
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
        .onDrop(of: [.fileURL, .image, .png, .jpeg, .tiff, .pdf, .item], isTargeted: $isDropTargeted) { providers in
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
        let isImage = ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "tif", "bmp", "svg"].contains(ext)
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
        let isFolder = exists && isDir.boolValue
        let thumbImage: NSImage? = isImage ? NSImage(contentsOfFile: path) : nil

        return HStack(spacing: 6) {
            if let thumbImage {
                Image(nsImage: thumbImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .stroke(LapisTheme.hairline, lineWidth: 0.75)
                    )
            } else {
                Image(systemName: isFolder ? "folder" : (ext == "pdf" ? "doc.richtext" : (isImage ? "photo" : "doc.text")))
                    .font(.system(size: 12))
                    .foregroundStyle(LapisTheme.textSecondary)
            }

            Text(url.lastPathComponent)
                .font(.system(size: 12.5))
                .foregroundStyle(LapisTheme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 220, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)

            Button {
                attachments.removeAll { $0 == path }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(LapisTheme.textTertiary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, thumbImage != nil ? 4 : 5)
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

}
