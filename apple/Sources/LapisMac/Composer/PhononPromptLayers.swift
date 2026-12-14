import AppKit
import LapisKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Leaf Phonon Prompt-Bar Visual Layers (Keep ComposerTextEditor Identity Stable)

struct PhononPromptAuraBackground: View {
    let baseFill: Color
    let voiceLive: Bool
    let phononVoice: PhononVoiceController?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(baseFill)

            if voiceLive, let voice = phononVoice {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { context in
                    let energy = voice.visualEnergy(at: context.date, reduceMotion: reduceMotion)
                    let boost = pow(min(1.0, max(0.0, energy)), 1.15)
                    let isCommand = voice.isCommandTint
                    let emberCore = PhononPillTint.core(command: isCommand)
                    let emberGlow = PhononPillTint.glow(command: isCommand)

                    ZStack(alignment: .bottom) {
                        // Subtle obsidian-to-ember wash: stays calm dark at silence, warms gently with voice RMS.
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .fill(
                                LinearGradient(
                                    stops: [
                                        .init(color: Color.black.opacity(0.10 + 0.08 * boost), location: 0),
                                        .init(color: emberCore.opacity(0.075 + 0.14 * boost), location: 0.5),
                                        .init(color: Color.black.opacity(0.10 + 0.08 * boost), location: 1),
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )

                        // Bottom-center ember horizon glow echoing Phonon's capsule melted into the prompt bar.
                        GeometryReader { geo in
                            let span = geo.size.width * (0.28 + 0.44 * boost)
                            Capsule(style: .continuous)
                                .fill(
                                    LinearGradient(
                                        stops: [
                                            .init(color: .clear, location: 0),
                                            .init(color: emberGlow.opacity(0.18 + 0.38 * boost), location: 0.5),
                                            .init(color: .clear, location: 1),
                                        ],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: span, height: 2 + 1.5 * boost)
                                .blur(radius: 1.5 + 2.5 * boost)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                    }
                    .allowsHitTesting(false)
                }
            }
        }
    }
}

struct PhononPromptAuraBorder: View {
    let defaultBorder: Color
    let voiceLive: Bool
    let phononVoice: PhononVoiceController?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if voiceLive, let voice = phononVoice {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { context in
                let energy = voice.visualEnergy(at: context.date, reduceMotion: reduceMotion)
                let boost = pow(min(1.0, max(0.0, energy)), 1.15)
                let isCommand = voice.isCommandTint
                let emberGlow = PhononPillTint.glow(command: isCommand)

                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            stops: [
                                .init(color: defaultBorder.opacity(0.75), location: 0),
                                .init(color: emberGlow.opacity(0.30 + 0.34 * boost), location: 0.5),
                                .init(color: defaultBorder.opacity(0.75), location: 1),
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
            }
        } else {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(defaultBorder, lineWidth: 0.75)
                .allowsHitTesting(false)
        }
    }
}

struct PhononPromptWaveHost: View {
    let phononVoice: PhononVoiceController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { context in
            let energy = phononVoice.visualEnergy(at: context.date, reduceMotion: reduceMotion)
            PhononPromptBarWave(
                energy: energy,
                isCommand: phononVoice.isCommandTint,
                isRouting: phononVoice.phase == .routing,
                time: context.date.timeIntervalSinceReferenceDate
            )
        }
    }
}
