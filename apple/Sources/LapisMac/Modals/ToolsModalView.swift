import AppKit
import LapisKit
import SwiftUI

/// Probes canonical harness CLIs and displays live availability, version, and binary path.
struct ToolsModalView: View {
    @Bindable var store: WorkspaceStore
    var onDismiss: () -> Void = {}

    var body: some View {
        LapisModalShell(width: 640, height: 540, onDismiss: closeModal) {
            HStack(spacing: 8) {
                Image(systemName: "wrench.and.screwdriver")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(LapisTheme.accent)
                Text("Known Agent Commands")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(LapisTheme.textPrimary)
            }
        } content: {
            ScrollView {
                VStack(spacing: 8) {
                    if store.toolStatuses.isEmpty {
                        Text("Probing installed agent CLIs…")
                            .font(.system(size: 15))
                            .foregroundStyle(LapisTheme.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 48)
                    } else {
                        ForEach(store.toolStatuses) { tool in
                            toolCard(tool)
                        }
                    }
                }
                .padding(16)
            }
        } footer: {
            HStack {
                Text("Esc Close")
                    .font(.system(size: 12.5))
                    .foregroundStyle(LapisTheme.textTertiary)
                Spacer()
                Button {
                    store.probeTools(force: true)
                } label: {
                    Text("Check all")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(LapisTheme.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(LapisTheme.cardBg)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(LapisTheme.hairline, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .onAppear {
            store.probeTools(force: false)
        }
    }

    private func toolCard(_ tool: ToolStatusInfo) -> some View {
        let badge = statePresentation(tool.state)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                HarnessMark(harness: tool.id, size: 17, tint: LapisTheme.textPrimary)
                    .frame(width: 22)

                Text(tool.label.isEmpty ? tool.id : tool.label)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(LapisTheme.textPrimary)

                Spacer()

                Text(badge.label)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(badge.color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule(style: .continuous)
                            .fill(badge.color.opacity(0.14))
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .stroke(badge.color.opacity(0.35), lineWidth: 1)
                    )
            }

            if !tool.detail.isEmpty {
                Text(tool.detail)
                    .font(.system(size: 13.5))
                    .foregroundStyle(LapisTheme.textSecondary)
                    .lineLimit(2)
            }

            if !tool.command.isEmpty {
                Text(ModalFormatters.shortenedPath(tool.command))
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(LapisTheme.textTertiary)
                    .textSelection(.enabled)
                    .lineLimit(1)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(LapisTheme.cardBg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(LapisTheme.hairline, lineWidth: 1)
        )
    }

    private func statePresentation(_ raw: String) -> (label: String, color: Color) {
        switch raw.lowercased() {
        case "ok", "working", "present":
            return (raw.lowercased() == "present" ? "installed" : "working", LapisTheme.accentTeal)
        case "missing":
            return ("missing", LapisTheme.textTertiary)
        case "timeout":
            return ("timeout", LapisTheme.accentAmber)
        case "failed":
            return ("failed", LapisTheme.attentionCoral)
        default:
            return (raw.isEmpty ? "unknown" : raw, LapisTheme.textSecondary)
        }
    }

    private func closeModal() {
        onDismiss()
    }
}

// MARK: - 5. UsageModalView (640×580)
