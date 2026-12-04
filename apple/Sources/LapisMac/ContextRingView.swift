import AppKit
import SwiftUI

/// Compact context window meter matching Lapis's `15×15pt` radial ring and monospaced readout.
struct ContextRingView: View {
    let tokens: UInt64
    let window: UInt64

    private var ratio: Double {
        guard window > 0 else { return 0 }
        return min(max(Double(tokens) / Double(window), 0), 1)
    }

    private var percentage: Int {
        Int((ratio * 100.0).rounded())
    }

    private var fillColor: Color {
        if ratio > 0.90 {
            return LapisTheme.fault
        }
        if ratio > 0.75 {
            if let base = NSColor(LapisTheme.textSecondary).usingColorSpace(.sRGB),
               let fault = NSColor(LapisTheme.fault).usingColorSpace(.sRGB),
               let mixed = base.blended(withFraction: 0.5, of: fault)
            {
                return Color(nsColor: mixed)
            }
            return LapisTheme.fault.opacity(0.85)
        }
        return LapisTheme.textSecondary
    }

    var body: some View {
        if tokens > 0, window > 0 {
            HStack(spacing: 6) {
                Canvas { context, size in
                    let lineWidth: CGFloat = 2.2
                    let diameter = min(size.width, size.height) - lineWidth
                    let rect = CGRect(
                        x: (size.width - diameter) * 0.5,
                        y: (size.height - diameter) * 0.5,
                        width: diameter,
                        height: diameter
                    )
                    let center = CGPoint(x: rect.midX, y: rect.midY)
                    let radius = diameter * 0.5

                    var trackPath = Path()
                    trackPath.addEllipse(in: rect)
                    context.stroke(
                        trackPath,
                        with: .color(LapisTheme.textPrimary.opacity(0.15)),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                    )

                    if ratio > 0 {
                        var progressPath = Path()
                        progressPath.addArc(
                            center: center,
                            radius: radius,
                            startAngle: .degrees(-90),
                            endAngle: .degrees(-90 + 360 * ratio),
                            clockwise: false
                        )
                        context.stroke(
                            progressPath,
                            with: .color(fillColor),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                        )
                    }
                }
                .frame(width: 15, height: 15)

                Text("\(percentage)% · \(Self.formatCompact(tokens)) / \(Self.formatCompact(window))")
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundStyle(LapisTheme.textSecondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .help("Context window: \(tokens) / \(window) tokens (\(percentage)%)")
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Context usage \(percentage) percent, \(Self.formatCompact(tokens)) of \(Self.formatCompact(window))")
        }
    }

    private static func formatCompact(_ value: UInt64) -> String {
        if value >= 1_000_000 {
            if value % 1_000_000 == 0 {
                return "\(value / 1_000_000)M"
            }
            return String(format: "%.1fM", Double(value) / 1_000_000.0)
        }
        if value >= 1_000 {
            let thousands = (Double(value) / 1_000.0).rounded()
            return "\(Int(thousands))k"
        }
        return "\(value)"
    }
}
