import AppKit
import Foundation
import SwiftUI

// MARK: - SwiftUI Views (Calm Book-Grade Markdown)

struct MarkdownContentView: View {
    let text: String

    private var themeStore: LapisThemeStore {
        LapisThemeStore.shared
    }

    private var readingSize: CGFloat {
        themeStore.effectiveReadingSize
    }

    var body: some View {
        let blocks = parseMarkdownBlocks(text)
        VStack(alignment: .leading, spacing: max(18, (readingSize * 1.05).rounded())) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.openURL, OpenURLAction(handler: openLapisURL))
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let headingText):
            headingView(level: level, text: headingText)

        case .codeBlock(let language, let code):
            CodeBlockCard(language: language, code: code)
                .padding(.vertical, 6)

        case .mathBlock(let expression):
            Text(formatLatexMath(expression))
                .font(LapisTheme.codeFont(size: max(12.5, readingSize - 0.5), weight: .regular).italic())
                .foregroundStyle(LapisTheme.textPrimary)
                .lineSpacing(4)
                .textSelection(.enabled)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LapisTheme.codeBg.opacity(0.6))
                .clipShape(RoundedRectangle(cornerRadius: 6))

        case .table(let headers, let alignments, let rows):
            MarkdownTableCard(headers: headers, alignments: alignments, rows: rows)
                .padding(.vertical, 6)

        case .blockquote(let quoteText):
            HStack(alignment: .top, spacing: 12) {
                Rectangle()
                    .fill(LapisTheme.hairline)
                    .frame(width: 2)

                Text(renderInlineMarkdown(quoteText, baseSize: readingSize))
                    .font(LapisTheme.readingFont(size: readingSize, weight: .regular))
                    .foregroundStyle(LapisTheme.textSecondary)
                    .lineSpacing(8)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 6)

        case .list(let items):
            VStack(alignment: .leading, spacing: max(13, (readingSize * 0.72).rounded())) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    switch item {
                    case .bullet(let indent, let itemText):
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(indent > 0 ? "◦" : "•")
                                .font(LapisTheme.readingFont(size: readingSize, weight: .regular))
                                .foregroundStyle(LapisTheme.textTertiary)
                            Text(renderInlineMarkdown(itemText, baseSize: readingSize))
                                .font(LapisTheme.readingFont(size: readingSize, weight: .regular))
                                .foregroundStyle(LapisTheme.textPrimary)
                                .lineSpacing(max(6.5, (readingSize * 0.40).rounded()))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.leading, CGFloat(min(indent, 3)) * 18 + 4)

                    case .ordered(let indent, let number, let itemText):
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("\(number).")
                                .font(LapisTheme.readingFont(size: max(12.5, readingSize - 0.5), weight: .regular))
                                .monospacedDigit()
                                .foregroundStyle(LapisTheme.textTertiary)
                                .frame(minWidth: 20, alignment: .trailing)
                            Text(renderInlineMarkdown(itemText, baseSize: readingSize))
                                .font(LapisTheme.readingFont(size: readingSize, weight: .regular))
                                .foregroundStyle(LapisTheme.textPrimary)
                                .lineSpacing(max(6.5, (readingSize * 0.40).rounded()))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.leading, CGFloat(min(indent, 3)) * 18)
                    }
                }
            }

        case .divider:
            Rectangle()
                .fill(LapisTheme.hairline)
                .frame(height: 1)
                .padding(.vertical, 10)

        case .paragraph(let paraText):
            Text(renderInlineMarkdown(paraText, baseSize: readingSize))
                .font(LapisTheme.readingFont(size: readingSize, weight: .regular))
                .foregroundStyle(LapisTheme.textPrimary)
                .lineSpacing(max(6.5, (readingSize * 0.40).rounded()))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func headingView(level: Int, text: String) -> some View {
        let size: CGFloat = switch level {
        case 1: readingSize + 5
        case 2: readingSize + 2.5
        case 3: readingSize + 1
        default: readingSize
        }
        let weight: Font.Weight = level <= 2 ? .semibold : .medium

        Text(renderInlineMarkdown(text, baseSize: size))
            .font(LapisTheme.readingFont(size: size, weight: weight))
            .foregroundStyle(LapisTheme.textPrimary)
            .lineSpacing(5)
            .textSelection(.enabled)
            .padding(.top, level <= 2 ? 14 : 8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CodeBlockCard: View {
    let language: String
    let code: String

    @State private var isHovered = false
    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    private var codeSize: CGFloat {
        max(11, (LapisThemeStore.shared.effectiveReadingSize * 0.86).rounded())
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            ScrollView(.horizontal, showsIndicators: true) {
                Text(highlightCode(code, language: language))
                    .font(LapisTheme.codeFont(size: codeSize, weight: .regular))
                    .lineSpacing(5)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    .quietScrollbars()
            }

            if isHovered || copied {
                HStack(spacing: 6) {
                    if !language.isEmpty {
                        Text(language.lowercased())
                            .font(LapisTheme.codeFont(size: 10.5, weight: .regular))
                            .foregroundStyle(LapisTheme.textTertiary)
                    }

                    Button {
                        copyCode()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 10, weight: .medium))
                            Text(copied ? "Copied" : "Copy")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(copied ? LapisTheme.added : LapisTheme.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(LapisTheme.cardBg.opacity(0.92))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(LapisTheme.hairline, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
                .padding(7)
                .transition(.opacity)
            }
        }
        .background(LapisTheme.codeBg)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(LapisTheme.hairline, lineWidth: 1)
        )
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
    }

    private func copyCode() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code, forType: .string)

        resetTask?.cancel()
        withAnimation(.easeOut(duration: 0.14)) {
            copied = true
        }
        resetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.18)) {
                copied = false
            }
        }
    }
}

struct MarkdownTableCard: View {
    let headers: [String]
    let alignments: [TableColumnAlignment]
    let rows: [[String]]

    init(
        headers: [String],
        alignments: [TableColumnAlignment] = [],
        rows: [[String]]
    ) {
        self.headers = headers
        self.alignments = alignments
        self.rows = rows
    }

    private var cellFontSize: CGFloat {
        max(12, LapisThemeStore.shared.readingSize - 2.0)
    }

    private func alignmentFor(column: Int) -> Alignment {
        guard column < alignments.count else { return .leading }
        switch alignments[column] {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    var body: some View {
        Group {
            if headers.count <= 4 {
                borderedCard(tableGrid(wrapCells: true))
            } else {
                borderedCard(
                    ScrollView(.horizontal, showsIndicators: true) {
                        tableGrid(wrapCells: true)
                            .quietScrollbars()
                    }
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func borderedCard<Content: View>(_ content: Content) -> some View {
        content
            .background(LapisTheme.stageBg)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(LapisTheme.hairline, lineWidth: 1)
            )
    }

    @ViewBuilder
    private func tableGrid(wrapCells: Bool) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                ForEach(Array(headers.enumerated()), id: \.offset) { colIndex, header in
                    cellText(header, weight: .semibold, color: LapisTheme.textPrimary, wrap: wrapCells)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignmentFor(column: colIndex))
                        .background(LapisTheme.cardBg)
                }
            }

            Rectangle()
                .fill(LapisTheme.hairline)
                .frame(height: 1)
                .gridCellUnsizedAxes(.horizontal)

            ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                GridRow {
                    ForEach(Array(headers.indices), id: \.self) { colIndex in
                        let cell = colIndex < row.count ? row[colIndex] : ""
                        cellText(cell, weight: .regular, color: LapisTheme.textPrimary.opacity(0.88), wrap: wrapCells)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignmentFor(column: colIndex))
                    }
                }

                if rowIndex < rows.count - 1 {
                    Rectangle()
                        .fill(LapisTheme.hairline.opacity(0.65))
                        .frame(height: 1)
                        .gridCellUnsizedAxes(.horizontal)
                }
            }
        }
    }

    @ViewBuilder
    private func cellText(_ text: String, weight: Font.Weight, color: Color, wrap: Bool) -> some View {
        let base = Text(renderInlineMarkdown(text, baseSize: cellFontSize))
            .font(LapisTheme.readingFont(size: cellFontSize, weight: weight))
            .foregroundStyle(color)
            .monospacedDigit()
            .textSelection(.enabled)

        if wrap {
            base
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 320, alignment: .leading)
        } else {
            base
                .fixedSize(horizontal: true, vertical: false)
        }
    }
}
