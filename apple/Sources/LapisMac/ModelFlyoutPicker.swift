import LapisKit
import SwiftUI

/// Borderless model trigger (`Neon ⌄`) and dynamic harness-catalog flyout picker matching real Lapis.
struct ModelFlyoutPicker: View {
    let currentHarness: String
    let currentModel: String
    let currentEffort: String
    var harnessCatalog: [HarnessCatalogEntry] = []
    let onSelectModel: (String, String) -> Void
    var onSwitchHarness: ((String, String, String) -> Void)? = nil

    @State private var isOpen = false
    @State private var isHoveringTrigger = false
    @State private var hoveredRowId: String?
    @State private var activeFlyoutHarness: String?
    @State private var isHoveringFlyout = false
    @State private var clearFlyoutTask: Task<Void, Never>?

    private struct ModelOption: Identifiable, Equatable {
        let id: String
        let label: String
        let defaultEffort: String
    }

    private struct HarnessGroup: Identifiable, Equatable {
        let id: String
        let displayName: String
        let models: [ModelOption]
    }

    private static let fallbackCatalog: [HarnessGroup] = [
        HarnessGroup(
            id: "agy",
            displayName: "Antigravity",
            models: [
                ModelOption(id: "gemini-4-neon-high", label: "Gemini 4 Neon", defaultEffort: "high"),
                ModelOption(id: "gemini-4-carbon-high", label: "Gemini 4 Carbon", defaultEffort: "high"),
                ModelOption(id: "gemini-4-hydrogen-medium", label: "Gemini 4 Hydrogen", defaultEffort: "medium"),
            ]
        ),
        HarnessGroup(
            id: "claude",
            displayName: "Claude",
            models: [
                ModelOption(id: "claude-fable-5-2", label: "Fable 5.2", defaultEffort: "high"),
                ModelOption(id: "claude-opus-5-5", label: "Opus 5.5", defaultEffort: "high"),
                ModelOption(id: "claude-sonnet-5-5", label: "Sonnet 5.5", defaultEffort: "medium"),
                ModelOption(id: "claude-haiku-4-5", label: "Haiku 4.5", defaultEffort: "low"),
            ]
        ),
        HarnessGroup(
            id: "codex",
            displayName: "Codex",
            models: [
                ModelOption(id: "gpt-6.2-astra", label: "GPT-6.2 Astra", defaultEffort: "high"),
                ModelOption(id: "gpt-6.2-sol", label: "GPT-6.2 Sol", defaultEffort: "high"),
            ]
        ),
        HarnessGroup(
            id: "omp",
            displayName: "OMP",
            models: [
                ModelOption(id: "deepseek-v4.1-flash", label: "DeepSeek V4.1 Flash", defaultEffort: "high"),
            ]
        ),
        HarnessGroup(
            id: "opencode",
            displayName: "OpenCode",
            models: [
                ModelOption(id: "anthropic/claude-opus-4-5", label: "Opus 4.5", defaultEffort: "high"),
                ModelOption(id: "openai/gpt-5.3-codex", label: "GPT-5.3 Codex", defaultEffort: "high"),
            ]
        ),
        HarnessGroup(
            id: "grok",
            displayName: "Grok",
            models: [
                ModelOption(id: "grok-4", label: "Grok 4", defaultEffort: "high"),
                ModelOption(id: "grok-3-mini", label: "Grok 3 Mini", defaultEffort: "medium"),
            ]
        ),
        HarnessGroup(
            id: "kimi",
            displayName: "Kimi",
            models: [
                ModelOption(id: "kimi-k2.5", label: "Kimi K2.5", defaultEffort: "high"),
                ModelOption(id: "kimi-k2-thinking", label: "Kimi K2 Thinking", defaultEffort: "xhigh"),
            ]
        ),
    ]

    private var resolvedCatalog: [HarnessGroup] {
        guard !harnessCatalog.isEmpty else {
            return Self.fallbackCatalog
        }

        let fallbackById = Dictionary(uniqueKeysWithValues: Self.fallbackCatalog.map { ($0.id, $0) })
        var mapped: [HarnessGroup] = []
        var seenIds: Set<String> = []

        for entry in harnessCatalog {
            let normId = Self.canonicalHarnessId(entry.id)
            guard !normId.isEmpty, !seenIds.contains(normId) else { continue }
            seenIds.insert(normId)

            let models: [ModelOption]
            if !entry.models.isEmpty {
                models = entry.models.map {
                    ModelOption(
                        id: $0.id,
                        label: $0.label.isEmpty ? LapisTheme.displayModelName($0.id) : $0.label,
                        defaultEffort: $0.defaultEffort.isEmpty ? ($0.efforts.first ?? "") : $0.defaultEffort
                    )
                }
            } else if let fallback = fallbackById[normId] {
                models = fallback.models
            } else {
                models = []
            }

            guard !models.isEmpty else { continue }
            let displayName = entry.label.isEmpty ? (fallbackById[normId]?.displayName ?? normId.capitalized) : entry.label
            mapped.append(HarnessGroup(id: normId, displayName: displayName, models: models))
        }

        return mapped.isEmpty ? Self.fallbackCatalog : mapped
    }

    private var normalizedCurrentModel: String {
        currentModel.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var primaryHarness: HarnessGroup {
        let catalog = resolvedCatalog
        let mapped = Self.canonicalHarnessId(currentHarness)
        if let match = catalog.first(where: { $0.id == mapped }) {
            return match
        }
        if !normalizedCurrentModel.isEmpty,
           let inferred = catalog.first(where: { group in
               group.models.contains { $0.id.caseInsensitiveCompare(normalizedCurrentModel) == .orderedSame }
           })
        {
            return inferred
        }
        return catalog[0]
    }

    private var otherHarnesses: [HarnessGroup] {
        let primaryId = primaryHarness.id
        return resolvedCatalog.filter { $0.id != primaryId }
    }

    private var displayModelName: String {
        if normalizedCurrentModel.isEmpty {
            return "Model"
        }
        for group in resolvedCatalog {
            if let match = group.models.first(where: { $0.id.caseInsensitiveCompare(normalizedCurrentModel) == .orderedSame }) {
                let short = LapisTheme.displayModelName(match.label)
                return short.isEmpty ? match.label : short
            }
        }
        let short = LapisTheme.displayModelName(normalizedCurrentModel)
        return short.isEmpty ? normalizedCurrentModel : short
    }

    var body: some View {
        Button {
            isOpen.toggle()
        } label: {
            HStack(spacing: 4) {
                EffortAuraText(
                    displayModelName,
                    effort: currentEffort,
                    fontSize: 12.5
                )
                .lineLimit(1)

                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(LapisTheme.textTertiary)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill((isOpen || isHoveringTrigger) ? LapisTheme.textPrimary.opacity(0.08) : .clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHoveringTrigger = hovering
        }
        .popover(isPresented: $isOpen, arrowEdge: .top) {
            popoverContent
                .preferredColorScheme(LapisTheme.isLight ? .light : .dark)
        }
        .onChange(of: isOpen) { _, open in
            if !open {
                clearFlyoutTask?.cancel()
                clearFlyoutTask = nil
                activeFlyoutHarness = nil
                hoveredRowId = nil
                isHoveringFlyout = false
            }
        }
        .help("Switch model or harness")
    }

    private var popoverContent: some View {
        HStack(alignment: .top, spacing: 0) {
            mainPanel
                .frame(width: 248)

            if let flyoutId = activeFlyoutHarness,
               let flyoutHarness = otherHarnesses.first(where: { $0.id == flyoutId })
            {
                Rectangle()
                    .fill(LapisTheme.hairline)
                    .frame(width: 1)

                flyoutPanel(for: flyoutHarness)
                    .frame(width: 236)
                    .transition(.opacity.combined(with: .move(edge: .leading)))
            }
        }
        .background(LapisTheme.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(LapisTheme.hairline, lineWidth: 1)
        )
        .fixedSize()
        .animation(.easeOut(duration: 0.14), value: activeFlyoutHarness)
    }

    private var mainPanel: some View {
        VStack(alignment: .leading, spacing: 2) {
            sectionHeader(harnessId: primaryHarness.id, title: primaryHarness.displayName)

            ForEach(primaryHarness.models) { model in
                modelRow(model, harnessId: primaryHarness.id, isSwitchingHarness: false)
            }

            if !otherHarnesses.isEmpty {
                Rectangle()
                    .fill(LapisTheme.hairline)
                    .frame(height: 1)
                    .padding(.vertical, 5)
                    .padding(.horizontal, 8)

                ForEach(otherHarnesses) { harness in
                    harnessFlyoutRow(harness)
                }
            }
        }
        .padding(.bottom, 6)
    }

    private func flyoutPanel(for harness: HarnessGroup) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            sectionHeader(harnessId: harness.id, title: harness.displayName)

            ForEach(harness.models) { model in
                modelRow(model, harnessId: harness.id, isSwitchingHarness: true)
            }

            Spacer(minLength: 0)
        }
        .padding(.bottom, 6)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHoveringFlyout = hovering
            if hovering {
                clearFlyoutTask?.cancel()
                clearFlyoutTask = nil
            } else {
                scheduleFlyoutClear()
            }
        }
    }

    private func sectionHeader(harnessId: String, title: String) -> some View {
        HStack(spacing: 6) {
            HarnessMark(
                harness: harnessId,
                size: 11,
                tint: LapisTheme.textSecondary
            )
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(LapisTheme.textTertiary)
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private func modelRow(_ model: ModelOption, harnessId: String, isSwitchingHarness: Bool) -> some View {
        let isSelected = !isSwitchingHarness
            && model.id.caseInsensitiveCompare(normalizedCurrentModel) == .orderedSame
        let rowKey = "model:\(harnessId):\(model.id)"
        let isHovered = hoveredRowId == rowKey
        let effort = model.defaultEffort

        return Button {
            if isSwitchingHarness, let onSwitchHarness {
                onSwitchHarness(harnessId, model.id, effort)
            } else {
                onSelectModel(model.id, effort)
            }
            isOpen = false
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(LapisTheme.effortColor(effort))
                    .opacity(isSelected ? 1 : 0)
                    .frame(width: 12)

                Text(model.label)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                    .lineLimit(1)

                Spacer(minLength: 6)

                if let badge = Self.effortBadgeLabel(effort) {
                    let toneColor = LapisTheme.effortColor(effort)
                    Text(badge)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(toneColor)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(toneColor.opacity(0.12))
                        )
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isHovered ? LapisTheme.hoverBg : (isSelected ? LapisTheme.selectedBg.opacity(0.65) : .clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
        .onHover { hovering in
            if hovering {
                hoveredRowId = rowKey
                if !isSwitchingHarness {
                    scheduleFlyoutClear()
                }
            } else if hoveredRowId == rowKey {
                hoveredRowId = nil
            }
        }
    }

    private func harnessFlyoutRow(_ harness: HarnessGroup) -> some View {
        let rowKey = "harness:\(harness.id)"
        let isActive = activeFlyoutHarness == harness.id
        let isHovered = hoveredRowId == rowKey

        return Button {
            clearFlyoutTask?.cancel()
            clearFlyoutTask = nil
            activeFlyoutHarness = harness.id
        } label: {
            HStack(spacing: 8) {
                HarnessMark(
                    harness: harness.id,
                    size: 13,
                    tint: isActive ? LapisTheme.textPrimary : LapisTheme.textSecondary
                )
                .frame(width: 16)

                Text(harness.displayName)
                    .font(.system(size: 12.5, weight: isActive ? .medium : .regular))
                    .foregroundStyle(isActive ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isActive ? LapisTheme.textPrimary : LapisTheme.textTertiary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isActive || isHovered ? LapisTheme.hoverBg : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
        .onHover { hovering in
            if hovering {
                hoveredRowId = rowKey
                clearFlyoutTask?.cancel()
                clearFlyoutTask = nil
                activeFlyoutHarness = harness.id
            } else {
                if hoveredRowId == rowKey {
                    hoveredRowId = nil
                }
                scheduleFlyoutClear()
            }
        }
    }

    private func scheduleFlyoutClear() {
        clearFlyoutTask?.cancel()
        clearFlyoutTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            if !isHoveringFlyout && !(hoveredRowId?.hasPrefix("harness:") ?? false) {
                activeFlyoutHarness = nil
            }
        }
    }

    private static func canonicalHarnessId(_ raw: String) -> String {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "agy", "antigravity": return "agy"
        case "claude", "claude-code", "claude code": return "claude"
        case "codex": return "codex"
        case "omp": return "omp"
        case "opencode", "open-code": return "opencode"
        case "grok": return "grok"
        case "kimi": return "kimi"
        default: return raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
    }

    private static func effortBadgeLabel(_ raw: String) -> String? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "low", "minimal": return "Low"
        case "medium", "med": return "Med"
        case "high": return "High"
        case "xhigh", "extra_high", "extra high", "extrahigh": return "XHigh"
        case "max": return "Max"
        default: return nil
        }
    }
}
