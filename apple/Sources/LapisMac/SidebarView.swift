import AppKit
import LapisKit
import SwiftUI

private enum SidebarDrag {
    static let categoryPrefix = "__lapis_category__:"
}

enum SidebarRenameTarget: Hashable {
    case category(String)
    case session(String)
}

/// Architectural, whisper-quiet sidebar matching Moonshot Lapis.
struct SidebarView: View {
    @Bindable var store: WorkspaceStore
    var onNewAgent: (_ category: String?) -> Void = { _ in }
    var onNewCategory: (_ moveAgentIds: [String]) -> Void = { _ in }
    var onOpenSettings: () -> Void = {}
    var onOpenCommands: () -> Void = {}

    @State private var renameTarget: SidebarRenameTarget? = nil
    @State private var renameDraft: String = ""
    @State private var targetedCategory: String? = nil
    @State private var isNewButtonDropTargeted: Bool = false
    @FocusState private var focusedRename: SidebarRenameTarget?

    private var activeCategoryName: String? {
        store.activeCategoryName
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(store.categories, id: \.self) { category in
                    categorySection(category: category)
                }

                bottomNewButton
            }
            .padding(.top, 42)
            .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(LapisTheme.sidebarBg)
        .onChange(of: focusedRename) { prev, next in
            if prev != nil, next == nil, renameTarget != nil {
                cancelRename()
            }
        }
    }

    // MARK: - Category Section

    @ViewBuilder
    private func categorySection(category: String) -> some View {
        let sessions = store.sessions(in: category)
        let catHex = store.categoryColorHex(for: category)
        let isActive = category == activeCategoryName
        let isDropTarget = targetedCategory == category
        let fullColor = LapisTheme.categoryColor(hex: catHex)
        let headerColor = isActive ? fullColor : LapisTheme.mutedCategoryColor(hex: catHex)
        let isRenamingCategory = renameTarget == .category(category)

        VStack(alignment: .leading, spacing: 0) {
            categoryHeader(
                category: category,
                sessions: sessions,
                catHex: catHex,
                isActive: isActive,
                headerColor: headerColor,
                isRenaming: isRenamingCategory,
                isDropTarget: isDropTarget
            )

            ForEach(sessions) { session in
                let isSelected = store.selectedSessionId == session.id
                let isMultiSelected = store.selectedAgentIds.contains(session.id)
                SessionSidebarRow(
                    session: session,
                    displayTitle: store.displayTitle(for: session),
                    isSelected: isSelected,
                    isMultiSelected: isMultiSelected,
                    isRenaming: renameTarget == .session(session.id),
                    renameDraft: $renameDraft,
                    focusedRename: $focusedRename,
                    categories: store.categories,
                    onSelect: { handleRowSelect(session: session) },
                    onBeginRename: { beginSessionRename(session) },
                    onCommitRename: { commitSessionRename(session) },
                    onCancelRename: { cancelRename() },
                    onToggleViewMode: {
                        store.selectedSessionId = session.id
                        store.toggleViewMode()
                    },
                    onMoveToCategory: { targetCategory in
                        moveTargetSessions(primaryId: session.id, toCategory: targetCategory)
                    },
                    onRestart: {
                        store.restartSession(id: session.id)
                    },
                    onRevealFinder: {
                        revealFolderInFinder(session.cwd)
                    },
                    onOpenEditor: {
                        openFolderInEditor(session.cwd)
                    },
                    onCopyFolderPath: {
                        copyToPasteboard(session.cwd)
                    },
                    onCopyId: {
                        copyToPasteboard(session.id)
                    },
                    onClose: {
                        store.killSession(id: session.id)
                    }
                )
            }
        }
        .overlay(alignment: .leading) {
            if isActive {
                Rectangle()
                    .fill(fullColor)
                    .frame(width: 2)
                    .padding(.vertical, 2)
            }
        }
    }

    private func categoryHeader(
        category: String,
        sessions: [SessionInfo],
        catHex: String,
        isActive: Bool,
        headerColor: Color,
        isRenaming: Bool,
        isDropTarget: Bool
    ) -> some View {
        HStack(spacing: 6) {
            if isRenaming {
                TextField("Category", text: $renameDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: max(11, LapisTheme.store.readoutFontSize - 1.5), weight: isActive ? .bold : .semibold))
                    .foregroundStyle(LapisTheme.textPrimary)
                    .focused($focusedRename, equals: .category(category))
                    .onSubmit { commitCategoryRename(category) }
                    .onExitCommand { cancelRename() }
            } else {
                Text(category.uppercased())
                    .font(.system(size: max(11, LapisTheme.store.readoutFontSize - 1.5), weight: isActive ? .bold : .semibold))
                    .tracking(0.7)
                    .foregroundStyle(headerColor)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(isDropTarget ? LapisTheme.accent.opacity(0.15) : Color.clear)
                .padding(.horizontal, 6)
        )
        .contentShape(Rectangle())
        .draggable("\(SidebarDrag.categoryPrefix)\(category)")
        .dropDestination(for: String.self) { items, _ in
            handleDrop(items: items, ontoCategory: category)
        } isTargeted: { targeted in
            targetedCategory = targeted ? category : (targetedCategory == category ? nil : targetedCategory)
        }
        .contextMenu {
            Button("New Agent in Category") {
                onNewAgent(category)
            }

            Button("Rename Category...") {
                beginCategoryRename(category)
            }

            Menu("Color") {
                let currentResolved = LapisTheme.store.resolvedCategoryHex(catHex).lowercased()
                ForEach(LapisTheme.categorySwatches) { swatch in
                    let isCurrent = swatch.hex(isLight: LapisTheme.isLight).lowercased() == currentResolved
                        || swatch.darkHex.lowercased() == catHex.lowercased()
                    Button {
                        store.setCategoryColor(name: category, color: swatch.darkHex)
                    } label: {
                        HStack {
                            Image(nsImage: swatchDotImage(hex: swatch.hex(isLight: LapisTheme.isLight)))
                            Text(isCurrent ? "\(swatch.label)  ✓" : swatch.label)
                        }
                    }
                }
            }

            if sessions.isEmpty && store.categories.count > 1 {
                Button("Remove Category", role: .destructive) {
                    store.removeCategory(name: category)
                }
            }

            Divider()

            Button("Settings...") {
                onOpenSettings()
            }
        }
    }

    // MARK: - Bottom "+ ⌘N" Action

    private var unreadSessionCount: Int {
        store.sessions.filter {
            $0.id != store.sideTerminalSessionId
                && $0.id != store.selectedSessionId
                && $0.status != "working"
                && ($0.unseen || $0.needsMe)
        }.count
    }

    private var bottomNewButton: some View {
        HStack(spacing: 4) {
            Button {
                onNewAgent(store.activeCategoryName)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 12.5, weight: .medium))
                    Text("⌘N")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(isNewButtonDropTargeted ? LapisTheme.accent : LapisTheme.textTertiary)
                .padding(.leading, 14)
                .padding(.trailing, 8)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isNewButtonDropTargeted ? LapisTheme.accent.opacity(0.15) : Color.clear)
                        .padding(.leading, 8)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if unreadSessionCount > 0 {
                Button {
                    store.markAllSeen()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("Clear")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(LapisTheme.textTertiary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, 8)
                .help("Clear all unread session pings")
            }
        }
        .dropDestination(for: String.self) { items, _ in
            let movedIds = resolveDraggedSessionIds(from: items)
            guard !movedIds.isEmpty else { return false }
            onNewCategory(movedIds)
            return true
        } isTargeted: { targeted in
            isNewButtonDropTargeted = targeted
        }
        .contextMenu {
            Button("New Agent...") {
                onNewAgent(store.activeCategoryName)
            }
            Button("New Category...") {
                onNewCategory([])
            }
            Divider()
            Button("Commands...") {
                onOpenCommands()
            }
            Button("Settings...") {
                onOpenSettings()
            }
        }
    }

    // MARK: - Selection, Drag & Drop, Rename, Folder Helpers

    private func handleRowSelect(session: SessionInfo) {
        let isCommandPressed = NSEvent.modifierFlags.contains(.command)
        if isCommandPressed {
            if store.selectedAgentIds.contains(session.id) {
                store.selectedAgentIds.remove(session.id)
            } else {
                if store.selectedAgentIds.isEmpty, let current = store.selectedSessionId {
                    store.selectedAgentIds.insert(current)
                }
                store.selectedAgentIds.insert(session.id)
            }
            if store.selectedSessionId == nil {
                store.selectedSessionId = session.id
            }
        } else {
            store.selectedAgentIds = [session.id]
            store.selectedSessionId = session.id
        }
    }

    private func handleDrop(items: [String], ontoCategory targetCategory: String) -> Bool {
        var handled = false
        for raw in items {
            if raw.hasPrefix(SidebarDrag.categoryPrefix) {
                let draggedCategory = String(raw.dropFirst(SidebarDrag.categoryPrefix.count))
                if draggedCategory != targetCategory,
                   let targetIndex = store.categories.firstIndex(of: targetCategory)
                {
                    store.reorderCategory(name: draggedCategory, to: targetIndex)
                    handled = true
                }
            } else {
                let ids = resolveDraggedSessionIds(from: [raw])
                for id in ids {
                    store.moveSession(id: id, toCategory: targetCategory)
                    handled = true
                }
            }
        }
        return handled
    }

    private func resolveDraggedSessionIds(from items: [String]) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for raw in items where !raw.hasPrefix(SidebarDrag.categoryPrefix) {
            if store.selectedAgentIds.contains(raw) && store.selectedAgentIds.count > 1 {
                for id in store.selectedAgentIds where store.sessions.contains(where: { $0.id == id }) {
                    if seen.insert(id).inserted {
                        result.append(id)
                    }
                }
            } else if store.sessions.contains(where: { $0.id == raw }) {
                if seen.insert(raw).inserted {
                    result.append(raw)
                }
            }
        }
        return result
    }

    private func moveTargetSessions(primaryId: String, toCategory targetCategory: String) {
        if store.selectedAgentIds.contains(primaryId) && store.selectedAgentIds.count > 1 {
            for id in store.selectedAgentIds {
                store.moveSession(id: id, toCategory: targetCategory)
            }
        } else {
            store.moveSession(id: primaryId, toCategory: targetCategory)
        }
    }

    private func beginCategoryRename(_ category: String) {
        let target = SidebarRenameTarget.category(category)
        renameDraft = category
        renameTarget = target
        DispatchQueue.main.async {
            if renameTarget == target {
                focusedRename = target
            }
        }
    }

    private func commitCategoryRename(_ oldName: String) {
        let next = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        cancelRename()
        if !next.isEmpty && next != oldName {
            store.renameCategory(oldName: oldName, newName: next)
        }
    }

    private func beginSessionRename(_ session: SessionInfo) {
        let target = SidebarRenameTarget.session(session.id)
        renameDraft = session.title
        renameTarget = target
        DispatchQueue.main.async {
            if renameTarget == target {
                focusedRename = target
            }
        }
    }

    private func commitSessionRename(_ session: SessionInfo) {
        let next = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        cancelRename()
        if !next.isEmpty && next != session.title {
            store.renameSession(id: session.id, title: next)
        }
    }

    private func cancelRename() {
        renameTarget = nil
        focusedRename = nil
        renameDraft = ""
    }

    private func expandPath(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return FileManager.default.homeDirectoryForCurrentUser.path
        }
        return (trimmed as NSString).expandingTildeInPath
    }

    private func revealFolderInFinder(_ rawCwd: String) {
        let path = expandPath(rawCwd)
        let url = URL(fileURLWithPath: path)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func openFolderInEditor(_ rawCwd: String) {
        let path = expandPath(rawCwd)
        let folderURL = URL(fileURLWithPath: path)
        let configured = store.config.editor.trimmingCharacters(in: .whitespacesAndNewlines)
        let appName: String = switch configured.lowercased() {
        case "", "code", "vscode", "visual studio code": "Visual Studio Code"
        case "cursor": "Cursor"
        case "zed": "Zed"
        case "windsurf": "Windsurf"
        case "xcode": "Xcode"
        default: configured
        }

        if let resolvedApp = resolveApplicationURL(named: appName) {
            NSWorkspace.shared.open([folderURL], withApplicationAt: resolvedApp, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(folderURL)
        }
    }

    private func resolveApplicationURL(named appName: String) -> URL? {
        let fm = FileManager.default
        let candidates = [
            "/Applications/\(appName).app",
            (NSHomeDirectory() as NSString).appendingPathComponent("Applications/\(appName).app"),
        ]
        for path in candidates where fm.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    private func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func swatchDotImage(hex: String) -> NSImage {
        let size = NSSize(width: 10, height: 10)
        let image = NSImage(size: size)
        image.lockFocus()
        let color = NSColor(LapisTheme.color(hex: hex))
        color.setFill()
        NSBezierPath(ovalIn: NSRect(origin: .zero, size: size)).fill()
        image.unlockFocus()
        return image
    }
}

extension SidebarView {
    init(
        store: WorkspaceStore,
        onOpenPalette: @escaping () -> Void,
        onNewAgent: @escaping () -> Void = {},
        onToggleBrowser: (() -> Void)? = nil
    ) {
        self.init(
            store: store,
            onNewAgent: { _ in onNewAgent() },
            onNewCategory: { _ in },
            onOpenSettings: {},
            onOpenCommands: onOpenPalette
        )
    }
}

// MARK: - Session Row

struct SessionSidebarRow: View {
    let session: SessionInfo
    let displayTitle: String
    let isSelected: Bool
    let isMultiSelected: Bool
    let isRenaming: Bool
    @Binding var renameDraft: String
    var focusedRename: FocusState<SidebarRenameTarget?>.Binding
    let categories: [String]

    let onSelect: () -> Void
    let onBeginRename: () -> Void
    let onCommitRename: () -> Void
    let onCancelRename: () -> Void
    let onToggleViewMode: () -> Void
    let onMoveToCategory: (String) -> Void
    let onRestart: () -> Void
    let onRevealFinder: () -> Void
    let onOpenEditor: () -> Void
    let onCopyFolderPath: () -> Void
    let onCopyId: () -> Void
    let onClose: () -> Void

    @State private var isHovered: Bool = false

    private var displayModel: String {
        LapisTheme.displayModelName(session.model)
    }

    private var rowBackground: Color {
        if isSelected || isMultiSelected {
            return LapisTheme.selectedBg
        }
        if isHovered {
            return LapisTheme.hoverBg
        }
        return .clear
    }

    private var iconTint: Color {
        if isSelected {
            return LapisTheme.textPrimary
        }
        return session.alive ? LapisTheme.textSecondary : LapisTheme.textTertiary
    }

    private var titleTint: Color {
        if isSelected {
            return LapisTheme.textPrimary
        }
        return session.alive ? LapisTheme.textSecondary : LapisTheme.textTertiary
    }

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 8) {
                HarnessMark(harness: session.harness, size: 15, tint: iconTint)

                if isRenaming {
                    TextField("Session title", text: $renameDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: LapisTheme.store.chromeFontSize, weight: .medium))
                        .foregroundStyle(LapisTheme.textPrimary)
                        .focused(focusedRename, equals: .session(session.id))
                        .onSubmit { onCommitRename() }
                        .onExitCommand { onCancelRename() }
                } else {
                    Text(displayTitle)
                        .font(.system(size: LapisTheme.store.chromeFontSize, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(titleTint)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 4)

                if !displayModel.isEmpty {
                    EffortAuraText(displayModel, effort: session.effort, fontSize: LapisTheme.store.readoutFontSize, weight: .regular)
                }

                statusIndicator
            }
            .padding(.horizontal, 10)
            .frame(height: LapisTheme.store.sidebarRowHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(rowBackground)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .onHover { isHovered = $0 }
        .draggable(session.id)
        .contextMenu {
            Button("Rename...") {
                onBeginRename()
            }

            Button(session.viewMode == "thread" ? "Switch to Terminal" : "Switch to Thread") {
                onToggleViewMode()
            }

            Menu("Move to Category") {
                ForEach(categories, id: \.self) { category in
                    Button {
                        onMoveToCategory(category)
                    } label: {
                        Text(category == session.category ? "\(category)  ✓" : category)
                    }
                }
            }

            Button("Restart Session") {
                onRestart()
            }

            Divider()

            Button("Reveal Folder in Finder") {
                onRevealFinder()
            }

            Button("Open Folder in Editor") {
                onOpenEditor()
            }

            Button("Copy Folder Path") {
                onCopyFolderPath()
            }

            Button("Copy Session ID") {
                onCopyId()
            }

            Divider()

            Button("Close Session", role: .destructive) {
                onClose()
            }
        }
    }

    @ViewBuilder
    private var statusIndicator: some View {
        if !session.attentionRequests.isEmpty {
            Rectangle()
                .fill(LapisTheme.attention)
                .frame(width: 7, height: 7)
                .rotationEffect(.degrees(45))
                .frame(width: 9, height: 9)
        } else if !session.alive || session.status == "exited" {
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(LapisTheme.textTertiary)
                .frame(width: 7, height: 2)
                .frame(width: 9, height: 9)
        } else if session.status == "working" {
            Circle()
                .fill(LapisTheme.activity)
                .frame(width: 5.5, height: 5.5)
                .frame(width: 9, height: 9)
        } else if !isSelected && (session.needsMe || session.unseen) {
            Circle()
                .fill(LapisTheme.accent)
                .frame(width: 5.5, height: 5.5)
                .frame(width: 9, height: 9)
        }
    }
}
