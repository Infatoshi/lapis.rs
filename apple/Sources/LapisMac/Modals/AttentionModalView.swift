import AppKit
import LapisKit
import SwiftUI

/// Lists every session needing user attention or carrying pending approval requests.
struct AttentionModalView: View {
    @Bindable var store: WorkspaceStore
    var onDismiss: () -> Void = {}

    @FocusState private var navigating: Bool
    @State private var selectedIndex = 0

    private var flaggedSessions: [SessionInfo] {
        store.sessions.filter { session in
            session.id != store.sideTerminalSessionId && (!session.attentionRequests.isEmpty || session.needsMe)
        }
    }

    var body: some View {
        LapisModalShell(width: 640, height: 520, onDismiss: closeModal) {
            HStack(spacing: 8) {
                Image(systemName: "bell.badge")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(LapisTheme.accentAmber)
                Text("Attention Requests")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(LapisTheme.textPrimary)
            }
        } content: {
            ScrollView {
                VStack(spacing: 10) {
                    if flaggedSessions.isEmpty {
                        VStack(spacing: 6) {
                            Text("All clear")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(LapisTheme.textPrimary)
                            Text("No agents are waiting for approval or input right now.")
                                .font(.system(size: 13.5))
                                .foregroundStyle(LapisTheme.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 64)
                    } else {
                        ForEach(Array(flaggedSessions.enumerated()), id: \.element.id) { index, session in
                            attentionSessionCard(session)
                                .overlay {
                                    if index == selectedIndex {
                                        RoundedRectangle(cornerRadius: 8)
                                            .strokeBorder(LapisTheme.accent.opacity(0.68), lineWidth: 1)
                                            .allowsHitTesting(false)
                                    }
                                }
                                .id(index)
                        }
                    }
                }
                .padding(16)
                .quietScrollbars()
            }
            .revealSelection(selectedIndex)
            .focusable()
            .focusEffectDisabled()
            .focused($navigating)
        } footer: {
            HStack {
                Text("\(flaggedSessions.count) \(flaggedSessions.count == 1 ? "session" : "sessions") needing attention")
                    .font(.system(size: 12.5))
                    .foregroundStyle(LapisTheme.textTertiary)
                Spacer()
                Button("Close", action: closeModal)
                    .buttonStyle(.plain)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(LapisTheme.textSecondary)
            }
        }
        .onAppear { navigating = true }
        .onChange(of: flaggedSessions.map(\.id)) { _, ids in
            selectedIndex = min(selectedIndex, max(0, ids.count - 1))
        }
        .resultNavigation { delta in
            let count = flaggedSessions.count
            guard count > 0 else { return }
            selectedIndex = (selectedIndex + delta + count) % count
        }
        .onKeyPress(.return) {
            guard flaggedSessions.indices.contains(selectedIndex) else { return .ignored }
            store.selectedSessionId = flaggedSessions[selectedIndex].id
            closeModal()
            return .handled
        }
    }

    private func attentionSessionCard(_ session: SessionInfo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                HarnessMark(harness: session.harness, size: 16, tint: LapisTheme.accentAmber)

                VStack(alignment: .leading, spacing: 1) {
                    Text(store.displayTitle(for: session))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(LapisTheme.textPrimary)
                    Text(session.category)
                        .font(.system(size: 12.5))
                        .foregroundStyle(LapisTheme.textTertiary)
                }

                Spacer()

                Button {
                    store.selectedSessionId = session.id
                    closeModal()
                } label: {
                    Text("Jump to Session")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(LapisTheme.accentAmber)
                        )
                }
                .buttonStyle(.plain)
            }

            if !session.judgeReason.isEmpty {
                Text(session.judgeReason)
                    .font(.system(size: 13.5))
                    .foregroundStyle(LapisTheme.textSecondary)
            }

            ForEach(session.attentionRequests) { req in
                VStack(alignment: .leading, spacing: 6) {
                    if !req.summary.isEmpty {
                        Text(req.summary)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(LapisTheme.textPrimary)
                    }
                    if !req.command.isEmpty {
                        Text(req.command)
                            .font(.system(size: 13.5, design: .monospaced))
                            .foregroundStyle(LapisTheme.textPrimary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(LapisTheme.stageBg)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .stroke(LapisTheme.hairline, lineWidth: 1)
                            )
                    }
                    if !req.cwd.isEmpty || !req.reason.isEmpty {
                        HStack(spacing: 8) {
                            if !req.cwd.isEmpty {
                                Text(ModalFormatters.shortenedPath(req.cwd))
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(LapisTheme.textTertiary)
                            }
                            if !req.reason.isEmpty {
                                Text(req.reason)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(LapisTheme.textSecondary)
                            }
                        }
                    }
                    if !req.options.isEmpty {
                        ChipFlowLayout(spacing: 5) {
                            ForEach(req.options, id: \.self) { opt in
                                Text(opt)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(LapisTheme.textSecondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(
                                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                                            .fill(LapisTheme.stageBg)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                                            .stroke(LapisTheme.hairline, lineWidth: 1)
                                    )
                            }
                        }
                    }
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(LapisTheme.sidebarBg)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(LapisTheme.hairline, lineWidth: 1)
                )
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(LapisTheme.cardBg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(LapisTheme.hairline, lineWidth: 1)
        )
    }

    private func closeModal() {
        onDismiss()
    }
}

// MARK: - 7. TerminalPickerModalView (⌘~, 400×320)
