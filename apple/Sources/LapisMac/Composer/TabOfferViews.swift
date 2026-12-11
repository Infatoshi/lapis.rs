import AppKit
import LapisKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Animated Flowing Tab Prediction & Model Attribution

/// Renders a full Tab-predicted next prompt with a hollow `tab` keycap, a luminous gradient
/// wave sweeping ONLY through the predicted prompt text, and an unhighlighted muted italic
/// model attribution inline inside the prompt box.
struct FlowingTabOfferPreview: View {
    let text: String
    let author: String
    let fontSize: CGFloat
    let baseColor: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isAppActive: Bool = NSApp.isActive

    private var cleanedAuthor: String {
        var s = author.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased().hasPrefix("from ") {
            s = String(s.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s
    }

    private func inlineText(promptColor: Color, creditColor: Color) -> Text {
        let promptPart = Text(text)
            .font(.system(size: fontSize))
            .foregroundStyle(promptColor)
        let credit = cleanedAuthor
        guard !credit.isEmpty else { return promptPart }
        let creditPart = Text("   \(credit)")
            .font(.system(size: max(12.5, fontSize - 2.5), weight: .regular))
            .italic()
            .foregroundStyle(creditColor)
        return promptPart + creditPart
    }

    var body: some View {
        let paused = reduceMotion || !isAppActive
        TimelineView(.animation(minimumInterval: 1.0 / 15.0, paused: paused)) { timeline in
            let cycle = 2.6
            let t = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: cycle) / cycle
            let sweep = paused ? 0.45 : (-0.32 + t * 1.65)

            HStack(alignment: .firstTextBaseline, spacing: 9) {
                sculptedTabKeycap(t: paused ? 0.25 : t, sweep: sweep)

                inlineText(
                    promptColor: baseColor,
                    creditColor: LapisTheme.textTertiary.opacity(0.72)
                )
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .overlay {
                    GeometryReader { geo in
                        let w = max(geo.size.width, 1)
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: max(0, min(1, sweep - 0.20))),
                                .init(color: LapisTheme.textPrimary.opacity(0.76), location: max(0, min(1, sweep))),
                                .init(color: LapisTheme.accent.opacity(0.62), location: max(0, min(1, sweep + 0.06))),
                                .init(color: .clear, location: max(0, min(1, sweep + 0.24))),
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: w, height: geo.size.height)
                        .mask(
                            inlineText(promptColor: .white, creditColor: .clear)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        )
                    }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            isAppActive = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            isAppActive = false
        }
    }

    private func sculptedTabKeycap(t: Double, sweep: Double) -> some View {
        // Hollow minimalist keycap outline: transparent interior with a quiet luminous rim sweep.
        let launchWindow = max(0, min(1, t / 0.26))
        let surge = launchWindow < 1 ? sin(launchWindow * .pi) : 0
        let sheenPos = max(-0.4, min(1.4, (t / 0.34) * 1.8 - 0.4))
        let pressDrop = CGFloat(surge) * 0.85
        let keyRadius: CGFloat = 5.5

        return HStack(spacing: 4) {
            Text("tab")
                .font(.system(size: max(11, fontSize - 5.0), weight: .medium, design: .rounded))
                .tracking(0.2)
            Image(systemName: "arrow.right.to.line")
                .font(.system(size: max(9.5, fontSize - 6.5), weight: .semibold))
                .offset(x: CGFloat(surge) * 1.5)
        }
        .foregroundStyle(
            LapisTheme.textSecondary.opacity(0.75 + 0.25 * surge)
        )
        .padding(.horizontal, 7.5)
        .padding(.vertical, 2.5)
        .overlay(
            RoundedRectangle(cornerRadius: keyRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: LapisTheme.hairlineBright.opacity(0.65), location: 0),
                            .init(color: LapisTheme.accent.opacity(0.35 + 0.50 * surge), location: max(0, min(1, sheenPos))),
                            .init(color: LapisTheme.hairlineBright.opacity(0.65), location: 1),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    lineWidth: 1.0
                )
        )
        .offset(y: pressDrop)
        .fixedSize()
    }
}

/// Clearly labels the Tab autocomplete predictor model (`Tab · <Model> · <thinking>`).
struct TabOfferAttributionBadge: View {
    let author: String
    let isHovered: Bool

    private var parsed: (model: String, thinking: String) {
        var cleaned = author.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.lowercased().hasPrefix("from ") {
            cleaned = String(cleaned.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let separators = [" · ", " • ", " - "]
        for sep in separators {
            if let range = cleaned.range(of: sep) {
                let modelPart = String(cleaned[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let effortPart = String(cleaned[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                return (modelPart, effortPart)
            }
        }
        return (cleaned, "")
    }

    var body: some View {
        let info = parsed
        HStack(spacing: 5) {
            Text("Tab")
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .foregroundStyle(LapisTheme.accent.opacity(isHovered ? 1.0 : 0.88))

            Text("·")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(LapisTheme.textTertiary.opacity(0.8))

            if !info.thinking.isEmpty {
                EffortAuraText(
                    "\(info.model) · \(info.thinking)",
                    effort: info.thinking,
                    fontSize: 13,
                    weight: .medium
                )
            } else {
                Text(info.model)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isHovered ? LapisTheme.textPrimary : LapisTheme.textSecondary)
            }
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 9)
        .padding(.vertical, 3.5)
        .background(
            Capsule(style: .continuous)
                .fill(isHovered ? LapisTheme.accent.opacity(0.14) : LapisTheme.textPrimary.opacity(0.05))
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(
                    isHovered ? LapisTheme.accent.opacity(0.45) : LapisTheme.hairline.opacity(0.9),
                    lineWidth: 0.75
                )
        )
    }
}
