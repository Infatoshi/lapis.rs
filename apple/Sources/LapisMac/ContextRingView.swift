import SwiftUI

struct ContextRingView: View {
    let tokens: UInt64
    let window: UInt64

    private static let trackColor = Color(red: 0x23 / 255.0, green: 0x2D / 255.0, blue: 0x3F / 255.0)
    private static let slateFill = Color(red: 0x7D / 255.0, green: 0x8C / 255.0, blue: 0xA3 / 255.0)
    private static let amberFill = Color(red: 0xEA / 255.0, green: 0xB3 / 255.0, blue: 0x08 / 255.0)
    private static let coralFill = Color(red: 0xFF / 255.0, green: 0x6B / 255.0, blue: 0x5A / 255.0)

    private var ratio: Double {
        guard window > 0 else { return 0 }
        return min(max(Double(tokens) / Double(window), 0), 1)
    }

    private var percentage: Int {
        Int((ratio * 100.0).rounded())
    }

    private var fillColor: Color {
        if ratio > 0.90 {
            return Self.coralFill
        } else if ratio > 0.75 {
            return Self.amberFill
        } else {
            return Self.slateFill
        }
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
                        with: .color(Self.trackColor),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                    )

                    if ratio > 0 {
                        let startAngle = Angle.degrees(-90)
                        let endAngle = Angle.degrees(-90 + 360 * ratio)
                        var progressPath = Path()
                        progressPath.addArc(
                            center: center,
                            radius: radius,
                            startAngle: startAngle,
                            endAngle: endAngle,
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
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(ratio > 0.75 ? fillColor : LapisTheme.textSecondary)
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
            let millions = Double(value) / 1_000_000.0
            if value % 1_000_000 == 0 {
                return "\(value / 1_000_000)M"
            }
            return String(format: "%.1fM", millions)
        }
        if value >= 1_000 {
            let thousands = (Double(value) / 1_000.0).rounded()
            return "\(Int(thousands))k"
        }
        return "\(value)"
    }
}
