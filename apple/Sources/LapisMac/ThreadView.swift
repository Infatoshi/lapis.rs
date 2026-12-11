import AppKit
import LapisKit
import SwiftUI

struct ThreadView: View {
    let session: SessionInfo
    let items: [TranscriptItem]
    let runningTasks: [RunningTaskInfo]
    let terminalError: String
    let liveThought: String
    let workStartedAtMs: UInt64
    let activeStepCount: UInt32
    let queuedPrompts: [String]
    let promptHistory: [String]
    let slashCommands: [SlashCommandInfo]
    let harnessCatalog: [HarnessCatalogEntry]
    let onSendPrompt: (String, Bool) -> Void
    let onAcceptOffer: (Bool) -> Void
    let onJumpNextAttention: () -> Void
    let onToggleView: () -> Void
    let onSelectModel: (String, String) -> Void
    let onSwitchHarness: (String, String, String) -> Void
    let onStop: () -> Void
    let onDismissError: () -> Void
    var isActiveSession: Bool = true

    @State private var expandedWorkBlocks: Set<String> = []
    @State private var expandedSteps: Set<String> = []
    @State private var expandedPeerTurns: Set<String> = []
    @State private var isLiveWorkExpanded: Bool = false
    @State private var isRunningTasksExpanded: Bool = false
    @State private var expandedTaskIds: Set<String> = []
    @State private var isNearBottom: Bool = true
    @State private var viewportHeight: CGFloat = 0
    @State private var bottomAnchorMaxY: CGFloat = 0

    private var themeStore: LapisThemeStore {
        LapisThemeStore.shared
    }

    private var isWorking: Bool {
        switch session.status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "working", "running", "busy", "thinking", "streaming":
            return true
        default:
            return false
        }
    }

    private var parsedTranscript: ParsedThreadTranscript {
        buildThreadRows(items: items, isSessionWorking: isWorking)
    }

    private var showLiveStrip: Bool {
        isWorking
            || !parsedTranscript.trailingActiveSteps.isEmpty
            || !liveThought.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !runningTasks.isEmpty
    }

    private var lastScrollSignature: String {
        let lastItemSig = items.last.map { "\($0.id):\($0.text.count):\($0.status)" } ?? ""
        return "\(items.count)|\(lastItemSig)|\(liveThought.count)|\(activeStepCount)|\(runningTasks.count)|\(queuedPrompts.count)|\(terminalError.count)"
    }

    var body: some View {
        GeometryReader { containerGeo in
            let colWidth = computeColumnWidth(
                availableWidth: containerGeo.size.width,
                widthPercent: themeStore.readingWidthPercent
            )
            let transcript = parsedTranscript

            ScrollViewReader { proxy in
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 0) {
                            if items.isEmpty && !showLiveStrip && queuedPrompts.isEmpty && terminalError.isEmpty {
                                emptyState
                                    .frame(width: colWidth)
                                    .frame(maxWidth: .infinity)
                            } else {
                                LazyVStack(alignment: .leading, spacing: 18) {
                                    ForEach(transcript.rows) { row in
                                        rowView(row, colWidth: colWidth)
                                            .id(row.id)
                                    }

                                    if showLiveStrip {
                                        LiveWorkingSection(
                                            isWorking: isWorking,
                                            workStartedAtMs: workStartedAtMs > 0 ? workStartedAtMs : session.turnStartedAtMs,
                                            activeStepCount: activeStepCount,
                                            liveThought: liveThought,
                                            trailingSteps: transcript.trailingActiveSteps,
                                            runningTasks: runningTasks,
                                            isWorkExpanded: $isLiveWorkExpanded,
                                            isTasksExpanded: $isRunningTasksExpanded,
                                            expandedSteps: $expandedSteps,
                                            expandedTaskIds: $expandedTaskIds
                                        )
                                        .id("live-working-section")
                                    }

                                    ForEach(Array(queuedPrompts.enumerated()), id: \.offset) { idx, queuedText in
                                        QueuedPromptRow(
                                            text: queuedText,
                                            maxBubbleWidth: colWidth * 0.8,
                                            onSendNow: {
                                                isNearBottom = true
                                                onSendPrompt(queuedText, true)
                                            }
                                        )
                                        .id("queued-\(idx)")
                                    }

                                    if !terminalError.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        FaultCalloutBar(
                                            title: nil,
                                            message: terminalError,
                                            onDismiss: onDismissError
                                        )
                                    }

                                    Color.clear
                                        .frame(height: 1)
                                        .padding(.top, 12)
                                        .id(ThreadAnchor.bottom)
                                        .background(
                                            GeometryReader { geo in
                                                Color.clear.preference(
                                                    key: BottomAnchorMaxYKey.self,
                                                    value: geo.frame(in: .named(ThreadSpace.scroll)).maxY
                                                )
                                            }
                                        )
                                }
                                .padding(.top, 20)
                                .frame(width: colWidth, alignment: .leading)
                                .frame(maxWidth: .infinity)
                            }
                        }
                        .quietScrollbars()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .coordinateSpace(.named(ThreadSpace.scroll))
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(
                                key: ViewportHeightKey.self,
                                value: geo.size.height
                            )
                        }
                    )
                    .onPreferenceChange(ViewportHeightKey.self) { value in
                        viewportHeight = value
                        updateNearBottom()
                    }
                    .onPreferenceChange(BottomAnchorMaxYKey.self) { value in
                        bottomAnchorMaxY = value
                        updateNearBottom()
                    }
                    .onAppear {
                        isNearBottom = true
                        scrollToBottomDeferred(proxy: proxy)
                    }
                    .onChange(of: session.id) { _, _ in
                        isNearBottom = true
                        bottomAnchorMaxY = 0
                        expandedWorkBlocks.removeAll()
                        expandedSteps.removeAll()
                        expandedPeerTurns.removeAll()
                        expandedTaskIds.removeAll()
                        isLiveWorkExpanded = false
                        isRunningTasksExpanded = false
                        scrollToBottomDeferred(proxy: proxy)
                    }
                    .onChange(of: lastScrollSignature) { _, _ in
                        if isNearBottom {
                            scrollToBottom(proxy: proxy, animated: false)
                        }
                    }
                    .overlay(alignment: .bottom) {
                        scrollBottomFade(proxy: proxy)
                    }

                    composerDock(proxy: proxy, colWidth: colWidth)
                        .zIndex(5)
                }
                .background(LapisTheme.stageBg)
            }
        }
    }

    private func computeColumnWidth(availableWidth: CGFloat, widthPercent: CGFloat) -> CGFloat {
        let horizontalMargin: CGFloat = 48
        let maxFitting = max(280, availableWidth - horizontalMargin)
        let pct = max(40, min(100, widthPercent)) / 100.0
        let desired = min(980, max(480, availableWidth * pct))
        return min(maxFitting, desired)
    }

    // MARK: - Scroll Bottom Fade (Clears Right Scrollbar Lane) & Composer Dock

    @ViewBuilder
    private func scrollBottomFade(proxy: ScrollViewProxy) -> some View {
        ZStack(alignment: .bottom) {
            // Keep the right 10pt overlay scrollbar lane clear so the thin thumb stays crisp.
            LinearGradient(
                colors: [LapisTheme.stageBg.opacity(0), LapisTheme.stageBg],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(maxWidth: .infinity)
            .frame(height: 24)
            .padding(.trailing, 10)
            .allowsHitTesting(false)

            if !isNearBottom && (!items.isEmpty || showLiveStrip) {
                Button {
                    isNearBottom = true
                    scrollToBottom(proxy: proxy, animated: true)
                } label: {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(LapisTheme.textPrimary)
                        .frame(width: 28, height: 28)
                        .background(LapisTheme.cardBg.opacity(0.96))
                        .clipShape(Circle())
                        .overlay(
                            Circle()
                                .stroke(LapisTheme.hairline, lineWidth: 1)
                        )
                        .shadow(color: Color.black.opacity(LapisTheme.isLight ? 0.12 : 0.35), radius: 8, y: 3)
                }
                .buttonStyle(.plain)
                .help("Scroll to latest")
                .padding(.bottom, 8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.24, dampingFraction: 0.86), value: isNearBottom)
    }

    @ViewBuilder
    private func composerDock(proxy: ScrollViewProxy, colWidth: CGFloat) -> some View {
        ComposerView(
            session: session,
            promptHistory: promptHistory,
            slashCommands: slashCommands,
            harnessCatalog: harnessCatalog,
            onSendPrompt: { prompt, sendNow in
                isNearBottom = true
                onSendPrompt(prompt, sendNow)
                scrollToBottom(proxy: proxy, animated: true)
            },
            onAcceptOffer: onAcceptOffer,
            onJumpNextAttention: onJumpNextAttention,
            onToggleView: onToggleView,
            onSelectModel: onSelectModel,
            onSwitchHarness: onSwitchHarness,
            onStop: onStop,
            isActiveSession: isActiveSession
        )
        .frame(width: colWidth)
        .padding(.top, 4)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .background(LapisTheme.stageBg)
    }

    private func updateNearBottom() {
        guard viewportHeight > 0, bottomAnchorMaxY > 0 else { return }
        let near = bottomAnchorMaxY <= viewportHeight + 72
        if near != isNearBottom {
            isNearBottom = near
        }
    }

    private func scrollToBottomDeferred(proxy: ScrollViewProxy) {
        let targetId: AnyHashable = {
            if !terminalError.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || showLiveStrip {
                return AnyHashable(ThreadAnchor.bottom)
            }
            if let lastRow = parsedTranscript.rows.last {
                return AnyHashable(lastRow.id)
            }
            return AnyHashable(ThreadAnchor.bottom)
        }()
        proxy.scrollTo(targetId, anchor: .bottom)
        Task { @MainActor in
            await Task.yield()
            if isNearBottom {
                proxy.scrollTo(ThreadAnchor.bottom, anchor: .bottom)
            }
        }
    }

    private func scrollToBottom(proxy: ScrollViewProxy, animated: Bool) {
        if animated {
            withAnimation(.easeOut(duration: 0.2)) {
                proxy.scrollTo(ThreadAnchor.bottom, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(ThreadAnchor.bottom, anchor: .bottom)
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 12) {
            HarnessMark(harness: session.harness, size: 26, tint: LapisTheme.textTertiary)

            VStack(spacing: 4) {
                Text(session.title.isEmpty ? "Ready" : session.title)
                    .font(LapisTheme.readingFont(size: 15, weight: .semibold))
                    .foregroundStyle(LapisTheme.textPrimary)

                if !session.model.isEmpty {
                    EffortAuraText(
                        text: session.model,
                        effort: session.effort,
                        fontSize: 12
                    )
                }
            }

            Text("Send a message below or switch to Terminal.")
                .font(LapisTheme.readingFont(size: 13.5, weight: .regular))
                .foregroundStyle(LapisTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 80)
    }

    // MARK: - Row Rendering

    @ViewBuilder
    private func rowView(_ row: ThreadRow, colWidth: CGFloat) -> some View {
        switch row {
        case .prompt(let item):
            UserPromptBubble(
                text: item.text,
                steered: item.steered,
                maxWidth: colWidth * 0.8
            )

        case .workBlock(let group):
            WorkBlockFoldView(
                group: group,
                isExpanded: expandedWorkBlocks.contains(group.id),
                expandedSteps: $expandedSteps,
                onToggle: {
                    withAnimation(.easeOut(duration: 0.16)) {
                        if expandedWorkBlocks.contains(group.id) {
                            expandedWorkBlocks.remove(group.id)
                        } else {
                            expandedWorkBlocks.insert(group.id)
                        }
                    }
                }
            )

        case .reply(let item):
            MarkdownContentView(text: item.text)

        case .media(let item):
            if let path = item.mediaPath, !path.isEmpty {
                MediaPlaybackView(path: path, caption: item.text)
            } else {
                Text(item.text)
                    .font(LapisTheme.codeFont(size: 12.5, weight: .regular))
                    .foregroundStyle(LapisTheme.textSecondary)
            }

        case .error(let item):
            FaultCalloutBar(
                title: item.title.isEmpty ? nil : item.title,
                message: item.text,
                onDismiss: nil
            )

        case .peerTurn(let peer):
            PeerTurnFoldView(
                group: peer,
                colWidth: colWidth,
                isExpanded: expandedPeerTurns.contains(peer.id),
                expandedWorkBlocks: $expandedWorkBlocks,
                expandedSteps: $expandedSteps,
                onToggle: {
                    withAnimation(.easeOut(duration: 0.16)) {
                        if expandedPeerTurns.contains(peer.id) {
                            expandedPeerTurns.remove(peer.id)
                        } else {
                            expandedPeerTurns.insert(peer.id)
                        }
                    }
                }
            )
        }
    }
}

// MARK: - User Prompt Bubble

private struct UserPromptBubble: View {
    let text: String
    let steered: Bool
    let maxWidth: CGFloat

    @State private var isHovered = false
    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    private var fontSize: CGFloat {
        LapisThemeStore.shared.effectiveReadingSize
    }

    var body: some View {
        HStack {
            Spacer(minLength: 32)

            VStack(alignment: .trailing, spacing: 4) {
                ZStack(alignment: .topTrailing) {
                    Text(text)
                        .font(LapisTheme.readingFont(size: fontSize, weight: .regular))
                        .foregroundStyle(LapisTheme.textPrimary)
                        .lineSpacing(4.5)
                        .textSelection(.enabled)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(LapisTheme.cardBg)
                        .clipShape(RoundedRectangle(cornerRadius: 15))
                        .frame(maxWidth: maxWidth, alignment: .trailing)

                    if isHovered || copied {
                        Button {
                            copyText()
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 9.5, weight: .medium))
                                if copied {
                                    Text("Copied")
                                        .font(.system(size: 10, weight: .medium))
                                }
                            }
                            .foregroundStyle(copied ? LapisTheme.added : LapisTheme.textSecondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(LapisTheme.stageBg.opacity(0.9))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay(
                                RoundedRectangle(cornerRadius: 4)
                                    .stroke(LapisTheme.hairline, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .offset(x: -6, y: 6)
                        .transition(.opacity)
                    }
                }
                .onHover { hovering in
                    withAnimation(.easeInOut(duration: 0.14)) {
                        isHovered = hovering
                    }
                }

                if steered {
                    Text("Steered")
                        .font(LapisTheme.readingFont(size: 11, weight: .regular))
                        .foregroundStyle(LapisTheme.textTertiary)
                        .padding(.trailing, 6)
                }
            }
        }
    }

    private func copyText() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)

        resetTask?.cancel()
        withAnimation(.easeOut(duration: 0.14)) {
            copied = true
        }
        resetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.18)) {
                copied = false
            }
        }
    }
}

private struct QueuedPromptRow: View {
    let text: String
    let maxBubbleWidth: CGFloat
    let onSendNow: () -> Void

    private var fontSize: CGFloat {
        LapisThemeStore.shared.effectiveReadingSize
    }

    var body: some View {
        HStack {
            Spacer(minLength: 32)

            VStack(alignment: .trailing, spacing: 4) {
                Text(text)
                    .font(LapisTheme.readingFont(size: fontSize, weight: .regular))
                    .foregroundStyle(LapisTheme.textPrimary)
                    .lineSpacing(4.5)
                    .textSelection(.enabled)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(LapisTheme.cardBg)
                    .clipShape(RoundedRectangle(cornerRadius: 15))
                    .opacity(0.6)
                    .frame(maxWidth: maxBubbleWidth, alignment: .trailing)

                Button {
                    onSendNow()
                } label: {
                    Text("Queued · Send now")
                        .font(LapisTheme.readingFont(size: 11.5, weight: .medium))
                        .foregroundStyle(LapisTheme.accent)
                }
                .buttonStyle(.plain)
                .padding(.trailing, 6)
            }
        }
    }
}

// MARK: - Peer Turn Folding

private struct PeerTurnFoldView: View {
    let group: PeerTurnGroup
    let colWidth: CGFloat
    let isExpanded: Bool
    @Binding var expandedWorkBlocks: Set<String>
    @Binding var expandedSteps: Set<String>
    let onToggle: () -> Void

    private var innerRows: [ThreadRow] {
        buildThreadRows(items: group.items, isSessionWorking: false).rows
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onToggle) {
                HStack(spacing: 6) {
                    Text("From \(group.from)")
                        .font(LapisTheme.readingFont(size: 12.5, weight: .medium))
                        .foregroundStyle(LapisTheme.textSecondary)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .foregroundStyle(LapisTheme.textTertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                HStack(alignment: .top, spacing: 12) {
                    Rectangle()
                        .fill(LapisTheme.hairline)
                        .frame(width: 1)

                    VStack(alignment: .leading, spacing: 12) {
                        if let prompt = group.prompt {
                            Text(prompt.text)
                                .font(LapisTheme.readingFont(size: 13.5, weight: .regular))
                                .foregroundStyle(LapisTheme.textSecondary)
                                .lineSpacing(4)
                                .textSelection(.enabled)
                                .frame(maxWidth: colWidth - 16, alignment: .leading)
                        }

                        ForEach(innerRows) { row in
                            switch row {
                            case .prompt(let item):
                                Text(item.text)
                                    .font(LapisTheme.readingFont(size: 13.5, weight: .regular))
                                    .foregroundStyle(LapisTheme.textSecondary)
                                    .textSelection(.enabled)
                            case .workBlock(let work):
                                WorkBlockFoldView(
                                    group: work,
                                    isExpanded: expandedWorkBlocks.contains(work.id),
                                    expandedSteps: $expandedSteps,
                                    onToggle: {
                                        withAnimation(.easeOut(duration: 0.16)) {
                                            if expandedWorkBlocks.contains(work.id) {
                                                expandedWorkBlocks.remove(work.id)
                                            } else {
                                                expandedWorkBlocks.insert(work.id)
                                            }
                                        }
                                    }
                                )
                            case .reply(let item):
                                MarkdownContentView(text: item.text)
                            case .media(let item):
                                if let path = item.mediaPath, !path.isEmpty {
                                    MediaPlaybackView(path: path, caption: item.text)
                                }
                            case .error(let item):
                                FaultCalloutBar(
                                    title: item.title.isEmpty ? nil : item.title,
                                    message: item.text,
                                    onDismiss: nil
                                )
                            case .peerTurn:
                                EmptyView()
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, 4)
            }
        }
    }
}

// MARK: - Finished Work Block Folding & Step Rows

private struct WorkBlockFoldView: View {
    let group: WorkBlockGroup
    let isExpanded: Bool
    @Binding var expandedSteps: Set<String>
    let onToggle: () -> Void

    private var headerTitle: String {
        if group.totalDurationMs > 0 {
            return "Worked for \(formatDurationMs(group.totalDurationMs))"
        }
        return "Worked"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: onToggle) {
                HStack(spacing: 6) {
                    Text(headerTitle)
                        .font(LapisTheme.readingFont(size: LapisTheme.store.threadMetaSize, weight: .medium))
                        .foregroundStyle(LapisTheme.textSecondary)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .foregroundStyle(LapisTheme.textTertiary)

                    if !group.summary.isEmpty {
                        Text(group.summary)
                            .font(LapisTheme.readingFont(size: LapisTheme.store.threadMetaSize, weight: .regular))
                            .foregroundStyle(LapisTheme.textTertiary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(group.steps) { step in
                        StepRowView(
                            item: step,
                            isExpanded: expandedSteps.contains(step.id),
                            onToggle: {
                                withAnimation(.easeOut(duration: 0.14)) {
                                    if expandedSteps.contains(step.id) {
                                        expandedSteps.remove(step.id)
                                    } else {
                                        expandedSteps.insert(step.id)
                                    }
                                }
                            }
                        )
                    }
                }
                .padding(.leading, 4)
                .transition(.opacity)
            }
        }
    }
}

private struct StepRowView: View {
    let item: TranscriptItem
    let isExpanded: Bool
    let onToggle: () -> Void

    private var category: StepCategory {
        classifyStep(item)
    }

    private var verb: String {
        switch category {
        case .thinking: return "Thought"
        case .command: return "Ran"
        case .edit: return "Edited"
        case .read: return "Read"
        case .search: return "Searched"
        case .web: return "Fetched"
        case .subagent: return "Subagent"
        case .tool:
            let name = item.toolName.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? "Tool" : name
        }
    }

    private var targetText: String {
        let rawTitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rawTitle.isEmpty {
            return rawTitle
        }
        let firstLine = item.text
            .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
            .first
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return firstLine
    }

    private var hasDetail: Bool {
        !item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !item.diffPreview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                if hasDetail {
                    onToggle()
                }
            } label: {
                HStack(spacing: 8) {
                    StepKindMark(category: category)
                        .frame(width: 10, height: 10)

                    Text(verb)
                        .font(LapisTheme.readingFont(size: 12, weight: .regular))
                        .foregroundStyle(LapisTheme.textSecondary)

                    if !targetText.isEmpty && targetText.lowercased() != verb.lowercased() {
                        Text(targetText)
                            .font(LapisTheme.codeFont(size: 11.5, weight: .regular))
                            .foregroundStyle(LapisTheme.textPrimary.opacity(0.84))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    if item.addedLines > 0 {
                        Text("+\(item.addedLines)")
                            .font(LapisTheme.codeFont(size: 11, weight: .regular))
                            .monospacedDigit()
                            .foregroundStyle(LapisTheme.added)
                    }

                    if item.removedLines > 0 {
                        Text("−\(item.removedLines)")
                            .font(LapisTheme.codeFont(size: 11, weight: .regular))
                            .monospacedDigit()
                            .foregroundStyle(LapisTheme.removed)
                    }

                    Spacer(minLength: 6)

                    if item.durationMs > 0 {
                        Text(formatDurationMs(item.durationMs))
                            .font(LapisTheme.codeFont(size: 11, weight: .regular))
                            .monospacedDigit()
                            .foregroundStyle(LapisTheme.textTertiary)
                    }

                    if hasDetail {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .foregroundStyle(LapisTheme.textTertiary)
                    }
                }
                .frame(minHeight: 21)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded && hasDetail {
                StepDetailView(item: item)
                    .padding(.leading, 14)
                    .padding(.bottom, 4)
                    .transition(.opacity)
            }
        }
    }
}

private struct StepKindMark: View {
    let category: StepCategory

    var body: some View {
        switch category {
        case .thinking:
            Circle()
                .stroke(LapisTheme.textTertiary, lineWidth: 1.2)
                .frame(width: 6, height: 6)
        case .edit:
            RoundedRectangle(cornerRadius: 1.5)
                .fill(LapisTheme.accent.opacity(0.85))
                .frame(width: 6, height: 6)
        case .subagent:
            Rectangle()
                .fill(LapisTheme.activity)
                .frame(width: 5, height: 5)
                .rotationEffect(.degrees(45))
        case .command, .read, .search, .web, .tool:
            Circle()
                .fill(LapisTheme.textTertiary)
                .frame(width: 5, height: 5)
        }
    }
}

private struct StepDetailView: View {
    let item: TranscriptItem

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Rectangle()
                .fill(LapisTheme.hairline)
                .frame(width: 1)

            Group {
                if !item.diffPreview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    UnifiedDiffPreview(diff: item.diffPreview)
                } else if item.kind == .thinking {
                    Text(item.text)
                        .font(LapisTheme.readingFont(size: 12.5, weight: .regular))
                        .foregroundStyle(LapisTheme.textSecondary)
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ScrollView(.horizontal, showsIndicators: true) {
                        Text(item.text)
                            .font(LapisTheme.codeFont(size: 11.5, weight: .regular))
                            .foregroundStyle(LapisTheme.textSecondary)
                            .lineSpacing(3.5)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .quietScrollbars()
                    }
                }
            }
        }
    }
}

private struct UnifiedDiffPreview: View {
    let diff: String

    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(Array(diff.split(separator: "\n", omittingEmptySubsequences: false).enumerated()), id: \.offset) { _, rawLine in
                    let line = String(rawLine)
                    Text(line.isEmpty ? " " : line)
                        .font(LapisTheme.codeFont(size: 11.5, weight: .regular))
                        .foregroundStyle(lineColor(for: line))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(lineBackground(for: line))
                }
            }
            .textSelection(.enabled)
            .quietScrollbars()
        }
        .padding(.vertical, 4)
        .background(LapisTheme.codeBg)
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    private func lineColor(for line: String) -> Color {
        if line.hasPrefix("+") && !line.hasPrefix("+++") {
            return LapisTheme.added
        }
        if line.hasPrefix("-") && !line.hasPrefix("---") {
            return LapisTheme.removed
        }
        if line.hasPrefix("@@") {
            return LapisTheme.accent.opacity(0.85)
        }
        return LapisTheme.textSecondary
    }

    private func lineBackground(for line: String) -> Color {
        if line.hasPrefix("+") && !line.hasPrefix("+++") {
            return LapisTheme.added.opacity(0.08)
        }
        if line.hasPrefix("-") && !line.hasPrefix("---") {
            return LapisTheme.removed.opacity(0.08)
        }
        return .clear
    }
}

// MARK: - Live Working Header & Subagent Strip

private struct LiveWorkingSection: View {
    let isWorking: Bool
    let workStartedAtMs: UInt64
    let activeStepCount: UInt32
    let liveThought: String
    let trailingSteps: [TranscriptItem]
    let runningTasks: [RunningTaskInfo]
    @Binding var isWorkExpanded: Bool
    @Binding var isTasksExpanded: Bool
    @Binding var expandedSteps: Set<String>
    @Binding var expandedTaskIds: Set<String>

    private var stepTotal: Int {
        max(Int(activeStepCount), trailingSteps.count)
    }

    private var trimmedThought: String {
        liveThought.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canExpandWork: Bool {
        !trailingSteps.isEmpty || !trimmedThought.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isWorking || !trailingSteps.isEmpty || !trimmedThought.isEmpty {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let elapsedSec = elapsedSeconds(sinceMs: workStartedAtMs, now: context.date)
                    Button {
                        if canExpandWork {
                            withAnimation(.easeOut(duration: 0.16)) {
                                isWorkExpanded.toggle()
                            }
                        }
                    } label: {
                        HStack(spacing: 7) {
                            PulsingActivityDot(color: LapisTheme.activity, active: isWorking)

                            Text(workingHeadline(elapsedSec: elapsedSec, steps: stepTotal))
                                .font(LapisTheme.readingFont(size: LapisTheme.store.threadMetaSize, weight: .regular))
                                .monospacedDigit()
                                .foregroundStyle(LapisTheme.textSecondary)

                            if canExpandWork {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .rotationEffect(.degrees(isWorkExpanded ? 90 : 0))
                                    .foregroundStyle(LapisTheme.textTertiary)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                if !isWorkExpanded && !trimmedThought.isEmpty {
                    Text(trimmedThought)
                        .font(LapisTheme.readingFont(size: max(12.5, LapisTheme.store.threadMetaSize - 1), weight: .regular))
                        .foregroundStyle(LapisTheme.textSecondary.opacity(0.85))
                        .lineLimit(2)
                        .lineSpacing(3)
                        .padding(.leading, 13)
                }

                if isWorkExpanded {
                    VStack(alignment: .leading, spacing: 2) {
                        if !trimmedThought.isEmpty && !trailingSteps.contains(where: { $0.kind == .thinking }) {
                            HStack(alignment: .top, spacing: 8) {
                                StepKindMark(category: .thinking)
                                    .frame(width: 10, height: 10)
                                    .padding(.top, 5)
                                Text(trimmedThought)
                                    .font(LapisTheme.readingFont(size: 12.5, weight: .regular))
                                    .foregroundStyle(LapisTheme.textSecondary)
                                    .lineSpacing(3.5)
                                    .textSelection(.enabled)
                            }
                            .padding(.vertical, 2)
                        }

                        ForEach(trailingSteps) { step in
                            StepRowView(
                                item: step,
                                isExpanded: expandedSteps.contains(step.id),
                                onToggle: {
                                    withAnimation(.easeOut(duration: 0.14)) {
                                        if expandedSteps.contains(step.id) {
                                            expandedSteps.remove(step.id)
                                        } else {
                                            expandedSteps.insert(step.id)
                                        }
                                    }
                                }
                            )
                        }
                    }
                    .padding(.leading, 4)
                }
            }

            if !runningTasks.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    if runningTasks.count > 4 && !isTasksExpanded {
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) {
                                isTasksExpanded = true
                            }
                        } label: {
                            HStack(spacing: 7) {
                                PulsingActivityDot(color: LapisTheme.activity, active: true)
                                Text("\(runningTasks.count) subagents running")
                                    .font(LapisTheme.readingFont(size: 12.5, weight: .regular))
                                    .foregroundStyle(LapisTheme.textSecondary)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(LapisTheme.textTertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        if runningTasks.count > 4 {
                            Button {
                                withAnimation(.easeOut(duration: 0.16)) {
                                    isTasksExpanded = false
                                }
                            } label: {
                                HStack(spacing: 7) {
                                    PulsingActivityDot(color: LapisTheme.activity, active: true)
                                    Text("\(runningTasks.count) subagents running")
                                        .font(LapisTheme.readingFont(size: 12.5, weight: .regular))
                                        .foregroundStyle(LapisTheme.textSecondary)
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(LapisTheme.textTertiary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }

                        ForEach(runningTasks) { task in
                            RunningTaskStripRow(
                                task: task,
                                isExpanded: expandedTaskIds.contains(task.id),
                                onToggle: {
                                    withAnimation(.easeOut(duration: 0.14)) {
                                        if expandedTaskIds.contains(task.id) {
                                            expandedTaskIds.remove(task.id)
                                        } else {
                                            expandedTaskIds.insert(task.id)
                                        }
                                    }
                                }
                            )
                            .padding(.leading, runningTasks.count > 4 ? 12 : 0)
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 2)
    }

    private func workingHeadline(elapsedSec: Int?, steps: Int) -> String {
        var parts: [String] = [isWorking ? "Working" : "Worked"]
        if let elapsedSec {
            parts.append(formatDurationSeconds(elapsedSec))
        }
        if steps > 0 {
            parts.append("\(steps) \(steps == 1 ? "step" : "steps")")
        }
        return parts.joined(separator: " · ")
    }
}

private struct RunningTaskStripRow: View {
    let task: RunningTaskInfo
    let isExpanded: Bool
    let onToggle: () -> Void

    private var kindLabel: String {
        switch task.kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "subagent": return "Subagent"
        case "monitor": return "Monitor"
        case "background": return "Background"
        case "": return "Task"
        default: return task.kind.capitalized
        }
    }

    private var hasDetail: Bool {
        !task.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !task.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let elapsedSec = elapsedSeconds(sinceMs: task.startedAtMs, now: context.date)
                Button {
                    if hasDetail {
                        onToggle()
                    }
                } label: {
                    HStack(spacing: 7) {
                        PulsingActivityDot(
                            color: LapisTheme.activity,
                            active: task.status.lowercased() == "running"
                        )

                        Text(taskSummaryText(elapsedSec: elapsedSec))
                            .font(LapisTheme.readingFont(size: 12.5, weight: .regular))
                            .monospacedDigit()
                            .foregroundStyle(LapisTheme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        if hasDetail {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                                .foregroundStyle(LapisTheme.textTertiary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if isExpanded && hasDetail {
                HStack(alignment: .top, spacing: 10) {
                    Rectangle()
                        .fill(LapisTheme.hairline)
                        .frame(width: 1)

                    VStack(alignment: .leading, spacing: 2) {
                        if !task.model.isEmpty {
                            Text(task.model)
                                .font(LapisTheme.codeFont(size: 11, weight: .regular))
                                .foregroundStyle(LapisTheme.textTertiary)
                        }
                        if !task.subtitle.isEmpty {
                            Text(task.subtitle)
                                .font(LapisTheme.readingFont(size: 12, weight: .regular))
                                .foregroundStyle(LapisTheme.textSecondary)
                                .lineLimit(4)
                        }
                    }
                }
                .padding(.leading, 12)
            }
        }
    }

    private func taskSummaryText(elapsedSec: Int?) -> String {
        var parts: [String] = [kindLabel]
        let cleanTitle = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTitle.isEmpty {
            parts.append(cleanTitle)
        }
        if task.stepCount > 0 {
            parts.append("\(task.stepCount) \(task.stepCount == 1 ? "step" : "steps")")
        }
        if let elapsedSec {
            parts.append(formatDurationSeconds(elapsedSec))
        }
        return parts.joined(separator: " · ")
    }
}

private struct PulsingActivityDot: View {
    let color: Color
    let active: Bool

    @State private var pulse = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 6, height: 6)
            .opacity(active ? (pulse ? 0.45 : 1.0) : 0.7)
            .onAppear {
                guard active else { return }
                withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            }
            .onChange(of: active) { _, isActive in
                if isActive {
                    withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                        pulse = true
                    }
                } else {
                    withAnimation(.easeOut(duration: 0.2)) {
                        pulse = false
                    }
                }
            }
    }
}

// MARK: - Fault / Terminal Error Callout

private struct FaultCalloutBar: View {
    let title: String?
    let message: String
    let onDismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Rectangle()
                .fill(LapisTheme.fault)
                .frame(width: 2)

            VStack(alignment: .leading, spacing: 3) {
                if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(title)
                        .font(LapisTheme.codeFont(size: 12, weight: .semibold))
                        .foregroundStyle(LapisTheme.fault)
                }

                Text(message)
                    .font(LapisTheme.codeFont(size: 12, weight: .regular))
                    .foregroundStyle(LapisTheme.textPrimary)
                    .lineSpacing(3.5)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(LapisTheme.textTertiary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help("Dismiss error")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(LapisTheme.fault.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

// MARK: - Grouping, Work Summary & Duration Helpers

private enum ThreadRow: Identifiable, Equatable {
    case prompt(TranscriptItem)
    case workBlock(WorkBlockGroup)
    case reply(TranscriptItem)
    case media(TranscriptItem)
    case error(TranscriptItem)
    case peerTurn(PeerTurnGroup)

    var id: String {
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

private struct WorkBlockGroup: Identifiable, Equatable {
    let id: String
    let steps: [TranscriptItem]
    let summary: String
    let totalDurationMs: UInt64
}

private struct PeerTurnGroup: Identifiable, Equatable {
    let id: String
    let from: String
    let prompt: TranscriptItem?
    let items: [TranscriptItem]
}

private struct ParsedThreadTranscript {
    let rows: [ThreadRow]
    let trailingActiveSteps: [TranscriptItem]
}

private func buildThreadRows(items: [TranscriptItem], isSessionWorking: Bool) -> ParsedThreadTranscript {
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

private enum StepCategory {
    case thinking
    case command
    case edit
    case read
    case search
    case web
    case subagent
    case tool
}

private func classifyStep(_ item: TranscriptItem) -> StepCategory {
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

func workSummary(_ steps: [TranscriptItem]) -> String {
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

private func elapsedSeconds(sinceMs: UInt64, now: Date) -> Int? {
    guard sinceMs > 0 else { return nil }
    let nowMs = UInt64(max(0, now.timeIntervalSince1970 * 1000.0))
    guard nowMs >= sinceMs else { return 0 }
    return Int((nowMs - sinceMs) / 1000)
}

private func formatDurationSeconds(_ seconds: Int) -> String {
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

private func formatDurationMs(_ ms: UInt64) -> String {
    if ms < 1000 {
        return "\(ms)ms"
    }
    return formatDurationSeconds(Int(ms / 1000))
}

// MARK: - Preference Keys & Anchors

private enum ThreadSpace {
    static let scroll = "lapis-thread-scroll"
}

private enum ThreadAnchor {
    static let bottom = "lapis-thread-bottom-anchor"
}

private struct ViewportHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct BottomAnchorMaxYKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}
