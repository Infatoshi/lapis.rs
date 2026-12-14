import SwiftUI

/// The same discrete thinking levels in New Chat and the composer picker.
struct ThinkingSlider: View {
    let efforts: [String]
    let selection: String
    var showsHeading = true
    let onSelect: (String) -> Void

    var body: some View {
        let clamped = HierarchicalModelCatalog.clampEffort(selection, allowed: efforts)
        let activeIdx = efforts.firstIndex(of: clamped) ?? max(0, efforts.count - 1)
        let toneColor = LapisTheme.effortColor(clamped)
        let fraction = efforts.count > 1 ? CGFloat(activeIdx) / CGFloat(efforts.count - 1) : 0

        return VStack(alignment: .leading, spacing: 6) {
            if showsHeading {
                HStack(spacing: 6) {
                    Text("THINKING")
                        .font(.system(size: 12, weight: .semibold))
                        .tracking(0.55)
                        .foregroundStyle(LapisTheme.textSecondary)
                    Spacer()
                    EffortAuraText(
                        HierarchicalModelCatalog.shortEffortLabel(clamped),
                        effort: clamped,
                        fontSize: 13,
                        weight: .semibold
                    )
                    Text("← →")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(LapisTheme.textSecondary)
                }
            }

            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let knobSize: CGFloat = 11
                let usable = max(1, width - knobSize)
                let thumbX = usable * fraction

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(LapisTheme.textPrimary.opacity(0.11))
                        .frame(height: 3.5)

                    Capsule()
                        .fill(toneColor)
                        .frame(width: max(6, thumbX + knobSize * 0.5), height: 3.5)

                    ForEach(Array(efforts.enumerated()), id: \.offset) { idx, eff in
                        let stopFrac = efforts.count > 1 ? CGFloat(idx) / CGFloat(efforts.count - 1) : 0
                        let stopX = usable * stopFrac + knobSize * 0.5
                        Circle()
                            .fill(idx <= activeIdx ? toneColor : LapisTheme.textSecondary.opacity(0.45))
                            .frame(width: 5, height: 5)
                            .position(x: stopX, y: geo.size.height * 0.5)
                    }

                    Circle()
                        .fill(toneColor)
                        .frame(width: knobSize, height: knobSize)
                        .overlay(
                            Circle()
                                .stroke(LapisTheme.cardBg, lineWidth: 1.5)
                        )
                        .shadow(color: toneColor.opacity(0.22), radius: 3)
                        .position(x: thumbX + knobSize * 0.5, y: geo.size.height * 0.5)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let ratio = max(0, min(1, (value.location.x - knobSize * 0.5) / usable))
                            let snapped = Int((ratio * CGFloat(max(0, efforts.count - 1))).rounded())
                            if efforts.indices.contains(snapped) {
                                onSelect(efforts[snapped])
                            }
                        }
                )
            }
            .frame(height: 16)

            HStack {
                ForEach(Array(efforts.enumerated()), id: \.offset) { idx, eff in
                    Button {
                        onSelect(eff)
                    } label: {
                        Text(HierarchicalModelCatalog.shortEffortLabel(eff))
                            .font(.system(size: 12, weight: idx == activeIdx ? .semibold : .regular))
                            .foregroundStyle(idx == activeIdx ? toneColor : LapisTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    if idx < efforts.count - 1 {
                        Spacer(minLength: 4)
                    }
                }
            }
        }
        .padding(.horizontal, showsHeading ? 10 : 0)
        .padding(.vertical, 8)
    }
}
