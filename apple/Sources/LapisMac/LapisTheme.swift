import AppKit
import LapisKit
import SwiftUI

// MARK: - Theme Definitions

struct LapisThreadTheme: Identifiable, Sendable, Equatable {
    let id: String
    let label: String
    let isLight: Bool
    let background: String
    let raised: String
    let code: String
    let border: String
    let text: String
    let muted: String
    let accent: String
    let added: String
    let removed: String
    let fault: String
}

struct LapisWindowTheme: Identifiable, Sendable, Equatable {
    let id: String
    let label: String
    let isLight: Bool
    let chromeRadius: CGFloat
    let window: String
    let panel: String
    let stage: String
    let card: String
    let elevated: String
    let hover: String
    let selected: String
    let border: String
    let borderBright: String
    let text: String
    let muted: String
    let subtle: String
    let accent: String
    let activity: String
    let attention: String
    let fault: String
    let added: String
    let removed: String
}

struct LapisCategorySwatch: Identifiable, Sendable, Equatable {
    let id: String
    let label: String
    let darkHex: String
    let lightHex: String

    func hex(isLight: Bool) -> String {
        isLight ? lightHex : darkHex
    }
}

// MARK: - Resolved Palette

struct LapisPalette: Sendable, Equatable {
    let windowBg: Color
    let sidebarBg: Color
    let stageBg: Color
    let cardBg: Color
    let cardElevated: Color
    let codeBg: Color
    let hoverBg: Color
    let selectedBg: Color

    let hairline: Color
    let hairlineBright: Color

    let textPrimary: Color
    let textSecondary: Color
    let textTertiary: Color

    let accent: Color
    let accentAmber: Color
    let accentTeal: Color
    let added: Color
    let removed: Color
    let attentionCoral: Color
    let fault: Color
    let workingBlue: Color
    let activity: Color
    let attention: Color

    let chromeRadius: CGFloat
    let isLight: Bool

    let textSecondaryHex: String
    let stageBgHex: String
}

// MARK: - Observable Theme Store

@MainActor
@Observable
final class LapisThemeStore {
    static let shared = LapisThemeStore()

    static let threadThemes: [LapisThreadTheme] = [
        LapisThreadTheme(
            id: "claude",
            label: "Claude",
            isLight: false,
            background: "#262624",
            raised: "#30302e",
            code: "#1f1e1d",
            border: "#3e3e38",
            text: "#e8e6dc",
            muted: "#a6a39a",
            accent: "#d97757",
            added: "#7fa86a",
            removed: "#c46a5b",
            fault: "#e0705f"
        ),
        LapisThreadTheme(
            id: "terminal",
            label: "Match terminal",
            isLight: false,
            background: "#0d1117",
            raised: "#1e2228",
            code: "#0a0d12",
            border: "#282c32",
            text: "#d6dbe5",
            muted: "#8b93a7",
            accent: "#60a5fa",
            added: "#449dab",
            removed: "#b4545f",
            fault: "#f7768e"
        ),
        LapisThreadTheme(
            id: "tokyo-night",
            label: "Tokyo Night",
            isLight: false,
            background: "#1a1b26",
            raised: "#24283b",
            code: "#16161e",
            border: "#292e42",
            text: "#c0caf5",
            muted: "#737aa2",
            accent: "#7aa2f7",
            added: "#449dab",
            removed: "#914c54",
            fault: "#f7768e"
        ),
        LapisThreadTheme(
            id: "codex",
            label: "Codex",
            isLight: false,
            background: "#181818",
            raised: "#2a2a2a",
            code: "#111111",
            border: "#303030",
            text: "#ececec",
            muted: "#8f8f8f",
            accent: "#339cff",
            added: "#3fb950",
            removed: "#f85149",
            fault: "#ff6b6b"
        ),
        LapisThreadTheme(
            id: "graphite",
            label: "Graphite",
            isLight: false,
            background: "#1e1f22",
            raised: "#2b2d31",
            code: "#17181a",
            border: "#35373c",
            text: "#dcdee3",
            muted: "#8b8f98",
            accent: "#5e9cff",
            added: "#4fb57a",
            removed: "#d0605e",
            fault: "#ef6b73"
        ),
        LapisThreadTheme(
            id: "black",
            label: "Black",
            isLight: false,
            background: "#000000",
            raised: "#161616",
            code: "#0b0b0b",
            border: "#262626",
            text: "#e6e6e6",
            muted: "#8a8a8a",
            accent: "#7aa2f7",
            added: "#4fb57a",
            removed: "#d0605e",
            fault: "#ef6b73"
        ),
        LapisThreadTheme(
            id: "claude-light",
            label: "Claude light",
            isLight: true,
            background: "#faf9f5",
            raised: "#efede4",
            code: "#f1efe7",
            border: "#e2dfd4",
            text: "#29261b",
            muted: "#66635a",
            accent: "#ad4f2c",
            added: "#2e7d32",
            removed: "#b3412f",
            fault: "#b3261e"
        ),
        LapisThreadTheme(
            id: "codex-light",
            label: "Codex light",
            isLight: true,
            background: "#ffffff",
            raised: "#f2f2f2",
            code: "#f7f7f7",
            border: "#e5e5e5",
            text: "#0d0d0d",
            muted: "#6e6e6e",
            accent: "#0169cc",
            added: "#1a7f37",
            removed: "#cf222e",
            fault: "#c62828"
        ),
    ]

    static let windowThemes: [LapisWindowTheme] = [
        LapisWindowTheme(
            id: "lapis",
            label: "Command",
            isLight: false,
            chromeRadius: 2,
            window: "#080a0e",
            panel: "#0a0d12",
            stage: "#0d1117",
            card: "#121721",
            elevated: "#171e2b",
            hover: "#1a2232",
            selected: "#1b2538",
            border: "#1f2937",
            borderBright: "#2e3b50",
            text: "#edf2f7",
            muted: "#8e9eb3",
            subtle: "#58657a",
            accent: "#60a5fa",
            activity: "#60a5fa",
            attention: "#e59b4b",
            fault: "#ff6b5a",
            added: "#6ee7b7",
            removed: "#f87171"
        ),
        LapisWindowTheme(
            id: "graphite",
            label: "Graphite",
            isLight: false,
            chromeRadius: 4,
            window: "#18191c",
            panel: "#17181a",
            stage: "#1e1f22",
            card: "#26282c",
            elevated: "#2b2d31",
            hover: "#2f3136",
            selected: "#35373c",
            border: "#35373c",
            borderBright: "#464950",
            text: "#dcdee3",
            muted: "#8b8f98",
            subtle: "#5f646d",
            accent: "#5e9cff",
            activity: "#5e9cff",
            attention: "#e5b063",
            fault: "#ef6b73",
            added: "#4fb57a",
            removed: "#d0605e"
        ),
        LapisWindowTheme(
            id: "daylight",
            label: "Daylight",
            isLight: true,
            chromeRadius: 6,
            window: "#f3f2ee",
            panel: "#efede6",
            stage: "#faf9f5",
            card: "#ffffff",
            elevated: "#f5f4ef",
            hover: "#ebe9e1",
            selected: "#e3e0d6",
            border: "#dfddd3",
            borderBright: "#c9c6b9",
            text: "#1f2328",
            muted: "#5f656e",
            subtle: "#8c929b",
            accent: "#2563eb",
            activity: "#2563eb",
            attention: "#b45309",
            fault: "#c62828",
            added: "#1a7f37",
            removed: "#cf222e"
        ),
        LapisWindowTheme(
            id: "solarized",
            label: "Solarized",
            isLight: false,
            chromeRadius: 2,
            window: "#00212b",
            panel: "#002631",
            stage: "#002b36",
            card: "#073642",
            elevated: "#0b3d4a",
            hover: "#0d4452",
            selected: "#114b5a",
            border: "#134c5b",
            borderBright: "#236171",
            text: "#eee8d5",
            muted: "#93a1a1",
            subtle: "#657b83",
            accent: "#268bd2",
            activity: "#2aa198",
            attention: "#b58900",
            fault: "#dc322f",
            added: "#859900",
            removed: "#cb4b16"
        ),
        LapisWindowTheme(
            id: "amber",
            label: "Amber",
            isLight: false,
            chromeRadius: 0,
            window: "#17120a",
            panel: "#1f1810",
            stage: "#17120a",
            card: "#261d12",
            elevated: "#2e2317",
            hover: "#2e2317",
            selected: "#372a1b",
            border: "#453520",
            borderBright: "#5a452a",
            text: "#f6ead2",
            muted: "#a2916f",
            subtle: "#6e6352",
            accent: "#e8a33d",
            activity: "#8fd0dc",
            attention: "#ff6b3d",
            fault: "#d09cff",
            added: "#a3c96b",
            removed: "#ff5a4a"
        ),
        LapisWindowTheme(
            id: "contrast",
            label: "Contrast",
            isLight: false,
            chromeRadius: 0,
            window: "#000000",
            panel: "#050505",
            stage: "#0a0a0a",
            card: "#121212",
            elevated: "#1a1a1a",
            hover: "#1f1f1f",
            selected: "#262626",
            border: "#3a3a3a",
            borderBright: "#5a5a5a",
            text: "#ffffff",
            muted: "#b8b8b8",
            subtle: "#7a7a7a",
            accent: "#7aa2f7",
            activity: "#5ec2e8",
            attention: "#f0b949",
            fault: "#ff6b6b",
            added: "#4fb57a",
            removed: "#f85149"
        ),
        LapisWindowTheme(
            id: "oled",
            label: "OLED",
            isLight: false,
            chromeRadius: 2,
            window: "#000000",
            panel: "#000000",
            stage: "#000000",
            card: "#0b0b0b",
            elevated: "#141414",
            hover: "#171717",
            selected: "#1d1d1d",
            border: "#1d1d1d",
            borderBright: "#2e2e2e",
            text: "#e6e6e6",
            muted: "#8a8a8a",
            subtle: "#555555",
            accent: "#7aa2f7",
            activity: "#60a5fa",
            attention: "#e59b4b",
            fault: "#ef6b73",
            added: "#4fb57a",
            removed: "#d0605e"
        ),
        LapisWindowTheme(
            id: "rust",
            label: "Rust",
            isLight: false,
            chromeRadius: 2,
            window: "#120b0c",
            panel: "#150d0f",
            stage: "#110a0b",
            card: "#1b1214",
            elevated: "#231618",
            hover: "#291a1d",
            selected: "#331f23",
            border: "#382226",
            borderBright: "#543137",
            text: "#f3e8ea",
            muted: "#b08f94",
            subtle: "#785b60",
            accent: "#e05a47",
            activity: "#f07b67",
            attention: "#e59b4b",
            fault: "#ff6b6b",
            added: "#6ec48c",
            removed: "#f06060"
        ),
    ]

    static let categorySwatches: [LapisCategorySwatch] = [
        LapisCategorySwatch(id: "blue", label: "Blue", darkHex: "#6fa6ff", lightHex: "#2360c4"),
        LapisCategorySwatch(id: "green", label: "Green", darkHex: "#71cf8a", lightHex: "#1f7340"),
        LapisCategorySwatch(id: "purple", label: "Purple", darkHex: "#b69cff", lightHex: "#7347c9"),
        LapisCategorySwatch(id: "yellow", label: "Yellow", darkHex: "#e6c36a", lightHex: "#875a00"),
        LapisCategorySwatch(id: "cyan", label: "Cyan", darkHex: "#56d0e0", lightHex: "#056f82"),
        LapisCategorySwatch(id: "pink", label: "Pink", darkHex: "#f29ac6", lightHex: "#b03374"),
        LapisCategorySwatch(id: "red", label: "Red", darkHex: "#f2777e", lightHex: "#bb2f39"),
        LapisCategorySwatch(id: "grey", label: "Grey", darkHex: "#9ba5b2", lightHex: "#5f6774"),
    ]

    var palette: LapisPalette
    var activeThreadTheme: LapisThreadTheme
    var activeWindowTheme: LapisWindowTheme

    var appearance: String = "dark"
    var windowThemeId: String = "amber"
    var visualThemeId: String = "claude"
    var density: String = "comfortable"
    var readingFont: String = "system"
    var codeFont: String = "system"
    var readingSize: CGFloat = 15
    var readingWidthPercent: CGFloat = 74
    var terminalFontFamily: String = "SF Mono"
    var terminalFontSize: CGFloat = 14

    var chromeFontSize: CGFloat {
        switch density.lowercased() {
        case "minimal": return 15
        case "compact": return 15.5
        case "spacious": return 17.5
        default: return 16
        }
    }

    var readoutFontSize: CGFloat {
        max(13, chromeFontSize - 1.5)
    }

    /// Maps C++-parity `readingSize` (`22` -> `19` pt) so macOS stays in crisp `SF Pro Text` below the `20` pt `SF Pro Display` threshold.
    var effectiveReadingSize: CGFloat {
        if readingSize > 16 {
            return max(16, (readingSize * 0.86).rounded())
        }
        return readingSize
    }

    var threadMetaSize: CGFloat {
        max(14, (effectiveReadingSize * 0.80).rounded())
    }

    var composerFontSize: CGFloat {
        max(15.5, (effectiveReadingSize * 0.90).rounded())
    }

    var sidebarFontSize: CGFloat {
        switch density.lowercased() {
        case "minimal": return 16
        case "compact": return 16.5
        case "spacious": return 18.5
        default: return 17.5
        }
    }

    var sidebarCategoryFontSize: CGFloat {
        max(13.5, sidebarFontSize - 3.0)
    }

    var sidebarRowHeight: CGFloat {
        switch density.lowercased() {
        case "minimal": return 35
        case "compact": return 38
        case "spacious": return 46
        default: return 42
        }
    }

    private init() {
        let initialWindow = Self.windowThemes.first(where: { $0.id == "amber" }) ?? Self.windowThemes[0]
        let initialThread = Self.threadThemes.first(where: { $0.id == "claude" }) ?? Self.threadThemes[0]
        self.activeWindowTheme = initialWindow
        self.activeThreadTheme = initialThread
        self.palette = Self.resolvePalette(window: initialWindow, thread: initialThread, isTerminalThread: false)
        apply(config: .default)
    }

    func apply(config: LapisConfig) {
        let cleanAppearance = config.appearance.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        appearance = cleanAppearance.isEmpty ? "dark" : cleanAppearance

        let resolvedIsLight: Bool = switch appearance {
        case "light":
            true
        case "system":
            Self.systemIsLight()
        default:
            false
        }

        let requestedWindowId = config.windowTheme.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let baseWindow = Self.windowThemes.first(where: { $0.id == requestedWindowId })
            ?? (resolvedIsLight
                ? Self.windowThemes.first(where: { $0.id == "daylight" })
                : Self.windowThemes.first(where: { $0.id == "amber" }))
            ?? Self.windowThemes[0]
        let resolvedWindow: LapisWindowTheme = {
            if appearance == "light" && !baseWindow.isLight && config.visualTheme == "terminal" {
                return Self.windowThemes.first(where: { $0.id == "daylight" }) ?? baseWindow
            }
            return baseWindow
        }()

        let rawVisual = config.visualTheme.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rawDarkVisual = config.darkVisualTheme.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rawLightVisual = config.lightVisualTheme.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let selectedVisualId: String = {
            if appearance == "system" {
                if resolvedIsLight {
                    return rawLightVisual.isEmpty ? "claude-light" : rawLightVisual
                }
                return rawDarkVisual.isEmpty ? "claude" : rawDarkVisual
            }
            if rawVisual == "terminal" {
                return "terminal"
            }
            if resolvedIsLight {
                if let match = Self.threadThemes.first(where: { $0.id == rawVisual }), match.isLight {
                    return match.id
                }
                return rawLightVisual.isEmpty ? "claude-light" : rawLightVisual
            }
            if let match = Self.threadThemes.first(where: { $0.id == rawVisual }), !match.isLight {
                return match.id
            }
            return rawDarkVisual.isEmpty ? "claude" : rawDarkVisual
        }()

        let isTerminalThread = selectedVisualId == "terminal"
        let resolvedThread: LapisThreadTheme = if isTerminalThread {
            Self.terminalThreadTheme(from: resolvedWindow)
        } else {
            Self.threadThemes.first(where: { $0.id == selectedVisualId }) ?? Self.threadThemes[0]
        }

        windowThemeId = resolvedWindow.id
        visualThemeId = selectedVisualId
        density = config.density.isEmpty ? "comfortable" : config.density
        readingFont = config.readingFont.isEmpty ? "system" : config.readingFont
        codeFont = config.codeFont.isEmpty ? "system" : config.codeFont
        readingSize = max(10, min(32, CGFloat(config.readingSize)))
        readingWidthPercent = max(45, min(100, CGFloat(config.readingWidth)))
        terminalFontFamily = config.terminalFontFamily.isEmpty ? "SF Mono" : config.terminalFontFamily
        terminalFontSize = max(8, min(36, CGFloat(config.terminalFontSize)))

        activeWindowTheme = resolvedWindow
        activeThreadTheme = resolvedThread
        palette = Self.resolvePalette(window: resolvedWindow, thread: resolvedThread, isTerminalThread: isTerminalThread)
    }

    func resolvedCategoryHex(_ rawHex: String) -> String {
        let lower = rawHex.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let swatch = Self.categorySwatches.first(where: {
            $0.darkHex.lowercased() == lower || $0.lightHex.lowercased() == lower || $0.id == lower
        }) {
            return swatch.hex(isLight: palette.isLight)
        }
        return rawHex
    }

    func mutedCategoryColor(hex: String) -> Color {
        let resolved = resolvedCategoryHex(hex)
        let mixed = LapisTheme.mixHex(resolved, palette.textSecondaryHex, fraction: 0.5)
        return LapisTheme.color(hex: mixed)
    }

    func readingFont(size: CGFloat? = nil, weight: Font.Weight = .regular) -> Font {
        Self.resolveFont(spec: readingFont, size: size ?? effectiveReadingSize, weight: weight, defaultDesign: .default)
    }

    func codeFont(size: CGFloat? = nil, weight: Font.Weight = .regular) -> Font {
        Self.resolveFont(spec: codeFont, size: size ?? max(11, (effectiveReadingSize * 0.86).rounded()), weight: weight, defaultDesign: .monospaced)
    }

    // MARK: - Resolution Helpers

    private static func systemIsLight() -> Bool {
        if let match = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) {
            return match == .aqua
        }
        return UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == nil
    }

    private static func terminalThreadTheme(from window: LapisWindowTheme) -> LapisThreadTheme {
        let stage = window.stage
        let raised = window.isLight
            ? LapisTheme.mixHex(stage, "#000000", fraction: 0.05)
            : LapisTheme.mixHex(stage, "#ffffff", fraction: 0.08)
        let code = window.isLight
            ? LapisTheme.mixHex(stage, "#000000", fraction: 0.04)
            : LapisTheme.mixHex(stage, "#000000", fraction: 0.22)
        let border = window.isLight
            ? LapisTheme.mixHex(stage, "#000000", fraction: 0.12)
            : LapisTheme.mixHex(stage, "#ffffff", fraction: 0.12)

        return LapisThreadTheme(
            id: "terminal",
            label: "Match terminal",
            isLight: window.isLight,
            background: stage,
            raised: raised,
            code: code,
            border: border,
            text: window.isLight ? window.text : "#d6dbe5",
            muted: window.isLight ? window.muted : "#8b93a7",
            accent: window.accent,
            added: "#449dab",
            removed: "#b4545f",
            fault: "#f7768e"
        )
    }

    private static func resolvePalette(
        window: LapisWindowTheme,
        thread: LapisThreadTheme,
        isTerminalThread: Bool
    ) -> LapisPalette {
        if !isTerminalThread {
            return threadTones(thread, chromeRadius: window.chromeRadius)
        }

        return LapisPalette(
            windowBg: LapisTheme.color(hex: window.window),
            sidebarBg: LapisTheme.color(hex: window.panel),
            stageBg: LapisTheme.color(hex: window.stage),
            cardBg: LapisTheme.color(hex: window.card),
            cardElevated: LapisTheme.color(hex: window.elevated),
            codeBg: LapisTheme.color(hex: thread.code),
            hoverBg: LapisTheme.color(hex: window.hover),
            selectedBg: LapisTheme.color(hex: window.selected),
            hairline: LapisTheme.color(hex: window.border),
            hairlineBright: LapisTheme.color(hex: window.borderBright),
            textPrimary: LapisTheme.color(hex: window.text),
            textSecondary: LapisTheme.color(hex: window.muted),
            textTertiary: LapisTheme.color(hex: window.subtle),
            accent: LapisTheme.color(hex: window.accent),
            accentAmber: LapisTheme.color(hex: window.attention),
            accentTeal: LapisTheme.color(hex: window.added),
            added: LapisTheme.color(hex: window.added),
            removed: LapisTheme.color(hex: window.removed),
            attentionCoral: LapisTheme.color(hex: window.fault),
            fault: LapisTheme.color(hex: window.fault),
            workingBlue: LapisTheme.color(hex: window.activity),
            activity: LapisTheme.color(hex: window.activity),
            attention: LapisTheme.color(hex: window.attention),
            chromeRadius: window.chromeRadius,
            isLight: window.isLight,
            textSecondaryHex: window.muted,
            stageBgHex: window.stage
        )
    }

    static func threadTones(_ c: LapisThreadTheme, chromeRadius: CGFloat = 2) -> LapisPalette {
        let hoverHex = c.isLight
            ? LapisTheme.mixHex(c.background, "#000000", fraction: 0.045)
            : LapisTheme.mixHex(c.background, "#ffffff", fraction: 0.055)
        let borderBrightHex = c.isLight
            ? LapisTheme.mixHex(c.border, "#000000", fraction: 0.14)
            : LapisTheme.mixHex(c.border, "#ffffff", fraction: 0.12)
        let tertiaryHex = LapisTheme.mixHex(c.muted, c.background, fraction: 0.36)
        let attentionHex = c.isLight ? "#b45309" : "#e59b4b"

        return LapisPalette(
            windowBg: LapisTheme.color(hex: c.code),
            sidebarBg: LapisTheme.color(hex: c.code),
            stageBg: LapisTheme.color(hex: c.background),
            cardBg: LapisTheme.color(hex: c.raised),
            cardElevated: LapisTheme.color(hex: c.raised),
            codeBg: LapisTheme.color(hex: c.code),
            hoverBg: LapisTheme.color(hex: hoverHex),
            selectedBg: LapisTheme.color(hex: c.raised),
            hairline: LapisTheme.color(hex: c.border),
            hairlineBright: LapisTheme.color(hex: borderBrightHex),
            textPrimary: LapisTheme.color(hex: c.text),
            textSecondary: LapisTheme.color(hex: c.muted),
            textTertiary: LapisTheme.color(hex: tertiaryHex),
            accent: LapisTheme.color(hex: c.accent),
            accentAmber: LapisTheme.color(hex: c.accent),
            accentTeal: LapisTheme.color(hex: c.added),
            added: LapisTheme.color(hex: c.added),
            removed: LapisTheme.color(hex: c.removed),
            attentionCoral: LapisTheme.color(hex: c.fault),
            fault: LapisTheme.color(hex: c.fault),
            workingBlue: LapisTheme.color(hex: c.accent),
            activity: LapisTheme.color(hex: c.accent),
            attention: LapisTheme.color(hex: attentionHex),
            chromeRadius: chromeRadius,
            isLight: c.isLight,
            textSecondaryHex: c.muted,
            stageBgHex: c.background
        )
    }

    private static func resolveFont(
        spec: String,
        size: CGFloat,
        weight: Font.Weight,
        defaultDesign: Font.Design
    ) -> Font {
        let cleaned = spec.trimmingCharacters(in: .whitespacesAndNewlines)
        switch cleaned.lowercased() {
        case "", "system", "sans", "default":
            return .system(size: size, weight: weight, design: defaultDesign)
        case "serif", "editorial":
            return .system(size: size, weight: weight, design: .serif)
        case "rounded":
            return .system(size: size, weight: weight, design: .rounded)
        case "mono", "monospaced", "monospace":
            return .system(size: size, weight: weight, design: .monospaced)
        case "avenir", "avenir next":
            return .custom("Avenir Next", size: size).weight(weight)
        case "helvetica", "helvetica neue":
            return .custom("Helvetica Neue", size: size).weight(weight)
        case "menlo":
            return .custom("Menlo", size: size).weight(weight)
        case "terminal":
            let tf = LapisThemeStore.shared.terminalFontFamily.trimmingCharacters(in: .whitespacesAndNewlines)
            if tf.isEmpty || tf.caseInsensitiveCompare("SF Mono") == .orderedSame || tf.caseInsensitiveCompare("system") == .orderedSame {
                return .system(size: size, weight: weight, design: .monospaced)
            }
            return .custom(tf, size: size).weight(weight)
        default:
            return .custom(cleaned, size: size).weight(weight)
        }
    }
}

// MARK: - Dynamic Theme Accessors

enum LapisTheme {
    @MainActor static var store: LapisThemeStore { LapisThemeStore.shared }
    @MainActor static var palette: LapisPalette { LapisThemeStore.shared.palette }

    @MainActor static var threadThemes: [LapisThreadTheme] { LapisThemeStore.threadThemes }
    @MainActor static var windowThemes: [LapisWindowTheme] { LapisThemeStore.windowThemes }
    @MainActor static var categorySwatches: [LapisCategorySwatch] { LapisThemeStore.categorySwatches }

    // MARK: - Surface Palette

    @MainActor static var windowBg: Color { palette.windowBg }
    @MainActor static var sidebarBg: Color { palette.sidebarBg }
    @MainActor static var stageBg: Color { palette.stageBg }
    @MainActor static var cardBg: Color { palette.cardBg }
    @MainActor static var cardElevated: Color { palette.cardElevated }
    @MainActor static var codeBg: Color { palette.codeBg }
    @MainActor static var hoverBg: Color { palette.hoverBg }
    @MainActor static var selectedBg: Color { palette.selectedBg }

    // MARK: - Hairlines & Chrome

    @MainActor static var hairline: Color { palette.hairline }
    @MainActor static var hairlineBright: Color { palette.hairlineBright }
    @MainActor static var chromeRadius: CGFloat { palette.chromeRadius }
    @MainActor static var isLight: Bool { palette.isLight }

    // MARK: - Typography

    @MainActor static var textPrimary: Color { palette.textPrimary }
    @MainActor static var textSecondary: Color { palette.textSecondary }
    @MainActor static var textTertiary: Color { palette.textTertiary }

    // MARK: - Signal Accents

    @MainActor static var accent: Color { palette.accent }
    @MainActor static var accentAmber: Color { palette.accentAmber }
    @MainActor static var accentTeal: Color { palette.accentTeal }
    @MainActor static var added: Color { palette.added }
    @MainActor static var removed: Color { palette.removed }
    @MainActor static var attentionCoral: Color { palette.attentionCoral }
    @MainActor static var fault: Color { palette.fault }
    @MainActor static var workingBlue: Color { palette.workingBlue }
    @MainActor static var activity: Color { palette.activity }
    @MainActor static var attention: Color { palette.attention }

    // MARK: - Fonts

    @MainActor static func readingFont(size: CGFloat? = nil, weight: Font.Weight = .regular) -> Font {
        LapisThemeStore.shared.readingFont(size: size, weight: weight)
    }

    @MainActor static func codeFont(size: CGFloat? = nil, weight: Font.Weight = .regular) -> Font {
        LapisThemeStore.shared.codeFont(size: size, weight: weight)
    }

    // MARK: - Category Colors

    @MainActor static func categoryColor(hex: String) -> Color {
        color(hex: LapisThemeStore.shared.resolvedCategoryHex(hex))
    }

    @MainActor static func mutedCategoryColor(hex: String) -> Color {
        LapisThemeStore.shared.mutedCategoryColor(hex: hex)
    }

    // MARK: - Hex Color Parser & Blender

    /// Parses `#RRGGBB`, `#RRGGBBAA`, or `#RGB` hex strings into a SwiftUI `Color`.
    static func color(hex: String) -> Color {
        guard let rgba = parseHexRGBA(hex) else {
            return Color(.sRGB, red: 0.651, green: 0.639, blue: 0.604, opacity: 1.0)
        }
        return Color(.sRGB, red: rgba.r, green: rgba.g, blue: rgba.b, opacity: rgba.a)
    }

    static func mixHex(_ hexA: String, _ hexB: String, fraction: Double) -> String {
        let t = max(0, min(1, fraction))
        guard let a = parseHexRGBA(hexA), let b = parseHexRGBA(hexB) else {
            return hexA
        }
        let r = Int(((a.r * (1 - t) + b.r * t) * 255.0).rounded())
        let g = Int(((a.g * (1 - t) + b.g * t) * 255.0).rounded())
        let bl = Int(((a.b * (1 - t) + b.b * t) * 255.0).rounded())
        return String(format: "#%02x%02x%02x", max(0, min(255, r)), max(0, min(255, g)), max(0, min(255, bl)))
    }

    private static func parseHexRGBA(_ hex: String) -> (r: Double, g: Double, b: Double, a: Double)? {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }

        var value: UInt64 = 0
        guard Scanner(string: cleaned).scanHexInt64(&value) else {
            return nil
        }

        switch cleaned.count {
        case 3:
            let r = Double((value & 0xF00) >> 8) / 15.0
            let g = Double((value & 0x0F0) >> 4) / 15.0
            let b = Double(value & 0x00F) / 15.0
            return (r, g, b, 1.0)
        case 6:
            let r = Double((value & 0xFF0000) >> 16) / 255.0
            let g = Double((value & 0x00FF00) >> 8) / 255.0
            let b = Double(value & 0x0000FF) / 255.0
            return (r, g, b, 1.0)
        case 8:
            let r = Double((value & 0xFF000000) >> 24) / 255.0
            let g = Double((value & 0x00FF0000) >> 16) / 255.0
            let b = Double((value & 0x0000FF00) >> 8) / 255.0
            let a = Double(value & 0x000000FF) / 255.0
            return (r, g, b, a)
        default:
            return nil
        }
    }

    // MARK: - Thinking-Depth Palette

    /// Returns the Moonshot `ModelTones.js` thinking-depth color for a given effort tier (`low`, `medium`, `high`, `xhigh`, `max`).
    @MainActor static func effortColor(_ effort: String) -> Color {
        guard let tone = EffortTone.from(effort) else {
            return textSecondary
        }
        return color(hex: isLight ? tone.moonshotLightHex : tone.moonshotDarkHex)
    }

    /// Condenses verbose model slugs into crisp command-deck labels while preserving custom names.
    static func displayModelName(_ rawModel: String) -> String {
        let trimmed = rawModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        let lower = trimmed.lowercased()
        let effortSuffixes = ["-xhigh", "-high", "-medium", "-low", "-max"]
        var base = trimmed
        var baseLower = lower
        for suffix in effortSuffixes where baseLower.hasSuffix(suffix) {
            base = String(base.dropLast(suffix.count))
            baseLower = String(baseLower.dropLast(suffix.count))
            break
        }

        if baseLower.contains("neon") { return "Neon" }
        if baseLower.contains("hydrogen") { return "Hydrogen" }
        if baseLower.hasPrefix("gpt-") || baseLower.hasPrefix("gpt ") {
            let parts = base
                .replacingOccurrences(of: "_", with: "-")
                .split(whereSeparator: { $0 == "-" || $0 == " " })
                .map(String.init)
            if parts.count >= 2 {
                let ver = parts[1]
                let rest = parts.dropFirst(2).map { $0.prefix(1).uppercased() + $0.dropFirst() }
                if rest.isEmpty {
                    return "GPT-\(ver)"
                }
                return "GPT-\(ver) " + rest.joined(separator: " ")
            }
        }
        if baseLower.contains("astra") { return "Astra" }
        if baseLower.contains("opus-5-5") || baseLower.contains("opus-5.5") { return "Opus 5.5" }
        if baseLower.contains("sonnet-5-5") || baseLower.contains("sonnet-5.5") { return "Sonnet 5.5" }
        if baseLower.contains("fable-5-2") || baseLower.contains("fable-5.2") { return "Fable 5.2" }
        if baseLower.hasPrefix("claude-") {
            return String(base.dropFirst("claude-".count))
                .replacingOccurrences(of: "-", with: " ")
                .capitalized
        }
        return base
    }
}

// MARK: - Effort Aura Text

/// Renders a model tag with Moonshot `ModelTones.js` colors and subtle dual-layer thinking-depth bloom.
struct EffortAuraText: View {
    let text: String
    let effort: String
    var fontSize: CGFloat = 11
    var weight: Font.Weight = .medium
    var design: Font.Design = .default

    init(
        _ text: String,
        effort: String,
        fontSize: CGFloat = 11,
        weight: Font.Weight = .medium,
        design: Font.Design = .default
    ) {
        self.text = text
        self.effort = effort
        self.fontSize = fontSize
        self.weight = weight
        self.design = design
    }

    init(
        text: String,
        effort: String,
        fontSize: CGFloat = 11,
        weight: Font.Weight = .medium,
        design: Font.Design = .default
    ) {
        self.init(text, effort: effort, fontSize: fontSize, weight: weight, design: design)
    }

    private var tone: EffortTone? {
        EffortTone.from(effort)
    }

    private var ink: Color {
        guard let tone else { return LapisTheme.textSecondary }
        return LapisTheme.color(hex: LapisTheme.isLight ? tone.moonshotLightHex : tone.moonshotDarkHex)
    }

    private var auraSpec: (innerOpacity: Double, innerRadius: CGFloat, outerOpacity: Double, outerRadius: CGFloat) {
        let lightScale = LapisTheme.isLight ? 0.28 : 1.0
        switch tone {
        case .low, .none:
            return (0, 0, 0, 0)
        case .medium:
            return (0.24 * lightScale, 2.0, 0.10 * lightScale, 5.0)
        case .high:
            return (0.36 * lightScale, 2.5, 0.16 * lightScale, 7.0)
        case .xhigh:
            return (0.50 * lightScale, 3.0, 0.24 * lightScale, 9.5)
        case .max:
            return (0.62 * lightScale, 3.5, 0.32 * lightScale, 11.5)
        }
    }

    var body: some View {
        let spec = auraSpec
        Text(text)
            .font(.system(size: fontSize, weight: weight, design: design))
            .foregroundStyle(ink)
            .lineLimit(1)
            .shadow(
                color: spec.innerRadius > 0 ? ink.opacity(spec.innerOpacity) : .clear,
                radius: spec.innerRadius,
                x: 0,
                y: 0
            )
            .shadow(
                color: spec.outerRadius > 0 ? ink.opacity(spec.outerOpacity) : .clear,
                radius: spec.outerRadius,
                x: 0,
                y: 0
            )
    }
}
