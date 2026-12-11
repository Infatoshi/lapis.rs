import AppKit
import LapisKit
import SwiftUI

enum ModalFormatters {
    static func shortenedPath(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "~" }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if trimmed == home { return "~" }
        if trimmed.hasPrefix(home + "/") {
            return "~" + String(trimmed.dropFirst(home.count))
        }
        return trimmed
    }

    static func relativeTime(fromMs ms: UInt64) -> String {
        guard ms > 0 else { return "" }
        let nowMs = UInt64(Date().timeIntervalSince1970 * 1000.0)
        if ms > nowMs { return "just now" }
        let sec = (nowMs - ms) / 1000
        if sec < 60 { return "\(max(1, sec))s ago" }
        let min = sec / 60
        if min < 60 { return "\(min)m ago" }
        let hrs = min / 60
        if hrs < 24 { return "\(hrs)h ago" }
        let days = hrs / 24
        if days < 30 { return "\(days)d ago" }
        return "\(days / 30)mo ago"
    }

    static func formatTokens(_ count: UInt64) -> String {
        if count >= 1_000_000_000 {
            return String(format: "%.1fB", Double(count) / 1_000_000_000.0)
        }
        if count >= 1_000_000 {
            let val = Double(count) / 1_000_000.0
            return count % 1_000_000 == 0 ? "\(count / 1_000_000)M" : String(format: "%.1fM", val)
        }
        if count >= 1_000 {
            return "\(count / 1_000)K"
        }
        return "\(count)"
    }

    @MainActor
    static func highlightedSnippet(_ text: String, query: String) -> AttributedString {
        var attr = AttributedString(text)
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return attr }

        let terms = needle.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        for term in terms where !term.isEmpty {
            var searchRange = attr.startIndex..<attr.endIndex
            while let found = attr[searchRange].range(of: term, options: [.caseInsensitive]) {
                attr[found].foregroundColor = LapisTheme.accent
                attr[found].font = .system(size: 11.5, weight: .semibold)
                searchRange = found.upperBound..<attr.endIndex
            }
        }
        return attr
    }
}

/// Wrapping horizontal flow layout for model chips, effort pills, and folder suggestions.
struct ChipFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: proposal.width ?? x, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += lineHeight + spacing
                lineHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

/// Calm matte modal shell shared across all Lapis dialogs.
struct LapisModalShell<Header: View, Body: View, Footer: View>: View {
    let width: CGFloat
    let height: CGFloat?
    let onDismiss: () -> Void
    @ViewBuilder let header: () -> Header
    @ViewBuilder let content: () -> Body
    @ViewBuilder let footer: () -> Footer

    init(
        width: CGFloat,
        height: CGFloat? = nil,
        onDismiss: @escaping () -> Void,
        @ViewBuilder header: @escaping () -> Header,
        @ViewBuilder content: @escaping () -> Body,
        @ViewBuilder footer: @escaping () -> Footer
    ) {
        self.width = width
        self.height = height
        self.onDismiss = onDismiss
        self.header = header
        self.content = content
        self.footer = footer
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                header()
                Spacer(minLength: 8)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(LapisTheme.textSecondary)
                        .frame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(LapisTheme.cardBg)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(LapisTheme.hairline, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(LapisTheme.sidebarBg)

            Rectangle()
                .fill(LapisTheme.hairline)
                .frame(height: 1)

            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(LapisTheme.stageBg)

            Rectangle()
                .fill(LapisTheme.hairline)
                .frame(height: 1)

            footer()
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(LapisTheme.sidebarBg)
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(LapisTheme.hairline, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.45), radius: 24, x: 0, y: 12)
        .onKeyPress(.escape) {
            onDismiss()
            return .handled
        }
    }
}

// MARK: - 1. NewAgentWizardView (⌘T, 500×440, 2-Phase)
