import LapisKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - OLED Command-Deck Theme

private enum LapisOLED {
    static let canvas = Color.black
    static let surface = Color(red: 0.045, green: 0.047, blue: 0.055)
    static let elevated = Color(red: 0.082, green: 0.086, blue: 0.102)
    static let userBubble = Color(red: 0.118, green: 0.125, blue: 0.153)
    static let hairline = Color.white.opacity(0.09)
    static let amber = Color(red: 0.961, green: 0.620, blue: 0.043)
    static let amberText = Color(red: 0.984, green: 0.749, blue: 0.255)
    static let defaultCategoryHex = "#E59B4B"

    static func color(hex: String) -> Color {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard cleaned.count == 6 || cleaned.count == 8,
              let value = UInt64(cleaned, radix: 16)
        else {
            return Color(red: 0.898, green: 0.608, blue: 0.294)
        }
        if cleaned.count == 6 {
            let r = Double((value >> 16) & 0xFF) / 255.0
            let g = Double((value >> 8) & 0xFF) / 255.0
            let b = Double(value & 0xFF) / 255.0
            return Color(red: r, green: g, blue: b)
        } else {
            let r = Double((value >> 24) & 0xFF) / 255.0
            let g = Double((value >> 16) & 0xFF) / 255.0
            let b = Double((value >> 8) & 0xFF) / 255.0
            let a = Double(value & 0xFF) / 255.0
            return Color(red: r, green: g, blue: b, opacity: a)
        }
    }

    static func effortColor(_ effort: String) -> Color {
        guard let tone = EffortTone.from(effort) else { return .secondary }
        let (r, g, b) = tone.rgbComponents
        return Color(red: r, green: g, blue: b)
    }

    static func harnessSymbol(_ harness: String) -> String {
        switch harness.lowercased() {
        case "agy": return "sparkles"
        case "claude": return "sun.max"
        case "codex": return "cube"
        case "omp": return "bolt"
        default: return "terminal"
        }
    }
}

// MARK: - Shared Command-Deck Components

private struct CategoryRail: View {
    let hex: String
    let active: Bool

    var body: some View {
        Rectangle()
            .fill(LapisOLED.color(hex: hex).opacity(active ? 1.0 : 0.45))
            .frame(width: 3)
    }
}

private struct ModelEffortTag: View {
    let model: String
    let effort: String

    private var tint: Color {
        LapisOLED.effortColor(effort)
    }

    private var label: String {
        let trimmedEffort = effort.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedEffort.isEmpty {
            return model
        }
        return "\(model) · \(trimmedEffort)"
    }

    var body: some View {
        Text(label)
            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(tint)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(tint.opacity(0.14))
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .stroke(tint.opacity(0.32), lineWidth: 0.75)
            )
            .clipShape(RoundedRectangle(cornerRadius: 5))
    }
}

private struct NeedsMeDiamond: View {
    var size: CGFloat = 9

    var body: some View {
        Image(systemName: "diamond.fill")
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(LapisOLED.amber)
            .accessibilityLabel("Needs attention")
    }
}

// MARK: - Root Command Deck

private struct CategoryGroup: Identifiable {
    let id: String
    let category: String
    let colorHex: String
    let sessions: [SessionInfo]
}

/// Shared SwiftUI iOS companion views consuming `LapisKit` and `RemoteGatewayClient`
/// matching the OLED command-deck Mac design.
public struct LapisIOSRootView: View {
    public let client: RemoteGatewayClient
    @State private var sessions: [SessionInfo] = []
    @State private var errorMessage: String?
    @State private var attentionOnly: Bool = false
    @State private var isLoading: Bool = false

    public init(client: RemoteGatewayClient) {
        self.client = client
    }

    private var filteredSessions: [SessionInfo] {
        if attentionOnly {
            return sessions.filter { $0.needsMe || $0.offer != nil || $0.unseen }
        }
        return sessions
    }

    private var needsMeCount: Int {
        sessions.filter(\.needsMe).count
    }

    private var groupedCategories: [CategoryGroup] {
        var order: [String] = []
        var byCategory: [String: [SessionInfo]] = [:]
        for session in filteredSessions {
            let key = session.category.isEmpty ? "general" : session.category
            if byCategory[key] == nil {
                order.append(key)
            }
            byCategory[key, default: []].append(session)
        }
        return order.map { key in
            let items = byCategory[key] ?? []
            let colorHex = items.first?.categoryColor ?? LapisOLED.defaultCategoryHex
            return CategoryGroup(id: key, category: key, colorHex: colorHex, sessions: items)
        }
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                LapisOLED.canvas.ignoresSafeArea()

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if let errorMessage {
                            errorBanner(errorMessage)
                        }

                        if needsMeCount > 0 || attentionOnly {
                            attentionFilterBar
                        }

                        if groupedCategories.isEmpty {
                            emptyState
                        } else {
                            ForEach(groupedCategories) { group in
                                categoryHeader(group)
                                ForEach(group.sessions) { session in
                                    NavigationLink {
                                        LapisIOSThreadView(client: client, session: session)
                                    } label: {
                                        SessionDeckRow(session: session)
                                    }
                                    .buttonStyle(.plain)

                                    Rectangle()
                                        .fill(LapisOLED.hairline)
                                        .frame(height: 0.5)
                                        .padding(.leading, 3)
                                }
                            }
                        }
                    }
                    .padding(.bottom, 24)
                }
                .refreshable {
                    await reload()
                }
            }
            .navigationTitle("Lapis")
            #if canImport(UIKit)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button {
                        Task { await reload() }
                    } label: {
                        Image(systemName: isLoading ? "arrow.triangle.2.circlepath" : "arrow.clockwise")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .task {
                await reload()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(3))
                    if Task.isCancelled { break }
                    await reload(silent: true)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var attentionFilterBar: some View {
        HStack(spacing: 8) {
            if needsMeCount > 0 {
                HStack(spacing: 5) {
                    NeedsMeDiamond(size: 8)
                    Text("\(needsMeCount) need you")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(LapisOLED.amberText)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(LapisOLED.amber.opacity(0.12))
                .clipShape(Capsule())
            }

            Spacer()

            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    attentionOnly.toggle()
                }
            } label: {
                Text(attentionOnly ? "Showing Attention" : "Filter Attention")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(attentionOnly ? LapisOLED.amberText : .secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(attentionOnly ? LapisOLED.amber.opacity(0.14) : LapisOLED.elevated)
                    .overlay(
                        Capsule().stroke(
                            attentionOnly ? LapisOLED.amber.opacity(0.35) : LapisOLED.hairline,
                            lineWidth: 0.75
                        )
                    )
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(LapisOLED.surface)
        .overlay(alignment: .bottom) {
            Rectangle().fill(LapisOLED.hairline).frame(height: 0.5)
        }
    }

    private func categoryHeader(_ group: CategoryGroup) -> some View {
        HStack(spacing: 7) {
            Rectangle()
                .fill(LapisOLED.color(hex: group.colorHex))
                .frame(width: 8, height: 2)
            Text(group.category.uppercased())
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .tracking(0.8)
                .foregroundStyle(.secondary)
            Text("\(group.sessions.count)")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.tertiary)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.top, 14)
        .padding(.bottom, 6)
        .background(LapisOLED.canvas)
        .overlay(alignment: .bottom) {
            Rectangle().fill(LapisOLED.hairline).frame(height: 0.5)
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.red)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.red)
                .lineLimit(2)
            Spacer()
            Button("Retry") {
                Task { await reload() }
            }
            .font(.system(size: 11.5, weight: .semibold))
            .buttonStyle(.plain)
            .foregroundStyle(.white)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.red.opacity(0.12))
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.red.opacity(0.3)).frame(height: 0.5)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "terminal")
                .font(.system(size: 24))
                .foregroundStyle(.tertiary)
            Text(attentionOnly ? "No sessions waiting on you" : "No active Lapis sessions")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
            if attentionOnly {
                Button("Show All") {
                    attentionOnly = false
                }
                .font(.system(size: 12.5, weight: .medium))
                .buttonStyle(.plain)
                .foregroundStyle(LapisOLED.amberText)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 56)
    }

    private func reload(silent: Bool = false) async {
        if !silent { isLoading = true }
        defer { if !silent { isLoading = false } }
        do {
            sessions = try await client.fetchSessions()
            errorMessage = nil
        } catch {
            if !silent || sessions.isEmpty {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct SessionDeckRow: View {
    let session: SessionInfo

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: LapisOLED.harnessSymbol(session.harness))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(session.alive ? Color.white.opacity(0.72) : Color.white.opacity(0.35))
                .frame(width: 16, height: 20)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 6) {
                    if session.needsMe {
                        NeedsMeDiamond(size: 9)
                    } else if session.unseen {
                        Circle()
                            .fill(LapisOLED.color(hex: session.categoryColor))
                            .frame(width: 5, height: 5)
                    }

                    Text(session.title)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(session.alive ? Color.white : Color.white.opacity(0.62))
                        .lineLimit(1)

                    Spacer(minLength: 6)

                    if !session.model.isEmpty {
                        ModelEffortTag(model: session.model, effort: session.effort)
                    }
                }

                if !session.judgeReason.isEmpty {
                    Text(session.judgeReason)
                        .font(.system(size: 12.5))
                        .foregroundStyle(session.needsMe ? LapisOLED.amberText : .secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if hasMetaLine {
                    metaLine
                }
            }
        }
        .padding(.leading, 15)
        .padding(.trailing, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            session.needsMe
                ? LapisOLED.amber.opacity(0.06)
                : LapisOLED.surface
        )
        .overlay(alignment: .leading) {
            CategoryRail(
                hex: session.categoryColor,
                active: session.alive || session.needsMe
            )
        }
        .contentShape(Rectangle())
    }

    private var hasMetaLine: Bool {
        !session.remoteHost.isEmpty
            || session.offer != nil
            || !session.alive
            || session.contextWindow > 0
    }

    private var metaLine: some View {
        HStack(spacing: 8) {
            if !session.remoteHost.isEmpty {
                Text(session.remoteHost)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            if !session.alive {
                Text("exited")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            if session.contextWindow > 0 {
                let pct = Int(min(100, (Double(session.contextTokens) / Double(session.contextWindow)) * 100.0))
                Text("\(pct)% ctx")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            if let offer = session.offer, !offer.text.isEmpty {
                HStack(spacing: 3) {
                    Image(systemName: "text.badge.star")
                        .font(.system(size: 9.5))
                    Text(offer.author.isEmpty ? "offer" : "offer · \(offer.author)")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .foregroundStyle(LapisOLED.amberText.opacity(0.9))
                .lineLimit(1)
            }
        }
    }
}

// MARK: - Thread View

public struct LapisIOSThreadView: View {
    public let client: RemoteGatewayClient
    public let session: SessionInfo

    @State private var currentSession: SessionInfo
    @State private var items: [TranscriptItem] = []
    @State private var draft: String = ""
    @State private var expandedIds: Set<String> = []
    @State private var dismissedOfferKey: String?
    @State private var isSending: Bool = false
    @State private var errorMessage: String?

    public init(client: RemoteGatewayClient, session: SessionInfo) {
        self.client = client
        self.session = session
        self._currentSession = State(initialValue: session)
    }

    private var accentColor: Color {
        let effort = LapisOLED.effortColor(currentSession.effort)
        return EffortTone.from(currentSession.effort) != nil
            ? effort
            : LapisOLED.color(hex: currentSession.categoryColor)
    }

    private var visibleOffer: OfferInfo? {
        guard let offer = currentSession.offer,
              !offer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              dismissedOfferKey != offer.key
        else { return nil }
        return offer
    }

    public var body: some View {
        VStack(spacing: 0) {
            threadHeaderStrip

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if items.isEmpty {
                            Text("No transcript turns yet. Send a reply below.")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .padding(.top, 24)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        ForEach(items) { item in
                            transcriptRow(item)
                                .id(item.id)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 14)
                }
                .background(LapisOLED.canvas)
                .onChange(of: items.last?.id) { _, lastId in
                    if let lastId {
                        withAnimation(.easeOut(duration: 0.18)) {
                            proxy.scrollTo(lastId, anchor: .bottom)
                        }
                    }
                }
            }

            replyBar
        }
        .background(LapisOLED.canvas)
        .navigationTitle(currentSession.title)
        #if canImport(UIKit)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task {
            await refreshThread(includeSession: false)
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1500))
                if Task.isCancelled { break }
                tick += 1
                await refreshThread(includeSession: tick % 3 == 0)
            }
        }
        .preferredColorScheme(.dark)
    }

    private var threadHeaderStrip: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                Image(systemName: LapisOLED.harnessSymbol(currentSession.harness))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)

                Text(currentSession.category.uppercased())
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(LapisOLED.color(hex: currentSession.categoryColor))

                if !currentSession.remoteHost.isEmpty {
                    Text(currentSession.remoteHost)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }

                Spacer()

                if currentSession.needsMe {
                    NeedsMeDiamond(size: 9)
                }

                if !currentSession.model.isEmpty {
                    ModelEffortTag(model: currentSession.model, effort: currentSession.effort)
                }
            }

            if !currentSession.judgeReason.isEmpty {
                Text(currentSession.judgeReason)
                    .font(.system(size: 12))
                    .foregroundStyle(currentSession.needsMe ? LapisOLED.amberText : .secondary)
                    .lineLimit(2)
            }
        }
        .padding(.leading, 15)
        .padding(.trailing, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LapisOLED.surface)
        .overlay(alignment: .leading) {
            CategoryRail(
                hex: currentSession.categoryColor,
                active: currentSession.alive || currentSession.needsMe
            )
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(LapisOLED.hairline).frame(height: 0.5)
        }
    }

    @ViewBuilder
    private func transcriptRow(_ item: TranscriptItem) -> some View {
        switch item.kind {
        case .prompt:
            HStack {
                Spacer(minLength: 42)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(item.text)
                        .font(.system(size: 14))
                        .foregroundStyle(.white)
                        .textSelection(.enabled)
                    if let ts = item.timestamp, !ts.isEmpty {
                        Text(ts)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(LapisOLED.userBubble)
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.white.opacity(0.10), lineWidth: 0.75)
                )
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }

        case .reply:
            VStack(alignment: .leading, spacing: 4) {
                Text(item.text)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.white.opacity(0.94))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let ts = item.timestamp, !ts.isEmpty {
                    Text(ts)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.vertical, 2)

        case .thinking:
            collapsibleBlock(
                id: item.id,
                icon: "sparkles",
                iconColor: LapisOLED.effortColor(currentSession.effort),
                title: item.title.isEmpty ? "Thought" : item.title,
                preview: item.text,
                bodyText: item.text,
                railColor: LapisOLED.effortColor(currentSession.effort).opacity(0.55)
            )

        case .tool:
            collapsibleBlock(
                id: item.id,
                icon: "wrench.and.screwdriver",
                iconColor: .secondary,
                title: item.title.isEmpty ? "Tool" : item.title,
                preview: item.text,
                bodyText: item.text,
                railColor: Color.white.opacity(0.18)
            )

        case .media:
            mediaRow(item)

        case .error:
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                    .padding(.top, 2)
                Text(item.text)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(10)
            .background(Color.red.opacity(0.12))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.red.opacity(0.32), lineWidth: 0.75)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    private func collapsibleBlock(
        id: String,
        icon: String,
        iconColor: Color,
        title: String,
        preview: String,
        bodyText: String,
        railColor: Color
    ) -> some View {
        let isExpanded = expandedIds.contains(id)
        let compactPreview = preview
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    if isExpanded {
                        expandedIds.remove(id)
                    } else {
                        expandedIds.insert(id)
                    }
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: icon)
                        .font(.system(size: 11))
                        .foregroundStyle(iconColor)
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    if !isExpanded && !compactPreview.isEmpty {
                        Text(compactPreview)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Text(bodyText)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 12)
                    .padding(.trailing, 10)
                    .padding(.vertical, 8)
                    .background(LapisOLED.canvas.opacity(0.65))
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(railColor)
                            .frame(width: 2)
                    }
            }
        }
        .background(LapisOLED.surface)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(LapisOLED.hairline, lineWidth: 0.75)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private func mediaRow(_ item: TranscriptItem) -> some View {
        #if canImport(UIKit)
        if let path = item.mediaPath, let img = UIImage(contentsOfFile: path) {
            Image(uiImage: img)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 420, maxHeight: 300, alignment: .leading)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(LapisOLED.hairline, lineWidth: 0.75)
                )
        } else {
            mediaFallbackRow(item)
        }
        #else
        mediaFallbackRow(item)
        #endif
    }

    private func mediaFallbackRow(_ item: TranscriptItem) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "photo")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Text(item.mediaPath ?? item.text)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(LapisOLED.surface)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(LapisOLED.hairline, lineWidth: 0.75)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var replyBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.red)
            }

            if draft.isEmpty, let offer = visibleOffer {
                offerPreviewCard(offer)
            }

            HStack(alignment: .bottom, spacing: 9) {
                TextField(
                    visibleOffer == nil ? "Reply to \(currentSession.title)..." : "Type or use offer above...",
                    text: $draft,
                    axis: .vertical
                )
                .font(.system(size: 14))
                .lineLimit(1...5)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(LapisOLED.elevated)
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(LapisOLED.hairline, lineWidth: 0.85)
                )
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .onSubmit {
                    sendCurrentDraft()
                }

                let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                Button {
                    sendCurrentDraft()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(trimmed.isEmpty || isSending ? Color.white.opacity(0.22) : accentColor)
                }
                .buttonStyle(.plain)
                .disabled(trimmed.isEmpty || isSending)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(LapisOLED.surface)
        .overlay(alignment: .top) {
            Rectangle().fill(LapisOLED.hairline).frame(height: 0.5)
        }
    }

    private func offerPreviewCard(_ offer: OfferInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(LapisOLED.amber)
                Text(offer.author.isEmpty ? "Suggested reply" : "Offer from \(offer.author)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(LapisOLED.amberText)

                Spacer()

                Button("Use") {
                    draft = offer.text
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(LapisOLED.elevated)
                .clipShape(Capsule())
                .buttonStyle(.plain)

                Button("Send") {
                    Task { await send(text: offer.text) }
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(LapisOLED.amber)
                .clipShape(Capsule())
                .buttonStyle(.plain)

                Button {
                    dismissedOfferKey = offer.key
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .padding(4)
                }
                .buttonStyle(.plain)
            }

            Button {
                draft = offer.text
            } label: {
                Text(offer.text)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.white.opacity(0.86))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(LapisOLED.amber.opacity(0.08))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(LapisOLED.amber.opacity(0.28), lineWidth: 0.75)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func sendCurrentDraft() {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSending else { return }
        draft = ""
        Task {
            await send(text: trimmed)
        }
    }

    private func send(text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSending else { return }
        isSending = true
        defer { isSending = false }
        do {
            try await client.sendPrompt(id: currentSession.id, text: trimmed)
            errorMessage = nil
            await refreshThread(includeSession: true)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func refreshThread(includeSession: Bool) async {
        do {
            items = try await client.fetchTranscript(id: currentSession.id)
            if includeSession,
               let updated = try? await client.fetchSessions().first(where: { $0.id == currentSession.id })
            {
                currentSession = updated
            }
            errorMessage = nil
        } catch {
            if items.isEmpty {
                errorMessage = error.localizedDescription
            }
        }
    }
}
