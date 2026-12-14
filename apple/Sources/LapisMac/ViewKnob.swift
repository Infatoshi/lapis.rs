import SwiftUI

/// Sliding `[o ] Thread` switch between Thread and Terminal views, matching `ViewKnob.qml`.
struct ViewKnob: View {
    let isThread: Bool
    var floatingStyle: Bool = false
    var compact = false
    let onToggle: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered: Bool = false

    private var ink: Color {
        isHovered ? LapisTheme.textPrimary : LapisTheme.textSecondary
    }

    private var backgroundFill: Color {
        let hoverTint = LapisTheme.textPrimary.opacity(0.08)
        if floatingStyle {
            return isHovered ? LapisTheme.hoverBg : LapisTheme.cardBg
        }
        return isHovered ? hoverTint : .clear
    }

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 5.5) {
                ZStack {
                    Capsule()
                        .fill(isThread ? ink.opacity(0.24) : .clear)
                        .overlay(
                            Capsule()
                                .strokeBorder(ink.opacity(isThread ? 0.24 : 0.70), lineWidth: 0.75)
                        )

                    Circle()
                        .fill(ink)
                        .frame(width: 8, height: 8)
                        .offset(x: isThread ? 5 : -5)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isThread)
                }
                .frame(width: 22, height: 12)

                if !compact {
                    Text("Thread")
                        .font(.system(size: 15))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, compact ? 4 : 8)
            .padding(.vertical, floatingStyle ? 5 : 4)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(backgroundFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(floatingStyle ? LapisTheme.hairline : .clear, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { hovering in
            isHovered = hovering
        }
        .help(isThread ? "Show this agent's terminal" : "Show this agent's thread")
        .accessibilityLabel("Thread")
        .accessibilityValue(isThread ? "On" : "Off")
        .accessibilityHint(isThread ? "Show this agent's terminal" : "Show this agent's thread")
    }
}
