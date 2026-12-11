import AppKit
import LapisKit
import SwiftUI

/// Choose local Mac or an SSH host for the right-side quick terminal.
struct TerminalPickerModalView: View {
    @Bindable var store: WorkspaceStore
    var onDismiss: () -> Void = {}

    @State private var selectedIndex: Int = 0

    private var machineOptions: [(label: String, remoteHost: String)] {
        [("This Mac", "")] + store.sshHosts.map { ($0, $0) }
    }

    var body: some View {
        LapisModalShell(width: 400, height: 320, onDismiss: closeModal) {
            HStack(spacing: 8) {
                Image(systemName: "terminal")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LapisTheme.accent)
                Text("Side Terminal Machine")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(LapisTheme.textPrimary)
            }
        } content: {
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(Array(machineOptions.enumerated()), id: \.offset) { idx, item in
                        let active = idx == clampedIndex
                        Button {
                            pick(item.remoteHost)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: item.remoteHost.isEmpty ? "laptopcomputer" : "server.rack")
                                    .font(.system(size: 13))
                                    .foregroundStyle(active ? LapisTheme.accent : LapisTheme.textSecondary)
                                    .frame(width: 20)
                                Text(item.label)
                                    .font(.system(size: 13, weight: active ? .semibold : .medium))
                                    .foregroundStyle(LapisTheme.textPrimary)
                                Spacer()
                                if !item.remoteHost.isEmpty {
                                    Text("SSH")
                                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                                        .foregroundStyle(LapisTheme.textTertiary)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(active ? LapisTheme.selectedBg : Color.clear)
                            )
                            .overlay(alignment: .leading) {
                                if active {
                                    RoundedRectangle(cornerRadius: 1)
                                        .fill(LapisTheme.accent)
                                        .frame(width: 2, height: 18)
                                        .padding(.leading, 2)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
            }
        } footer: {
            HStack {
                Text("↑↓ Select   ↵ Open   Esc Close")
                    .font(.system(size: 11))
                    .foregroundStyle(LapisTheme.textTertiary)
                Spacer()
            }
        }
        .onKeyPress(.upArrow) {
            let count = machineOptions.count
            selectedIndex = (clampedIndex - 1 + count) % count
            return .handled
        }
        .onKeyPress(.downArrow) {
            let count = machineOptions.count
            selectedIndex = (clampedIndex + 1) % count
            return .handled
        }
        .onKeyPress(.return) {
            pick(machineOptions[clampedIndex].remoteHost)
            return .handled
        }
    }

    private var clampedIndex: Int {
        max(0, min(machineOptions.count - 1, selectedIndex))
    }

    private func pick(_ remoteHost: String) {
        store.toggleSideTerminal(remoteHost: remoteHost)
        closeModal()
    }

    private func closeModal() {
        onDismiss()
    }
}

// MARK: - 8. CategoryPromptModalView
