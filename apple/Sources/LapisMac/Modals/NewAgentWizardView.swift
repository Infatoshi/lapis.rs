import AppKit
import LapisKit
import SwiftUI

struct NewAgentWizardView: View {
    let store: WorkspaceStore
    var defaultCategory: String? = nil
    var onDismiss: () -> Void = {}

    var body: some View {
        // Resolve once per catalog change, outside the launcher's keyboard and hover state.
        let groups = HierarchicalModelCatalog.resolve(store.harnessCatalog)
        NewAgentLauncher(store: store, defaultCategory: defaultCategory, onDismiss: onDismiss,
                         harnesses: groups + [.init(id: "shell", displayName: "Shell", models: [])])
    }
}

/// The model row owns both axes, as in the composer. Tab skips straight to launch settings.
struct NewAgentLauncher: View {
    typealias Catalog = HierarchicalModelCatalog
    enum Row: Hashable { case model, mode, directory, category, title }
    enum Target: Hashable { case model(String), setting(Row) }

    let store: WorkspaceStore
    let defaultCategory: String?
    let onDismiss: () -> Void
    let harnesses: [Catalog.HarnessGroup]

    @State var configuring = false
    @State var machine = ""
    @State var harnessID = ""
    @State var modelID = ""
    @State var effortOverride: String?
    @State var mode = "full"
    @State var directory = ""
    @State var category = ""
    @State var title = ""
    @State var row: Row = .model
    @State var editing = false
    @State private var hoveredHarness: String?
    @State private var hoveredModel: String?
    @State private var closing = false

    static let modes = [("edits", "Accept edits"), ("auto", "Auto"), ("full", "Full access")]

    var machines: [String] { [""] + store.sshHosts }
    var machineLabel: String { machine.isEmpty ? "This Mac" : machine }

    var harness: Catalog.HarnessGroup {
        harnesses.first { $0.id == harnessID } ?? harnesses[0]
    }

    var model: Catalog.ModelOption? {
        let models = harness.models
        return models.first { $0.id == modelID } ?? models.first
    }

    var effort: String {
        guard let model else { return "" }
        return Catalog.clampEffort(effortOverride ?? model.defaultEffort, allowed: model.efforts)
    }

    var rows: [Row] {
        model == nil ? [.directory, .category, .title] : [.model, .mode, .directory, .category, .title]
    }

    var body: some View {
        LapisModalShell(width: 504, height: panelHeight, onDismiss: closeModal) {
            header
        } content: {
            if configuring {
                configuration
            } else {
                destinations
            }
        } footer: {
            footer
        }
        .background(NewChatKeys(handler: handleKeyDown))
        .onAppear {
            harnessID = Catalog.canonicalHarnessId(store.config.defaultHarness)
            mode = store.config.defaultMode.isEmpty ? "full" : store.config.defaultMode
            let cwd = store.selectedSession?.cwd ?? ""
            directory = cwd.isEmpty ? store.config.defaultFolder : cwd
            category = defaultCategory ?? store.activeCategoryName ?? "general"
        }
    }

    // Keep the footer stationary while browsing folders or changing the selection.
    private var panelHeight: CGFloat {
        if !configuring { return 162 + 36 * CGFloat(min(harnesses.count, 9)) }
        if model == nil { return 265 }
        return 377 + 34 * CGFloat(min(harness.models.count, 6))
    }

    @ViewBuilder
    private var header: some View {
        if configuring {
            Button(action: back) {
                HStack(spacing: 9) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LapisTheme.textSecondary)
                    HarnessMark(harness: harness.id, size: 17, tint: LapisTheme.textPrimary)
                    Text(harness.displayName)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(LapisTheme.textPrimary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Back to harnesses (⌫)")
            Text(machineLabel)
                .font(.system(size: 14))
                .foregroundStyle(LapisTheme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
        } else {
            Text("New Chat")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(LapisTheme.textPrimary)
        }
    }

    private var destinations: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 18) {
                    ForEach(machines, id: \.self) { host in
                        let active = machine == host
                        Button {
                            machine = host
                        } label: {
                            Label(host.isEmpty ? "This Mac" : host, systemImage: host.isEmpty ? "laptopcomputer" : "server.rack")
                                .font(.system(size: 14, weight: active ? .semibold : .regular))
                                .foregroundStyle(active ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                                .frame(height: 42)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .id(host)
                    }
                }
                .padding(.horizontal, 20)
            }
            .frame(height: 42)
            .revealSelection(machine)
            separator
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(harnesses) { group in
                        harnessRow(group)
                    }
                }
                .padding(8)
                .quietScrollbars()
            }
            .scrollBounceBehavior(.basedOnSize)
            .revealSelection(harness.id)
        }
    }

    private func harnessRow(_ group: Catalog.HarnessGroup) -> some View {
        let active = group.id == harness.id
        let installed = store.harnessCatalog.first { Catalog.canonicalHarnessId($0.id) == group.id }?.installed
        return Button {
            selectHarness(group.id)
            advance()
        } label: {
            HStack(spacing: 10) {
                HarnessMark(harness: group.id, size: 17, tint: active ? LapisTheme.accent : LapisTheme.textSecondary)
                    .frame(width: 20)
                Text(group.displayName)
                    .font(.system(size: 15.5, weight: active ? .semibold : .regular))
                    .foregroundStyle(LapisTheme.textPrimary)
                Spacer(minLength: 6)
                if installed == false && machine.isEmpty {
                    Text("Not installed")
                } else if let option = active ? model : group.models.first {
                    if active {
                        EffortAuraText(option.label, effort: effort, fontSize: 13.5)
                    } else {
                        Text(option.label)
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .opacity(active || hoveredHarness == group.id ? 1 : 0)
            }
            .lineLimit(1)
            .font(.system(size: 13.5))
            .foregroundStyle(LapisTheme.textSecondary)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .lapisRowSelection(active, hovered: hoveredHarness == group.id)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .onHover { hoveredHarness = $0 ? group.id : nil }
        .id(group.id)
    }

    private var separator: some View {
        Rectangle().fill(LapisTheme.hairline).frame(height: 0.5).padding(.horizontal, 18)
    }

    private var configuration: some View {
        ScrollView {
            VStack(spacing: 0) {
                if let model {
                    ForEach(harness.models) { option in
                        modelRow(option)
                    }
                    HStack(spacing: 8) {
                        Text("Thinking")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(LapisTheme.textSecondary)
                            .frame(width: 84, alignment: .leading)
                        ThinkingSlider(efforts: model.efforts, selection: effort, showsHeading: false) { value in
                            focus(.model)
                            effortOverride = value
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
                    separator
                        .padding(.bottom, 6)
                }
                settingsRows
            }
            .padding(8)
            .quietScrollbars()
        }
        .scrollBounceBehavior(.basedOnSize)
        .revealSelection(row == .model ? Target.model(model?.id ?? "") : .setting(row))
    }

    private func modelRow(_ option: Catalog.ModelOption) -> some View {
        let selected = option.id == model?.id
        let active = selected && row == .model
        let depth = selected ? effort : option.defaultEffort
        return Button {
            focus(.model)
            modelID = option.id
        } label: {
            HStack(spacing: 9) {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(LapisTheme.effortColor(depth))
                    .opacity(selected ? 1 : 0)
                EffortAuraText(option.label, effort: selected ? depth : "", fontSize: 15.5,
                               weight: selected ? .medium : .regular)
                    .brightness(selected ? Catalog.effortBrightness(depth) : 0)
                Spacer(minLength: 6)
                Text(Catalog.shortEffortLabel(depth))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected ? LapisTheme.effortColor(depth) : LapisTheme.textSecondary)
            }
            .padding(.horizontal, 14)
            .frame(height: 34)
            .lapisRowSelection(active, hovered: hoveredModel == option.id)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { hoveredModel = $0 ? option.id : nil }
        .id(Target.model(option.id))
    }

    private var footer: some View {
        HStack(spacing: 15) {
            if !configuring {
                hint("↑↓", "Harness")
                if machines.count > 1 { hint("←→", "Machine") }
                hint("↩", "Next")
            } else if editing {
                hint("↩", "Done")
                hint("Tab", "Next")
                hint("Esc", "Stop editing")
            } else {
                hint("Tab", "Next")
                if row == .model { hint("↑↓", "Model") }
                if row != .title { hint("←→", row == .model ? "Thinking" : "Pick") }
                if row == .directory || row == .category || row == .title { hint("E", "Edit") }
                if row == .directory { hint("⌘O", "Browse") }
                else { hint("⌫", "Back") }
            }
            Spacer(minLength: 0)
            Button(action: launch) {
                HStack(spacing: 7) {
                    Text("Start")
                    Text(configuring && !editing ? "↩" : "⌘↩")
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(LapisTheme.textPrimary)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(LapisTheme.selectedBg, in: RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)
            .help("Start now (⌘↩)")
        }
        .lineLimit(1)
    }

    private func hint(_ key: String, _ action: String) -> some View {
        HStack(spacing: 5) {
            Text(key).fontWeight(.medium).foregroundStyle(LapisTheme.textPrimary)
            Text(action).foregroundStyle(LapisTheme.textSecondary)
        }
        .font(.system(size: 13))
    }

    func closeModal() {
        guard !closing else { return }
        closing = true
        editing = false
        onDismiss()
    }

    func launch() {
        guard !closing else { return }
        let cwd = directory.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let group = category.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = cwd.isEmpty ? harness.id : (cwd as NSString).lastPathComponent
        store.spawnAgent(
            title: name.isEmpty ? fallback : name,
            category: group.isEmpty ? "general" : group,
            harness: harness.id,
            program: harness.id == "shell" ? nil : harness.id,
            cwd: cwd.isEmpty ? nil : cwd,
            model: model?.id,
            effort: model == nil ? nil : effort,
            remoteHost: machine.isEmpty ? nil : machine,
            mode: harness.id == "shell" ? nil : mode
        )
        closeModal()
    }
}
