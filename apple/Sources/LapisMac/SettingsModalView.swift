import AppKit
import LapisKit
import SwiftUI

/// Full 7-section searchable Lapis Settings modal (`⌘,`), matching `overnight/moonshot-20261124` parity.
struct SettingsModalView: View {
    @Bindable var store: WorkspaceStore
    var onDismiss: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var draft: LapisConfig = .default
    @State private var selectedSection: SettingsSection = .general
    @State private var searchQuery: String = ""
    @FocusState private var isSearchFocused: Bool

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

    private struct WindowThemeSpec: Identifiable {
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

    private struct ThreadThemeSpec: Identifiable {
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

    private struct ShortcutRow: Identifiable {
        let id: String
        let action: String
        let keys: String
        init(_ action: String, _ keys: String) {
            self.id = "\(action):\(keys)"
            self.action = action
            self.keys = keys
        }
    }

    private static let windowThemes: [WindowThemeSpec] = [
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

    private static let threadThemes: [ThreadThemeSpec] = [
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

    private static let terminalFontFamilies = [
        "SF Mono",
        "Menlo",
        "JetBrains Mono",
        "Monaco",
        "Courier New",
    ]

    private static let defaultHarnesses: [(id: String, label: String)] = [
        ("agy", "Antigravity"),
        ("claude", "Claude"),
        ("codex", "Codex"),
        ("omp", "OMP"),
        ("opencode", "OpenCode"),
        ("grok", "Grok"),
        ("kimi", "Kimi"),
        ("shell", "Shell"),
    ]

    private static let shortcutRows: [ShortcutRow] = [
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

    private var trimmedQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var isSearching: Bool {
        !trimmedQuery.isEmpty
    }

    private func matchesSearch(_ text: String) -> Bool {
        guard isSearching else { return true }
        let haystack = text.lowercased()
        return trimmedQuery
            .split(whereSeparator: { $0.isWhitespace })
            .allSatisfy { haystack.contains($0) }
    }

    private func shouldShowRow(section: SettingsSection, searchText: String) -> Bool {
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

    private func closeModal() {
        onDismiss()
        dismiss()
    }

    private func commit(_ mutate: (inout LapisConfig) -> Void) {
        mutate(&draft)
        LapisThemeStore.shared.apply(config: draft)
        store.saveConfig(draft)
    }

    // MARK: - Left Navigation Column

    private var sidebarColumn: some View {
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

    private var contentColumn: some View {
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

    private var hasAnySearchMatch: Bool {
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

    // MARK: - Section 1: General

    @ViewBuilder
    private var generalSectionRows: some View {
        let rows: [(key: String, keywords: String)] = [
            ("finish", "finish chime sound play finished"),
            ("alert", "alert sound play needs attention"),
            ("notify", "background notify notification"),
            ("awake", "keep mac awake caffeinate"),
            ("sidebar", "show sidebar rail"),
            ("previews", "show bottom previews"),
            ("guess", "guess next prompt tab offer"),
        ]
        let anyShown = isSearching && rows.contains { matchesSearch("general \($0.keywords)") }
        if anyShown {
            sectionSearchHeader("General")
        }

        if shouldShowRow(section: .general, searchText: "finish chime sound play finished") {
            settingCard {
                HStack(spacing: 12) {
                    rowLabels("Finish chime", detail: "Play a subtle tone when an agent finishes a turn.")
                    Spacer()
                    actionButton("Play") {
                        store.playChime(kind: "finished")
                    }
                    Toggle("", isOn: Binding(
                        get: { draft.finishSound },
                        set: { val in commit { $0.finishSound = val } }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
            }
        }

        if shouldShowRow(section: .general, searchText: "alert sound play needs attention") {
            settingCard {
                HStack(spacing: 12) {
                    rowLabels("Alert sound", detail: "Play an alert when an agent asks for approval or attention.")
                    Spacer()
                    actionButton("Play") {
                        store.playChime(kind: "needs")
                    }
                    Toggle("", isOn: Binding(
                        get: { draft.alertSound },
                        set: { val in commit { $0.alertSound = val } }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
            }
        }

        if shouldShowRow(section: .general, searchText: "background notify notification") {
            toggleRow(
                title: "Background notify",
                detail: "Deliver a macOS notification when Lapis is in the background.",
                isOn: Binding(get: { draft.notify }, set: { v in commit { $0.notify = v } })
            )
        }

        if shouldShowRow(section: .general, searchText: "keep mac awake caffeinate") {
            toggleRow(
                title: "Keep Mac awake",
                detail: "Prevent idle sleep while active agents are running.",
                isOn: Binding(get: { draft.keepAwake }, set: { v in commit { $0.keepAwake = v } })
            )
        }

        if shouldShowRow(section: .general, searchText: "show sidebar rail") {
            toggleRow(
                title: "Show sidebar",
                detail: "Display the category and session rail on the left.",
                isOn: Binding(get: { draft.sidebarVisible }, set: { v in commit { $0.sidebarVisible = v } })
            )
        }

        if shouldShowRow(section: .general, searchText: "show bottom previews") {
            toggleRow(
                title: "Show bottom previews",
                detail: "Show live mini terminal tiles below the active stage.",
                isOn: Binding(get: { draft.previewsVisible }, set: { v in commit { $0.previewsVisible = v } })
            )
        }

        if shouldShowRow(section: .general, searchText: "guess next prompt tab offer") {
            toggleRow(
                title: "Guess next prompt",
                detail: "Offer an inline Tab suggestion in the composer after turns.",
                isOn: Binding(get: { draft.guessNextPrompt }, set: { v in commit { $0.guessNextPrompt = v } })
            )
        }
    }

    // MARK: - Section 2: Appearance

    @ViewBuilder
    private var appearanceSectionRows: some View {
        let keywords = [
            "appearance system dark light mode",
            "preview card colors",
            "window theme lapis graphite daylight solarized amber contrast oled",
            "density comfortable compact minimal",
        ]
        if isSearching && keywords.contains(where: { matchesSearch("appearance \($0)") }) {
            sectionSearchHeader("Appearance")
        }

        if shouldShowRow(section: .appearance, searchText: "appearance system dark light mode") {
            settingCard {
                HStack(spacing: 12) {
                    rowLabels("Appearance", detail: "Light, dark, or match your macOS appearance.")
                    Spacer()
                    segmentedRow(
                        options: [("system", "System"), ("dark", "Dark"), ("light", "Light")],
                        selected: draft.appearance
                    ) { choice in
                        commit { cfg in
                            cfg.appearance = choice
                            if choice == "light" {
                                cfg.visualTheme = cfg.lightVisualTheme
                                if cfg.windowTheme != "daylight" {
                                    cfg.windowTheme = "daylight"
                                }
                            } else if choice == "dark" {
                                cfg.visualTheme = cfg.darkVisualTheme
                                if cfg.windowTheme == "daylight" {
                                    cfg.windowTheme = "lapis"
                                }
                            }
                        }
                    }
                }
            }
        }

        if shouldShowRow(section: .appearance, searchText: "preview card colors") {
            settingCard {
                VStack(alignment: .leading, spacing: 8) {
                    rowLabels("Preview", detail: "Live preview of your window chrome and reading theme.")
                    SettingsPreviewCard(
                        windowTheme: activeWindowThemeSpec,
                        threadTheme: activeThreadThemeSpec,
                        readingFont: draft.readingFont,
                        codeFont: draft.codeFont,
                        readingSize: Int(draft.readingSize)
                    )
                }
            }
        }

        if shouldShowRow(section: .appearance, searchText: "window theme lapis graphite daylight solarized amber contrast oled") {
            settingCard {
                VStack(alignment: .leading, spacing: 10) {
                    rowLabels("Window theme", detail: "Sidebar, chrome surfaces, borders, and focus accents.")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 144, maximum: 180), spacing: 10)], spacing: 10) {
                        ForEach(Self.windowThemes) { theme in
                            windowThemeSwatch(theme)
                        }
                    }
                }
            }
        }

        if shouldShowRow(section: .appearance, searchText: "density comfortable compact minimal") {
            settingCard {
                HStack(spacing: 12) {
                    rowLabels("Density", detail: "Adjust spacing in the sidebar and session chrome.")
                    Spacer()
                    segmentedRow(
                        options: [("comfortable", "Comfortable"), ("compact", "Compact"), ("minimal", "Minimal")],
                        selected: draft.density
                    ) { choice in
                        commit { $0.density = choice }
                    }
                }
            }
        }
    }

    // MARK: - Section 3: Reading View

    @ViewBuilder
    private var readingSectionRows: some View {
        let keywords = [
            "thread theme claude terminal tokyo-night codex graphite black claude-light codex-light",
            "reading font system serif avenir next helvetica neue",
            "code font system terminal font menlo",
            "text size",
            "reading width",
            "open files in editor",
            "show every agent as a thread",
        ]
        if isSearching && keywords.contains(where: { matchesSearch("reading view \($0)") }) {
            sectionSearchHeader("Reading view")
        }

        if shouldShowRow(section: .reading, searchText: "thread theme claude terminal tokyo-night codex graphite black claude-light codex-light") {
            settingCard {
                VStack(alignment: .leading, spacing: 12) {
                    rowLabels("Thread theme", detail: "Surface and syntax palette for transcript reading view.")

                    Text("DARK")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(LapisTheme.textTertiary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 144, maximum: 180), spacing: 10)], spacing: 10) {
                        ForEach(Self.threadThemes.filter(\.isDark)) { theme in
                            threadThemeSwatch(theme)
                        }
                    }

                    Text("LIGHT")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(LapisTheme.textTertiary)
                        .padding(.top, 2)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 144, maximum: 180), spacing: 10)], spacing: 10) {
                        ForEach(Self.threadThemes.filter { !$0.isDark }) { theme in
                            threadThemeSwatch(theme)
                        }
                    }
                }
            }
        }

        if shouldShowRow(section: .reading, searchText: "reading font system serif avenir next helvetica neue") {
            settingCard {
                HStack(spacing: 12) {
                    rowLabels("Reading font", detail: "Prose typeface used in thread replies.")
                    Spacer()
                    segmentedRow(
                        options: [
                            ("system", "System"),
                            ("serif", "Serif"),
                            ("avenir", "Avenir Next"),
                            ("helvetica", "Helvetica Neue"),
                        ],
                        selected: draft.readingFont
                    ) { choice in
                        commit { $0.readingFont = choice }
                    }
                }
            }
        }

        if shouldShowRow(section: .reading, searchText: "code font system terminal font menlo") {
            settingCard {
                HStack(spacing: 12) {
                    rowLabels("Code font", detail: "Monospace typeface used in code blocks and diffs.")
                    Spacer()
                    segmentedRow(
                        options: [
                            ("system", "System"),
                            ("terminal", "Terminal font"),
                            ("menlo", "Menlo"),
                        ],
                        selected: draft.codeFont
                    ) { choice in
                        commit { $0.codeFont = choice }
                    }
                }
            }
        }

        if shouldShowRow(section: .reading, searchText: "text size") {
            settingCard {
                HStack(spacing: 12) {
                    rowLabels("Text size", detail: "Base font size for thread transcripts (10–32px).")
                    Spacer()
                    stepperControl(
                        valueText: "\(draft.readingSize)px",
                        canDecrement: draft.readingSize > 10,
                        canIncrement: draft.readingSize < 32,
                        onDecrement: { commit { $0.readingSize = max(10, $0.readingSize - 1) } },
                        onIncrement: { commit { $0.readingSize = min(32, $0.readingSize + 1) } }
                    )
                }
            }
        }

        if shouldShowRow(section: .reading, searchText: "reading width") {
            settingCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        rowLabels("Reading width", detail: "Maximum column width as a percentage of the stage.")
                        Spacer()
                        readoutBadge("\(draft.readingWidth)%")
                    }
                    Slider(
                        value: Binding(
                            get: { Double(draft.readingWidth) },
                            set: { val in
                                let rounded = UInt16(min(100, max(50, val.rounded())))
                                commit { $0.readingWidth = rounded }
                            }
                        ),
                        in: 50...100,
                        step: 1
                    )
                    .tint(LapisTheme.accent)
                }
            }
        }

        if shouldShowRow(section: .reading, searchText: "open files in editor") {
            settingCard {
                HStack(spacing: 12) {
                    rowLabels("Open files in", detail: "External editor invoked when clicking file links.")
                    Spacer()
                    TextField("Visual Studio Code", text: Binding(
                        get: { draft.editor },
                        set: { val in commit { $0.editor = val } }
                    ))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(LapisTheme.textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(width: 210)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(LapisTheme.stageBg)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(LapisTheme.hairline, lineWidth: 1)
                    )
                }
            }
        }

        if shouldShowRow(section: .reading, searchText: "show every agent as a thread") {
            toggleRow(
                title: "Show every agent as a thread",
                detail: "Default supported harnesses to the structured reading view on launch.",
                isOn: Binding(get: { draft.visualAll }, set: { v in commit { $0.visualAll = v } })
            )
        }
    }

    // MARK: - Section 4: Terminal

    @ViewBuilder
    private var terminalSectionRows: some View {
        let keywords = [
            "terminal font family sf mono menlo jetbrains mono monaco courier new",
            "terminal font size",
            "terminal sample preview",
            "scroll to bottom on typing",
        ]
        if isSearching && keywords.contains(where: { matchesSearch("terminal \($0)") }) {
            sectionSearchHeader("Terminal")
        }

        if shouldShowRow(section: .terminal, searchText: "terminal font family sf mono menlo jetbrains mono monaco courier new") {
            settingCard {
                VStack(alignment: .leading, spacing: 10) {
                    rowLabels("Font family", detail: "Fixed-width font used by embedded and side terminals.")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Self.terminalFontFamilies, id: \.self) { family in
                                let selected = draft.terminalFontFamily == family
                                Button {
                                    commit { $0.terminalFontFamily = family }
                                } label: {
                                    Text(family)
                                        .font(.custom(family, size: 12))
                                        .foregroundStyle(selected ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .fill(selected ? LapisTheme.selectedBg : LapisTheme.stageBg)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .stroke(selected ? LapisTheme.accent : LapisTheme.hairline, lineWidth: 1)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }

        if shouldShowRow(section: .terminal, searchText: "terminal font size") {
            settingCard {
                HStack(spacing: 12) {
                    rowLabels("Font size", detail: "Terminal cell font size in points (10–32px).")
                    Spacer()
                    stepperControl(
                        valueText: "\(draft.terminalFontSize)px",
                        canDecrement: draft.terminalFontSize > 10,
                        canIncrement: draft.terminalFontSize < 32,
                        onDecrement: { commit { $0.terminalFontSize = max(10, $0.terminalFontSize - 1) } },
                        onIncrement: { commit { $0.terminalFontSize = min(32, $0.terminalFontSize + 1) } }
                    )
                }
            }
        }

        if shouldShowRow(section: .terminal, searchText: "terminal sample preview") {
            settingCard {
                VStack(alignment: .leading, spacing: 8) {
                    rowLabels("Sample", detail: "Live rendering in \(draft.terminalFontFamily) at \(draft.terminalFontSize)px.")
                    Text("~/lapis $ codex   0O 1lI {}[] ->")
                        .font(.custom(draft.terminalFontFamily, size: CGFloat(draft.terminalFontSize)))
                        .foregroundStyle(LapisTheme.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(LapisTheme.windowBg)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(LapisTheme.hairline, lineWidth: 1)
                        )
                }
            }
        }

        if shouldShowRow(section: .terminal, searchText: "scroll to bottom on typing") {
            toggleRow(
                title: "Scroll to bottom on typing",
                detail: "Snap back to the active cursor whenever you send keystrokes.",
                isOn: Binding(
                    get: { draft.scrollToBottomOnTyping },
                    set: { v in commit { $0.scrollToBottomOnTyping = v } }
                )
            )
        }
    }

    // MARK: - Section 5: New Agents

    @ViewBuilder
    private var agentsSectionRows: some View {
        let keywords = [
            "default harness agy claude codex omp opencode grok kimi shell",
            "default starting folder directory",
            "default approval mode accept edits auto full access",
        ]
        if isSearching && keywords.contains(where: { matchesSearch("new agents \($0)") }) {
            sectionSearchHeader("New agents")
        }

        if shouldShowRow(section: .agents, searchText: "default harness agy claude codex omp opencode grok kimi shell") {
            settingCard {
                VStack(alignment: .leading, spacing: 10) {
                    rowLabels("Default harness", detail: "Preselected CLI when launching a new agent.")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 112, maximum: 140), spacing: 8)], spacing: 8) {
                        ForEach(Self.defaultHarnesses, id: \.id) { item in
                            let selected = draft.defaultHarness == item.id
                            Button {
                                commit { $0.defaultHarness = item.id }
                            } label: {
                                HStack(spacing: 7) {
                                    HarnessMark(
                                        harness: item.id,
                                        size: 14,
                                        tint: selected ? LapisTheme.accent : LapisTheme.textSecondary
                                    )
                                    Text(item.label)
                                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(selected ? LapisTheme.selectedBg : LapisTheme.stageBg)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .stroke(selected ? LapisTheme.accent : LapisTheme.hairline, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }

        if shouldShowRow(section: .agents, searchText: "default starting folder directory") {
            settingCard {
                VStack(alignment: .leading, spacing: 8) {
                    rowLabels("Default starting folder", detail: "Working directory used when none is specified.")
                    HStack(spacing: 8) {
                        TextField("~/dev", text: Binding(
                            get: { draft.defaultFolder },
                            set: { val in commit { $0.defaultFolder = val } }
                        ))
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(LapisTheme.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(LapisTheme.stageBg)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(LapisTheme.hairline, lineWidth: 1)
                        )

                        actionButton("…") {
                            let panel = NSOpenPanel()
                            panel.canChooseFiles = false
                            panel.canChooseDirectories = true
                            panel.allowsMultipleSelection = false
                            if !draft.defaultFolder.isEmpty {
                                let expanded = (draft.defaultFolder as NSString).expandingTildeInPath
                                panel.directoryURL = URL(fileURLWithPath: expanded)
                            }
                            if panel.runModal() == .OK, let url = panel.url {
                                commit { $0.defaultFolder = url.path }
                            }
                        }
                    }
                }
            }
        }

        if shouldShowRow(section: .agents, searchText: "default approval mode accept edits auto full access") {
            settingCard {
                HStack(spacing: 12) {
                    rowLabels("Default approval mode", detail: "Permission level granted to newly launched agents.")
                    Spacer()
                    segmentedRow(
                        options: [
                            ("edits", "Accept edits"),
                            ("auto", "Auto"),
                            ("full", "Full access"),
                        ],
                        selected: draft.defaultMode
                    ) { choice in
                        commit { $0.defaultMode = choice }
                    }
                }
            }
        }
    }

    // MARK: - Section 6: Keys

    @ViewBuilder
    private var keysSectionRows: some View {
        let matchingRows = Self.shortcutRows.filter { row in
            shouldShowRow(section: .keys, searchText: "keys keyboard shortcuts \(row.action) \(row.keys)")
        }
        if isSearching && !matchingRows.isEmpty {
            sectionSearchHeader("Keys")
        }

        if !matchingRows.isEmpty {
            settingCard {
                VStack(spacing: 0) {
                    ForEach(Array(matchingRows.enumerated()), id: \.element.id) { idx, row in
                        HStack {
                            Text(row.action)
                                .font(.system(size: 12.5))
                                .foregroundStyle(LapisTheme.textPrimary)
                            Spacer()
                            readoutBadge(row.keys)
                        }
                        .padding(.vertical, 7)

                        if idx < matchingRows.count - 1 {
                            Rectangle()
                                .fill(LapisTheme.hairline)
                                .frame(height: 1)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Section 7: Advanced

    @ViewBuilder
    private var advancedSectionRows: some View {
        let keywords = [
            "tab overdue hours",
            "config file path reveal finder reset defaults",
        ]
        if isSearching && keywords.contains(where: { matchesSearch("advanced \($0)") }) {
            sectionSearchHeader("Advanced")
        }

        if shouldShowRow(section: .advanced, searchText: "tab overdue hours") {
            settingCard {
                HStack(spacing: 12) {
                    rowLabels("Tab overdue hours", detail: "Mark idle agents overdue after this many hours (0–48h).")
                    Spacer()
                    stepperControl(
                        valueText: "\(draft.overdueHours)h",
                        canDecrement: draft.overdueHours > 0,
                        canIncrement: draft.overdueHours < 48,
                        onDecrement: { commit { $0.overdueHours = $0.overdueHours > 0 ? $0.overdueHours - 1 : 0 } },
                        onIncrement: { commit { $0.overdueHours = min(48, $0.overdueHours + 1) } }
                    )
                }
            }
        }

        if shouldShowRow(section: .advanced, searchText: "config file path reveal finder reset defaults") {
            settingCard {
                VStack(alignment: .leading, spacing: 10) {
                    rowLabels("Configuration file", detail: "Saved automatically on every change.")

                    let pathDisplay = store.config.configPath.isEmpty ? "~/.config/lapis/lapis.json" : store.config.configPath
                    Text(pathDisplay)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(LapisTheme.textSecondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(LapisTheme.stageBg)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(LapisTheme.hairline, lineWidth: 1)
                        )

                    HStack(spacing: 8) {
                        actionButton("Reveal in Finder") {
                            let raw = store.config.configPath.isEmpty ? "~/.config/lapis/lapis.json" : store.config.configPath
                            let expanded = (raw as NSString).expandingTildeInPath
                            let url = URL(fileURLWithPath: expanded)
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        }
                        Spacer()
                        Button {
                            let preservedPath = draft.configPath.isEmpty ? store.config.configPath : draft.configPath
                            var reset = LapisConfig.default
                            reset.configPath = preservedPath
                            draft = reset
                            LapisThemeStore.shared.apply(config: reset)
                            store.saveConfig(reset)
                        } label: {
                            Text("Reset Defaults")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(LapisTheme.attentionCoral)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(LapisTheme.attentionCoral.opacity(0.1))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .stroke(LapisTheme.attentionCoral.opacity(0.35), lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Swatches & Controls

    private var activeWindowThemeSpec: WindowThemeSpec {
        Self.windowThemes.first(where: { $0.id == draft.windowTheme }) ?? Self.windowThemes[0]
    }

    private var activeThreadThemeSpec: ThreadThemeSpec {
        Self.threadThemes.first(where: { $0.id == draft.visualTheme }) ?? Self.threadThemes[0]
    }

    private func windowThemeSwatch(_ theme: WindowThemeSpec) -> some View {
        let selected = draft.windowTheme == theme.id
        return Button {
            commit { cfg in
                cfg.windowTheme = theme.id
                if theme.isLight && cfg.appearance == "dark" {
                    cfg.appearance = "light"
                    cfg.visualTheme = cfg.lightVisualTheme
                } else if !theme.isLight && cfg.appearance == "light" {
                    cfg.appearance = "dark"
                    cfg.visualTheme = cfg.darkVisualTheme
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                VStack(spacing: 5) {
                    HStack(spacing: 3) {
                        Circle().fill(LapisTheme.color(hex: theme.fault)).frame(width: 5, height: 5)
                        Circle().fill(LapisTheme.color(hex: theme.attention)).frame(width: 5, height: 5)
                        Circle().fill(LapisTheme.color(hex: theme.activity)).frame(width: 5, height: 5)
                        Spacer()
                    }
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(LapisTheme.color(hex: theme.surface))
                            .frame(width: 24, height: 22)
                        VStack(alignment: .leading, spacing: 3) {
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(LapisTheme.color(hex: theme.text).opacity(0.85))
                                .frame(height: 4)
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(LapisTheme.color(hex: theme.mutedText).opacity(0.65))
                                .frame(width: 54, height: 3)
                            HStack(spacing: 3) {
                                ForEach(
                                    [theme.focusedBorder, theme.activity, theme.attention, theme.fault],
                                    id: \.self
                                ) { hex in
                                    RoundedRectangle(cornerRadius: 1.5)
                                        .fill(LapisTheme.color(hex: hex))
                                        .frame(width: 14, height: 5)
                                }
                            }
                        }
                    }
                }
                .padding(7)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(LapisTheme.color(hex: theme.card))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(
                            selected ? LapisTheme.accent : LapisTheme.color(hex: theme.border),
                            lineWidth: selected ? 2 : 1
                        )
                )

                Text(theme.label)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }

    private func threadThemeSwatch(_ theme: ThreadThemeSpec) -> some View {
        let selected = draft.visualTheme == theme.id
        return Button {
            commit { cfg in
                cfg.visualTheme = theme.id
                if theme.isDark {
                    cfg.darkVisualTheme = theme.id
                    if cfg.appearance == "light" {
                        cfg.appearance = "dark"
                        if cfg.windowTheme == "daylight" {
                            cfg.windowTheme = "lapis"
                        }
                    }
                } else {
                    cfg.lightVisualTheme = theme.id
                    if cfg.appearance == "dark" {
                        cfg.appearance = "light"
                        cfg.windowTheme = "daylight"
                    }
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Spacer()
                        RoundedRectangle(cornerRadius: 3)
                            .fill(LapisTheme.color(hex: theme.raised))
                            .frame(width: 56, height: 8)
                    }
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(LapisTheme.color(hex: theme.text).opacity(0.85))
                        .frame(width: 96, height: 4)
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(LapisTheme.color(hex: theme.muted).opacity(0.75))
                        .frame(width: 72, height: 3)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(LapisTheme.color(hex: theme.code))
                        .frame(height: 10)
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 1)
                                .fill(LapisTheme.color(hex: theme.accent))
                                .frame(width: 28, height: 3)
                                .padding(.leading, 5)
                        }
                }
                .padding(7)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(LapisTheme.color(hex: theme.background))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(
                            selected ? LapisTheme.accent : LapisTheme.color(hex: theme.border),
                            lineWidth: selected ? 2 : 1
                        )
                )

                Text(theme.label)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }

    private func sectionSearchHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(LapisTheme.textTertiary)
            .padding(.top, 4)
    }

    private func settingCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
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

    private func toggleRow(title: String, detail: String, isOn: Binding<Bool>) -> some View {
        settingCard {
            HStack(spacing: 12) {
                rowLabels(title, detail: detail)
                Spacer()
                Toggle("", isOn: isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
        }
    }

    private func rowLabels(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(LapisTheme.textPrimary)
            Text(detail)
                .font(.system(size: 11.5))
                .foregroundStyle(LapisTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func segmentedRow(
        options: [(id: String, label: String)],
        selected: String,
        onSelect: @escaping (String) -> Void
    ) -> some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.id) { opt in
                let active = opt.id == selected
                Button {
                    onSelect(opt.id)
                } label: {
                    Text(opt.label)
                        .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                        .foregroundStyle(active ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                        .padding(.horizontal, 10)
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
                .fill(LapisTheme.stageBg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(LapisTheme.hairline, lineWidth: 1)
        )
    }

    private func stepperControl(
        valueText: String,
        canDecrement: Bool,
        canIncrement: Bool,
        onDecrement: @escaping () -> Void,
        onIncrement: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 6) {
            actionButton("-", enabled: canDecrement, action: onDecrement)
            readoutBadge(valueText)
            actionButton("+", enabled: canIncrement, action: onIncrement)
        }
    }

    private func actionButton(_ label: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(enabled ? LapisTheme.textPrimary : LapisTheme.textTertiary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(LapisTheme.stageBg)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(LapisTheme.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private func readoutBadge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
            .foregroundStyle(LapisTheme.textPrimary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(LapisTheme.stageBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(LapisTheme.hairline, lineWidth: 1)
            )
    }

    // MARK: - Live Preview Card

    private struct SettingsPreviewCard: View {
        let windowTheme: WindowThemeSpec
        let threadTheme: ThreadThemeSpec
        let readingFont: String
        let codeFont: String
        let readingSize: Int

        private var sansFont: Font {
            let clamped = CGFloat(min(16, max(11, readingSize)))
            switch readingFont {
            case "serif":
                return .system(size: clamped, design: .serif)
            case "avenir":
                return .custom("Avenir Next", size: clamped)
            case "helvetica":
                return .custom("Helvetica Neue", size: clamped)
            default:
                return .system(size: clamped)
            }
        }

        private var monoFont: Font {
            let clamped = CGFloat(max(10, Int((Double(min(16, max(11, readingSize))) * 0.86).rounded())))
            switch codeFont {
            case "menlo":
                return .custom("Menlo", size: clamped)
            case "terminal":
                let tf = LapisThemeStore.shared.terminalFontFamily.trimmingCharacters(in: .whitespacesAndNewlines)
                if tf.isEmpty || tf.caseInsensitiveCompare("SF Mono") == .orderedSame || tf.caseInsensitiveCompare("system") == .orderedSame {
                    return .system(size: clamped, design: .monospaced)
                }
                return .custom(tf, size: clamped)
            default:
                return .system(size: clamped, design: .monospaced)
            }
        }

        var body: some View {
            HStack(spacing: 0) {
                // Mini sidebar in window theme
                VStack(alignment: .leading, spacing: 6) {
                    Text("LAPIS")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(LapisTheme.color(hex: windowTheme.mutedText))
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(LapisTheme.color(hex: windowTheme.card))
                        .frame(height: 18)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .stroke(LapisTheme.color(hex: windowTheme.focusedBorder), lineWidth: 1)
                        )
                        .overlay(alignment: .leading) {
                            Text("kernel-gate")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(LapisTheme.color(hex: windowTheme.text))
                                .padding(.leading, 6)
                        }
                    Text("api-server")
                        .font(.system(size: 9.5))
                        .foregroundStyle(LapisTheme.color(hex: windowTheme.mutedText))
                        .padding(.leading, 6)
                    Spacer(minLength: 0)
                }
                .padding(9)
                .frame(width: 112)
                .background(LapisTheme.color(hex: windowTheme.surface))

                Rectangle()
                    .fill(LapisTheme.color(hex: windowTheme.border))
                    .frame(width: 1)

                // Mini thread in thread theme
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Spacer()
                        Text("Is the build green?")
                            .font(sansFont)
                            .foregroundStyle(LapisTheme.color(hex: threadTheme.text))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(LapisTheme.color(hex: threadTheme.raised))
                            )
                    }

                    Text("Yes. All 43 checks pass; run ")
                        .font(sansFont)
                        .foregroundStyle(LapisTheme.color(hex: threadTheme.text))
                        + Text("ctest")
                        .font(monoFont)
                        .foregroundStyle(LapisTheme.color(hex: threadTheme.accent))
                        + Text(" again after the next edit.")
                        .font(sansFont)
                        .foregroundStyle(LapisTheme.color(hex: threadTheme.text))

                    Text("ctest --test-dir build -j 4")
                        .font(monoFont)
                        .foregroundStyle(LapisTheme.color(hex: threadTheme.accent))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(LapisTheme.color(hex: threadTheme.code))
                        )
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LapisTheme.color(hex: threadTheme.background))
            }
            .frame(height: 122)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(LapisTheme.color(hex: windowTheme.border), lineWidth: 1)
            )
        }
    }
}
