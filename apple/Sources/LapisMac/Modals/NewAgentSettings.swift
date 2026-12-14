import AppKit
import SwiftUI

extension NewAgentLauncher {
    var folders: [String] {
        var paths = [store.selectedSession?.cwd ?? "", store.config.defaultFolder] + store.hotFolders
        paths.append(NSHomeDirectory())
        var seen = Set<String>()
        let all = paths.filter { !$0.isEmpty && seen.insert($0).inserted }
        let query = directory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard editing, row == .directory, !query.isEmpty else { return all }
        let matches = all.filter {
            $0 != directory && ($0.localizedCaseInsensitiveContains(query)
                || ModalFormatters.shortenedPath($0).localizedCaseInsensitiveContains(query))
        }
        return matches.isEmpty ? all : matches
    }

    var categories: [String] {
        var names = store.categories
        if names.isEmpty { names = ["general"] }
        let current = category.trimmingCharacters(in: .whitespacesAndNewlines)
        if !current.isEmpty && !names.contains(current) { names.append(current) }
        return names
    }

    @ViewBuilder
    var settingsRows: some View {
        if model != nil {
            setting(.mode, "Mode") {
                HStack(spacing: 22) {
                    ForEach(Self.modes, id: \.0) { id, label in
                        choice(label, selected: mode == id) {
                            focus(.mode)
                            mode = id
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .id(Target.setting(.mode))
        }
        VStack(spacing: 0) {
            setting(.directory, "Folder") {
                field(.directory, value: $directory, display: ModalFormatters.shortenedPath(directory),
                      placeholder: "Default folder")
                Button(action: browse) {
                    Image(systemName: "folder")
                        .frame(width: 26, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Browse folders (⌘O)")
                .accessibilityLabel("Browse folders")
            }
            choices(folders.filter { $0 != directory }, selected: directory, isFolder: true)
                .padding(.leading, 106)
                .padding(.trailing, 14)
        }
        .id(Target.setting(.directory))
        setting(.category, "Category") {
            if editing && row == .category {
                NewChatField(prompt: "Category name", value: $category, isPath: false)
            } else {
                choices(categories, selected: category, isFolder: false)
                Button {
                    focus(.category, edit: true)
                } label: {
                    Image(systemName: "pencil")
                        .frame(width: 26, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Edit category (E)")
                .accessibilityLabel("Edit category")
            }
        }
        .id(Target.setting(.category))
        setting(.title, "Title") {
            field(.title, value: $title, display: title, placeholder: "Optional")
        }
        .id(Target.setting(.title))
    }

    private func setting<Content: View>(_ item: Row, _ label: String, @ViewBuilder content: () -> Content) -> some View {
        let active = row == item
        return HStack(spacing: 8) {
            Button { focus(item) } label: {
                Text(label)
                    .font(.system(size: 14, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                    .frame(width: 84, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            content()
        }
        .font(.system(size: 14))
        .foregroundStyle(LapisTheme.textSecondary)
        .padding(.horizontal, 14)
        .frame(height: 40)
        .lapisRowSelection(active)
    }

    private func choices(_ values: [String], selected: String, isFolder: Bool) -> some View {
        let grouped = isFolder ? Dictionary(grouping: values) { ($0 as NSString).lastPathComponent } : [:]
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 16) {
                ForEach(values, id: \.self) { value in
                    let path = ModalFormatters.shortenedPath(value)
                    let name = (path as NSString).lastPathComponent
                    let folder = (grouped[name]?.count ?? 0) > 1 ? path : name
                    choice(isFolder ? folder : value, selected: selected == value, small: isFolder) {
                        focus(isFolder ? .directory : .category)
                        if isFolder { directory = value } else { category = value }
                    }
                    .help(isFolder ? path : value)
                    .id(value)
                }
            }
        }
        .frame(height: 26)
        .revealSelection(selected)
    }

    private func choice(_ label: String, selected: Bool, small: Bool = false,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: small ? 13 : 14, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 200)
                .fixedSize(horizontal: true, vertical: false)
                .frame(height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private func field(_ item: Row, value: Binding<String>, display: String, placeholder: String) -> some View {
        if row == item && editing {
            NewChatField(prompt: placeholder, value: value, isPath: item == .directory)
        } else {
            Button {
                focus(item, edit: true)
            } label: {
                Text(value.wrappedValue.isEmpty ? placeholder : display)
                    .font(.system(size: 14, design: item == .directory ? .monospaced : .default))
                    .foregroundStyle(value.wrappedValue.isEmpty ? LapisTheme.textSecondary : LapisTheme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    func browse() {
        focus(.directory)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if !directory.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: (directory as NSString).expandingTildeInPath)
        }
        if panel.runModal() == .OK, let url = panel.url {
            directory = url.path
        }
    }
}

private struct NewChatField: View {
    let prompt: String
    @Binding var value: String
    let isPath: Bool
    @FocusState private var focused: Bool

    var body: some View {
        TextField(lapisPlaceholder: prompt, text: $value)
            .textFieldStyle(.plain)
            .font(.system(size: 14, design: isPath ? .monospaced : .default))
            .foregroundStyle(LapisTheme.textPrimary)
            .focused($focused)
            .onAppear { focused = true }
    }
}
