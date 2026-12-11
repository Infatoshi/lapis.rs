import AppKit
import LapisKit
import SwiftUI

extension SettingsModalView {
    // MARK: - Section 1: General

    @ViewBuilder
    var generalSectionRows: some View {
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
    var appearanceSectionRows: some View {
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
    var readingSectionRows: some View {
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
    var terminalSectionRows: some View {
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
    var agentsSectionRows: some View {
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
    var keysSectionRows: some View {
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
    var advancedSectionRows: some View {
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

}
