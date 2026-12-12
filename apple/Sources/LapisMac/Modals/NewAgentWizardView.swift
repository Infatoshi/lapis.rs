import AppKit
import LapisKit
import SwiftUI

/// Keyboard-first two-phase Lapis agent launch wizard (`⌘N`):
/// mirrors `ModelFlyoutPicker`'s zero-mouse arrow + Return + Backspace + Esc navigation.
struct NewAgentWizardView: View {
    @Bindable var store: WorkspaceStore
    var defaultCategory: String? = nil
    var onDismiss: () -> Void = {}

    private enum PhaseOneSection: Int, CaseIterable, Equatable {
        case model
        case effort
        case mode
        case directory
        case category
        case title
    }

    private enum TextFieldFocus: Hashable {
        case directory
        case title
        case category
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
    @State private var activeSection: PhaseOneSection = .model
    @State private var keyMonitor = KeyMonitorBox()
    @FocusState private var focusedTextField: TextFieldFocus?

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

    private static let approvalModes: [(id: String, label: String)] = [
        ("edits", "Accept edits"),
        ("auto", "Auto"),
        ("full", "Full access"),
    ]

    private static let fallbackEfforts = ["low", "medium", "high", "xhigh", "max"]

    private var machineOptions: [String] {
        [""] + store.sshHosts
    }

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

    private var visiblePhaseOneSections: [PhaseOneSection] {
        var list: [PhaseOneSection] = []
        if !activeHarnessChoice.models.isEmpty {
            list.append(.model)
        }
        if selectedHarness != "shell" {
            list.append(.effort)
            list.append(.mode)
        }
        list.append(.directory)
        list.append(.category)
        list.append(.title)
        return list
    }

    private var folderSuggestions: [String] {
        var pool: [String] = []
        if let cur = store.selectedSession?.cwd, !cur.isEmpty {
            pool.append(cur)
        }
        for folder in store.hotFolders where !pool.contains(folder) {
            pool.append(folder)
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if !pool.contains(home) {
            pool.append(home)
        }
        let query = directory.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if focusedTextField == .directory, !query.isEmpty {
            let filtered = pool.filter {
                $0.lowercased().contains(query) || ModalFormatters.shortenedPath($0).lowercased().contains(query)
            }
            if !filtered.isEmpty {
                return Array(filtered.prefix(6))
            }
        }
        return Array(pool.prefix(6))
    }

    private var categoryChoices: [String] {
        var cats = store.categories
        if cats.isEmpty {
            cats = ["general"]
        }
        let current = category.trimmingCharacters(in: .whitespacesAndNewlines)
        if !current.isEmpty && !cats.contains(current) {
            cats.append(current)
        }
        return cats
    }

    var body: some View {
        LapisModalShell(width: 520, height: 470, onDismiss: closeModal) {
            HStack(spacing: 8) {
                if phase == 1 {
                    Button {
                        returnToPhaseZero()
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
                    Text(machineOptions.count > 1 ? "↑↓ Harness   ←→ Machine   ↵ Next   ⌘↵ Start   Esc Close" : "↑↓ Harness   ↵ Next   ⌘↵ Start   Esc Close")
                        .font(.system(size: 11))
                        .foregroundStyle(LapisTheme.textTertiary)
                    Spacer()
                    Button("Cancel", action: closeModal)
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(LapisTheme.textSecondary)
                } else {
                    Text(focusedTextField != nil ? "↵ Done editing   ⌘↵ Start   Esc Back" : "↑↓ Row   ←→ Pick   E Edit text   ↵ Start   ⌫ Back")
                        .font(.system(size: 11))
                        .foregroundStyle(LapisTheme.textTertiary)
                    Spacer()
                    Button(action: launchAgent) {
                        Text("Start ↵")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.black)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(LapisTheme.accent)
                            )
                    }
                    .buttonStyle(.plain)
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
            NSApp.keyWindow?.makeFirstResponder(nil)
            installKeyMonitor()
        }
        .onDisappear {
            keyMonitor.remove()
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
            VStack(alignment: .leading, spacing: 10) {
                if !activeHarnessChoice.models.isEmpty {
                    sectionContainer(.model) {
                        fieldLabel("MODEL", active: activeSection == .model)
                        ChipFlowLayout(spacing: 6) {
                            ForEach(activeHarnessChoice.models) { model in
                                let active = selectedModel == model.id
                                Button {
                                    activeSection = .model
                                    focusedTextField = nil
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
                    sectionContainer(.effort) {
                        fieldLabel("EFFORT", active: activeSection == .effort)
                        HStack(spacing: 6) {
                            ForEach(availableEfforts, id: \.self) { level in
                                let active = selectedEffort == level
                                let color = LapisTheme.effortColor(level)
                                Button {
                                    activeSection = .effort
                                    focusedTextField = nil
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

                    sectionContainer(.mode) {
                        fieldLabel("APPROVAL MODE", active: activeSection == .mode)
                        HStack(spacing: 2) {
                            ForEach(Self.approvalModes, id: \.id) { opt in
                                let active = selectedMode == opt.id
                                Button {
                                    activeSection = .mode
                                    focusedTextField = nil
                                    selectedMode = opt.id
                                } label: {
                                    Text(opt.label)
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

                sectionContainer(.directory) {
                    HStack {
                        fieldLabel("DIRECTORY", active: activeSection == .directory)
                        Spacer()
                        if activeSection == .directory && focusedTextField != .directory {
                            Text("←→ Cycle · E Type")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(LapisTheme.textTertiary)
                        }
                    }
                    HStack(spacing: 6) {
                        TextField("~/dev/project", text: $directory)
                            .textFieldStyle(.plain)
                            .focused($focusedTextField, equals: .directory)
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
                                    .stroke(focusedTextField == .directory ? LapisTheme.accent : LapisTheme.hairline, lineWidth: 1)
                            )
                            .onTapGesture {
                                activeSection = .directory
                                focusedTextField = .directory
                            }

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
                                let active = directory == folder
                                Button {
                                    activeSection = .directory
                                    focusedTextField = nil
                                    directory = folder
                                } label: {
                                    Text(ModalFormatters.shortenedPath(folder))
                                        .font(.system(size: 10.5, weight: active ? .semibold : .regular, design: .monospaced))
                                        .foregroundStyle(active ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(
                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                .fill(active ? LapisTheme.selectedBg : LapisTheme.cardBg)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                .stroke(active ? LapisTheme.accent : LapisTheme.hairline, lineWidth: 1)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                sectionContainer(.category) {
                    HStack {
                        fieldLabel("CATEGORY", active: activeSection == .category)
                        Spacer()
                        if activeSection == .category && focusedTextField != .category {
                            Text("←→ Cycle · E Type")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(LapisTheme.textTertiary)
                        }
                    }
                    ChipFlowLayout(spacing: 6) {
                        ForEach(categoryChoices, id: \.self) { cat in
                            let active = category == cat
                            Button {
                                activeSection = .category
                                focusedTextField = nil
                                category = cat
                            } label: {
                                Text(cat)
                                    .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                                    .foregroundStyle(active ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .fill(active ? LapisTheme.selectedBg : LapisTheme.cardBg)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .stroke(active ? LapisTheme.accent : LapisTheme.hairline, lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if focusedTextField == .category {
                        TextField("category name", text: $category)
                            .textFieldStyle(.plain)
                            .focused($focusedTextField, equals: .category)
                            .font(.system(size: 12))
                            .foregroundStyle(LapisTheme.textPrimary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 6).fill(LapisTheme.cardBg))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(LapisTheme.accent, lineWidth: 1))
                    }
                }

                sectionContainer(.title) {
                    HStack {
                        fieldLabel("TITLE (OPTIONAL)", active: activeSection == .title)
                        Spacer()
                        if activeSection == .title && focusedTextField != .title {
                            Text("E Type · ↵ Start")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(LapisTheme.textTertiary)
                        }
                    }
                    TextField("optional", text: $title)
                        .textFieldStyle(.plain)
                        .focused($focusedTextField, equals: .title)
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
                                .stroke(focusedTextField == .title ? LapisTheme.accent : LapisTheme.hairline, lineWidth: 1)
                        )
                        .onTapGesture {
                            activeSection = .title
                            focusedTextField = .title
                        }
                }
            }
            .padding(14)
        }
    }

    private func sectionContainer<Content: View>(
        _ section: PhaseOneSection,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let focused = activeSection == section
        return VStack(alignment: .leading, spacing: 6) {
            content()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(focused ? LapisTheme.selectedBg.opacity(0.45) : Color.clear)
        )
        .overlay(alignment: .leading) {
            if focused {
                RoundedRectangle(cornerRadius: 1)
                    .fill(LapisTheme.accent)
                    .frame(width: 2)
                    .padding(.vertical, 6)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            activeSection = section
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

    private func fieldLabel(_ text: String, active: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(active ? LapisTheme.accent : LapisTheme.textTertiary)
    }

    // MARK: - Keyboard Navigation (ModelFlyoutPicker Parity)

    private func installKeyMonitor() {
        keyMonitor.remove()
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { event in
            handleKeyDown(event)
        }) {
            keyMonitor.monitor = UnsafeMonitor(raw: m)
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        let flags = event.modifierFlags.intersection([.command, .control, .option])
        let shift = event.modifierFlags.contains(.shift)
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        // ⌘N closes the modal toggle-style.
        if flags == .command && chars == "n" {
            closeModal()
            return nil
        }

        // ⌘↵ launches immediately from either phase or while typing.
        if flags == .command && (event.keyCode == 36 || event.keyCode == 76) {
            if phase == 0 {
                selectedHarness = harnessChoices[selectedHarnessIndex].id
                applyDefaults(for: selectedHarness)
            }
            launchAgent()
            return nil
        }

        if !flags.isEmpty {
            return event
        }

        // When typing inside a text field, only intercept Escape / Return / Tab.
        if focusedTextField != nil {
            switch event.keyCode {
            case 53: // Escape exits text editing back to row nav
                focusedTextField = nil
                return nil
            case 36, 76: // Return finishes editing the field
                focusedTextField = nil
                return nil
            case 48: // Tab exits text field and moves to next/prev section
                focusedTextField = nil
                stepPhaseOneSection(delta: shift ? -1 : 1)
                return nil
            default:
                return event
            }
        }

        if phase == 0 {
            switch event.keyCode {
            case 53: // Esc
                closeModal()
                return nil
            case 126: // Up
                let count = harnessChoices.count
                selectedHarnessIndex = (selectedHarnessIndex - 1 + count) % count
                selectedHarness = harnessChoices[selectedHarnessIndex].id
                return nil
            case 125: // Down
                let count = harnessChoices.count
                selectedHarnessIndex = (selectedHarnessIndex + 1) % count
                selectedHarness = harnessChoices[selectedHarnessIndex].id
                return nil
            case 123: // Left -> previous machine
                stepMachine(delta: -1)
                return nil
            case 124: // Right -> next machine if multiple, else advance
                if machineOptions.count > 1 {
                    stepMachine(delta: 1)
                } else {
                    advanceToPhaseOne(harnessId: harnessChoices[selectedHarnessIndex].id)
                }
                return nil
            case 48: // Tab -> cycle machine
                stepMachine(delta: shift ? -1 : 1)
                return nil
            case 36, 76: // Return -> next phase
                advanceToPhaseOne(harnessId: harnessChoices[selectedHarnessIndex].id)
                return nil
            default:
                // Swallow stray unmodified keys while the modal is active so nothing leaks into the prompt bar.
                return nil
            }
        }

        // Phase 1 keyboard navigation (no text field focused)
        switch event.keyCode {
        case 53: // Esc
            closeModal()
            return nil
        case 51: // Backspace -> back to Phase 0
            returnToPhaseZero()
            return nil
        case 126: // Up
            stepPhaseOneSection(delta: -1)
            return nil
        case 125: // Down
            stepPhaseOneSection(delta: 1)
            return nil
        case 48: // Tab / Shift+Tab
            stepPhaseOneSection(delta: shift ? -1 : 1)
            return nil
        case 123: // Left
            stepCurrentPhaseOneValue(delta: -1)
            return nil
        case 124: // Right
            stepCurrentPhaseOneValue(delta: 1)
            return nil
        case 36, 76: // Return -> launch immediately!
            launchAgent()
            return nil
        default:
            if chars == "e" || chars == "/" {
                if activeSection == .directory {
                    focusedTextField = .directory
                    return nil
                } else if activeSection == .category {
                    focusedTextField = .category
                    return nil
                } else if activeSection == .title {
                    focusedTextField = .title
                    return nil
                }
            }
            return nil
        }
    }

    private func stepMachine(delta: Int) {
        let opts = machineOptions
        guard opts.count > 1 else { return }
        let idx = opts.firstIndex(of: selectedMachine) ?? 0
        selectedMachine = opts[(idx + delta + opts.count) % opts.count]
    }

    private func stepPhaseOneSection(delta: Int) {
        let sections = visiblePhaseOneSections
        guard !sections.isEmpty else { return }
        let idx = sections.firstIndex(of: activeSection) ?? 0
        activeSection = sections[(idx + delta + sections.count) % sections.count]
    }

    private func stepCurrentPhaseOneValue(delta: Int) {
        switch activeSection {
        case .model:
            let models = activeHarnessChoice.models
            guard !models.isEmpty else { return }
            let idx = models.firstIndex(where: { $0.id == selectedModel }) ?? 0
            let next = models[(idx + delta + models.count) % models.count]
            selectedModel = next.id
            if !next.defaultEffort.isEmpty {
                selectedEffort = next.defaultEffort
            }
        case .effort:
            let efforts = availableEfforts
            guard !efforts.isEmpty else { return }
            let idx = efforts.firstIndex(of: selectedEffort) ?? 0
            selectedEffort = efforts[(idx + delta + efforts.count) % efforts.count]
        case .mode:
            let modes = Self.approvalModes
            let idx = modes.firstIndex(where: { $0.id == selectedMode }) ?? 0
            selectedMode = modes[(idx + delta + modes.count) % modes.count].id
        case .directory:
            let folders = folderSuggestions
            guard !folders.isEmpty else { return }
            let idx = folders.firstIndex(of: directory) ?? -1
            let nextIdx = idx < 0 ? 0 : (idx + delta + folders.count) % folders.count
            directory = folders[nextIdx]
        case .category:
            let cats = categoryChoices
            guard !cats.isEmpty else { return }
            let idx = cats.firstIndex(of: category) ?? 0
            category = cats[(idx + delta + cats.count) % cats.count]
        case .title:
            focusedTextField = .title
        }
    }

    private func advanceToPhaseOne(harnessId: String) {
        selectedHarness = harnessId
        applyDefaults(for: harnessId)
        focusedTextField = nil
        phase = 1
        activeSection = visiblePhaseOneSections.first ?? .directory
    }

    private func returnToPhaseZero() {
        focusedTextField = nil
        phase = 0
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
        keyMonitor.remove()
        onDismiss()
    }
}
