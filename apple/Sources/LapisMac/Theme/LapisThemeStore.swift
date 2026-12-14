import AppKit
import LapisKit
import SwiftUI

// MARK: - Observable Theme Store

@MainActor
@Observable
final class LapisThemeStore {
    static let shared = LapisThemeStore()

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

    var workTitleSize: CGFloat { max(17, effectiveReadingSize - 1) }
    var workDetailSize: CGFloat { max(15.5, effectiveReadingSize - 2) }
    var paragraphLeading: CGFloat { max(6, (effectiveReadingSize * 0.42).rounded()) }
    var turnSpacing: CGFloat { max(30, (effectiveReadingSize * 1.8).rounded()) }

    var composerFontSize: CGFloat {
        max(16, (effectiveReadingSize * 0.94).rounded())
    }

    var sidebarFontSize: CGFloat {
        switch density.lowercased() {
        case "minimal": return 16
        case "compact": return 16.5
        case "spacious": return 19
        default: return 18
        }
    }

    var sidebarCategoryFontSize: CGFloat {
        max(14, sidebarFontSize - 2.5)
    }

    var sidebarRowHeight: CGFloat {
        switch density.lowercased() {
        case "minimal": return 35
        case "compact": return 38
        case "spacious": return 48
        default: return 44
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
            : LapisTheme.mixHex(c.background, "#ffffff", fraction: 0.035)
        let borderBrightHex = c.isLight
            ? LapisTheme.mixHex(c.border, "#000000", fraction: 0.14)
            : LapisTheme.mixHex(c.border, "#ffffff", fraction: 0.12)
        let tertiaryHex = LapisTheme.mixHex(c.muted, c.background, fraction: 0.12)
        let selectionHex = LapisTheme.mixHex(c.raised, c.text, fraction: 0.035)
        let attentionHex = c.isLight ? "#b45309" : "#e59b4b"

        return LapisPalette(
            windowBg: LapisTheme.color(hex: c.code),
            sidebarBg: LapisTheme.color(hex: c.code),
            stageBg: LapisTheme.color(hex: c.background),
            cardBg: LapisTheme.color(hex: c.raised),
            cardElevated: LapisTheme.color(hex: c.raised),
            codeBg: LapisTheme.color(hex: c.code),
            hoverBg: LapisTheme.color(hex: hoverHex),
            selectedBg: LapisTheme.color(hex: selectionHex),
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
