import LapisKit
import SwiftUI

/// OLED Obsidian/Amber command-deck design tokens and thinking-depth aura typography.
enum LapisTheme {
    // MARK: - Surface Palette

    static let windowBg = color(hex: "#080A0E")
    static let sidebarBg = color(hex: "#0A0D12")
    static let stageBg = color(hex: "#0D1117")
    static let cardBg = color(hex: "#121721")
    static let cardElevated = color(hex: "#171E2B")
    static let hoverBg = color(hex: "#1A2232")
    static let selectedBg = color(hex: "#1B2538")

    // MARK: - Hairlines & Chrome

    static let hairline = color(hex: "#1F2937")
    static let hairlineBright = color(hex: "#2E3B50")

    // MARK: - Typography

    static let textPrimary = color(hex: "#EDF2F7")
    static let textSecondary = color(hex: "#8E9EB3")
    static let textTertiary = color(hex: "#58657A")

    // MARK: - Signal Accents

    static let accentAmber = color(hex: "#E59B4B")
    static let accentTeal = color(hex: "#6EE7B7")
    static let attentionCoral = color(hex: "#FF6B5A")
    static let workingBlue = color(hex: "#60A5FA")

    // MARK: - Hex Color Parser

    /// Parses `#RRGGBB`, `#RRGGBBAA`, or `#RGB` hex strings into a SwiftUI `Color`.
    static func color(hex: String) -> Color {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }

        var value: UInt64 = 0
        guard Scanner(string: cleaned).scanHexInt64(&value) else {
            return textSecondary
        }

        switch cleaned.count {
        case 3:
            let r = Double((value & 0xF00) >> 8) / 15.0
            let g = Double((value & 0x0F0) >> 4) / 15.0
            let b = Double(value & 0x00F) / 15.0
            return Color(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
        case 6:
            let r = Double((value & 0xFF0000) >> 16) / 255.0
            let g = Double((value & 0x00FF00) >> 8) / 255.0
            let b = Double(value & 0x0000FF) / 255.0
            return Color(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
        case 8:
            let r = Double((value & 0xFF000000) >> 24) / 255.0
            let g = Double((value & 0x00FF0000) >> 16) / 255.0
            let b = Double((value & 0x0000FF00) >> 8) / 255.0
            let a = Double(value & 0x000000FF) / 255.0
            return Color(.sRGB, red: r, green: g, blue: b, opacity: a)
        default:
            return textSecondary
        }
    }

    // MARK: - Thinking-Depth Palette

    /// Returns the thinking-depth color for a given effort tier (`low`, `medium`, `high`, `xhigh`, `max`).
    static func effortColor(_ effort: String) -> Color {
        guard let tone = EffortTone.from(effort) else {
            return textSecondary
        }
        return color(hex: tone.hexRGB)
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

/// Renders a model tag with Lapis's glyph-radiating thinking-depth aura.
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
        return LapisTheme.color(hex: tone.hexRGB)
    }

    private var auraSpec: (innerOpacity: Double, innerRadius: CGFloat, outerOpacity: Double, outerRadius: CGFloat) {
        switch tone {
        case .low, .none:
            return (0, 0, 0, 0)
        case .medium:
            return (0.34, 2.5, 0.14, 6.0)
        case .high:
            return (0.48, 3.0, 0.22, 8.0)
        case .xhigh:
            return (0.64, 3.5, 0.34, 10.5)
        case .max:
            return (0.78, 4.0, 0.44, 13.0)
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
