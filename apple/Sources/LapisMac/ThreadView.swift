import AppKit
import LapisKit
import SwiftUI

struct ThreadView: View {
    let session: SessionInfo
    let items: [TranscriptItem]
    let onSendPrompt: (String) -> Void
    let onAcceptOffer: (Bool) -> Void
    let onJumpNextAttention: () -> Void
    let onToggleView: () -> Void
    let onSelectModel: (String, String) -> Void
    let onStop: () -> Void

    @State private var expandedThinking: Set<String> = []
    @State private var expandedTools: Set<String> = []
    @State private var lightboxMedia: LightboxTarget?
    @State private var isNearBottom: Bool = true
    @State private var viewportHeight: CGFloat = 0
    @State private var bottomAnchorMaxY: CGFloat = 0
    @State private var composerHeight: CGFloat = 96

    private var entries: [ThreadEntry] {
        buildThreadEntries(items)
    }

    private var lastItemSignature: String {
        guard let last = items.last else { return "" }
        return "\(last.id):\(last.text.count)"
    }

    var body: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottom) {
                LapisTheme.stageBg
                    .ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 0) {
                        if items.isEmpty {
                            emptyState
                                .frame(maxWidth: 860)
                                .frame(maxWidth: .infinity)
                        } else {
                            LazyVStack(alignment: .leading, spacing: 14) {
                                ForEach(entries) { entry in
                                    entryView(entry)
                                        .id(entry.id)
                                }
                            }
                            .padding(.horizontal, 24)
                            .padding(.top, 20)
                            .frame(maxWidth: 860, alignment: .leading)
                            .frame(maxWidth: .infinity)
                        }

                        Color.clear
                            .frame(height: 1)
                            .padding(.top, max(composerHeight + 68, 168))
                            .id(ThreadAnchor.bottom)
                            .background(
                                GeometryReader { geo in
                                    Color.clear.preference(
                                        key: BottomAnchorMaxYKey.self,
                                        value: geo.frame(in: .named(ThreadSpace.scroll)).maxY
                                    )
                                }
                            )
                    }
                }
                .coordinateSpace(.named(ThreadSpace.scroll))
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(
                            key: ViewportHeightKey.self,
                            value: geo.size.height
                        )
                    }
                )
                .onPreferenceChange(ViewportHeightKey.self) { value in
                    viewportHeight = value
                    updateNearBottom()
                }
                .onPreferenceChange(BottomAnchorMaxYKey.self) { value in
                    bottomAnchorMaxY = value
                    updateNearBottom()
                }
                .onAppear {
                    isNearBottom = true
                    scrollToBottom(proxy: proxy, animated: false)
                }
                .onChange(of: session.id) { _, _ in
                    isNearBottom = true
                    expandedThinking.removeAll()
                    expandedTools.removeAll()
                    scrollToBottom(proxy: proxy, animated: false)
                }
                .onChange(of: items.count) { _, _ in
                    if isNearBottom {
                        scrollToBottom(proxy: proxy, animated: true)
                    }
                }
                .onChange(of: lastItemSignature) { _, _ in
                    if isNearBottom {
                        scrollToBottom(proxy: proxy, animated: false)
                    }
                }

                bottomDock(proxy: proxy)
            }
        }
        .sheet(item: $lightboxMedia) { target in
            MediaLightboxSheet(path: target.path, caption: target.caption)
        }
    }

    // MARK: - Bottom Dock & Floating Latest Pill

    @ViewBuilder
    private func bottomDock(proxy: ScrollViewProxy) -> some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                LinearGradient(
                    colors: [LapisTheme.stageBg.opacity(0), LapisTheme.stageBg],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(maxWidth: .infinity)
                .frame(height: 32)
                .allowsHitTesting(false)

                if !isNearBottom && !items.isEmpty {
                    Button {
                        isNearBottom = true
                        scrollToBottom(proxy: proxy, animated: true)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.down")
                                .font(.system(size: 11, weight: .semibold))
                            Text("Latest")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(LapisTheme.textPrimary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                        .background(ThreadPalette.promptBg.opacity(0.96))
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .stroke(ThreadPalette.promptBorder, lineWidth: 1)
                        )
                        .shadow(color: Color.black.opacity(0.45), radius: 10, y: 4)
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }

            ComposerView(
                session: session,
                onSendPrompt: { prompt in
                    isNearBottom = true
                    onSendPrompt(prompt)
                    scrollToBottom(proxy: proxy, animated: true)
                },
                onAcceptOffer: onAcceptOffer,
                onJumpNextAttention: onJumpNextAttention,
                onToggleView: onToggleView,
                onSelectModel: onSelectModel,
                onStop: onStop
            )
            .frame(maxWidth: 860)
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: ComposerHeightKey.self, value: geo.size.height)
                }
            )
            .onPreferenceChange(ComposerHeightKey.self) { height in
                if height > 0 {
                    composerHeight = height
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity)
            .background(LapisTheme.stageBg)
        }
        .animation(.spring(response: 0.26, dampingFraction: 0.86), value: isNearBottom)
    }

    private func updateNearBottom() {
        guard viewportHeight > 0 else { return }
        let near = bottomAnchorMaxY <= viewportHeight + 72
        if near != isNearBottom {
            isNearBottom = near
        }
    }

    private func scrollToBottom(proxy: ScrollViewProxy, animated: Bool) {
        if animated {
            withAnimation(.easeOut(duration: 0.2)) {
                proxy.scrollTo(ThreadAnchor.bottom, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(ThreadAnchor.bottom, anchor: .bottom)
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 12) {
            HarnessMark(harness: session.harness, size: 28, tint: LapisTheme.textTertiary)

            VStack(spacing: 4) {
                Text(session.title.isEmpty ? "Ready" : session.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(LapisTheme.textPrimary)

                if !session.model.isEmpty {
                    EffortAuraText(
                        text: session.model,
                        effort: session.effort,
                        fontSize: 12
                    )
                }
            }

            Text("No transcript turns yet. Send a message below or switch to Terminal.")
                .font(.system(size: 13))
                .foregroundStyle(LapisTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 24)
        .padding(.top, 72)
    }

    // MARK: - Entry Rendering

    @ViewBuilder
    private func entryView(_ entry: ThreadEntry) -> some View {
        switch entry {
        case .item(let item):
            singleItemView(item)

        case .toolGroup(let tools):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(tools) { toolItem in
                    ToolStepPill(
                        item: toolItem,
                        isExpanded: expandedTools.contains(toolItem.id),
                        onToggle: {
                            withAnimation(.easeOut(duration: 0.16)) {
                                if expandedTools.contains(toolItem.id) {
                                    expandedTools.remove(toolItem.id)
                                } else {
                                    expandedTools.insert(toolItem.id)
                                }
                            }
                        }
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func singleItemView(_ item: TranscriptItem) -> some View {
        switch item.kind {
        case .prompt:
            HStack {
                Spacer(minLength: 64)
                Text(item.text)
                    .font(.system(size: 13.5))
                    .foregroundStyle(LapisTheme.textPrimary)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(ThreadPalette.promptBg)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(ThreadPalette.promptBorder, lineWidth: 1)
                    )
                    .frame(maxWidth: 640, alignment: .trailing)
            }

        case .reply:
            MarkdownContentView(text: item.text)

        case .thinking:
            ThoughtCard(
                item: item,
                isExpanded: expandedThinking.contains(item.id),
                onToggle: {
                    withAnimation(.easeOut(duration: 0.18)) {
                        if expandedThinking.contains(item.id) {
                            expandedThinking.remove(item.id)
                        } else {
                            expandedThinking.insert(item.id)
                        }
                    }
                }
            )

        case .tool:
            ToolStepPill(
                item: item,
                isExpanded: expandedTools.contains(item.id),
                onToggle: {
                    withAnimation(.easeOut(duration: 0.16)) {
                        if expandedTools.contains(item.id) {
                            expandedTools.remove(item.id)
                        } else {
                            expandedTools.insert(item.id)
                        }
                    }
                }
            )

        case .media:
            if let path = item.mediaPath, !path.isEmpty {
                MediaAttachmentCard(
                    path: path,
                    caption: item.text,
                    onOpenLightbox: {
                        lightboxMedia = LightboxTarget(path: path, caption: item.text)
                    }
                )
            } else {
                Text(item.text)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(LapisTheme.textSecondary)
            }

        case .error:
            ErrorBannerCard(title: item.title, message: item.text)
        }
    }
}

// MARK: - Subviews

private struct ThoughtCard: View {
    let item: TranscriptItem
    let isExpanded: Bool
    let onToggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onToggle) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .foregroundStyle(LapisTheme.textTertiary)

                    Image(systemName: "sparkles")
                        .font(.system(size: 10.5))
                        .foregroundStyle(LapisTheme.textSecondary)

                    Text("Thought · \(item.text.count.formatted()) chars")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(LapisTheme.textSecondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(ThreadPalette.cardBg)
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .stroke(ThreadPalette.cardBorder, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)

            if isExpanded {
                Text(item.text)
                    .font(.system(size: 12, design: .monospaced))
                    .italic()
                    .foregroundStyle(LapisTheme.textSecondary)
                    .lineSpacing(3.5)
                    .textSelection(.enabled)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(ThreadPalette.cardBg)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(ThreadPalette.cardBorder, lineWidth: 1)
                    )
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

private struct ToolStepPill: View {
    let item: TranscriptItem
    let isExpanded: Bool
    let onToggle: () -> Void

    private var toolName: String {
        let trimmed = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Tool" : trimmed
    }

    private var conciseSummary: String {
        item.text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var shouldShowSummary: Bool {
        !conciseSummary.isEmpty
            && conciseSummary.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                != toolName.lowercased()
    }

    private var canExpand: Bool {
        item.text.contains("\n") || item.text.count > 96
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                if canExpand {
                    onToggle()
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "wrench.and.screwdriver")
                        .font(.system(size: 10.5))
                        .foregroundStyle(LapisTheme.textTertiary)

                    Text(toolName)
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(LapisTheme.textPrimary.opacity(0.88))

                    if shouldShowSummary {
                        Text(conciseSummary)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(LapisTheme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    if canExpand {
                        Spacer(minLength: 6)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .foregroundStyle(LapisTheme.textTertiary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Rectangle()
                    .fill(ThreadPalette.cardBorder)
                    .frame(height: 1)

                ScrollView(.horizontal, showsIndicators: true) {
                    Text(item.text)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(LapisTheme.textSecondary)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .background(ThreadPalette.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(ThreadPalette.cardBorder, lineWidth: 1)
        )
    }
}

private struct MediaAttachmentCard: View {
    let path: String
    let caption: String
    let onOpenLightbox: () -> Void

    @State private var loadedImage: NSImage?
    @State private var isHovered = false

    private var filename: String {
        URL(fileURLWithPath: path).lastPathComponent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let image = loadedImage {
                Button(action: onOpenLightbox) {
                    ZStack(alignment: .topTrailing) {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 640, maxHeight: 340, alignment: .leading)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(
                                        isHovered ? LapisTheme.hairlineBright : ThreadPalette.cardBorder,
                                        lineWidth: 1
                                    )
                            )

                        if isHovered {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 10, weight: .semibold))
                                Text(filename)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(LapisTheme.textPrimary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.black.opacity(0.72))
                            .clipShape(Capsule())
                            .padding(8)
                            .transition(.opacity)
                        }
                    }
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    withAnimation(.easeInOut(duration: 0.14)) {
                        isHovered = hovering
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "photo")
                        .font(.system(size: 12))
                        .foregroundStyle(LapisTheme.textTertiary)
                    Text(caption.isEmpty ? filename : caption)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(LapisTheme.textSecondary)
                        .lineLimit(1)
                    if FileManager.default.fileExists(atPath: path) {
                        Button("Reveal") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .buttonStyle(.plain)
                        .foregroundStyle(LapisTheme.accentTeal)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(ThreadPalette.cardBg)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(ThreadPalette.cardBorder, lineWidth: 1)
                )
            }
        }
        .task(id: path) {
            loadedImage = NSImage(contentsOfFile: path)
        }
    }
}

private struct MediaLightboxSheet: View {
    let path: String
    let caption: String

    @Environment(\.dismiss) private var dismiss
    @State private var image: NSImage?

    private var fileURL: URL {
        URL(fileURLWithPath: path)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "photo")
                    .font(.system(size: 13))
                    .foregroundStyle(LapisTheme.textSecondary)

                VStack(alignment: .leading, spacing: 1) {
                    Text(fileURL.lastPathComponent)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(LapisTheme.textPrimary)
                        .lineLimit(1)
                    if !caption.isEmpty && caption != fileURL.lastPathComponent {
                        Text(caption)
                            .font(.system(size: 11))
                            .foregroundStyle(LapisTheme.textSecondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                } label: {
                    Label("Open in Finder", systemImage: "folder")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(LapisTheme.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(ThreadPalette.promptBg)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(ThreadPalette.promptBorder, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)

                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(LapisTheme.textSecondary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(ThreadPalette.cardBg)

            Rectangle()
                .fill(ThreadPalette.cardBorder)
                .frame(height: 1)

            ZStack {
                ThreadPalette.lightboxBg

                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .padding(24)
                } else {
                    Text("Unable to load image at \(path)")
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundStyle(LapisTheme.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 760, idealWidth: 960, minHeight: 540, idealHeight: 700)
        .preferredColorScheme(.dark)
        .task(id: path) {
            image = NSImage(contentsOfFile: path)
        }
    }
}

private struct ErrorBannerCard: View {
    let title: String
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .foregroundStyle(LapisTheme.attentionCoral)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 4) {
                if !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(LapisTheme.attentionCoral)
                }
                Text(message)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(LapisTheme.textPrimary.opacity(0.92))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(LapisTheme.attentionCoral.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(LapisTheme.attentionCoral.opacity(0.38), lineWidth: 1)
        )
    }
}

// MARK: - Grouping & Helpers

private enum ThreadEntry: Identifiable, Equatable {
    case item(TranscriptItem)
    case toolGroup([TranscriptItem])

    var id: String {
        switch self {
        case .item(let item):
            return "item-\(item.id)"
        case .toolGroup(let items):
            return "tools-\(items.first?.id ?? "")"
        }
    }
}

private func buildThreadEntries(_ items: [TranscriptItem]) -> [ThreadEntry] {
    var result: [ThreadEntry] = []
    var toolBatch: [TranscriptItem] = []

    func flushTools() {
        guard !toolBatch.isEmpty else { return }
        if toolBatch.count == 1, let only = toolBatch.first {
            result.append(.item(only))
        } else {
            result.append(.toolGroup(toolBatch))
        }
        toolBatch.removeAll(keepingCapacity: true)
    }

    for item in items {
        if item.kind == .tool {
            toolBatch.append(item)
        } else {
            flushTools()
            result.append(.item(item))
        }
    }
    flushTools()
    return result
}

private struct LightboxTarget: Identifiable {
    let path: String
    let caption: String

    var id: String { path }
}

private enum ThreadSpace {
    static let scroll = "lapis-thread-scroll"
}

private enum ThreadAnchor {
    static let bottom = "lapis-thread-bottom-anchor"
}

private struct ViewportHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct BottomAnchorMaxYKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct ComposerHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 96
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

private enum ThreadPalette {
    static let cardBg = Color(red: 0x11 / 255.0, green: 0x16 / 255.0, blue: 0x20 / 255.0)       // #111620
    static let cardBorder = Color(red: 0x23 / 255.0, green: 0x2D / 255.0, blue: 0x3F / 255.0)   // #232D3F
    static let promptBg = Color(red: 0x18 / 255.0, green: 0x20 / 255.0, blue: 0x30 / 255.0)     // #182030
    static let promptBorder = Color(red: 0x28 / 255.0, green: 0x35 / 255.0, blue: 0x4C / 255.0) // #28354C
    static let lightboxBg = Color(red: 0x08 / 255.0, green: 0x0B / 255.0, blue: 0x10 / 255.0)
}
