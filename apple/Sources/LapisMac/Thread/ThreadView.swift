import AppKit
import LapisKit
import SwiftUI
import UniformTypeIdentifiers

struct ThreadView: View {
    let session: SessionInfo
    let items: [TranscriptItem]
    var parsedTranscriptOverride: ParsedThreadTranscript? = nil
    var totalItems: Int = 0
    var scrollToBottomToken: Int = 0
    var onLoadEarlier: ((Bool) -> Void)? = nil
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
    @State private var isStageDropTargeted: Bool = false
    @State private var stageDroppedPaths: [String] = []
    @State private var visibleRowLimit: Int = 16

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
        if let override = parsedTranscriptOverride {
            return override
        }
        return buildThreadRows(items: items, isSessionWorking: isWorking)
    }

    private var earlierItemCount: Int {
        max(0, totalItems - items.count)
    }

    private func visibleRows(from allRows: [ThreadRow]) -> (rows: [ThreadRow], hiddenRowCount: Int) {
        guard visibleRowLimit > 0, allRows.count > visibleRowLimit else {
            return (allRows, 0)
        }
        let hidden = allRows.count - visibleRowLimit
        return (Array(allRows.suffix(visibleRowLimit)), hidden)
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
            let windowed = visibleRows(from: transcript.rows)
            let hasMoreEarlier = windowed.hiddenRowCount > 0 || (earlierItemCount > 0 && onLoadEarlier != nil)

            ScrollViewReader { proxy in
                VStack(spacing: 0) {
                    ScrollView {
                        if items.isEmpty && !showLiveStrip && queuedPrompts.isEmpty && terminalError.isEmpty {
                            emptyState
                                .frame(width: colWidth)
                                .containerRelativeFrame(.vertical)
                                .frame(maxWidth: .infinity)
                                .quietScrollbars()
                        } else {
                            VStack(alignment: .leading, spacing: themeStore.turnSpacing) {
                                if hasMoreEarlier {
                                    earlierHistoryBanner(
                                        hiddenRows: windowed.hiddenRowCount,
                                        hiddenItems: earlierItemCount,
                                        onLoadMore: {
                                            if windowed.hiddenRowCount > 0 {
                                                visibleRowLimit += 24
                                            }
                                            if windowed.hiddenRowCount < 24 && earlierItemCount > 0 {
                                                onLoadEarlier?(false)
                                            }
                                        },
                                        onLoadAll: {
                                            visibleRowLimit = 0
                                            if earlierItemCount > 0 {
                                                onLoadEarlier?(true)
                                            }
                                        }
                                    )
                                    .id("earlier-history-banner")
                                }

                                ForEach(windowed.rows) { row in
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
                                    .padding(.top, 10)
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
                            .padding(.top, themeStore.turnSpacing)
                            .frame(width: colWidth, alignment: .leading)
                            .frame(maxWidth: .infinity)
                            .quietScrollbars()
                        }
                    }
                    .applyDefaultBottomScrollAnchor()
                    .id(session.id)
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
                        bottomAnchorMaxY = 0
                        scrollToBottomDeferred(proxy: proxy)
                    }
                    .onChange(of: items.isEmpty) { wasEmpty, isNowEmpty in
                        if wasEmpty && !isNowEmpty {
                            isNearBottom = true
                            scrollToBottomDeferred(proxy: proxy)
                        }
                    }
                    .onChange(of: lastScrollSignature) { _, _ in
                        if isNearBottom {
                            scrollToBottom(proxy: proxy, animated: false)
                        }
                    }
                    .onChange(of: scrollToBottomToken) { _, _ in
                        isNearBottom = true
                        scrollToBottom(proxy: proxy, animated: false)
                        Task { @MainActor in
                            await Task.yield()
                            proxy.scrollTo(ThreadAnchor.bottom, anchor: .bottom)
                            try? await Task.sleep(for: .milliseconds(50))
                            if isNearBottom {
                                proxy.scrollTo(ThreadAnchor.bottom, anchor: .bottom)
                            }
                        }
                    }
                    .overlay(alignment: .top) {
                        LinearGradient(
                            stops: [
                                .init(color: LapisTheme.stageBg, location: 0.32),
                                .init(color: LapisTheme.stageBg.opacity(0), location: 1)
                            ],
                            startPoint: .top, endPoint: .bottom
                        )
                        .frame(height: 22)
                        .padding(.trailing, 10)
                        .allowsHitTesting(false)
                    }
                    .overlay(alignment: .bottom) {
                        scrollBottomFade(proxy: proxy)
                    }

                    composerDock(proxy: proxy, colWidth: colWidth)
                        .zIndex(5)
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
                    visibleRowLimit = 16
                }
                .background(LapisTheme.stageBg)
                .overlay {
                    if isStageDropTargeted {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(LapisTheme.accent.opacity(0.65), style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                            .background(LapisTheme.accent.opacity(0.05))
                            .padding(8)
                            .allowsHitTesting(false)
                    }
                }
                .onDrop(of: [.fileURL, .image, .png, .jpeg, .tiff, .pdf, .item], isTargeted: $isStageDropTargeted) { providers in
                    ComposerView.extractDroppedProviders(providers) { paths in
                        Task { @MainActor in
                            stageDroppedPaths.append(contentsOf: paths)
                        }
                    }
                }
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
                scrollToBottom(proxy: proxy, animated: false)
            },
            onAcceptOffer: { send in
                if send {
                    isNearBottom = true
                }
                onAcceptOffer(send)
                if send {
                    scrollToBottom(proxy: proxy, animated: false)
                }
            },
            onJumpNextAttention: onJumpNextAttention,
            onToggleView: onToggleView,
            onSelectModel: onSelectModel,
            onSwitchHarness: onSwitchHarness,
            onStop: onStop,
            isActiveSession: isActiveSession,
            compactToolbar: colWidth < 425,
            externalDroppedPaths: stageDroppedPaths,
            onConsumeExternalDroppedPaths: {
                stageDroppedPaths.removeAll()
            }
        )
        .frame(width: colWidth)
        .padding(.top, 4)
        .padding(.bottom, 14)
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

    // MARK: - Earlier History Banner

    private func earlierHistoryBanner(
        hiddenRows: Int,
        hiddenItems: Int,
        onLoadMore: @escaping () -> Void,
        onLoadAll: @escaping () -> Void
    ) -> some View {
        let label: String = {
            if hiddenItems > 0 {
                return "Load earlier (\(hiddenItems + hiddenRows) more)"
            }
            return "Load earlier (\(hiddenRows) older \(hiddenRows == 1 ? "block" : "blocks"))"
        }()

        return HStack(spacing: 10) {
            Button(action: onLoadMore) {
                HStack(spacing: 6) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 12, weight: .medium))
                    Text(label)
                        .font(LapisTheme.readingFont(size: 13.5, weight: .medium))
                }
                .foregroundStyle(LapisTheme.textSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(LapisTheme.cardBg.opacity(0.9))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(LapisTheme.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)

            Button(action: onLoadAll) {
                Text("Load all")
                    .font(LapisTheme.readingFont(size: 13, weight: .medium))
                    .foregroundStyle(LapisTheme.textTertiary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(LapisTheme.cardBg.opacity(0.6))
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(LapisTheme.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        let catalog = HierarchicalModelCatalog.resolve(harnessCatalog)
        let group = catalog.first { $0.id == HierarchicalModelCatalog.canonicalHarnessId(session.harness) }
        let name = session.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? group?.displayName ?? "New chat"
            : HierarchicalModelCatalog.displayName(for: session.model, in: catalog)
        let folder = ModalFormatters.shortenedPath(session.cwd)
        return VStack(spacing: 12) {
            HarnessMark(harness: session.harness, size: 32, tint: LapisTheme.textSecondary)
            EffortAuraText(name, effort: session.effort, fontSize: 21, weight: .semibold)
                .brightness(HierarchicalModelCatalog.effortBrightness(session.effort))
                .truncationMode(.middle)
            if !session.title.isEmpty && session.title != (session.cwd as NSString).lastPathComponent
                && session.title != session.harness && session.title != session.model {
                Text(session.title)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(LapisTheme.textPrimary)
            }
            HStack(spacing: 8) {
                Image(systemName: session.remoteHost.isEmpty ? "laptopcomputer" : "server.rack")
                Text(session.remoteHost.isEmpty ? "This Mac" : session.remoteHost)
                Text("·")
                Text(folder)
                    .font(.system(size: 14, design: .monospaced))
            }
            .font(.system(size: 14))
            .foregroundStyle(LapisTheme.textSecondary)
            .truncationMode(.middle)
        }
        .lineLimit(1)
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

private extension View {
    @ViewBuilder
    func applyDefaultBottomScrollAnchor() -> some View {
        if #available(macOS 15.0, *) {
            self.defaultScrollAnchor(.bottom)
        } else {
            self
        }
    }
}
