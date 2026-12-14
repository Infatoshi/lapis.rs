import AppKit
import SwiftUI

/// Compact `15×15pt` radial context ring. Stays quiet at rest and reveals the exact
/// token count + percentage only on hover.
struct ContextRingView: View {
    let tokens: UInt64
    let window: UInt64

    @State private var isHovered: Bool = false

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
        return isHovered ? LapisTheme.textPrimary : LapisTheme.textSecondary
    }

    private var hoverReadout: String {
        "\(Self.formatCompact(tokens)) / \(Self.formatCompact(window)) · \(percentage)%"
    }

    var body: some View {
        if tokens > 0, window > 0 {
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
                    with: .color(LapisTheme.textPrimary.opacity(isHovered ? 0.24 : 0.15)),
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
            .padding(4)
            .contentShape(Circle())
            .overlay(alignment: .topTrailing) {
                if isHovered {
                    Text(hoverReadout)
                        .font(.system(size: 13, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(LapisTheme.textPrimary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(LapisTheme.cardElevated)
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(LapisTheme.hairlineBright, lineWidth: 1)
                        )
                        .shadow(color: Color.black.opacity(0.18), radius: 6, y: 2)
                        .offset(x: 8, y: -32)
                        .allowsHitTesting(false)
                        .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .bottom)))
                }
            }
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.12)) {
                    isHovered = hovering
                }
            }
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
