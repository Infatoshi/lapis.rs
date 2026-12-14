import AppKit
import LapisKit
import SwiftUI

extension EnvironmentValues {
    @Entry var workspaceModalPresented = false
}

struct ContentView: View {
    @Bindable var store: WorkspaceStore
    @Binding var activeModal: ActiveModal?
    @Binding var showSidebar: Bool
    @Binding var showTerminalFind: Bool
    @Binding var tileRoot: TileNode
    @Binding var tileZoomed: Bool

    @State var sidebarWidth: CGFloat = 264
    @State var dragStartWidth: CGFloat? = nil
    @State var browserWidth: CGFloat = 440
    @State var browserDragStartWidth: CGFloat? = nil
    @State var showTerminalModelPicker: Bool = false
    @State var phononVoice = PhononVoiceController()
    @State private var hoveredHomeAction: String?

    var themeStore: LapisThemeStore {
        LapisThemeStore.shared
    }

    var isBrowserOpen: Bool {
        !(store.browserURL?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    var body: some View {
        ZStack {
            LapisTheme.sidebarBg
                .ignoresSafeArea()

            HStack(spacing: 0) {
                if showSidebar {
                    ZStack(alignment: .top) {
                        SidebarView(
                            store: store,
                            onNewAgent: { cat in
                                activeModal = .newAgent(category: cat)
                            },
                            onNewCategory: { moveIds in
                                activeModal = .categoryPrompt(.createCategory(agentIdsToMove: moveIds))
                            },
                            onOpenSettings: {
                                activeModal = .settings
                            },
                            onOpenCommands: {
                                activeModal = .commands
                            }
                        )

                        // Invisible top drag bar behind traffic lights so dragging moves window
                        WindowDragRegion()
                            .frame(height: 34)
                    }
                    .frame(width: sidebarWidth)
                    .background(LapisTheme.sidebarBg)

                    DraggableBarrier(
                        onDragStart: { dragStartWidth = sidebarWidth },
                        onDragDelta: { dx in
                            let base = dragStartWidth ?? sidebarWidth
                            sidebarWidth = min(460, max(180, base + dx))
                        },
                        onDragEnd: {
                            dragStartWidth = nil
                            var cfg = store.config
                            cfg.sidebarWidth = UInt16(sidebarWidth)
                            store.saveConfig(cfg)
                        },
                        onDoubleClickReset: {
                            withAnimation(.easeOut(duration: 0.14)) {
                                sidebarWidth = 264
                            }
                            var cfg = store.config
                            cfg.sidebarWidth = 264
                            store.saveConfig(cfg)
                        }
                    )
                }

                // Right Stage Region: calm inset matte card with 1px hairline border & ZERO top header bar!
                VStack(spacing: 0) {
                    WindowDragRegion()
                        .frame(height: showSidebar ? 14 : 34)

                    GeometryReader { stageGeo in
                        ZStack(alignment: .trailing) {
                            HStack(spacing: 0) {
                                VStack(spacing: 0) {
                                    stageCardContent
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                                    if let err = store.lastError, !err.isEmpty {
                                        errorStrip(err)
                                    }
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(LapisTheme.stageBg)
                                .lapisStageFrame()

                                if isBrowserOpen {
                                    DraggableBarrier(
                                        onDragStart: { browserDragStartWidth = browserWidth },
                                        onDragDelta: { dx in
                                            let base = browserDragStartWidth ?? browserWidth
                                            browserWidth = min(780, max(320, base - dx))
                                        },
                                        onDragEnd: { browserDragStartWidth = nil },
                                        onDoubleClickReset: { browserWidth = 440 }
                                    )

                                    BrowserPaneView(
                                        urlString: Binding(
                                            get: { store.browserURL ?? "" },
                                            set: { store.openBrowser($0) }
                                        ),
                                        onClose: { store.openBrowser("") }
                                    )
                                    .frame(width: browserWidth)
                                    .lapisStageFrame()
                                }
                            }

                            if store.sideTerminalOpen {
                                SideTerminalDrawer(
                                    store: store,
                                    stageWidth: stageGeo.size.width,
                                    onClose: { store.toggleSideTerminal() }
                                )
                                .lapisStageFrame()
                                .transition(.move(edge: .trailing))
                                .zIndex(30)
                            }
                        }
                    }
                    .padding(.trailing, 8)
                    .padding(.leading, showSidebar ? 0 : 8)
                    .padding(.bottom, store.config.previewsVisible ? 6 : 8)

                    if store.config.previewsVisible {
                        PreviewStripView(
                            store: store,
                            onSelectSession: { id in store.selectedSessionId = id },
                            onNewAgent: { activeModal = .newAgent(category: store.activeCategoryName) }
                        )
                        .lapisStageFrame()
                        .padding(.trailing, 8)
                        .padding(.leading, showSidebar ? 0 : 8)
                        .padding(.bottom, 8)
                    }
                }
                .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
            }
            .ignoresSafeArea(.container, edges: .top)
            .environment(\.workspaceModalPresented, activeModal != nil)

            if let modal = activeModal {
                modalOverlay(for: modal)
                    .zIndex(80)
            }

            if showTerminalModelPicker, activeModal == nil, let session = store.selectedSession {
                ZStack(alignment: .bottomLeading) {
                    Color.black.opacity(0.22)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            showTerminalModelPicker = false
                        }

                    HierarchicalModelPickerPanel(
                        currentHarness: session.harness,
                        currentModel: session.model,
                        currentEffort: session.effort,
                        harnessCatalog: store.harnessCatalog,
                        onSelectModel: { m, e in store.selectModel(m, effort: e) },
                        onSwitchHarness: { h, m, e in store.switchHarness(id: session.id, harness: h, model: m, effort: e) },
                        onDismiss: { showTerminalModelPicker = false }
                    )
                    .shadow(color: Color.black.opacity(0.26), radius: 18, y: 8)
                    .padding(.leading, showSidebar ? sidebarWidth + 16 : 20)
                    .padding(.bottom, store.config.previewsVisible ? 88 : 24)
                }
                .zIndex(75)
            }

            // Phonon visual feedback lives exclusively in the prompt box gradient aura (no floating pill).
        }
        .environment(phononVoice)
        .onChange(of: activeModal) { _, modal in
            if modal != nil { showTerminalModelPicker = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: .lapisToggleModelPicker)) { _ in
            if store.selectedSession?.viewMode != "thread" {
                showTerminalModelPicker.toggle()
            } else {
                showTerminalModelPicker = false
            }
        }
        .onChange(of: store.selectedSessionId) { _, _ in
            showTerminalModelPicker = false
        }
        .onAppear {
            if store.config.sidebarWidth >= 180 && store.config.sidebarWidth <= 460 {
                sidebarWidth = CGFloat(store.config.sidebarWidth)
            }
            phononVoice.attach(store: store)
        }
        .onDisappear {
            phononVoice.detach()
        }
        .onChange(of: store.config.sidebarWidth) { _, newW in
            if dragStartWidth == nil && newW >= 180 && newW <= 460 {
                sidebarWidth = CGFloat(newW)
            }
        }
    }

    @ViewBuilder
    var stageCardContent: some View {
        if let session = store.selectedSession {
            if tileRoot.isSingleLeaf || tileZoomed {
                if session.viewMode == "thread" {
                    ThreadView(
                        session: session,
                        items: store.transcriptItems,
                        parsedTranscriptOverride: store.parsedTranscript,
                        totalItems: store.totalTranscriptItems,
                        scrollToBottomToken: store.scrollToBottomToken,
                        onLoadEarlier: { loadAll in store.loadEarlierTranscriptItems(loadAll: loadAll) },
                        runningTasks: store.runningTasks,
                        terminalError: store.terminalError,
                        liveThought: store.liveThought,
                        workStartedAtMs: store.workStartedAtMs,
                        activeStepCount: store.activeStepCount,
                        queuedPrompts: store.pendingQueuedPrompts[session.id] ?? [],
                        promptHistory: store.promptHistory[session.id] ?? [],
                        slashCommands: store.slashCommands,
                        harnessCatalog: store.harnessCatalog,
                        onSendPrompt: { text, sendNow in store.sendPrompt(text, sendNow: sendNow) },
                        onAcceptOffer: { send in store.acceptOffer(send: send) },
                        onJumpNextAttention: { store.jumpToNextAttention() },
                        onToggleView: { store.toggleViewMode() },
                        onSelectModel: { m, e in store.selectModel(m, effort: e) },
                        onSwitchHarness: { h, m, e in store.switchHarness(id: session.id, harness: h, model: m, effort: e) },
                        onStop: { store.stopSelected() },
                        onDismissError: { store.dismissTerminalError() }
                    )
                } else {
                    TileStageView(
                        store: store,
                        tileRoot: $tileRoot,
                        isZoomed: $tileZoomed,
                        showTerminalFind: $showTerminalFind
                    )
                }
            } else {
                TileStageView(
                    store: store,
                    tileRoot: $tileRoot,
                    isZoomed: $tileZoomed,
                    showTerminalFind: $showTerminalFind
                )
            }
        } else {
            emptyHomePanel
        }
    }

    var emptyHomePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Start a session")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(LapisTheme.textPrimary)
                .padding(.leading, 12)

            VStack(spacing: 4) {
                homeActionRow("New chat", shortcut: "⌘T", icon: "plus") {
                    activeModal = .newAgent(category: store.activeCategoryName)
                }
                homeActionRow("Resume a conversation", shortcut: "⌘O", icon: "clock.arrow.circlepath") {
                    activeModal = .resume
                }
                homeActionRow("Open terminal", shortcut: "⌘⇧N", icon: "terminal") {
                    store.spawnAgent(title: "zsh", category: store.activeCategoryName ?? "general", harness: "shell")
                }
                if store.closedCount > 0 {
                    homeActionRow("Reopen closed agent", shortcut: "⌘⇧T", icon: "arrow.uturn.backward") {
                        store.reopenClosedSession()
                    }
                }
            }
        }
        .frame(maxWidth: 360)
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LapisTheme.stageBg)
    }

    func homeActionRow(_ title: String, shortcut: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .foregroundStyle(LapisTheme.accent)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(LapisTheme.textPrimary)
                Spacer()
                ShortcutKeycap(label: shortcut)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .background(hoveredHomeAction == title ? LapisTheme.hoverBg : .clear,
                        in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoveredHomeAction = $0 ? title : nil }
    }

    func errorStrip(_ err: String) -> some View {
        HStack(spacing: 8) {
            Rectangle()
                .fill(LapisTheme.fault)
                .frame(width: 2, height: 14)
            Text(err)
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(LapisTheme.fault)
                .lineLimit(1)
            Spacer()
            Button {
                store.lastError = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(LapisTheme.textTertiary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(LapisTheme.codeBg)
        .overlay(alignment: .top) {
            Rectangle().fill(LapisTheme.hairline).frame(height: 1)
        }
    }

}
