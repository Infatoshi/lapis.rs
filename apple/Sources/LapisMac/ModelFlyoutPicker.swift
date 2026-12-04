import LapisKit
import SwiftUI

struct ModelFlyoutPicker: View {
    let currentHarness: String
    let currentModel: String
    let currentEffort: String
    let onSelectModel: (String, String) -> Void

    @State private var isOpen = false
    @State private var isHoveringPill = false
    @State private var hoveredRowId: String?
    @State private var activeFlyoutHarness: String?
    @State private var isHoveringFlyout = false
    @State private var clearFlyoutTask: Task<Void, Never>?

    private static let obsidianBg = Color(red: 0x12 / 255.0, green: 0x17 / 255.0, blue: 0x21 / 255.0)
    private static let popoverBorder = Color(red: 0x2A / 255.0, green: 0x36 / 255.0, blue: 0x4B / 255.0)

    private struct ModelOption: Identifiable, Equatable {
        let id: String
        let label: String
        let defaultEffort: String
    }

    private struct HarnessCatalog: Identifiable, Equatable {
        let id: String
        let displayName: String
        let models: [ModelOption]
    }

    private static let catalog: [HarnessCatalog] = [
        HarnessCatalog(
            id: "agy",
            displayName: "Antigravity",
            models: [
                ModelOption(id: "gemini-4-neon-high", label: "Gemini 4 Neon", defaultEffort: "high"),
                ModelOption(id: "gemini-4-carbon-high", label: "Gemini 4 Carbon", defaultEffort: "high"),
                ModelOption(id: "gemini-4-hydrogen-medium", label: "Gemini 4 Hydrogen", defaultEffort: "medium"),
            ]
        ),
        HarnessCatalog(
            id: "claude",
            displayName: "Claude",
            models: [
                ModelOption(id: "claude-fable-5-2", label: "Fable 5.2", defaultEffort: "high"),
                ModelOption(id: "claude-opus-5-5", label: "Opus 5.5", defaultEffort: "high"),
                ModelOption(id: "claude-sonnet-5-5", label: "Sonnet 5.5", defaultEffort: "medium"),
                ModelOption(id: "claude-haiku-4-5", label: "Haiku 4.5", defaultEffort: "low"),
            ]
        ),
        HarnessCatalog(
            id: "codex",
            displayName: "Codex",
            models: [
                ModelOption(id: "gpt-6.2-astra", label: "GPT-6.2 Astra", defaultEffort: "high"),
                ModelOption(id: "gpt-6.2-sol", label: "GPT-6.2 Sol", defaultEffort: "high"),
            ]
        ),
        HarnessCatalog(
            id: "omp",
            displayName: "OMP",
            models: [
                ModelOption(id: "deepseek-v4.1-flash", label: "DeepSeek V4.1 Flash", defaultEffort: "high"),
            ]
        ),
    ]

    private var normalizedCurrentModel: String {
        currentModel.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var primaryHarness: HarnessCatalog {
        let h = currentHarness.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let mapped: String
        switch h {
        case "agy", "antigravity": mapped = "agy"
        case "claude", "claude-code": mapped = "claude"
        case "codex": mapped = "codex"
        case "omp": mapped = "omp"
        default:
            if let inferred = Self.catalog.first(where: { cat in
                cat.models.contains { $0.id.caseInsensitiveCompare(normalizedCurrentModel) == .orderedSame }
            }) {
                return inferred
            }
            return Self.catalog[0]
        }
        return Self.catalog.first { $0.id == mapped } ?? Self.catalog[0]
    }

    private var otherHarnesses: [HarnessCatalog] {
        let primaryId = primaryHarness.id
        return Self.catalog.filter { $0.id != primaryId }
    }

    private var displayModelName: String {
        if normalizedCurrentModel.isEmpty {
            return "Model"
        }
        for group in Self.catalog {
            if let match = group.models.first(where: { $0.id.caseInsensitiveCompare(normalizedCurrentModel) == .orderedSame }) {
                return match.label
            }
        }
        return normalizedCurrentModel
    }

    var body: some View {
        Button {
            isOpen.toggle()
        } label: {
            HStack(spacing: 5) {
                HarnessMark(
                    harness: primaryHarness.id,
                    size: 12,
                    tint: LapisTheme.effortColor(currentEffort)
                )
                EffortAuraText(
                    text: displayModelName,
                    effort: currentEffort,
                    fontSize: 12
                )
                .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(LapisTheme.textTertiary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(isOpen ? LapisTheme.selectedBg : (isHoveringPill ? LapisTheme.hoverBg : LapisTheme.cardElevated))
            )
            .overlay(
                Capsule()
                    .stroke(isOpen ? Self.popoverBorder : LapisTheme.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHoveringPill = hovering
        }
        .popover(isPresented: $isOpen, arrowEdge: .top) {
            popoverContent
                .preferredColorScheme(.dark)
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
    }

    private var popoverContent: some View {
        HStack(alignment: .top, spacing: 0) {
            mainPanel
                .frame(width: 236)

            if let flyoutId = activeFlyoutHarness,
               let flyoutHarness = otherHarnesses.first(where: { $0.id == flyoutId })
            {
                Rectangle()
                    .fill(Self.popoverBorder.opacity(0.75))
                    .frame(width: 1)

                flyoutPanel(for: flyoutHarness)
                    .frame(width: 224)
                    .transition(.opacity.combined(with: .move(edge: .leading)))
            }
        }
        .background(Self.obsidianBg)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Self.popoverBorder, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.48), radius: 18, y: 8)
        .fixedSize()
        .animation(.easeOut(duration: 0.14), value: activeFlyoutHarness)
    }

    private var mainPanel: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                HarnessMark(
                    harness: primaryHarness.id,
                    size: 11,
                    tint: LapisTheme.textSecondary
                )
                Text(primaryHarness.displayName.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(LapisTheme.textTertiary)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 4)

            ForEach(primaryHarness.models) { model in
                modelRow(model)
            }

            Rectangle()
                .fill(Self.popoverBorder.opacity(0.65))
                .frame(height: 1)
                .padding(.vertical, 5)
                .padding(.horizontal, 8)

            ForEach(otherHarnesses) { harness in
                harnessFlyoutRow(harness)
            }
        }
        .padding(.bottom, 6)
    }

    private func flyoutPanel(for harness: HarnessCatalog) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                HarnessMark(
                    harness: harness.id,
                    size: 11,
                    tint: LapisTheme.textSecondary
                )
                Text(harness.displayName.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(LapisTheme.textTertiary)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 4)

            ForEach(harness.models) { model in
                modelRow(model)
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

    private func modelRow(_ model: ModelOption) -> some View {
        let isSelected = model.id.caseInsensitiveCompare(normalizedCurrentModel) == .orderedSame
        let rowKey = "model:\(model.id)"
        let isHovered = hoveredRowId == rowKey

        return Button {
            onSelectModel(model.id, model.defaultEffort)
            isOpen = false
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(LapisTheme.effortColor(model.defaultEffort))
                    .opacity(isSelected ? 1 : 0)
                    .frame(width: 12)

                Text(model.label)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                    .lineLimit(1)

                Spacer(minLength: 6)

                Circle()
                    .fill(LapisTheme.effortColor(model.defaultEffort).opacity(0.85))
                    .frame(width: 5.5, height: 5.5)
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
                scheduleFlyoutClear()
            } else if hoveredRowId == rowKey {
                hoveredRowId = nil
            }
        }
    }

    private func harnessFlyoutRow(_ harness: HarnessCatalog) -> some View {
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
}
