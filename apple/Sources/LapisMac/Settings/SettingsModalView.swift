import AppKit
import LapisKit
import SwiftUI

/// Full 7-section searchable Lapis Settings modal (`⌘,`), matching `overnight/moonshot-20261124` parity.
struct SettingsModalView: View {
    @Bindable var store: WorkspaceStore
    var onDismiss: () -> Void = {}

    @State var draft: LapisConfig = .default
    @State var selectedSection: SettingsSection = .general
    @State var searchQuery: String = ""
    @FocusState var isSearchFocused: Bool

    enum SettingsSection: String, CaseIterable, Identifiable {
        case general
        case appearance
        case reading
        case terminal
        case agents
        case keys
        case advanced

        var id: String { rawValue }

        var title: String {
            switch self {
            case .general: return "General"
            case .appearance: return "Appearance"
            case .reading: return "Reading view"
            case .terminal: return "Terminal"
            case .agents: return "New agents"
            case .keys: return "Keys"
            case .advanced: return "Advanced"
            }
        }

        var symbolName: String {
            switch self {
            case .general: return "slider.horizontal.3"
            case .appearance: return "circle.lefthalf.filled"
            case .reading: return "text.alignleft"
            case .terminal: return "terminal"
            case .agents: return "plus.square"
            case .keys: return "command"
            case .advanced: return "ellipsis.circle"
            }
        }
    }

    struct WindowThemeSpec: Identifiable {
        let id: String
        let label: String
        let isLight: Bool
        let background: String
        let surface: String
        let card: String
        let border: String
        let focusedBorder: String
        let text: String
        let mutedText: String
        let activity: String
        let attention: String
        let fault: String
    }

    struct ThreadThemeSpec: Identifiable {
        let id: String
        let label: String
        let isDark: Bool
        let background: String
        let raised: String
        let code: String
        let border: String
        let text: String
        let muted: String
        let accent: String
    }

    struct ShortcutRow: Identifiable {
        let id: String
        let action: String
        let keys: String
        init(_ action: String, _ keys: String) {
            self.id = "\(action):\(keys)"
            self.action = action
            self.keys = keys
        }
    }

    static let windowThemes: [WindowThemeSpec] = [
        WindowThemeSpec(
            id: "lapis", label: "Command", isLight: false,
            background: "#090f16", surface: "#0e1822", card: "#14222e", border: "#263c48",
            focusedBorder: "#70d8c5", text: "#e4eef1", mutedText: "#94aab7",
            activity: "#74a8ff", attention: "#ffb76b", fault: "#ee7a8a"
        ),
        WindowThemeSpec(
            id: "graphite", label: "Graphite", isLight: false,
            background: "#111214", surface: "#17191c", card: "#1d2024", border: "#33383f",
            focusedBorder: "#8a93a3", text: "#eceef1", mutedText: "#969ca6",
            activity: "#6fa8dc", attention: "#f0a04b", fault: "#ec7b84"
        ),
        WindowThemeSpec(
            id: "daylight", label: "Daylight", isLight: true,
            background: "#f4f5f7", surface: "#ffffff", card: "#eceef2", border: "#c6cbd4",
            focusedBorder: "#4a5bd4", text: "#14181f", mutedText: "#545d6b",
            activity: "#0a6558", attention: "#c8342c", fault: "#803ba0"
        ),
        WindowThemeSpec(
            id: "solarized", label: "Solarized", isLight: false,
            background: "#002b36", surface: "#073642", card: "#0a4050", border: "#1c5f72",
            focusedBorder: "#b58900", text: "#eee8d5", mutedText: "#93a1a1",
            activity: "#66d7cd", attention: "#dc322f", fault: "#b7bcff"
        ),
        WindowThemeSpec(
            id: "amber", label: "Amber", isLight: false,
            background: "#17120a", surface: "#1f1810", card: "#261d12", border: "#453520",
            focusedBorder: "#e8a33d", text: "#f6ead2", mutedText: "#a2916f",
            activity: "#8fd0dc", attention: "#ff6b3d", fault: "#d09cff"
        ),
        WindowThemeSpec(
            id: "contrast", label: "High contrast", isLight: false,
            background: "#000000", surface: "#000000", card: "#0a0a0a", border: "#4a4a4a",
            focusedBorder: "#ffe14d", text: "#ffffff", mutedText: "#c8c8c8",
            activity: "#4dd2ff", attention: "#ff4d4d", fault: "#ff7af5"
        ),
        WindowThemeSpec(
            id: "oled", label: "OLED black", isLight: false,
            background: "#000000", surface: "#000000", card: "#000000", border: "#222222",
            focusedBorder: "#62d6c2", text: "#e6e6e6", mutedText: "#8e8e8e",
            activity: "#6aa6ff", attention: "#ffb454", fault: "#ff6f86"
        ),
        WindowThemeSpec(
            id: "rust", label: "Rust", isLight: false,
            background: "#110a0b", surface: "#150d0f", card: "#1b1214", border: "#382226",
            focusedBorder: "#e05a47", text: "#f3e8ea", mutedText: "#b08f94",
            activity: "#f07b67", attention: "#e59b4b", fault: "#ff6b6b"
        ),
    ]

    static let threadThemes: [ThreadThemeSpec] = [
        ThreadThemeSpec(
            id: "claude", label: "Claude", isDark: true,
            background: "#262624", raised: "#30302e", code: "#1f1e1d", border: "#3e3e38",
            text: "#e8e6dc", muted: "#a6a39a", accent: "#d97757"
        ),
        ThreadThemeSpec(
            id: "terminal", label: "Match terminal", isDark: true,
            background: "#0D1117", raised: "#171E2B", code: "#0A0D12", border: "#1F2937",
            text: "#EDF2F7", muted: "#8E9EB3", accent: "#70d8c5"
        ),
        ThreadThemeSpec(
            id: "tokyo-night", label: "Tokyo Night", isDark: true,
            background: "#1a1b26", raised: "#24283b", code: "#16161e", border: "#292e42",
            text: "#c0caf5", muted: "#737aa2", accent: "#7aa2f7"
        ),
        ThreadThemeSpec(
            id: "codex", label: "Codex", isDark: true,
            background: "#181818", raised: "#2a2a2a", code: "#111111", border: "#303030",
            text: "#ececec", muted: "#8f8f8f", accent: "#339cff"
        ),
        ThreadThemeSpec(
            id: "graphite", label: "Graphite", isDark: true,
            background: "#1e1f22", raised: "#2b2d31", code: "#17181a", border: "#35373c",
            text: "#dcdee3", muted: "#8b8f98", accent: "#5e9cff"
        ),
        ThreadThemeSpec(
            id: "black", label: "Black", isDark: true,
            background: "#000000", raised: "#161616", code: "#0b0b0b", border: "#262626",
            text: "#e6e6e6", muted: "#8a8a8a", accent: "#7aa2f7"
        ),
        ThreadThemeSpec(
            id: "claude-light", label: "Claude light", isDark: false,
            background: "#faf9f5", raised: "#efede4", code: "#f1efe7", border: "#e2dfd4",
            text: "#29261b", muted: "#66635a", accent: "#ad4f2c"
        ),
        ThreadThemeSpec(
            id: "codex-light", label: "Codex light", isDark: false,
            background: "#ffffff", raised: "#f2f2f2", code: "#f7f7f7", border: "#e5e5e5",
            text: "#0d0d0d", muted: "#6e6e6e", accent: "#0169cc"
        ),
    ]

    static let terminalFontFamilies = [
        "SF Mono",
        "Menlo",
        "JetBrains Mono",
        "Monaco",
        "Courier New",
    ]

    static let defaultHarnesses: [(id: String, label: String)] = [
        ("agy", "Antigravity"),
        ("claude", "Claude"),
        ("codex", "Codex"),
        ("omp", "OMP"),
        ("opencode", "OpenCode"),
        ("grok", "Grok"),
        ("kimi", "Kimi"),
        ("shell", "Shell"),
    ]

    static let shortcutRows: [ShortcutRow] = [
        ShortcutRow("New agent", "⌘T"),
        ShortcutRow("New category", "⌘N"),
        ShortcutRow("Resume conversation", "⌘O"),
        ShortcutRow("Search agents & transcripts", "⌘K"),
        ShortcutRow("Commands palette", "⌘⇧P"),
        ShortcutRow("Settings", "⌘,"),
        ShortcutRow("Toggle sidebar", "⌘B"),
        ShortcutRow("Toggle side terminal", "⌘`"),
        ShortcutRow("Pick side terminal machine", "⌘~"),
        ShortcutRow("Find in terminal", "⌘F"),
        ShortcutRow("Split terminal right", "⌘D"),
        ShortcutRow("Split terminal down", "⌘⇧D"),
        ShortcutRow("Zoom terminal tile", "⌘⇧Return"),
        ShortcutRow("Close session", "⌘W"),
        ShortcutRow("Reopen closed session", "⌘⇧T"),
        ShortcutRow("Jump to next attention", "⌘J"),
        ShortcutRow("Previous / Next session", "⌘[ / ⌘]"),
        ShortcutRow("Switch to session 1–9", "⌘1..9"),
        ShortcutRow("Text size bigger / smaller / reset", "⌘+ / ⌘- / ⌘0"),
        ShortcutRow("Toggle thread / terminal or close dialog", "Esc"),
    ]

    var trimmedQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    var isSearching: Bool {
        !trimmedQuery.isEmpty
    }

    func matchesSearch(_ text: String) -> Bool {
        guard isSearching else { return true }
        let haystack = text.lowercased()
        return trimmedQuery
            .split(whereSeparator: { $0.isWhitespace })
            .allSatisfy { haystack.contains($0) }
    }

    func shouldShowRow(section: SettingsSection, searchText: String) -> Bool {
        if isSearching {
            return matchesSearch("\(section.title) \(searchText)")
        }
        return selectedSection == section
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebarColumn
                .frame(width: 210)
                .background(LapisTheme.sidebarBg)

            Rectangle()
                .fill(LapisTheme.hairline)
                .frame(width: 1)

            contentColumn
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(LapisTheme.stageBg)
        }
        .frame(width: 740, height: 560)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(LapisTheme.hairline, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.45), radius: 24, x: 0, y: 12)
        .onAppear {
            draft = store.config
            isSearchFocused = true
        }
        .onKeyPress(.escape) {
            if !searchQuery.isEmpty {
                searchQuery = ""
                return .handled
            }
            closeModal()
            return .handled
        }
    }

    func closeModal() {
        onDismiss()
    }

    func commit(_ mutate: (inout LapisConfig) -> Void) {
        mutate(&draft)
        LapisThemeStore.shared.apply(config: draft)
        store.saveConfig(draft)
    }

    // MARK: - Left Navigation Column

    var sidebarColumn: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(LapisTheme.textTertiary)
                TextField("Search settings…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(LapisTheme.textPrimary)
                    .focused($isSearchFocused)
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(LapisTheme.textTertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(LapisTheme.cardBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(LapisTheme.hairline, lineWidth: 1)
            )
            .padding(.horizontal, 12)
            .padding(.top, 14)

            ScrollView {
                VStack(spacing: 2) {
                    ForEach(SettingsSection.allCases) { section in
                        let active = !isSearching && selectedSection == section
                        Button {
                            searchQuery = ""
                            selectedSection = section
                        } label: {
                            HStack(spacing: 9) {
                                Image(systemName: section.symbolName)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(active ? LapisTheme.accent : LapisTheme.textSecondary)
                                    .frame(width: 16)
                                Text(section.title)
                                    .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                                    .foregroundStyle(active ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(active ? LapisTheme.selectedBg : Color.clear)
                            )
                            .overlay(alignment: .leading) {
                                if active {
                                    RoundedRectangle(cornerRadius: 1)
                                        .fill(LapisTheme.accent)
                                        .frame(width: 2, height: 14)
                                        .padding(.leading, 2)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
            }

            Spacer()

            HStack {
                Text("⌘,")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(LapisTheme.textTertiary)
                Spacer()
                Text("Esc to close")
                    .font(.system(size: 10.5))
                    .foregroundStyle(LapisTheme.textTertiary)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
        }
    }

    // MARK: - Right Content Column

    var contentColumn: some View {
        VStack(spacing: 0) {
            HStack {
                Text(isSearching ? "Search Results" : selectedSection.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(LapisTheme.textPrimary)
                Spacer()
                Button(action: closeModal) {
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
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(LapisTheme.sidebarBg)

            Rectangle()
                .fill(LapisTheme.hairline)
                .frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    generalSectionRows
                    appearanceSectionRows
                    readingSectionRows
                    terminalSectionRows
                    agentsSectionRows
                    keysSectionRows
                    advancedSectionRows

                    if isSearching && !hasAnySearchMatch {
                        VStack(spacing: 6) {
                            Text("No settings match \"\(searchQuery)\"")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(LapisTheme.textSecondary)
                            Text("Try searching for theme, font, chime, folder, or shortcut.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(LapisTheme.textTertiary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 48)
                    }
                }
                .padding(20)
            }
        }
    }

    var hasAnySearchMatch: Bool {
        let candidates = [
            "general finish chime sound play finished",
            "general alert sound play needs attention",
            "general background notify notification",
            "general keep mac awake caffeinate",
            "general show sidebar rail",
            "general show bottom previews",
            "general guess next prompt tab offer",
            "appearance system dark light mode",
            "appearance preview card colors",
            "appearance window theme lapis graphite daylight solarized amber contrast oled",
            "appearance density comfortable compact minimal",
            "reading view thread theme claude terminal tokyo-night codex graphite black claude-light codex-light",
            "reading font system serif avenir next helvetica neue",
            "reading code font system terminal font menlo",
            "reading text size",
            "reading width",
            "reading open files in editor",
            "reading show every agent as a thread",
            "terminal font family sf mono menlo jetbrains mono monaco courier new",
            "terminal font size",
            "terminal sample preview",
            "terminal scroll to bottom on typing",
            "new agents default harness agy claude codex omp opencode grok kimi shell",
            "new agents default starting folder directory",
            "new agents default approval mode accept edits auto full access",
            "keys keyboard shortcuts table",
            "advanced tab overdue hours",
            "advanced config file path reveal finder reset defaults",
        ]
        return candidates.contains { matchesSearch($0) }
    }

}
