import AppKit
import LapisKit
import SwiftUI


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
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(LapisTheme.textPrimary)
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                TextField(lapisPlaceholder: fieldPlaceholder, text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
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
                            .strokeBorder(isFieldFocused ? LapisTheme.accent.opacity(0.72) : LapisTheme.hairline, lineWidth: 1)
                    )
                    .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                        guard case .createCategory = mode, press.modifiers.intersection([.command, .shift, .option, .control]).isEmpty else { return .ignored }
                        let colors = Self.colorSwatches
                        let index = colors.firstIndex(of: selectedColor) ?? 0
                        selectedColor = colors[(index + (press.key == .downArrow ? 1 : -1) + colors.count) % colors.count]
                        return .handled
                    }
                    .onSubmit {
                        submit()
                    }

                if case .createCategory(let agentIds) = mode {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Color   ↑↓")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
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
                            .font(.system(size: 13.5))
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
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(LapisTheme.textSecondary)
                    .padding(.horizontal, 10)

                Button(action: submit) {
                    Text(confirmTitle)
                        .font(.system(size: 13.5, weight: .semibold))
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
    }
}
