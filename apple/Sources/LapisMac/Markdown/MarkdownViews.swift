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
        VStack(alignment: .leading, spacing: max(20, (readingSize * 1.25).rounded())) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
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
            VStack(alignment: .leading, spacing: max(14, (readingSize * 0.84).rounded())) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    switch item {
                    case .bullet(let indent, let itemText):
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(indent > 0 ? "◦" : "•")
                                .font(LapisTheme.readingFont(size: readingSize, weight: .regular))
                                .foregroundStyle(LapisTheme.textTertiary)
                                .frame(width: 14)
                            Text(renderInlineMarkdown(itemText, baseSize: readingSize))
                                .font(LapisTheme.readingFont(size: readingSize, weight: .regular))
                                .foregroundStyle(LapisTheme.textPrimary)
                                .lineSpacing(themeStore.paragraphLeading)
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
                                .frame(minWidth: readingSize * 1.5, alignment: .trailing)
                                .fixedSize()
                            Text(renderInlineMarkdown(itemText, baseSize: readingSize))
                                .font(LapisTheme.readingFont(size: readingSize, weight: .regular))
                                .foregroundStyle(LapisTheme.textPrimary)
                                .lineSpacing(themeStore.paragraphLeading)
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
                .frame(height: 0.5)
                .padding(.vertical, 10)

        case .paragraph(let paraText):
            Text(renderInlineMarkdown(paraText, baseSize: readingSize))
                .font(LapisTheme.readingFont(size: readingSize, weight: .regular))
                .foregroundStyle(LapisTheme.textPrimary)
                .lineSpacing(themeStore.paragraphLeading)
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
            .padding(.top, level <= 2 ? 8 : 4)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CodeBlockCard: View {
    let language: String
    let code: String

    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    private var codeSize: CGFloat {
        max(14, (LapisThemeStore.shared.effectiveReadingSize * 0.90).rounded())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(language.lowercased())
                    .font(LapisTheme.codeFont(size: 13, weight: .medium))
                    .foregroundStyle(LapisTheme.textTertiary)
                    .lineLimit(1)
                Spacer()
                Button(action: copyCode) {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(copied ? LapisTheme.added : LapisTheme.textSecondary)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .fixedSize()
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            ScrollView(.horizontal, showsIndicators: true) {
                Text(highlightCode(code, language: language))
                    .font(LapisTheme.codeFont(size: codeSize))
                    .lineSpacing(6)
                    .textSelection(.enabled)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                    .quietScrollbars()
            }
        }
        .background(LapisTheme.codeBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
        max(14, LapisThemeStore.shared.effectiveReadingSize - 1)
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
                borderedCard(tableGrid)
            } else {
                borderedCard(
                    ScrollView(.horizontal, showsIndicators: true) {
                        tableGrid
                            .quietScrollbars()
                    }
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func borderedCard<Content: View>(_ content: Content) -> some View {
        content
            .background(LapisTheme.stageBg)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(LapisTheme.hairline, lineWidth: 0.5)
            )
    }

    @ViewBuilder
    private var tableGrid: some View {
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                ForEach(Array(headers.enumerated()), id: \.offset) { colIndex, header in
                    cellText(header, weight: .semibold, color: LapisTheme.textPrimary, column: colIndex)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 11)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignmentFor(column: colIndex))
                        .background(LapisTheme.cardBg)
                }
            }

            Rectangle()
                .fill(LapisTheme.hairline)
                .frame(height: 0.5)
                .gridCellUnsizedAxes(.horizontal)

            ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                GridRow {
                    ForEach(Array(headers.indices), id: \.self) { colIndex in
                        let cell = colIndex < row.count ? row[colIndex] : ""
                        cellText(cell, weight: .regular, color: LapisTheme.textPrimary.opacity(0.88), column: colIndex)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignmentFor(column: colIndex))
                    }
                }

                if rowIndex < rows.count - 1 {
                    Rectangle()
                        .fill(LapisTheme.hairline.opacity(0.65))
                        .frame(height: 0.5)
                        .gridCellUnsizedAxes(.horizontal)
                }
            }
        }
    }

    @ViewBuilder
    private func cellText(_ text: String, weight: Font.Weight, color: Color, column: Int) -> some View {
        let alignment = alignmentFor(column: column)
        Text(renderInlineMarkdown(text, baseSize: cellFontSize))
            .font(LapisTheme.readingFont(size: cellFontSize, weight: weight))
            .foregroundStyle(color)
            .monospacedDigit()
            .lineSpacing(4)
            .multilineTextAlignment(alignment == .trailing ? .trailing : (alignment == .center ? .center : .leading))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 320, alignment: alignment)
    }
}
