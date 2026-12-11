import AppKit
import LapisKit
import SwiftUI

extension ContentView {
    // MARK: - Modal Overlay Router

    @ViewBuilder
    func modalOverlay(for modal: ActiveModal) -> some View {
        ZStack {
            Color.black.opacity(0.46)
                .ignoresSafeArea()
                .onTapGesture {
                    activeModal = nil
                }

            switch modal {
            case .commands:
                VStack {
                    CommandPaletteView(
                        sessions: store.sessions.filter { $0.id != store.sideTerminalSessionId },
                        onSelectSession: { id in
                            store.selectedSessionId = id
                            activeModal = nil
                        },
                        onAction: { action in
                            activeModal = nil
                            runPaletteAction(action)
                        },
                        onDismiss: { activeModal = nil }
                    )
                    .padding(.top, 64)
                    Spacer()
                }
            case .search:
                SearchAgentsModalView(store: store, onDismiss: { activeModal = nil })
            case .resume:
                ResumeModalView(store: store, onDismiss: { activeModal = nil })
            case .settings:
                SettingsModalView(store: store, onDismiss: { activeModal = nil })
            case .tools:
                ToolsModalView(store: store, onDismiss: { activeModal = nil })
            case .usage:
                UsageModalView(store: store, onDismiss: { activeModal = nil })
            case .attention:
                AttentionModalView(store: store, onDismiss: { activeModal = nil })
            case .newAgent(let cat):
                NewAgentWizardView(store: store, defaultCategory: cat, onDismiss: { activeModal = nil })
            case .terminalPicker:
                TerminalPickerModalView(store: store, onDismiss: { activeModal = nil })
            case .categoryPrompt(let mode):
                CategoryPromptModalView(store: store, mode: mode, onDismiss: { activeModal = nil })
            }
        }
    }

    func runPaletteAction(_ action: PaletteAction) {
        switch action {
        case .newAgent:
            activeModal = .newAgent(category: store.activeCategoryName)
        case .newTerminal:
            store.spawnAgent(title: "zsh", category: store.activeCategoryName ?? "general", harness: "shell")
        case .newCategory:
            activeModal = .categoryPrompt(.createCategory(agentIdsToMove: []))
        case .resumeConversation:
            activeModal = .resume
        case .searchAgents:
            activeModal = .search
        case .toggleViewMode:
            store.toggleViewMode()
        case .toggleSidebar:
            withAnimation(.easeOut(duration: 0.14)) { showSidebar.toggle() }
            var cfg = store.config
            cfg.sidebarVisible = showSidebar
            store.saveConfig(cfg)
        case .togglePreviews:
            var cfg = store.config
            cfg.previewsVisible.toggle()
            store.saveConfig(cfg)
        case .toggleSideTerminal:
            store.toggleSideTerminal()
        case .pickTerminalMachine:
            activeModal = .terminalPicker
        case .splitRight:
            if let cur = store.selectedSessionId,
               let sib = store.sessions.first(where: { $0.id != cur && $0.id != store.sideTerminalSessionId })
            {
                tileRoot = tileRoot.splitting(targetId: cur, with: sib.id, axis: .horizontal)
                tileZoomed = false
            }
        case .splitDown:
            if let cur = store.selectedSessionId,
               let sib = store.sessions.first(where: { $0.id != cur && $0.id != store.sideTerminalSessionId })
            {
                tileRoot = tileRoot.splitting(targetId: cur, with: sib.id, axis: .vertical)
                tileZoomed = false
            }
        case .zoomTile:
            tileZoomed.toggle()
        case .findInTerminal:
            if store.selectedSession?.viewMode == "thread" { store.toggleViewMode() }
            showTerminalFind = true
        case .reopenClosed:
            store.reopenClosedSession()
        case .openSettings:
            activeModal = .settings
        case .openTools:
            activeModal = .tools
        case .openUsage:
            activeModal = .usage
        case .openAttention:
            activeModal = .attention
        case .toggleBrowser:
            if isBrowserOpen { store.openBrowser("") } else { store.openBrowser("https://localhost:3000") }
        case .switchModel:
            NotificationCenter.default.post(name: .lapisToggleModelPicker, object: store.selectedSessionId)
        case .nextAttention:
            store.jumpToNextAttention()
        case .clearPings:
            store.markAllSeen()
        case .syncMirror:
            store.syncWorkspaceMirror()
        case .textBigger:
            var cfg = store.config
            cfg.readingSize = min(32, cfg.readingSize + 1)
            cfg.terminalFontSize = min(32, cfg.terminalFontSize + 1)
            store.saveConfig(cfg)
        case .textSmaller:
            var cfg = store.config
            cfg.readingSize = max(10, cfg.readingSize - 1)
            cfg.terminalFontSize = max(10, cfg.terminalFontSize - 1)
            store.saveConfig(cfg)
        case .textReset:
            var cfg = store.config
            cfg.readingSize = 15
            cfg.terminalFontSize = 14
            store.saveConfig(cfg)
        }
    }
}
