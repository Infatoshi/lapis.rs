import LapisKit
import SwiftUI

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

extension TextField where Label == Text {
    @MainActor init(lapisPlaceholder title: String, text: Binding<String>) {
        self.init(title, text: text, prompt: Text(title).foregroundColor(LapisTheme.textTertiary))
    }
}

extension View {
    func lapisStageFrame() -> some View {
        let shape = RoundedRectangle(cornerRadius: max(10, LapisTheme.chromeRadius), style: .continuous)
        return clipShape(shape)
            .overlay(shape.strokeBorder(LapisTheme.hairline.opacity(0.8), lineWidth: 0.5))
    }

    func lapisPanelFrame() -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return clipShape(shape)
            .overlay(shape.strokeBorder(LapisTheme.hairlineBright.opacity(0.7), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.26), radius: 20, y: 9)
    }

    func lapisRowSelection(_ selected: Bool, hovered: Bool = false) -> some View {
        background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? LapisTheme.selectedBg : (hovered ? LapisTheme.hoverBg : .clear))
        )
        .overlay(alignment: .leading) {
            if selected {
                Capsule()
                    .fill(LapisTheme.accent.opacity(0.85))
                    .frame(width: 2, height: 18)
                    .padding(.leading, 3)
                    .allowsHitTesting(false)
            }
        }
    }
}

struct ShortcutKeycap: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(LapisTheme.textSecondary)
            .padding(.horizontal, 5)
            .frame(height: 18)
            .overlay(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .strokeBorder(LapisTheme.textSecondary.opacity(0.48), lineWidth: 0.5)
            )
            .fixedSize()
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
        let lightScale = LapisTheme.isLight ? 0.12 : 0.4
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
