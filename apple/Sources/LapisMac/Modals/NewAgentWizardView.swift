import AppKit
import LapisKit
import SwiftUI

/// Two-phase Lapis agent launch wizard: machine + harness picker, then model/effort/mode/directory.
struct NewAgentWizardView: View {
    @Bindable var store: WorkspaceStore
    var defaultCategory: String? = nil
    var onDismiss: () -> Void = {}

    @State private var phase: Int = 0
    @State private var selectedMachine: String = ""
    @State private var selectedHarnessIndex: Int = 0
    @State private var selectedHarness: String = "agy"
    @State private var selectedModel: String = ""
    @State private var selectedEffort: String = "high"
    @State private var selectedMode: String = "full"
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
            selectedMode = store.config.defaultMode.isEmpty ? "full" : store.config.defaultMode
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
    }
}

// MARK: - 2. ResumeModalView (⌘O, 680×520)
