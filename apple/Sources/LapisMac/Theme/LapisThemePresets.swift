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

// MARK: - Built-In Presets

extension LapisThemeStore {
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
            muted: "#b1aea4",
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
}
