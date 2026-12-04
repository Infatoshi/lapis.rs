import AppKit
import LapisKit
import SwiftUI

struct ThreadView: View {
    let session: SessionInfo
    let items: [TranscriptItem]
    let onSendPrompt: (String) -> Void
    let onToggleView: () -> Void
    let onSelectModel: (String, String) -> Void

    @State private var draft: String = ""
    @State private var expandedThinking: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if items.isEmpty {
                            Text("No transcript turns yet. Send a message below or toggle to Terminal.")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .padding(.top, 24)
                        }
                        ForEach(items) { item in
                            transcriptRow(item)
                                .id(item.id)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                }
                .onChange(of: items.count) { _, _ in
                    if let last = items.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
            .background(Color(red: 0.07, green: 0.07, blue: 0.08))

            Divider()
            composerBar
        }
    }

    @ViewBuilder
    private func transcriptRow(_ item: TranscriptItem) -> some View {
        switch item.kind {
        case .prompt:
            HStack {
                Spacer(minLength: 48)
                Text(item.text)
                    .font(.system(size: 13.5))
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        case .reply:
            Text(item.text)
                .font(.system(size: 13.5))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .thinking:
            DisclosureGroup(
                isExpanded: Binding(
                    get: { expandedThinking.contains(item.id) },
                    set: { open in
                        if open { expandedThinking.insert(item.id) }
                        else { expandedThinking.remove(item.id) }
                    }
                )
            ) {
                Text(item.text)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(.top, 4)
            } label: {
                Text("Thought")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        case .tool:
            HStack(spacing: 6) {
                Image(systemName: "wrench.and.screwdriver")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Text(item.text)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.white.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 6))
        case .media:
            if let path = item.mediaPath, let img = NSImage(contentsOfFile: path) {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 520, maxHeight: 360, alignment: .leading)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                Text(item.text)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        case .error:
            Text(item.text)
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundStyle(.red)
                .padding(8)
                .background(Color.red.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    private var composerBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                if draft.isEmpty, let offer = session.offer {
                    Text(offer.text)
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary.opacity(0.65))
                        .allowsHitTesting(false)
                }
                TextField(
                    session.offer == nil ? "Message the agent..." : "",
                    text: $draft,
                    axis: .vertical
                )
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .lineLimit(1...6)
                .onSubmit {
                    submitDraft()
                }
            }

            HStack(spacing: 10) {
                modelMenu
                effortMenu
                Toggle(isOn: Binding(
                    get: { session.viewMode == "thread" },
                    set: { _ in onToggleView() }
                )) {
                    Text("Thread")
                        .font(.system(size: 12))
                }
                .toggleStyle(.switch)
                .controlSize(.mini)

                if draft.isEmpty, let offer = session.offer {
                    if !offer.author.isEmpty {
                        Text("from \(offer.author)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Text("Tab to use")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                }

                Spacer()

                Button {
                    submitDraft()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 18))
                }
                .buttonStyle(.plain)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(12)
        .background(Color(red: 0.10, green: 0.10, blue: 0.12))
    }

    private var modelMenu: some View {
        Menu {
            Menu("Antigravity (agy)") {
                Button("Gemini 4 Neon") { onSelectModel("gemini-4-neon-high", "high") }
                Button("Gemini 4 Carbon") { onSelectModel("gemini-4-carbon-high", "high") }
                Button("Gemini 4 Hydrogen") { onSelectModel("gemini-4-hydrogen-medium", "medium") }
            }
            Menu("Claude") {
                Button("Fable 5.2") { onSelectModel("claude-fable-5-2", "high") }
                Button("Opus 5.5") { onSelectModel("claude-opus-5-5", "high") }
                Button("Sonnet 5.5") { onSelectModel("claude-sonnet-5-5", "medium") }
            }
            Menu("Codex") {
                Button("GPT-6.2 Astra") { onSelectModel("gpt-6.2-astra", "high") }
                Button("GPT-6.2 Sol") { onSelectModel("gpt-6.2-sol", "high") }
            }
        } label: {
            Text(session.model.isEmpty ? "Model" : session.model)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(effortColor(session.effort))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private var effortMenu: some View {
        Menu {
            ForEach(EffortTone.allCases, id: \.self) { tone in
                Button(tone.rawValue.capitalized) {
                    onSelectModel("", tone.rawValue)
                }
            }
        } label: {
            Text(session.effort.isEmpty ? "Effort" : session.effort.capitalized)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private func submitDraft() {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        draft = ""
        onSendPrompt(trimmed)
    }

    private func effortColor(_ effort: String) -> Color {
        guard let tone = EffortTone.from(effort) else { return .primary }
        let (r, g, b) = tone.rgbComponents
        return Color(red: r, green: g, blue: b)
    }
}
