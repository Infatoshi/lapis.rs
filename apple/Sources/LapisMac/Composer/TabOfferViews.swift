import SwiftUI

// MARK: - Animated Flowing Tab Prediction & Model Attribution

/// Renders a full Tab-predicted next prompt with a hollow `tab` keycap, a luminous gradient
/// wave sweeping ONLY through the predicted prompt text, and an unhighlighted muted italic
/// model attribution inline inside the prompt box.
struct FlowingTabOfferPreview: View {
    let text: String
    let author: String
    let fontSize: CGFloat
    let baseColor: Color
    let isActiveSession: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var windowState

    @State private var sweepStart: Date?
    private let cycle: TimeInterval = 2.6

    private var cleanedAuthor: String {
        var s = author.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased().hasPrefix("from ") {
            s = String(s.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s.replacingOccurrences(of: " · ", with: "\u{00a0}·\u{00a0}")
    }

    private func inlineText(promptColor: Color, creditColor: Color) -> Text {
        let promptPart = Text(text)
            .font(.system(size: fontSize))
            .foregroundStyle(promptColor)
        let credit = cleanedAuthor
        guard !credit.isEmpty else { return promptPart }
        let creditPart = Text("  \(credit)")
            .font(.system(size: max(14, fontSize - 2.5), weight: .regular))
            .italic()
            .foregroundStyle(creditColor)
        return promptPart + creditPart
    }

    var body: some View {
        let canAnimate = !reduceMotion && windowState == .key && isActiveSession
        let paused = !canAnimate || sweepStart == nil
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: paused)) { timeline in
            let elapsed = timeline.date.timeIntervalSince(sweepStart ?? timeline.date)
            let t = paused ? 0 : min(1, max(0, elapsed / cycle))
            let sweep = -0.32 + t * 1.65

            HStack(alignment: .firstTextBaseline, spacing: 11) {
                sculptedTabKeycap(t: t)

                inlineText(
                    promptColor: baseColor,
                    creditColor: LapisTheme.textTertiary
                )
                .lineSpacing(5)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .overlay {
                    if !paused {
                        GeometryReader { geo in
                            let w = max(geo.size.width, 1)
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: max(0, min(1, sweep - 0.20))),
                                    .init(color: LapisTheme.textPrimary.opacity(0.64), location: max(0, min(1, sweep))),
                                    .init(color: LapisTheme.accent.opacity(0.40), location: max(0, min(1, sweep + 0.06))),
                                    .init(color: .clear, location: max(0, min(1, sweep + 0.24))),
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: w, height: geo.size.height)
                            .mask(
                                inlineText(promptColor: .white, creditColor: .clear)
                                    .lineSpacing(5)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            )
                        }
                    }
                }
            }
        }
        // Run once per prediction, then leave the offer readable without a display clock.
        .task(id: canAnimate ? text : nil) {
            sweepStart = canAnimate ? .now : nil
            guard canAnimate else { return }
            try? await Task.sleep(for: .seconds(cycle))
            if !Task.isCancelled { sweepStart = nil }
        }
    }

    private func sculptedTabKeycap(t: Double) -> some View {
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
        .foregroundStyle(LapisTheme.textSecondary)
        .padding(.horizontal, 7.5)
        .padding(.vertical, 2.5)
        .overlay(
            RoundedRectangle(cornerRadius: keyRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: LapisTheme.textSecondary.opacity(0.46), location: 0),
                            .init(color: LapisTheme.accent.opacity(0.42 + 0.38 * surge), location: max(0, min(1, sheenPos))),
                            .init(color: LapisTheme.textSecondary.opacity(0.46), location: 1),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    lineWidth: 0.75
                )
        )
        .offset(y: pressDrop)
        .fixedSize()
    }
}
