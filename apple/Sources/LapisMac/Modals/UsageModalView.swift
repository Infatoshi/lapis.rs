import AppKit
import LapisKit
import SwiftUI

/// Token usage summary with 30-day sparkline and per-provider model breakdowns.
struct UsageModalView: View {
    @Bindable var store: WorkspaceStore
    var onDismiss: () -> Void = {}

    var body: some View {
        LapisModalShell(width: 640, height: 580, onDismiss: closeModal) {
            HStack(spacing: 8) {
                Image(systemName: "chart.bar")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(LapisTheme.accent)
                Text("Usage")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(LapisTheme.textPrimary)
            }
        } content: {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let usage = store.usageSummary {
                        HStack(spacing: 10) {
                            totalTile(title: "TODAY", value: ModalFormatters.formatTokens(usage.todayTokens))
                            totalTile(title: "LAST 30 DAYS", value: ModalFormatters.formatTokens(usage.monthTokens))
                        }

                        sparklineCard(points: usage.daily)

                        VStack(spacing: 10) {
                            ForEach(usage.providers) { provider in
                                providerCard(provider)
                            }
                        }
                    } else {
                        Text("Loading local token usage…")
                            .font(.system(size: 15))
                            .foregroundStyle(LapisTheme.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 64)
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
                    store.refreshUsage()
                } label: {
                    Text("Refresh")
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
            store.refreshUsage()
        }
    }

    private func totalTile(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(LapisTheme.textTertiary)
            Text(value)
                .font(.system(size: 22, weight: .semibold, design: .monospaced))
                .foregroundStyle(LapisTheme.textPrimary)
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

    private func sparklineCard(points: [DailyUsagePoint]) -> some View {
        let recent = Array(points.suffix(30))
        let maxTokens = max(1, recent.map(\.tokens).max() ?? 1)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("30-DAY ACTIVITY")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(LapisTheme.textTertiary)
                Spacer()
                Text("Peak \(ModalFormatters.formatTokens(maxTokens))/day")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(LapisTheme.textTertiary)
            }

            if recent.isEmpty {
                Text("No daily usage recorded yet")
                    .font(.system(size: 13.5))
                    .foregroundStyle(LapisTheme.textTertiary)
                    .frame(height: 68)
                    .frame(maxWidth: .infinity)
            } else {
                Canvas { context, size in
                    let count = recent.count
                    let gap: CGFloat = 3
                    let barWidth = max(2, (size.width - gap * CGFloat(max(0, count - 1))) / CGFloat(count))
                    for (idx, pt) in recent.enumerated() {
                        let ratio = CGFloat(pt.tokens) / CGFloat(maxTokens)
                        let barH = max(pt.tokens > 0 ? 3 : 1, ratio * (size.height - 2))
                        let x = CGFloat(idx) * (barWidth + gap)
                        let y = size.height - barH
                        let rect = CGRect(x: x, y: y, width: barWidth, height: barH)
                        let path = Path(roundedRect: rect, cornerRadius: 2)
                        let color = pt.tokens > 0 ? LapisTheme.accent.opacity(0.85) : LapisTheme.hairline
                        context.fill(path, with: .color(color))
                    }
                }
                .frame(height: 72)

                if let first = recent.first, let last = recent.last {
                    HStack {
                        Text(first.date)
                        Spacer()
                        Text(last.date)
                    }
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(LapisTheme.textTertiary)
                }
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

    private func providerCard(_ provider: ProviderUsageInfo) -> some View {
        let harnessKey = normalizedProviderHarness(provider.provider)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HarnessMark(harness: harnessKey, size: 15, tint: LapisTheme.accent)
                Text(provider.provider)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(LapisTheme.textPrimary)

                Text("\(provider.sessionsCount) \(provider.sessionsCount == 1 ? "session" : "sessions")")
                    .font(.system(size: 12.5))
                    .foregroundStyle(LapisTheme.textTertiary)

                Spacer()

                HStack(spacing: 12) {
                    Text("Today \(ModalFormatters.formatTokens(provider.todayTokens))")
                    Text("30d \(ModalFormatters.formatTokens(provider.monthTokens))")
                        .foregroundStyle(LapisTheme.textPrimary)
                }
                .font(.system(size: 13.5, design: .monospaced))
                .foregroundStyle(LapisTheme.textSecondary)
            }

            if !provider.topModels.isEmpty {
                Rectangle()
                    .fill(LapisTheme.hairline)
                    .frame(height: 1)

                VStack(spacing: 4) {
                    ForEach(Array(provider.topModels.prefix(4))) { row in
                        HStack {
                            Text(LapisTheme.displayModelName(row.model))
                                .font(.system(size: 13.5))
                                .foregroundStyle(LapisTheme.textSecondary)
                            Spacer()
                            Text(ModalFormatters.formatTokens(row.tokens))
                                .font(.system(size: 13.5, design: .monospaced))
                                .foregroundStyle(LapisTheme.textPrimary)
                        }
                    }
                }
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

    private func normalizedProviderHarness(_ name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("claude") { return "claude" }
        if lower.contains("codex") { return "codex" }
        if lower.contains("anti") || lower.contains("agy") || lower.contains("gemini") { return "agy" }
        return lower
    }

    private func closeModal() {
        onDismiss()
    }
}

// MARK: - 6. AttentionModalView (640×520)
