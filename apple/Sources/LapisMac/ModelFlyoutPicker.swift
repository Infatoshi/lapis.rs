import AppKit
import LapisKit
import SwiftUI

extension Notification.Name {
    static let lapisToggleModelPicker = Notification.Name("lapis.toggleModelPicker")
}

/// Four-bar stepped thinking-depth meter matching Codex's compact brightness indicator.
struct EffortBarsMeter: View {
    let effort: String
    var barWidth: CGFloat = 2
    var spacing: CGFloat = 1.5

    private var activeCount: Int {
        switch EffortTone.from(effort) {
        case .low: return 1
        case .medium: return 2
        case .high: return 3
        case .xhigh, .max: return 4
        case .none: return 0
        }
    }

    private var activeColor: Color {
        LapisTheme.effortColor(effort)
    }

    var body: some View {
        let count = activeCount
        HStack(alignment: .bottom, spacing: spacing) {
            ForEach(0..<4, id: \.self) { idx in
                let lit = idx < count
                RoundedRectangle(cornerRadius: 0.9)
                    .fill(lit ? activeColor : LapisTheme.textTertiary.opacity(0.26))
                    .frame(width: barWidth, height: CGFloat(4 + idx * 2))
                    .shadow(
                        color: (lit && count >= 3) ? activeColor.opacity(count == 4 ? 0.45 : 0.25) : .clear,
                        radius: count == 4 ? 3 : 2
                    )
            }
        }
        .frame(height: 11, alignment: .bottom)
    }
}

/// Shared data model + catalog helpers for `ModelFlyoutPicker` and terminal overlay.
enum HierarchicalModelCatalog {
    struct ModelOption: Identifiable, Equatable {
        let id: String
        let label: String
        let efforts: [String]
        let defaultEffort: String
    }

    struct HarnessGroup: Identifiable, Equatable {
        let id: String
        let displayName: String
        let models: [ModelOption]
    }

    static let fallbackCatalog: [HarnessGroup] = [
        HarnessGroup(
            id: "agy",
            displayName: "Antigravity",
            models: [
                ModelOption(id: "gemini-4-neon-xhigh", label: "Neon", efforts: ["low", "medium", "high", "xhigh"], defaultEffort: "xhigh"),
                ModelOption(id: "gemini-4-hydrogen-medium", label: "Hydrogen", efforts: ["low", "medium", "high", "xhigh"], defaultEffort: "medium"),
                ModelOption(id: "gemini-4-carbon-high", label: "Carbon", efforts: ["low", "medium", "high", "xhigh"], defaultEffort: "high"),
                ModelOption(id: "gemini-4-helium-medium", label: "Helium", efforts: ["low", "medium", "high", "xhigh"], defaultEffort: "medium"),
            ]
        ),
        HarnessGroup(
            id: "claude",
            displayName: "Claude",
            models: [
                ModelOption(id: "claude-fable-5-2", label: "Fable 5.2", efforts: ["low", "medium", "high", "max"], defaultEffort: "high"),
                ModelOption(id: "claude-opus-5-5", label: "Opus 5.5", efforts: ["low", "medium", "high", "max"], defaultEffort: "high"),
                ModelOption(id: "claude-sonnet-5-5", label: "Sonnet 5.5", efforts: ["low", "medium", "high", "max"], defaultEffort: "medium"),
                ModelOption(id: "claude-haiku-4-5", label: "Haiku 4.5", efforts: ["low", "medium", "high"], defaultEffort: "low"),
            ]
        ),
        HarnessGroup(
            id: "codex",
            displayName: "Codex",
            models: [
                ModelOption(id: "gpt-6.2-astra", label: "GPT-6.2 Astra", efforts: ["low", "medium", "high", "xhigh"], defaultEffort: "high"),
                ModelOption(id: "gpt-6.2-sol", label: "GPT-6.2 Sol", efforts: ["low", "medium", "high", "xhigh"], defaultEffort: "high"),
                ModelOption(id: "deepseek-v4.1-flash-1017", label: "DeepSeek V4.1 Flash 1017", efforts: ["low", "medium", "high", "xhigh"], defaultEffort: "medium"),
            ]
        ),
        HarnessGroup(
            id: "omp",
            displayName: "OMP",
            models: [
                ModelOption(id: "deepseek-v4.1-flash", label: "DeepSeek V4.1 Flash", efforts: ["low", "medium", "high"], defaultEffort: "high"),
            ]
        ),
        HarnessGroup(
            id: "opencode",
            displayName: "OpenCode",
            models: [
                ModelOption(id: "anthropic/claude-opus-4-5", label: "Opus 4.5", efforts: ["low", "medium", "high"], defaultEffort: "high"),
                ModelOption(id: "openai/gpt-5.3-codex", label: "GPT-5.3 Codex", efforts: ["low", "medium", "high"], defaultEffort: "high"),
            ]
        ),
        HarnessGroup(
            id: "grok",
            displayName: "Grok",
            models: [
                ModelOption(id: "grok-4", label: "Grok 4", efforts: ["low", "medium", "high"], defaultEffort: "high"),
                ModelOption(id: "grok-3-mini", label: "Grok 3 Mini", efforts: ["low", "medium", "high"], defaultEffort: "medium"),
            ]
        ),
        HarnessGroup(
            id: "kimi",
            displayName: "Kimi",
            models: [
                ModelOption(id: "kimi-k2.5", label: "Kimi K2.5", efforts: ["low", "medium", "high", "xhigh"], defaultEffort: "high"),
                ModelOption(id: "kimi-k2-thinking", label: "Kimi K2 Thinking", efforts: ["low", "medium", "high", "xhigh"], defaultEffort: "xhigh"),
            ]
        ),
    ]

    static func resolve(_ entries: [HarnessCatalogEntry]) -> [HarnessGroup] {
        guard !entries.isEmpty else { return fallbackCatalog }
        let fallbackById = Dictionary(uniqueKeysWithValues: fallbackCatalog.map { ($0.id, $0) })
        var mapped: [HarnessGroup] = []
        var seen: Set<String> = []

        for entry in entries {
            let normId = canonicalHarnessId(entry.id)
            guard !normId.isEmpty, seen.insert(normId).inserted else { continue }
            let models: [ModelOption]
            if !entry.models.isEmpty {
                models = entry.models.map { item in
                    let efforts = item.efforts.isEmpty
                        ? defaultEfforts(for: normId)
                        : item.efforts.map { normalizeEffort($0) }
                    let defEff = normalizeEffort(item.defaultEffort.isEmpty ? (efforts.first ?? "high") : item.defaultEffort)
                    return ModelOption(
                        id: item.id,
                        label: item.label.isEmpty ? LapisTheme.displayModelName(item.id) : item.label,
                        efforts: efforts,
                        defaultEffort: efforts.contains(defEff) ? defEff : (efforts.last ?? "high")
                    )
                }
            } else if let fb = fallbackById[normId] {
                models = fb.models
            } else {
                models = []
            }
            guard !models.isEmpty else { continue }
            let name = entry.label.isEmpty ? (fallbackById[normId]?.displayName ?? normId.capitalized) : entry.label
            mapped.append(HarnessGroup(id: normId, displayName: name, models: models))
        }
        return mapped.isEmpty ? fallbackCatalog : mapped
    }

    static func canonicalHarnessId(_ raw: String) -> String {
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

    static func defaultEfforts(for harnessId: String) -> [String] {
        switch harnessId {
        case "claude": return ["low", "medium", "high", "max"]
        case "agy", "codex", "kimi": return ["low", "medium", "high", "xhigh"]
        default: return ["low", "medium", "high"]
        }
    }

    static func normalizeEffort(_ raw: String) -> String {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "minimal", "low": return "low"
        case "med", "medium": return "medium"
        case "high": return "high"
        case "xhigh", "extra_high", "extra high", "extrahigh": return "xhigh"
        case "max": return "max"
        default: return "high"
        }
    }

    static func clampEffort(_ raw: String, allowed: [String]) -> String {
        let norm = normalizeEffort(raw)
        if allowed.contains(norm) { return norm }
        if norm == "max", allowed.contains("xhigh") { return "xhigh" }
        if norm == "xhigh", allowed.contains("max") { return "max" }
        if allowed.contains("high") { return "high" }
        return allowed.last ?? "high"
    }

    static func shortEffortLabel(_ raw: String) -> String {
        switch normalizeEffort(raw) {
        case "low": return "Low"
        case "medium": return "Med"
        case "high": return "High"
        case "xhigh": return "XHigh"
        case "max": return "Max"
        default: return "High"
        }
    }

    static func effortBrightness(_ effort: String) -> Double {
        switch EffortTone.from(effort) {
        case .low: return -0.06
        case .medium: return 0.0
        case .high: return 0.04
        case .xhigh: return 0.08
        case .max: return 0.11
        case .none: return 0.0
        }
    }

    static func displayName(for rawModel: String, in catalog: [HarnessGroup]) -> String {
        let trimmed = rawModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Model" }
        for group in catalog {
            if let match = group.models.first(where: { $0.id.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                let short = LapisTheme.displayModelName(match.label)
                return short.isEmpty ? match.label : short
            }
        }
        let short = LapisTheme.displayModelName(trimmed)
        return short.isEmpty ? trimmed : short
    }
}

/// Compact hierarchical model, harness, and thinking-depth picker (`⌘J` + arrow keys).
struct ModelFlyoutPicker: View {
    var sessionId: String = ""
    let currentHarness: String
    let currentModel: String
    let currentEffort: String
    var harnessCatalog: [HarnessCatalogEntry] = []
    let onSelectModel: (String, String) -> Void
    var onSwitchHarness: ((String, String, String) -> Void)? = nil
    var onDismissRestoreFocus: (() -> Void)? = nil

    @State private var isOpen = false
    @State private var isHoveringTrigger = false

    private var resolvedCatalog: [HierarchicalModelCatalog.HarnessGroup] {
        HierarchicalModelCatalog.resolve(harnessCatalog)
    }

    private var displayModelName: String {
        HierarchicalModelCatalog.displayName(for: currentModel, in: resolvedCatalog)
    }

    var body: some View {
        Button {
            isOpen.toggle()
        } label: {
            HStack(spacing: 5) {
                EffortAuraText(
                    displayModelName,
                    effort: currentEffort,
                    fontSize: 12.5,
                    weight: .medium
                )
                .brightness(HierarchicalModelCatalog.effortBrightness(currentEffort))
                .lineLimit(1)

                EffortBarsMeter(effort: currentEffort)

                Text("⌘J")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(LapisTheme.textTertiary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(
                        RoundedRectangle(cornerRadius: 3.5)
                            .fill(LapisTheme.textPrimary.opacity(0.05))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 3.5)
                            .stroke(LapisTheme.hairline, lineWidth: 1)
                    )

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
            HierarchicalModelPickerPanel(
                currentHarness: currentHarness,
                currentModel: currentModel,
                currentEffort: currentEffort,
                harnessCatalog: harnessCatalog,
                onSelectModel: { m, e in
                    onSelectModel(m, e)
                },
                onSwitchHarness: onSwitchHarness,
                onDismiss: {
                    isOpen = false
                    onDismissRestoreFocus?()
                }
            )
            .preferredColorScheme(LapisTheme.isLight ? .light : .dark)
        }
        .onReceive(NotificationCenter.default.publisher(for: .lapisToggleModelPicker)) { note in
            let target = note.object as? String
            if target == nil || sessionId.isEmpty || target == sessionId {
                isOpen.toggle()
            }
        }
        .onChange(of: isOpen) { _, open in
            if !open {
                onDismissRestoreFocus?()
            }
        }
        .help("Switch harness, model, and thinking depth (⌘J)")
    }
}

/// Self-contained compact hierarchical picker panel shared by composer `.popover` and terminal overlay.
struct HierarchicalModelPickerPanel: View {
    let currentHarness: String
    let currentModel: String
    let currentEffort: String
    var harnessCatalog: [HarnessCatalogEntry] = []
    let onSelectModel: (String, String) -> Void
    var onSwitchHarness: ((String, String, String) -> Void)? = nil
    let onDismiss: () -> Void

    private enum PickerLevel: Equatable {
        case models(harnessId: String)
        case harnesses
    }

    private struct UnsafeMonitor: @unchecked Sendable {
        let raw: Any
    }

    @MainActor
    private final class KeyMonitorBox {
        nonisolated(unsafe) var monitor: UnsafeMonitor?
        func remove() {
            if let monitor {
                NSEvent.removeMonitor(monitor.raw)
                self.monitor = nil
            }
        }
        deinit {
            if let m = monitor {
                if Thread.isMainThread {
                    NSEvent.removeMonitor(m.raw)
                } else {
                    DispatchQueue.main.async {
                        NSEvent.removeMonitor(m.raw)
                    }
                }
            }
        }
    }

    @State private var level: PickerLevel = .models(harnessId: "agy")
    @State private var returnHarnessId: String = "agy"
    @State private var highlightedModelIndex: Int = 0
    @State private var isOnSwitchHarnessRow: Bool = false
    @State private var highlightedHarnessIndex: Int = 0
    @State private var selectedEffort: String = "high"
    @State private var effortTouched: Bool = false
    @State private var hoveredRowKey: String?
    @State private var keyMonitor = KeyMonitorBox()

    private var catalog: [HierarchicalModelCatalog.HarnessGroup] {
        HierarchicalModelCatalog.resolve(harnessCatalog)
    }

    private var currentHarnessCanonical: String {
        let norm = HierarchicalModelCatalog.canonicalHarnessId(currentHarness)
        if catalog.contains(where: { $0.id == norm }) { return norm }
        let trimmed = currentModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty,
           let inferred = catalog.first(where: { g in g.models.contains { $0.id.caseInsensitiveCompare(trimmed) == .orderedSame } })
        {
            return inferred.id
        }
        return catalog.first?.id ?? "agy"
    }

    private func harnessGroup(for id: String) -> HierarchicalModelCatalog.HarnessGroup {
        catalog.first(where: { $0.id == id }) ?? catalog[0]
    }

    private var activeModelsGroup: HierarchicalModelCatalog.HarnessGroup {
        if case .models(let hid) = level {
            return harnessGroup(for: hid)
        }
        return harnessGroup(for: returnHarnessId)
    }

    private var activeModelOption: HierarchicalModelCatalog.ModelOption? {
        let models = activeModelsGroup.models
        guard !models.isEmpty else { return nil }
        let idx = max(0, min(highlightedModelIndex, models.count - 1))
        return models[idx]
    }

    private var activeEfforts: [String] {
        if let m = activeModelOption, !m.efforts.isEmpty {
            return m.efforts
        }
        return HierarchicalModelCatalog.defaultEfforts(for: activeModelsGroup.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch level {
            case .models:
                modelsHeader
                modelsList
                if catalog.count > 1 {
                    dividerLine
                    switchHarnessRow
                }
                dividerLine
                thinkingSliderSection
            case .harnesses:
                harnessesHeader
                harnessesList
            }
        }
        .frame(width: 264)
        .background(LapisTheme.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(LapisTheme.hairline, lineWidth: 1)
        )
        .onAppear {
            initializeState()
            installKeyMonitor()
        }
        .onDisappear {
            keyMonitor.remove()
        }
    }

    private var modelsHeader: some View {
        let group = activeModelsGroup
        return HStack(spacing: 6) {
            Button {
                enterHarnesses()
            } label: {
                HStack(spacing: 5) {
                    if catalog.count > 1 {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(LapisTheme.textTertiary)
                    }
                    HarnessMark(harness: group.id, size: 11, tint: LapisTheme.textSecondary)
                    Text(group.displayName.uppercased())
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.55)
                        .foregroundStyle(LapisTheme.textSecondary)
                }
            }
            .buttonStyle(.plain)

            Spacer()

            Text("↑↓ · ↩")
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(LapisTheme.textTertiary)
        }
        .padding(.horizontal, 10)
        .padding(.top, 9)
        .padding(.bottom, 5)
    }

    private var modelsList: some View {
        let group = activeModelsGroup
        let isSameHarness = group.id == currentHarnessCanonical
        let curModelTrim = currentModel.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(group.models.enumerated()), id: \.element.id) { idx, model in
                let isCurrentSessionModel = isSameHarness
                    && (model.id.caseInsensitiveCompare(curModelTrim) == .orderedSame
                        || LapisTheme.displayModelName(model.id).caseInsensitiveCompare(LapisTheme.displayModelName(curModelTrim)) == .orderedSame)
                let isHighlighted = !isOnSwitchHarnessRow && highlightedModelIndex == idx
                let rowKey = "m:\(group.id):\(model.id)"
                let previewEff = isHighlighted
                    ? selectedEffort
                    : (isCurrentSessionModel ? currentEffort : model.defaultEffort)

                Button {
                    commitModel(harnessId: group.id, model: model)
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(LapisTheme.effortColor(previewEff))
                            .opacity(isCurrentSessionModel ? 1 : 0)
                            .frame(width: 11)

                        EffortAuraText(
                            model.label,
                            effort: isHighlighted ? selectedEffort : (isCurrentSessionModel ? currentEffort : ""),
                            fontSize: 12.5,
                            weight: isHighlighted || isCurrentSessionModel ? .medium : .regular
                        )
                        .brightness(isHighlighted ? HierarchicalModelCatalog.effortBrightness(selectedEffort) : 0)
                        .lineLimit(1)

                        Spacer(minLength: 6)

                        Text(HierarchicalModelCatalog.shortEffortLabel(previewEff))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(
                                isHighlighted
                                    ? LapisTheme.effortColor(selectedEffort)
                                    : LapisTheme.textTertiary
                            )
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5.5)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(
                                isHighlighted
                                    ? LapisTheme.hoverBg
                                    : (hoveredRowKey == rowKey ? LapisTheme.hoverBg.opacity(0.6) : .clear)
                            )
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 4)
                .onHover { hovering in
                    hoveredRowKey = hovering ? rowKey : (hoveredRowKey == rowKey ? nil : hoveredRowKey)
                    if hovering {
                        selectModelIndex(idx)
                    }
                }
            }
        }
        .padding(.bottom, 4)
    }

    private var switchHarnessRow: some View {
        let rowKey = "switch-harness"
        return Button {
            enterHarnesses()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "square.stack.3d.up")
                    .font(.system(size: 11))
                    .foregroundStyle(isOnSwitchHarnessRow ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                    .frame(width: 14)

                Text("Switch Harness")
                    .font(.system(size: 12, weight: isOnSwitchHarnessRow ? .medium : .regular))
                    .foregroundStyle(isOnSwitchHarnessRow ? LapisTheme.textPrimary : LapisTheme.textSecondary)

                Spacer()

                Text("Tab")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(LapisTheme.textTertiary)

                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(isOnSwitchHarnessRow ? LapisTheme.textPrimary : LapisTheme.textTertiary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isOnSwitchHarnessRow || hoveredRowKey == rowKey ? LapisTheme.hoverBg : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
        .onHover { hovering in
            hoveredRowKey = hovering ? rowKey : (hoveredRowKey == rowKey ? nil : hoveredRowKey)
            if hovering {
                isOnSwitchHarnessRow = true
            }
        }
    }

    private var thinkingSliderSection: some View {
        let efforts = activeEfforts
        let clamped = HierarchicalModelCatalog.clampEffort(selectedEffort, allowed: efforts)
        let activeIdx = efforts.firstIndex(of: clamped) ?? max(0, efforts.count - 1)
        let toneColor = LapisTheme.effortColor(clamped)
        let fraction = efforts.count > 1 ? CGFloat(activeIdx) / CGFloat(efforts.count - 1) : 1

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("THINKING")
                    .font(.system(size: 9.5, weight: .semibold))
                    .tracking(0.55)
                    .foregroundStyle(LapisTheme.textTertiary)

                Spacer()

                EffortAuraText(
                    HierarchicalModelCatalog.shortEffortLabel(clamped),
                    effort: clamped,
                    fontSize: 11,
                    weight: .semibold
                )

                Text("← →")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(LapisTheme.textTertiary)
            }

            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let knobSize: CGFloat = 11
                let usable = max(1, width - knobSize)
                let thumbX = usable * fraction

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(LapisTheme.textPrimary.opacity(0.11))
                        .frame(height: 3.5)

                    Capsule()
                        .fill(toneColor)
                        .frame(width: max(6, thumbX + knobSize * 0.5), height: 3.5)
                        .shadow(color: toneColor.opacity(0.45), radius: 3)

                    ForEach(Array(efforts.enumerated()), id: \.offset) { idx, eff in
                        let stopFrac = efforts.count > 1 ? CGFloat(idx) / CGFloat(efforts.count - 1) : 1
                        let stopX = usable * stopFrac + knobSize * 0.5
                        Circle()
                            .fill(idx <= activeIdx ? toneColor : LapisTheme.textTertiary.opacity(0.45))
                            .frame(width: 5, height: 5)
                            .position(x: stopX, y: geo.size.height * 0.5)
                    }

                    Circle()
                        .fill(toneColor)
                        .frame(width: knobSize, height: knobSize)
                        .overlay(
                            Circle()
                                .stroke(LapisTheme.cardBg, lineWidth: 1.5)
                        )
                        .shadow(color: toneColor.opacity(0.65), radius: 4)
                        .position(x: thumbX + knobSize * 0.5, y: geo.size.height * 0.5)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let ratio = max(0, min(1, (value.location.x - knobSize * 0.5) / usable))
                            let snapped = Int((ratio * CGFloat(max(1, efforts.count - 1))).rounded())
                            if snapped >= 0 && snapped < efforts.count {
                                effortTouched = true
                                isOnSwitchHarnessRow = false
                                selectedEffort = efforts[snapped]
                            }
                        }
                )
            }
            .frame(height: 16)

            HStack {
                ForEach(Array(efforts.enumerated()), id: \.offset) { idx, eff in
                    Button {
                        effortTouched = true
                        isOnSwitchHarnessRow = false
                        selectedEffort = eff
                    } label: {
                        Text(HierarchicalModelCatalog.shortEffortLabel(eff))
                            .font(.system(size: 9.5, weight: idx == activeIdx ? .semibold : .regular))
                            .foregroundStyle(idx == activeIdx ? toneColor : LapisTheme.textTertiary)
                    }
                    .buttonStyle(.plain)
                    if idx < efforts.count - 1 {
                        Spacer(minLength: 4)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private var harnessesHeader: some View {
        HStack(spacing: 6) {
            Button {
                level = .models(harnessId: returnHarnessId)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(LapisTheme.textSecondary)
                    Text("HARNESSES")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.55)
                        .foregroundStyle(LapisTheme.textSecondary)
                }
            }
            .buttonStyle(.plain)

            Spacer()

            Text("← / ↩")
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(LapisTheme.textTertiary)
        }
        .padding(.horizontal, 10)
        .padding(.top, 9)
        .padding(.bottom, 5)
    }

    private var harnessesList: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(catalog.enumerated()), id: \.element.id) { idx, group in
                let isCurrent = group.id == currentHarnessCanonical
                let isHighlighted = highlightedHarnessIndex == idx
                let rowKey = "h:\(group.id)"

                Button {
                    openHarnessModels(group)
                } label: {
                    HStack(spacing: 8) {
                        HarnessMark(
                            harness: group.id,
                            size: 13,
                            tint: isHighlighted || isCurrent ? LapisTheme.textPrimary : LapisTheme.textSecondary
                        )
                        .frame(width: 15)

                        Text(group.displayName)
                            .font(.system(size: 12.5, weight: isHighlighted || isCurrent ? .medium : .regular))
                            .foregroundStyle(isHighlighted || isCurrent ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                            .lineLimit(1)

                        Spacer()

                        if isCurrent {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(LapisTheme.accent)
                        }

                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(isHighlighted ? LapisTheme.textPrimary : LapisTheme.textTertiary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(isHighlighted || hoveredRowKey == rowKey ? LapisTheme.hoverBg : .clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 4)
                .onHover { hovering in
                    hoveredRowKey = hovering ? rowKey : (hoveredRowKey == rowKey ? nil : hoveredRowKey)
                    if hovering {
                        highlightedHarnessIndex = idx
                    }
                }
            }
        }
        .padding(.bottom, 6)
    }

    private var dividerLine: some View {
        Rectangle()
            .fill(LapisTheme.hairline)
            .frame(height: 1)
            .padding(.horizontal, 8)
    }

    // MARK: - State & Keyboard Navigation

    private func initializeState() {
        let initialHid = currentHarnessCanonical
        returnHarnessId = initialHid
        level = .models(harnessId: initialHid)
        highlightedHarnessIndex = catalog.firstIndex(where: { $0.id == initialHid }) ?? 0

        let group = harnessGroup(for: initialHid)
        let curTrim = currentModel.trimmingCharacters(in: .whitespacesAndNewlines)
        highlightedModelIndex = group.models.firstIndex(where: {
            $0.id.caseInsensitiveCompare(curTrim) == .orderedSame
                || LapisTheme.displayModelName($0.id).caseInsensitiveCompare(LapisTheme.displayModelName(curTrim)) == .orderedSame
        }) ?? 0
        isOnSwitchHarnessRow = false
        effortTouched = false

        let curEff = currentEffort.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = activeEfforts
        selectedEffort = curEff.isEmpty
            ? HierarchicalModelCatalog.clampEffort(activeModelOption?.defaultEffort ?? "high", allowed: allowed)
            : HierarchicalModelCatalog.clampEffort(curEff, allowed: allowed)
    }

    private func selectModelIndex(_ idx: Int) {
        let models = activeModelsGroup.models
        guard !models.isEmpty else { return }
        let clampedIdx = max(0, min(idx, models.count - 1))
        highlightedModelIndex = clampedIdx
        isOnSwitchHarnessRow = false
        let model = models[clampedIdx]
        if effortTouched {
            selectedEffort = HierarchicalModelCatalog.clampEffort(selectedEffort, allowed: model.efforts)
        } else {
            let isSame = activeModelsGroup.id == currentHarnessCanonical
                && model.id.caseInsensitiveCompare(currentModel.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
            let raw = (isSame && !currentEffort.isEmpty) ? currentEffort : model.defaultEffort
            selectedEffort = HierarchicalModelCatalog.clampEffort(raw, allowed: model.efforts)
        }
    }

    private func enterHarnesses() {
        if case .models(let hid) = level {
            returnHarnessId = hid
            highlightedHarnessIndex = catalog.firstIndex(where: { $0.id == hid }) ?? 0
        }
        level = .harnesses
    }

    private func openHarnessModels(_ group: HierarchicalModelCatalog.HarnessGroup) {
        returnHarnessId = group.id
        level = .models(harnessId: group.id)
        isOnSwitchHarnessRow = false
        if group.id == currentHarnessCanonical {
            let curTrim = currentModel.trimmingCharacters(in: .whitespacesAndNewlines)
            let idx = group.models.firstIndex(where: {
                $0.id.caseInsensitiveCompare(curTrim) == .orderedSame
                    || LapisTheme.displayModelName($0.id).caseInsensitiveCompare(LapisTheme.displayModelName(curTrim)) == .orderedSame
            }) ?? 0
            selectModelIndex(idx)
        } else {
            selectModelIndex(0)
        }
    }

    private func stepEffort(delta: Int) {
        let efforts = activeEfforts
        guard !efforts.isEmpty else { return }
        let cur = HierarchicalModelCatalog.clampEffort(selectedEffort, allowed: efforts)
        let idx = efforts.firstIndex(of: cur) ?? 0
        let nextIdx = max(0, min(efforts.count - 1, idx + delta))
        effortTouched = true
        isOnSwitchHarnessRow = false
        selectedEffort = efforts[nextIdx]
    }

    private func commitModel(harnessId: String, model: HierarchicalModelCatalog.ModelOption) {
        let effort = HierarchicalModelCatalog.clampEffort(selectedEffort, allowed: model.efforts)
        let isSameHarness = harnessId == currentHarnessCanonical
        onDismiss()
        if !isSameHarness, let onSwitchHarness {
            onSwitchHarness(harnessId, model.id, effort)
        } else {
            onSelectModel(model.id, effort)
        }
    }

    private func installKeyMonitor() {
        keyMonitor.remove()
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { event in
            let flags = event.modifierFlags.intersection([.command, .control, .option])
            let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if flags == .command && chars == "j" {
                onDismiss()
                return nil
            }
            if !flags.isEmpty {
                return event
            }

            switch event.keyCode {
            case 53: // Escape
                onDismiss()
                return nil
            case 48: // Tab
                if case .models = level, catalog.count > 1 {
                    enterHarnesses()
                } else {
                    level = .models(harnessId: returnHarnessId)
                }
                return nil
            case 51: // Backspace
                if case .harnesses = level {
                    level = .models(harnessId: returnHarnessId)
                    return nil
                }
                return event
            case 125: // Down arrow
                switch level {
                case .models:
                    let count = activeModelsGroup.models.count
                    if !isOnSwitchHarnessRow {
                        if highlightedModelIndex + 1 < count {
                            selectModelIndex(highlightedModelIndex + 1)
                        } else if catalog.count > 1 {
                            isOnSwitchHarnessRow = true
                        } else if count > 0 {
                            selectModelIndex(0)
                        }
                    } else if count > 0 {
                        selectModelIndex(0)
                    }
                case .harnesses:
                    if !catalog.isEmpty {
                        highlightedHarnessIndex = (highlightedHarnessIndex + 1) % catalog.count
                    }
                }
                return nil
            case 126: // Up arrow
                switch level {
                case .models:
                    let count = activeModelsGroup.models.count
                    if isOnSwitchHarnessRow {
                        selectModelIndex(max(0, count - 1))
                    } else if highlightedModelIndex > 0 {
                        selectModelIndex(highlightedModelIndex - 1)
                    } else if catalog.count > 1 {
                        isOnSwitchHarnessRow = true
                    } else if count > 0 {
                        selectModelIndex(count - 1)
                    }
                case .harnesses:
                    if !catalog.isEmpty {
                        highlightedHarnessIndex = (highlightedHarnessIndex - 1 + catalog.count) % catalog.count
                    }
                }
                return nil
            case 123: // Left arrow
                switch level {
                case .models:
                    stepEffort(delta: -1)
                case .harnesses:
                    level = .models(harnessId: returnHarnessId)
                }
                return nil
            case 124: // Right arrow
                switch level {
                case .models:
                    if isOnSwitchHarnessRow {
                        enterHarnesses()
                    } else {
                        stepEffort(delta: 1)
                    }
                case .harnesses:
                    if highlightedHarnessIndex < catalog.count {
                        openHarnessModels(catalog[highlightedHarnessIndex])
                    }
                }
                return nil
            case 36, 76: // Return / Enter
                switch level {
                case .models(let hid):
                    if isOnSwitchHarnessRow {
                        enterHarnesses()
                    } else if let model = activeModelOption {
                        commitModel(harnessId: hid, model: model)
                    }
                case .harnesses:
                    if highlightedHarnessIndex < catalog.count {
                        openHarnessModels(catalog[highlightedHarnessIndex])
                    }
                }
                return nil
            default:
                return event
            }
        }) {
            keyMonitor.monitor = UnsafeMonitor(raw: m)
        }
    }
}
