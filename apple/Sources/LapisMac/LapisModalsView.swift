import AppKit
import LapisKit
import SwiftUI

// MARK: - Shared Modal Helpers & Formatting

private enum ModalFormatters {
    static func shortenedPath(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "~" }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if trimmed == home { return "~" }
        if trimmed.hasPrefix(home + "/") {
            return "~" + String(trimmed.dropFirst(home.count))
        }
        return trimmed
    }

    static func relativeTime(fromMs ms: UInt64) -> String {
        guard ms > 0 else { return "" }
        let nowMs = UInt64(Date().timeIntervalSince1970 * 1000.0)
        if ms > nowMs { return "just now" }
        let sec = (nowMs - ms) / 1000
        if sec < 60 { return "\(max(1, sec))s ago" }
        let min = sec / 60
        if min < 60 { return "\(min)m ago" }
        let hrs = min / 60
        if hrs < 24 { return "\(hrs)h ago" }
        let days = hrs / 24
        if days < 30 { return "\(days)d ago" }
        return "\(days / 30)mo ago"
    }

    static func formatTokens(_ count: UInt64) -> String {
        if count >= 1_000_000_000 {
            return String(format: "%.1fB", Double(count) / 1_000_000_000.0)
        }
        if count >= 1_000_000 {
            let val = Double(count) / 1_000_000.0
            return count % 1_000_000 == 0 ? "\(count / 1_000_000)M" : String(format: "%.1fM", val)
        }
        if count >= 1_000 {
            return "\(count / 1_000)K"
        }
        return "\(count)"
    }

    @MainActor
    static func highlightedSnippet(_ text: String, query: String) -> AttributedString {
        var attr = AttributedString(text)
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return attr }

        let terms = needle.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        for term in terms where !term.isEmpty {
            var searchRange = attr.startIndex..<attr.endIndex
            while let found = attr[searchRange].range(of: term, options: [.caseInsensitive]) {
                attr[found].foregroundColor = LapisTheme.accent
                attr[found].font = .system(size: 11.5, weight: .semibold)
                searchRange = found.upperBound..<attr.endIndex
            }
        }
        return attr
    }
}

/// Wrapping horizontal flow layout for model chips, effort pills, and folder suggestions.
private struct ChipFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: proposal.width ?? x, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += lineHeight + spacing
                lineHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

/// Calm matte modal shell shared across all Lapis dialogs.
private struct LapisModalShell<Header: View, Body: View, Footer: View>: View {
    let width: CGFloat
    let height: CGFloat?
    let onDismiss: () -> Void
    @ViewBuilder let header: () -> Header
    @ViewBuilder let content: () -> Body
    @ViewBuilder let footer: () -> Footer

    init(
        width: CGFloat,
        height: CGFloat? = nil,
        onDismiss: @escaping () -> Void,
        @ViewBuilder header: @escaping () -> Header,
        @ViewBuilder content: @escaping () -> Body,
        @ViewBuilder footer: @escaping () -> Footer
    ) {
        self.width = width
        self.height = height
        self.onDismiss = onDismiss
        self.header = header
        self.content = content
        self.footer = footer
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                header()
                Spacer(minLength: 8)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(LapisTheme.textSecondary)
                        .frame(width: 24, height: 24)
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
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(LapisTheme.sidebarBg)

            Rectangle()
                .fill(LapisTheme.hairline)
                .frame(height: 1)

            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(LapisTheme.stageBg)

            Rectangle()
                .fill(LapisTheme.hairline)
                .frame(height: 1)

            footer()
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(LapisTheme.sidebarBg)
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(LapisTheme.hairline, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.45), radius: 24, x: 0, y: 12)
        .onKeyPress(.escape) {
            onDismiss()
            return .handled
        }
    }
}

// MARK: - 1. NewAgentWizardView (⌘T, 500×440, 2-Phase)

/// Two-phase Lapis agent launch wizard: machine + harness picker, then model/effort/mode/directory.
struct NewAgentWizardView: View {
    @Bindable var store: WorkspaceStore
    var defaultCategory: String? = nil
    var onDismiss: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var phase: Int = 0
    @State private var selectedMachine: String = ""
    @State private var selectedHarnessIndex: Int = 0
    @State private var selectedHarness: String = "agy"
    @State private var selectedModel: String = ""
    @State private var selectedEffort: String = "high"
    @State private var selectedMode: String = "edits"
    @State private var directory: String = ""
    @State private var title: String = ""
    @State private var category: String = "general"

    private struct HarnessChoice: Identifiable {
        let id: String
        let label: String
        let installed: Bool
        let models: [HarnessModelEntry]
    }

    private static let canonicalHarnesses: [(id: String, label: String)] = [
        ("agy", "Antigravity"),
        ("claude", "Claude"),
        ("codex", "Codex"),
        ("omp", "OMP"),
        ("opencode", "OpenCode"),
        ("grok", "Grok"),
        ("kimi", "Kimi"),
        ("shell", "Shell"),
    ]

    private static let fallbackEfforts = ["low", "medium", "high", "xhigh", "max"]

    private var harnessChoices: [HarnessChoice] {
        Self.canonicalHarnesses.map { item in
            if let entry = store.harnessCatalog.first(where: { $0.id == item.id }) {
                return HarnessChoice(
                    id: item.id,
                    label: entry.label.isEmpty ? item.label : entry.label,
                    installed: entry.installed,
                    models: entry.models
                )
            }
            return HarnessChoice(id: item.id, label: item.label, installed: true, models: [])
        }
    }

    private var activeHarnessChoice: HarnessChoice {
        harnessChoices.first(where: { $0.id == selectedHarness }) ?? harnessChoices[0]
    }

    private var availableEfforts: [String] {
        if let m = activeHarnessChoice.models.first(where: { $0.id == selectedModel }), !m.efforts.isEmpty {
            return m.efforts
        }
        return Self.fallbackEfforts
    }

    private var folderSuggestions: [String] {
        let query = directory.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let pool = store.hotFolders
        if query.isEmpty {
            return Array(pool.prefix(6))
        }
        return Array(pool.filter {
            $0.lowercased().contains(query) || ModalFormatters.shortenedPath($0).lowercased().contains(query)
        }.prefix(6))
    }

    var body: some View {
        LapisModalShell(width: 500, height: 440, onDismiss: closeModal) {
            HStack(spacing: 8) {
                if phase == 1 {
                    Button {
                        phase = 0
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 11, weight: .semibold))
                            Text("Back")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(LapisTheme.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(LapisTheme.cardBg)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .stroke(LapisTheme.hairline, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)

                    HarnessMark(harness: selectedHarness, size: 15, tint: LapisTheme.accent)
                    Text(activeHarnessChoice.label)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(LapisTheme.textPrimary)

                    Text(selectedMachine.isEmpty ? "This Mac" : selectedMachine)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(LapisTheme.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(LapisTheme.cardBg))
                        .overlay(Capsule().stroke(LapisTheme.hairline, lineWidth: 1))
                } else {
                    Text("New Agent")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(LapisTheme.textPrimary)
                }
            }
        } content: {
            if phase == 0 {
                phaseZeroView
            } else {
                phaseOneView
            }
        } footer: {
            HStack {
                if phase == 0 {
                    Text("↑↓ Select   ↵ Next   Esc Close")
                        .font(.system(size: 11))
                        .foregroundStyle(LapisTheme.textTertiary)
                    Spacer()
                    Button("Cancel", action: closeModal)
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(LapisTheme.textSecondary)
                } else {
                    Button("Cancel", action: closeModal)
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(LapisTheme.textSecondary)
                    Spacer()
                    Button(action: launchAgent) {
                        Text("Start")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.black)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(LapisTheme.accent)
                            )
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.return, modifiers: .command)
                }
            }
        }
        .onAppear {
            let defHarness = store.config.defaultHarness.isEmpty ? "agy" : store.config.defaultHarness
            selectedHarness = defHarness
            if let idx = Self.canonicalHarnesses.firstIndex(where: { $0.id == defHarness }) {
                selectedHarnessIndex = idx
            }
            selectedMode = store.config.defaultMode.isEmpty ? "edits" : store.config.defaultMode
            directory = store.selectedSession?.cwd.isEmpty == false
                ? (store.selectedSession?.cwd ?? "")
                : store.config.defaultFolder
            category = defaultCategory ?? store.activeCategoryName ?? "general"
            applyDefaults(for: selectedHarness)
        }
        .onKeyPress(.upArrow) {
            guard phase == 0 else { return .ignored }
            let count = harnessChoices.count
            selectedHarnessIndex = (selectedHarnessIndex - 1 + count) % count
            selectedHarness = harnessChoices[selectedHarnessIndex].id
            return .handled
        }
        .onKeyPress(.downArrow) {
            guard phase == 0 else { return .ignored }
            let count = harnessChoices.count
            selectedHarnessIndex = (selectedHarnessIndex + 1) % count
            selectedHarness = harnessChoices[selectedHarnessIndex].id
            return .handled
        }
        .onKeyPress(.return) {
            guard phase == 0 else { return .ignored }
            advanceToPhaseOne(harnessId: harnessChoices[selectedHarnessIndex].id)
            return .handled
        }
    }

    private var phaseZeroView: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    machineChip(label: "This Mac", host: "")
                    ForEach(store.sshHosts, id: \.self) { host in
                        machineChip(label: host, host: host)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
            }

            ScrollView {
                VStack(spacing: 3) {
                    ForEach(Array(harnessChoices.enumerated()), id: \.element.id) { idx, item in
                        let active = idx == selectedHarnessIndex
                        Button {
                            selectedHarnessIndex = idx
                            advanceToPhaseOne(harnessId: item.id)
                        } label: {
                            HStack(spacing: 11) {
                                HarnessMark(
                                    harness: item.id,
                                    size: 20,
                                    tint: active ? LapisTheme.accent : LapisTheme.textSecondary
                                )
                                .frame(width: 24)

                                Text(item.label)
                                    .font(.system(size: 13.5, weight: active ? .semibold : .medium))
                                    .foregroundStyle(LapisTheme.textPrimary)

                                Spacer()

                                if !item.installed {
                                    Text("Not installed")
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(LapisTheme.textTertiary)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(
                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                .fill(LapisTheme.cardBg)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                .stroke(LapisTheme.hairline, lineWidth: 1)
                                        )
                                }

                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(LapisTheme.textTertiary)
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
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }
        }
    }

    private var phaseOneView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !activeHarnessChoice.models.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        fieldLabel("MODEL")
                        ChipFlowLayout(spacing: 6) {
                            ForEach(activeHarnessChoice.models) { model in
                                let active = selectedModel == model.id
                                Button {
                                    selectedModel = model.id
                                    if !model.defaultEffort.isEmpty {
                                        selectedEffort = model.defaultEffort
                                    }
                                } label: {
                                    Text(model.label.isEmpty ? LapisTheme.displayModelName(model.id) : model.label)
                                        .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                                        .foregroundStyle(active ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .fill(active ? LapisTheme.selectedBg : LapisTheme.cardBg)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .stroke(active ? LapisTheme.accent : LapisTheme.hairline, lineWidth: 1)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                if selectedHarness != "shell" {
                    VStack(alignment: .leading, spacing: 6) {
                        fieldLabel("EFFORT")
                        HStack(spacing: 6) {
                            ForEach(availableEfforts, id: \.self) { level in
                                let active = selectedEffort == level
                                let color = LapisTheme.effortColor(level)
                                Button {
                                    selectedEffort = level
                                } label: {
                                    Text(level)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(active ? color : LapisTheme.textSecondary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(
                                            Capsule(style: .continuous)
                                                .fill(active ? color.opacity(0.15) : LapisTheme.cardBg)
                                        )
                                        .overlay(
                                            Capsule(style: .continuous)
                                                .stroke(active ? color.opacity(0.55) : LapisTheme.hairline, lineWidth: 1)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        fieldLabel("APPROVAL MODE")
                        HStack(spacing: 2) {
                            ForEach(
                                [("edits", "Accept edits"), ("auto", "Auto"), ("full", "Full access")],
                                id: \.0
                            ) { opt in
                                let active = selectedMode == opt.0
                                Button {
                                    selectedMode = opt.0
                                } label: {
                                    Text(opt.1)
                                        .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                                        .foregroundStyle(active ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 5)
                                        .background(
                                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                .fill(active ? LapisTheme.cardElevated : Color.clear)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                .stroke(active ? LapisTheme.hairlineBright : Color.clear, lineWidth: 1)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(2)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(LapisTheme.cardBg)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(LapisTheme.hairline, lineWidth: 1)
                        )
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    fieldLabel("DIRECTORY")
                    HStack(spacing: 6) {
                        TextField("~/dev/project", text: $directory)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(LapisTheme.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(LapisTheme.cardBg)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .stroke(LapisTheme.hairline, lineWidth: 1)
                            )

                        Button {
                            let panel = NSOpenPanel()
                            panel.canChooseFiles = false
                            panel.canChooseDirectories = true
                            panel.allowsMultipleSelection = false
                            if !directory.isEmpty {
                                let expanded = (directory as NSString).expandingTildeInPath
                                panel.directoryURL = URL(fileURLWithPath: expanded)
                            }
                            if panel.runModal() == .OK, let url = panel.url {
                                directory = url.path
                            }
                        } label: {
                            Text("…")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(LapisTheme.textPrimary)
                                .frame(width: 30, height: 28)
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

                    if !folderSuggestions.isEmpty {
                        ChipFlowLayout(spacing: 5) {
                            ForEach(folderSuggestions, id: \.self) { folder in
                                Button {
                                    directory = folder
                                } label: {
                                    Text(ModalFormatters.shortenedPath(folder))
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(LapisTheme.textSecondary)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(
                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                .fill(LapisTheme.cardBg)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                .stroke(LapisTheme.hairline, lineWidth: 1)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 5) {
                        fieldLabel("TITLE")
                        TextField("optional", text: $title)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .foregroundStyle(LapisTheme.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(LapisTheme.cardBg)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .stroke(LapisTheme.hairline, lineWidth: 1)
                            )
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        fieldLabel("CATEGORY")
                        TextField("general", text: $category)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .foregroundStyle(LapisTheme.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(LapisTheme.cardBg)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .stroke(LapisTheme.hairline, lineWidth: 1)
                            )
                    }
                }
            }
            .padding(16)
        }
    }

    private func machineChip(label: String, host: String) -> some View {
        let active = selectedMachine == host
        return Button {
            selectedMachine = host
        } label: {
            HStack(spacing: 5) {
                Image(systemName: host.isEmpty ? "laptopcomputer" : "server.rack")
                    .font(.system(size: 10.5))
                Text(label)
                    .font(.system(size: 11.5, weight: active ? .semibold : .regular))
            }
            .foregroundStyle(active ? LapisTheme.textPrimary : LapisTheme.textSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(active ? LapisTheme.selectedBg : LapisTheme.cardBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(active ? LapisTheme.accent : LapisTheme.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(LapisTheme.textTertiary)
    }

    private func advanceToPhaseOne(harnessId: String) {
        selectedHarness = harnessId
        applyDefaults(for: harnessId)
        phase = 1
    }

    private func applyDefaults(for harnessId: String) {
        if let entry = store.harnessCatalog.first(where: { $0.id == harnessId }), let first = entry.models.first {
            selectedModel = first.id
            selectedEffort = first.defaultEffort.isEmpty ? "high" : first.defaultEffort
        } else {
            selectedModel = ""
            selectedEffort = "high"
        }
    }

    private func launchAgent() {
        let cleanDir = directory.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCat = category.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackTitle = cleanDir.isEmpty
            ? selectedHarness
            : (cleanDir as NSString).lastPathComponent

        store.spawnAgent(
            title: cleanTitle.isEmpty ? fallbackTitle : cleanTitle,
            category: cleanCat.isEmpty ? "general" : cleanCat,
            harness: selectedHarness,
            program: selectedHarness == "shell" ? nil : selectedHarness,
            cwd: cleanDir.isEmpty ? nil : cleanDir,
            model: selectedModel.isEmpty ? nil : selectedModel,
            effort: selectedHarness == "shell" || selectedEffort.isEmpty ? nil : selectedEffort,
            remoteHost: selectedMachine.isEmpty ? nil : selectedMachine,
            mode: selectedHarness == "shell" ? nil : selectedMode
        )
        closeModal()
    }

    private func closeModal() {
        onDismiss()
        dismiss()
    }
}

// MARK: - 2. ResumeModalView (⌘O, 680×520)

/// Search and resume a past conversation from local CLI history.
struct ResumeModalView: View {
    @Bindable var store: WorkspaceStore
    var onDismiss: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        LapisModalShell(width: 680, height: 520, onDismiss: closeModal) {
            HStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LapisTheme.accent)
                Text("Resume a Conversation")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(LapisTheme.textPrimary)
            }
        } content: {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13))
                        .foregroundStyle(LapisTheme.textTertiary)
                    TextField("Filter by title, folder, or CLI…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(LapisTheme.textPrimary)
                        .focused($isSearchFocused)
                        .onSubmit {
                            resumeSelected()
                        }
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(LapisTheme.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(LapisTheme.cardBg)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(LapisTheme.hairline, lineWidth: 1)
                )
                .padding(14)

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            if store.conversations.isEmpty {
                                Text("No matching conversations")
                                    .font(.system(size: 13))
                                    .foregroundStyle(LapisTheme.textTertiary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 44)
                            } else {
                                ForEach(Array(store.conversations.enumerated()), id: \.element.id) { idx, conv in
                                    let active = idx == clampedIndex
                                    Button {
                                        resume(conv)
                                    } label: {
                                        HStack(spacing: 10) {
                                            HarnessMark(
                                                harness: conv.harness,
                                                size: 16,
                                                tint: active ? LapisTheme.accent : LapisTheme.textSecondary
                                            )
                                            .frame(width: 20)

                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(conv.title.isEmpty ? (conv.cwd as NSString).lastPathComponent : conv.title)
                                                    .font(.system(size: 13, weight: .medium))
                                                    .foregroundStyle(LapisTheme.textPrimary)
                                                    .lineLimit(1)

                                                Text(ModalFormatters.shortenedPath(conv.cwd))
                                                    .font(.system(size: 11, design: .monospaced))
                                                    .foregroundStyle(LapisTheme.textSecondary)
                                                    .lineLimit(1)
                                            }

                                            Spacer(minLength: 8)

                                            if !conv.model.isEmpty {
                                                Text(LapisTheme.displayModelName(conv.model))
                                                    .font(.system(size: 10.5, weight: .medium))
                                                    .foregroundStyle(LapisTheme.textSecondary)
                                                    .padding(.horizontal, 7)
                                                    .padding(.vertical, 2)
                                                    .background(Capsule().fill(LapisTheme.cardBg))
                                                    .overlay(Capsule().stroke(LapisTheme.hairline, lineWidth: 1))
                                            }

                                            Text(ModalFormatters.relativeTime(fromMs: conv.updatedAtMs))
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundStyle(LapisTheme.textTertiary)
                                                .frame(width: 56, alignment: .trailing)
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 8)
                                        .background(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .fill(active ? LapisTheme.selectedBg : Color.clear)
                                        )
                                        .overlay(alignment: .leading) {
                                            if active {
                                                RoundedRectangle(cornerRadius: 1)
                                                    .fill(LapisTheme.accent)
                                                    .frame(width: 2, height: 20)
                                                    .padding(.leading, 2)
                                            }
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .id(conv.id)
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 12)
                    }
                    .onChange(of: selectedIndex) { _, _ in
                        if !store.conversations.isEmpty {
                            proxy.scrollTo(store.conversations[clampedIndex].id, anchor: .center)
                        }
                    }
                }
            }
        } footer: {
            HStack {
                Text("↑↓ Navigate   ↵ Resume   Esc Close")
                    .font(.system(size: 11))
                    .foregroundStyle(LapisTheme.textTertiary)
                Spacer()
                Text("\(store.conversations.count) conversations")
                    .font(.system(size: 11))
                    .foregroundStyle(LapisTheme.textTertiary)
            }
        }
        .onAppear {
            selectedIndex = 0
            isSearchFocused = true
            store.refreshConversations(query: "")
        }
        .onChange(of: query) { _, next in
            selectedIndex = 0
            store.refreshConversations(query: next)
        }
        .onKeyPress(.upArrow) {
            moveSelection(-1)
            return .handled
        }
        .onKeyPress(.downArrow) {
            moveSelection(1)
            return .handled
        }
    }

    private var clampedIndex: Int {
        guard !store.conversations.isEmpty else { return 0 }
        return max(0, min(store.conversations.count - 1, selectedIndex))
    }

    private func moveSelection(_ delta: Int) {
        let count = store.conversations.count
        guard count > 0 else { return }
        selectedIndex = (clampedIndex + delta + count) % count
    }

    private func resumeSelected() {
        guard !store.conversations.isEmpty else { return }
        resume(store.conversations[clampedIndex])
    }

    private func resume(_ conv: ConversationSummary) {
        store.resumeConversation(conv)
        closeModal()
    }

    private func closeModal() {
        onDismiss()
        dismiss()
    }
}

// MARK: - 3. SearchAgentsModalView (⌘K, 640×480)

/// Live full-text search across active sessions, folders, categories, terminals, and transcripts.
struct SearchAgentsModalView: View {
    @Bindable var store: WorkspaceStore
    var onDismiss: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        LapisModalShell(width: 640, height: 480, onDismiss: closeModal) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LapisTheme.accent)
                Text("Search Agents & Transcripts")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(LapisTheme.textPrimary)
            }
        } content: {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13))
                        .foregroundStyle(LapisTheme.textTertiary)
                    TextField("Search titles, folders, categories, terminal & transcript output…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(LapisTheme.textPrimary)
                        .focused($isSearchFocused)
                        .onSubmit {
                            jumpToSelected()
                        }
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(LapisTheme.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(LapisTheme.cardBg)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(LapisTheme.hairline, lineWidth: 1)
                )
                .padding(14)

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            if store.searchHits.isEmpty {
                                Text("No matching sessions or transcripts")
                                    .font(.system(size: 13))
                                    .foregroundStyle(LapisTheme.textTertiary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 44)
                            } else {
                                ForEach(Array(store.searchHits.enumerated()), id: \.element.id) { idx, hit in
                                    let active = idx == clampedIndex
                                    Button {
                                        jump(to: hit)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 4) {
                                            HStack(spacing: 8) {
                                                HarnessMark(
                                                    harness: hit.harness,
                                                    size: 15,
                                                    tint: active ? LapisTheme.accent : LapisTheme.textSecondary
                                                )
                                                Text(hit.title)
                                                    .font(.system(size: 13, weight: .semibold))
                                                    .foregroundStyle(LapisTheme.textPrimary)
                                                    .lineLimit(1)

                                                Text("\(hit.category) · \(ModalFormatters.shortenedPath(hit.cwd))")
                                                    .font(.system(size: 11, design: .monospaced))
                                                    .foregroundStyle(LapisTheme.textSecondary)
                                                    .lineLimit(1)

                                                Spacer(minLength: 8)

                                                if !hit.matchSource.isEmpty {
                                                    Text(hit.matchSource)
                                                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                                                        .foregroundStyle(LapisTheme.textTertiary)
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 2)
                                                        .background(
                                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                                .fill(LapisTheme.cardBg)
                                                        )
                                                        .overlay(
                                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                                .stroke(LapisTheme.hairline, lineWidth: 1)
                                                        )
                                                }
                                            }

                                            if !hit.snippet.isEmpty {
                                                Text(ModalFormatters.highlightedSnippet(hit.snippet, query: query))
                                                    .font(.system(size: 11.5))
                                                    .foregroundStyle(LapisTheme.textSecondary)
                                                    .lineLimit(2)
                                                    .padding(.leading, 23)
                                            }
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 8)
                                        .background(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .fill(active ? LapisTheme.selectedBg : Color.clear)
                                        )
                                        .overlay(alignment: .leading) {
                                            if active {
                                                RoundedRectangle(cornerRadius: 1)
                                                    .fill(LapisTheme.accent)
                                                    .frame(width: 2, height: 24)
                                                    .padding(.leading, 2)
                                            }
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .id(hit.id)
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 12)
                    }
                    .onChange(of: selectedIndex) { _, _ in
                        if !store.searchHits.isEmpty {
                            proxy.scrollTo(store.searchHits[clampedIndex].id, anchor: .center)
                        }
                    }
                }
            }
        } footer: {
            HStack {
                Text("↑↓ Navigate   ↵ Jump to Session   Esc Close")
                    .font(.system(size: 11))
                    .foregroundStyle(LapisTheme.textTertiary)
                Spacer()
                Text("\(store.searchHits.count) hits")
                    .font(.system(size: 11))
                    .foregroundStyle(LapisTheme.textTertiary)
            }
        }
        .onAppear {
            selectedIndex = 0
            isSearchFocused = true
            store.searchAllSessions(query: "")
        }
        .onChange(of: query) { _, next in
            selectedIndex = 0
            store.searchAllSessions(query: next)
        }
        .onKeyPress(.upArrow) {
            moveSelection(-1)
            return .handled
        }
        .onKeyPress(.downArrow) {
            moveSelection(1)
            return .handled
        }
    }

    private var clampedIndex: Int {
        guard !store.searchHits.isEmpty else { return 0 }
        return max(0, min(store.searchHits.count - 1, selectedIndex))
    }

    private func moveSelection(_ delta: Int) {
        let count = store.searchHits.count
        guard count > 0 else { return }
        selectedIndex = (clampedIndex + delta + count) % count
    }

    private func jumpToSelected() {
        guard !store.searchHits.isEmpty else { return }
        jump(to: store.searchHits[clampedIndex])
    }

    private func jump(to hit: SearchHit) {
        store.selectedSessionId = hit.sessionId
        closeModal()
    }

    private func closeModal() {
        onDismiss()
        dismiss()
    }
}

// MARK: - 4. ToolsModalView (640×540)

/// Probes canonical harness CLIs and displays live availability, version, and binary path.
struct ToolsModalView: View {
    @Bindable var store: WorkspaceStore
    var onDismiss: () -> Void = {}

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        LapisModalShell(width: 640, height: 540, onDismiss: closeModal) {
            HStack(spacing: 8) {
                Image(systemName: "wrench.and.screwdriver")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LapisTheme.accent)
                Text("Known Agent Commands")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(LapisTheme.textPrimary)
            }
        } content: {
            ScrollView {
                VStack(spacing: 8) {
                    if store.toolStatuses.isEmpty {
                        Text("Probing installed agent CLIs…")
                            .font(.system(size: 13))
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
                    .font(.system(size: 11))
                    .foregroundStyle(LapisTheme.textTertiary)
                Spacer()
                Button {
                    store.probeTools(force: true)
                } label: {
                    Text("Check all")
                        .font(.system(size: 12, weight: .medium))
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
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(LapisTheme.textPrimary)

                Spacer()

                Text(badge.label)
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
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
                    .font(.system(size: 12))
                    .foregroundStyle(LapisTheme.textSecondary)
                    .lineLimit(2)
            }

            if !tool.command.isEmpty {
                Text(ModalFormatters.shortenedPath(tool.command))
                    .font(.system(size: 11, design: .monospaced))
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
        dismiss()
    }
}

// MARK: - 5. UsageModalView (640×580)

/// Token usage summary with 30-day sparkline and per-provider model breakdowns.
struct UsageModalView: View {
    @Bindable var store: WorkspaceStore
    var onDismiss: () -> Void = {}

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        LapisModalShell(width: 640, height: 580, onDismiss: closeModal) {
            HStack(spacing: 8) {
                Image(systemName: "chart.bar")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LapisTheme.accent)
                Text("Usage")
                    .font(.system(size: 14, weight: .semibold))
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
                            .font(.system(size: 13))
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
                    .font(.system(size: 11))
                    .foregroundStyle(LapisTheme.textTertiary)
                Spacer()
                Button {
                    store.refreshUsage()
                } label: {
                    Text("Refresh")
                        .font(.system(size: 12, weight: .medium))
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
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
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
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(LapisTheme.textTertiary)
                Spacer()
                Text("Peak \(ModalFormatters.formatTokens(maxTokens))/day")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(LapisTheme.textTertiary)
            }

            if recent.isEmpty {
                Text("No daily usage recorded yet")
                    .font(.system(size: 12))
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
                    .font(.system(size: 10, design: .monospaced))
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
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(LapisTheme.textPrimary)

                Text("\(provider.sessionsCount) \(provider.sessionsCount == 1 ? "session" : "sessions")")
                    .font(.system(size: 11))
                    .foregroundStyle(LapisTheme.textTertiary)

                Spacer()

                HStack(spacing: 12) {
                    Text("Today \(ModalFormatters.formatTokens(provider.todayTokens))")
                    Text("30d \(ModalFormatters.formatTokens(provider.monthTokens))")
                        .foregroundStyle(LapisTheme.textPrimary)
                }
                .font(.system(size: 11.5, design: .monospaced))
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
                                .font(.system(size: 11.5))
                                .foregroundStyle(LapisTheme.textSecondary)
                            Spacer()
                            Text(ModalFormatters.formatTokens(row.tokens))
                                .font(.system(size: 11.5, design: .monospaced))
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
        dismiss()
    }
}

// MARK: - 6. AttentionModalView (640×520)

/// Lists every session needing user attention or carrying pending approval requests.
struct AttentionModalView: View {
    @Bindable var store: WorkspaceStore
    var onDismiss: () -> Void = {}

    @Environment(\.dismiss) private var dismiss

    private var flaggedSessions: [SessionInfo] {
        store.sessions.filter { session in
            session.id != store.sideTerminalSessionId && (!session.attentionRequests.isEmpty || session.needsMe)
        }
    }

    var body: some View {
        LapisModalShell(width: 640, height: 520, onDismiss: closeModal) {
            HStack(spacing: 8) {
                Image(systemName: "bell.badge")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LapisTheme.accentAmber)
                Text("Attention Requests")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(LapisTheme.textPrimary)
            }
        } content: {
            ScrollView {
                VStack(spacing: 10) {
                    if flaggedSessions.isEmpty {
                        VStack(spacing: 6) {
                            Text("All clear")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(LapisTheme.textPrimary)
                            Text("No agents are waiting for approval or input right now.")
                                .font(.system(size: 12))
                                .foregroundStyle(LapisTheme.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 64)
                    } else {
                        ForEach(flaggedSessions) { session in
                            attentionSessionCard(session)
                        }
                    }
                }
                .padding(16)
            }
        } footer: {
            HStack {
                Text("\(flaggedSessions.count) \(flaggedSessions.count == 1 ? "session" : "sessions") needing attention")
                    .font(.system(size: 11))
                    .foregroundStyle(LapisTheme.textTertiary)
                Spacer()
                Button("Close", action: closeModal)
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LapisTheme.textSecondary)
            }
        }
    }

    private func attentionSessionCard(_ session: SessionInfo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                HarnessMark(harness: session.harness, size: 16, tint: LapisTheme.accentAmber)

                VStack(alignment: .leading, spacing: 1) {
                    Text(store.displayTitle(for: session))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(LapisTheme.textPrimary)
                    Text(session.category)
                        .font(.system(size: 11))
                        .foregroundStyle(LapisTheme.textTertiary)
                }

                Spacer()

                Button {
                    store.selectedSessionId = session.id
                    closeModal()
                } label: {
                    Text("Jump to Session")
                        .font(.system(size: 11.5, weight: .semibold))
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
                    .font(.system(size: 12))
                    .foregroundStyle(LapisTheme.textSecondary)
            }

            ForEach(session.attentionRequests) { req in
                VStack(alignment: .leading, spacing: 6) {
                    if !req.summary.isEmpty {
                        Text(req.summary)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(LapisTheme.textPrimary)
                    }
                    if !req.command.isEmpty {
                        Text(req.command)
                            .font(.system(size: 11.5, design: .monospaced))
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
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(LapisTheme.textTertiary)
                            }
                            if !req.reason.isEmpty {
                                Text(req.reason)
                                    .font(.system(size: 11))
                                    .foregroundStyle(LapisTheme.textSecondary)
                            }
                        }
                    }
                    if !req.options.isEmpty {
                        ChipFlowLayout(spacing: 5) {
                            ForEach(req.options, id: \.self) { opt in
                                Text(opt)
                                    .font(.system(size: 10.5, design: .monospaced))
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
        dismiss()
    }
}

// MARK: - 7. TerminalPickerModalView (⌘~, 400×320)

/// Choose local Mac or an SSH host for the right-side quick terminal.
struct TerminalPickerModalView: View {
    @Bindable var store: WorkspaceStore
    var onDismiss: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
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
        dismiss()
    }
}

// MARK: - 8. CategoryPromptModalView

enum CategoryPromptMode: Equatable {
    case createCategory(agentIdsToMove: [String] = [])
    case renameCategory(currentName: String)
    case renameSession(sessionId: String, currentTitle: String)
}

/// Lightweight prompt modal for creating a category (`⌘N`) with color swatch, or renaming a category/session.
struct CategoryPromptModalView: View {
    @Bindable var store: WorkspaceStore
    let mode: CategoryPromptMode
    var onDismiss: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var text: String = ""
    @State private var selectedColor: String = "#6fa6ff"
    @FocusState private var isFieldFocused: Bool

    private static let colorSwatches: [String] = [
        "#6fa6ff", "#71cf8a", "#b69cff", "#e6c36a",
        "#56d0e0", "#f29ac6", "#f2777e", "#9ba5b2",
    ]

    private var modalTitle: String {
        switch mode {
        case .createCategory: return "New Category"
        case .renameCategory: return "Rename Category"
        case .renameSession: return "Rename Session"
        }
    }

    private var fieldPlaceholder: String {
        switch mode {
        case .createCategory, .renameCategory: return "Category name"
        case .renameSession: return "Session title"
        }
    }

    private var confirmTitle: String {
        switch mode {
        case .createCategory: return "Create"
        case .renameCategory, .renameSession: return "Rename"
        }
    }

    private var canSubmit: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        LapisModalShell(width: 400, height: nil, onDismiss: closeModal) {
            Text(modalTitle)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(LapisTheme.textPrimary)
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                TextField(fieldPlaceholder, text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(LapisTheme.textPrimary)
                    .focused($isFieldFocused)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(LapisTheme.cardBg)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(LapisTheme.hairline, lineWidth: 1)
                    )
                    .onSubmit {
                        submit()
                    }

                if case .createCategory(let agentIds) = mode {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("COLOR")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(LapisTheme.textTertiary)

                        HStack(spacing: 10) {
                            ForEach(Self.colorSwatches, id: \.self) { hex in
                                let active = selectedColor == hex
                                Button {
                                    selectedColor = hex
                                } label: {
                                    Circle()
                                        .fill(LapisTheme.color(hex: hex))
                                        .frame(width: 20, height: 20)
                                        .overlay(
                                            Circle()
                                                .stroke(LapisTheme.textPrimary, lineWidth: active ? 2 : 0)
                                                .padding(-3)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if !agentIds.isEmpty {
                        Text("\(agentIds.count) selected \(agentIds.count == 1 ? "agent" : "agents") will move into this category.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(LapisTheme.textSecondary)
                    }
                }
            }
            .padding(16)
        } footer: {
            HStack {
                Spacer()
                Button("Cancel", action: closeModal)
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LapisTheme.textSecondary)
                    .padding(.horizontal, 10)

                Button(action: submit) {
                    Text(confirmTitle)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(canSubmit ? Color.black : LapisTheme.textTertiary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(canSubmit ? LapisTheme.accent : LapisTheme.cardBg)
                        )
                }
                .buttonStyle(.plain)
                .disabled(!canSubmit)
            }
        }
        .onAppear {
            switch mode {
            case .createCategory:
                text = ""
                let idx = store.categories.count % Self.colorSwatches.count
                selectedColor = Self.colorSwatches[idx]
            case .renameCategory(let current):
                text = current
            case .renameSession(_, let current):
                text = current
            }
            isFieldFocused = true
        }
    }

    private func submit() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        switch mode {
        case .createCategory(let agentIds):
            store.createCategory(name: trimmed, color: selectedColor)
            for id in agentIds {
                store.moveSession(id: id, toCategory: trimmed)
            }
        case .renameCategory(let oldName):
            store.renameCategory(oldName: oldName, newName: trimmed)
        case .renameSession(let sessionId, _):
            store.renameSession(id: sessionId, title: trimmed)
        }
        closeModal()
    }

    private func closeModal() {
        onDismiss()
        dismiss()
    }
}
