import AppKit
import Foundation
import SwiftUI

// MARK: - GFM Block Model & Parser

enum TableColumnAlignment: Equatable, Sendable {
    case leading
    case center
    case trailing
}

enum MarkdownListItem: Equatable, Sendable {
    case bullet(indent: Int, text: String)
    case ordered(indent: Int, number: String, text: String)
}

enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case codeBlock(language: String, code: String)
    case mathBlock(expression: String)
    case table(headers: [String], alignments: [TableColumnAlignment], rows: [[String]])
    case blockquote(text: String)
    case list(items: [MarkdownListItem])
    case divider
    case paragraph(text: String)
}

/// Zero-dependency GitHub Flavored Markdown block parser.
/// Handles headings, fenced code blocks, `$$...$$` display math, pipe tables,
/// blockquotes, ordered/unordered lists, horizontal rules, and paragraphs.
@MainActor
private enum MarkdownRenderCache {
    static var blocks: [String: [MarkdownBlock]] = [:]
    static var inline: [String: AttributedString] = [:]
    static var code: [String: AttributedString] = [:]

    static func pruneIfNeeded() {
        if blocks.count > 512 { blocks.removeAll(keepingCapacity: true) }
        if inline.count > 2048 { inline.removeAll(keepingCapacity: true) }
        if code.count > 512 { code.removeAll(keepingCapacity: true) }
    }
}

func parseMarkdownBlocks(_ text: String) -> [MarkdownBlock] {
    if Thread.isMainThread {
        return MainActor.assumeIsolated {
            if let hit = MarkdownRenderCache.blocks[text] {
                return hit
            }
            let parsed = parseMarkdownBlocksUncached(text)
            MarkdownRenderCache.pruneIfNeeded()
            MarkdownRenderCache.blocks[text] = parsed
            return parsed
        }
    }
    return parseMarkdownBlocksUncached(text)
}

private func parseMarkdownBlocksUncached(_ text: String) -> [MarkdownBlock] {
    let normalized = text
        .replacingOccurrences(of: "\r\n", with: "\n")
        .replacingOccurrences(of: "\r", with: "\n")
    let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    let count = lines.count

    var blocks: [MarkdownBlock] = []
    var i = 0

    while i < count {
        let line = lines[i]
        let trimmed = line.trimmingCharacters(in: .whitespaces)

        if trimmed.isEmpty {
            i += 1
            continue
        }

        // 1. Fenced code block (``` or ~~~)
        if let fence = parseFenceOpen(trimmed) {
            i += 1
            var codeLines: [String] = []
            while i < count {
                let candidateTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                if isFenceClose(candidateTrimmed, char: fence.char, minCount: fence.count) {
                    i += 1
                    break
                }
                codeLines.append(lines[i])
                i += 1
            }
            blocks.append(.codeBlock(language: fence.language, code: codeLines.joined(separator: "\n")))
            continue
        }

        // 2. Display math block ($$ ... $$)
        if trimmed.hasPrefix("$$") {
            if trimmed.count > 4, trimmed.hasSuffix("$$") {
                let inner = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
                if !inner.isEmpty {
                    blocks.append(.mathBlock(expression: inner))
                    i += 1
                    continue
                }
            } else {
                let firstRest = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                var mathLines: [String] = firstRest.isEmpty ? [] : [firstRest]
                var scan = i + 1
                var closed = false
                while scan < count {
                    let candidate = lines[scan].trimmingCharacters(in: .whitespaces)
                    if candidate.hasSuffix("$$") {
                        let before = String(candidate.dropLast(2)).trimmingCharacters(in: .whitespaces)
                        if !before.isEmpty {
                            mathLines.append(before)
                        }
                        closed = true
                        scan += 1
                        break
                    }
                    mathLines.append(lines[scan])
                    scan += 1
                }
                if closed {
                    blocks.append(.mathBlock(expression: mathLines.joined(separator: "\n")))
                    i = scan
                    continue
                }
            }
        }

        // 3. ATX Heading (# ... ######)
        if let heading = parseHeading(trimmed) {
            blocks.append(.heading(level: heading.level, text: heading.text))
            i += 1
            continue
        }

        // 4. Horizontal rule (---, ***, ___)
        if isHorizontalRule(trimmed) {
            blocks.append(.divider)
            i += 1
            continue
        }

        // 5. GFM Pipe Table (header + | --- | separator)
        if i + 1 < count,
           line.contains("|"),
           let alignments = parseTableSeparatorRow(lines[i + 1])
        {
            let headers = splitTableRow(line)
            if !headers.isEmpty {
                var normalizedAlignments = alignments
                if normalizedAlignments.count < headers.count {
                    normalizedAlignments.append(contentsOf: repeatElement(.leading, count: headers.count - normalizedAlignments.count))
                } else if normalizedAlignments.count > headers.count {
                    normalizedAlignments = Array(normalizedAlignments.prefix(headers.count))
                }

                i += 2
                var rows: [[String]] = []
                while i < count {
                    let rowLine = lines[i]
                    let rowTrimmed = rowLine.trimmingCharacters(in: .whitespaces)
                    if rowTrimmed.isEmpty
                        || !rowLine.contains("|")
                        || parseFenceOpen(rowTrimmed) != nil
                        || parseHeading(rowTrimmed) != nil
                        || rowTrimmed.hasPrefix(">")
                    {
                        break
                    }
                    var cells = splitTableRow(rowLine)
                    if cells.count < headers.count {
                        cells.append(contentsOf: repeatElement("", count: headers.count - cells.count))
                    } else if cells.count > headers.count {
                        cells = Array(cells.prefix(headers.count))
                    }
                    rows.append(cells)
                    i += 1
                }
                blocks.append(.table(headers: headers, alignments: normalizedAlignments, rows: rows))
                continue
            }
        }

        // 6. Blockquote (> ...)
        if trimmed.hasPrefix(">") {
            var quoteLines: [String] = []
            while i < count {
                let qTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                guard qTrimmed.hasPrefix(">") else { break }
                var stripped = String(qTrimmed.dropFirst())
                if stripped.hasPrefix(" ") {
                    stripped.removeFirst()
                }
                quoteLines.append(stripped)
                i += 1
            }
            blocks.append(.blockquote(text: quoteLines.joined(separator: "\n")))
            continue
        }

        // 7. Bullet / Ordered List
        if let firstItem = parseListItem(line) {
            var items: [MarkdownListItem] = [firstItem]
            i += 1
            while i < count {
                let nextLine = lines[i]
                let nextTrimmed = nextLine.trimmingCharacters(in: .whitespaces)
                if nextTrimmed.isEmpty {
                    if i + 1 < count, parseListItem(lines[i + 1]) != nil {
                        i += 1
                        continue
                    }
                    break
                }
                if let nextItem = parseListItem(nextLine) {
                    items.append(nextItem)
                    i += 1
                    continue
                }
                if (nextLine.hasPrefix("  ") || nextLine.hasPrefix("\t")),
                   parseFenceOpen(nextTrimmed) == nil,
                   parseHeading(nextTrimmed) == nil,
                   !nextTrimmed.hasPrefix(">")
                {
                    if let lastIdx = items.indices.last {
                        switch items[lastIdx] {
                        case .bullet(let indent, let body):
                            items[lastIdx] = .bullet(indent: indent, text: body + " " + nextTrimmed)
                        case .ordered(let indent, let number, let body):
                            items[lastIdx] = .ordered(indent: indent, number: number, text: body + " " + nextTrimmed)
                        }
                    }
                    i += 1
                    continue
                }
                break
            }
            blocks.append(.list(items: items))
            continue
        }

        // 8. Paragraph
        var paraLines: [String] = [line]
        i += 1
        while i < count {
            let nextLine = lines[i]
            let nextTrimmed = nextLine.trimmingCharacters(in: .whitespaces)
            if nextTrimmed.isEmpty
                || parseFenceOpen(nextTrimmed) != nil
                || parseHeading(nextTrimmed) != nil
                || isHorizontalRule(nextTrimmed)
                || nextTrimmed.hasPrefix(">")
                || nextTrimmed.hasPrefix("$$")
                || parseListItem(nextLine) != nil
            {
                break
            }
            if i + 1 < count, nextLine.contains("|"), parseTableSeparatorRow(lines[i + 1]) != nil {
                break
            }
            paraLines.append(nextLine)
            i += 1
        }
        blocks.append(.paragraph(text: paraLines.joined(separator: "\n")))
    }

    return blocks
}

private struct FenceOpen {
    let char: Character
    let count: Int
    let language: String
}

private func parseFenceOpen(_ trimmed: String) -> FenceOpen? {
    guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
    var fenceLen = 0
    for ch in trimmed {
        if ch == first {
            fenceLen += 1
        } else {
            break
        }
    }
    guard fenceLen >= 3 else { return nil }
    let rest = trimmed.dropFirst(fenceLen).trimmingCharacters(in: .whitespaces)
    if first == "`", rest.contains("`") {
        return nil
    }
    let language = rest.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
    return FenceOpen(char: first, count: fenceLen, language: language)
}

private func isFenceClose(_ trimmed: String, char: Character, minCount: Int) -> Bool {
    guard !trimmed.isEmpty else { return false }
    var run = 0
    for ch in trimmed {
        if ch == char {
            run += 1
        } else {
            return false
        }
    }
    return run >= minCount
}

private func parseHeading(_ trimmed: String) -> (level: Int, text: String)? {
    guard trimmed.hasPrefix("#") else { return nil }
    var level = 0
    for ch in trimmed {
        if ch == "#" {
            level += 1
        } else {
            break
        }
    }
    guard (1...6).contains(level) else { return nil }
    let remainder = trimmed.dropFirst(level)
    guard remainder.first?.isWhitespace == true else { return nil }
    let text = remainder.trimmingCharacters(in: .whitespaces)
    guard !text.isEmpty else { return nil }
    return (level, text)
}

private func isHorizontalRule(_ trimmed: String) -> Bool {
    let compact = trimmed.filter { !$0.isWhitespace }
    guard compact.count >= 3, let marker = compact.first else { return false }
    guard marker == "-" || marker == "*" || marker == "_" else { return false }
    return compact.allSatisfy { $0 == marker }
}

private func parseListItem(_ line: String) -> MarkdownListItem? {
    var idx = line.startIndex
    var leadingSpaces = 0
    while idx < line.endIndex, line[idx] == " " || line[idx] == "\t" {
        leadingSpaces += (line[idx] == "\t") ? 2 : 1
        idx = line.index(after: idx)
    }
    guard idx < line.endIndex else { return nil }

    let sub = line[idx...]
    let indent = leadingSpaces / 2

    if let first = sub.first, first == "-" || first == "*" || first == "+" {
        let afterMarker = sub.index(after: sub.startIndex)
        if afterMarker < sub.endIndex, sub[afterMarker] == " " || sub[afterMarker] == "\t" {
            let content = sub[afterMarker...].trimmingCharacters(in: .whitespaces)
            return .bullet(indent: indent, text: content)
        }
    }

    var numEnd = sub.startIndex
    var digits = 0
    while numEnd < sub.endIndex, sub[numEnd].isASCII && sub[numEnd].isNumber {
        digits += 1
        numEnd = sub.index(after: numEnd)
    }
    if digits > 0, digits <= 4, numEnd < sub.endIndex {
        let delim = sub[numEnd]
        if delim == "." || delim == ")" {
            let afterDelim = sub.index(after: numEnd)
            if afterDelim < sub.endIndex, sub[afterDelim] == " " || sub[afterDelim] == "\t" {
                let number = String(sub[..<numEnd])
                let content = sub[afterDelim...].trimmingCharacters(in: .whitespaces)
                return .ordered(indent: indent, number: number, text: content)
            }
        }
    }

    return nil
}

private func splitTableRow(_ line: String) -> [String] {
    var trimmed = line.trimmingCharacters(in: .whitespaces)
    if trimmed.hasPrefix("|") {
        trimmed.removeFirst()
    }
    if trimmed.hasSuffix("|") && !trimmed.hasSuffix("\\|") {
        trimmed.removeLast()
    }

    var cells: [String] = []
    var current = ""
    var escaped = false

    for ch in trimmed {
        if escaped {
            if ch == "|" {
                current.append("|")
            } else {
                current.append("\\")
                current.append(ch)
            }
            escaped = false
        } else if ch == "\\" {
            escaped = true
        } else if ch == "|" {
            cells.append(current.trimmingCharacters(in: .whitespaces))
            current.removeAll(keepingCapacity: true)
        } else {
            current.append(ch)
        }
    }
    if escaped {
        current.append("\\")
    }
    cells.append(current.trimmingCharacters(in: .whitespaces))
    return cells
}

private func parseTableSeparatorRow(_ line: String) -> [TableColumnAlignment]? {
    guard line.contains("|") else { return nil }
    let cells = splitTableRow(line)
    guard !cells.isEmpty else { return nil }

    var alignments: [TableColumnAlignment] = []
    for cell in cells {
        let s = cell.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return nil }
        var dashCount = 0
        for (idx, ch) in s.enumerated() {
            if ch == "-" {
                dashCount += 1
            } else if ch == ":" && (idx == 0 || idx == s.count - 1) {
                continue
            } else {
                return nil
            }
        }
        guard dashCount > 0 else { return nil }
        let startsColon = s.hasPrefix(":")
        let endsColon = s.hasSuffix(":")
        if startsColon && endsColon {
            alignments.append(.center)
        } else if endsColon {
            alignments.append(.trailing)
        } else {
            alignments.append(.leading)
        }
    }
    return alignments
}

// MARK: - Inline LaTeX / Math Formatting

private let latexCommandMap: [(command: String, replacement: String)] = [
    ("\\Rightarrow", "⇒"),
    ("\\Leftarrow", "⇐"),
    ("\\rightarrow", "→"),
    ("\\leftarrow", "←"),
    ("\\leftrightarrow", "↔"),
    ("\\epsilon", "ε"),
    ("\\partial", "∂"),
    ("\\approx", "≈"),
    ("\\subset", "⊂"),
    ("\\supset", "⊃"),
    ("\\forall", "∀"),
    ("\\exists", "∃"),
    ("\\notin", "∉"),
    ("\\lambda", "λ"),
    ("\\Lambda", "Λ"),
    ("\\alpha", "α"),
    ("\\delta", "δ"),
    ("\\Delta", "Δ"),
    ("\\theta", "θ"),
    ("\\Theta", "Θ"),
    ("\\sigma", "σ"),
    ("\\Sigma", "Σ"),
    ("\\omega", "ω"),
    ("\\Omega", "Ω"),
    ("\\gamma", "γ"),
    ("\\Gamma", "Γ"),
    ("\\infty", "∞"),
    ("\\nabla", "∇"),
    ("\\times", "×"),
    ("\\cdot", "·"),
    ("\\sqrt", "√"),
    ("\\prod", "∏"),
    ("\\beta", "β"),
    ("\\zeta", "ζ"),
    ("\\eta", "η"),
    ("\\iota", "ι"),
    ("\\kappa", "κ"),
    ("\\phi", "φ"),
    ("\\Phi", "Φ"),
    ("\\psi", "ψ"),
    ("\\Psi", "Ψ"),
    ("\\chi", "χ"),
    ("\\rho", "ρ"),
    ("\\tau", "τ"),
    ("\\sum", "∑"),
    ("\\int", "∫"),
    ("\\leq", "≤"),
    ("\\geq", "≥"),
    ("\\neq", "≠"),
    ("\\le", "≤"),
    ("\\ge", "≥"),
    ("\\ne", "≠"),
    ("\\pm", "±"),
    ("\\mp", "∓"),
    ("\\to", "→"),
    ("\\in", "∈"),
    ("\\mu", "μ"),
    ("\\nu", "ν"),
    ("\\xi", "ξ"),
    ("\\pi", "π"),
    ("\\Pi", "Π"),
    ("\\div", "÷"),
    ("\\degree", "°"),
]

func formatLatexMath(_ raw: String) -> String {
    var out = raw
    for (cmd, replacement) in latexCommandMap {
        out = replaceLatexCommand(cmd, with: replacement, in: out)
    }

    // Simplify simple \frac{a}{b} -> (a)/(b) or a/b
    while let range = out.range(of: "\\frac{") {
        let afterBrace = range.upperBound
        if let numEnd = matchingBraceEnd(in: out, openBraceBefore: afterBrace) {
            let num = String(out[afterBrace..<numEnd])
            let afterNum = out.index(after: numEnd)
            if afterNum < out.endIndex, out[afterNum] == "{",
               let denStart = Optional(out.index(after: afterNum)),
               let denEnd = matchingBraceEnd(in: out, openBraceBefore: denStart)
            {
                let den = String(out[denStart..<denEnd])
                let fullEnd = out.index(after: denEnd)
                let numStr = num.contains(" ") ? "(\(num))" : num
                let denStr = den.contains(" ") ? "(\(den))" : den
                out.replaceSubrange(range.lowerBound..<fullEnd, with: "\(numStr)/\(denStr)")
                continue
            }
        }
        break
    }

    // Clean common superscripts/subscripts and formatting macros
    out = out
        .replacingOccurrences(of: "\\text{", with: "")
        .replacingOccurrences(of: "\\mathrm{", with: "")
        .replacingOccurrences(of: "\\mathbf{", with: "")
        .replacingOccurrences(of: "\\left", with: "")
        .replacingOccurrences(of: "\\right", with: "")
        .replacingOccurrences(of: "{", with: "")
        .replacingOccurrences(of: "}", with: "")
        .replacingOccurrences(of: "^0", with: "⁰")
        .replacingOccurrences(of: "^1", with: "¹")
        .replacingOccurrences(of: "^2", with: "²")
        .replacingOccurrences(of: "^3", with: "³")
        .replacingOccurrences(of: "^n", with: "ⁿ")
        .replacingOccurrences(of: "^i", with: "ⁱ")

    return out.trimmingCharacters(in: .whitespaces)
}

private func replaceLatexCommand(_ command: String, with replacement: String, in source: String) -> String {
    var result = ""
    var searchStart = source.startIndex
    while let range = source.range(of: command, range: searchStart..<source.endIndex) {
        let after = range.upperBound
        let isWordBoundary = after == source.endIndex || !source[after].isLetter
        if isWordBoundary {
            result.append(contentsOf: source[searchStart..<range.lowerBound])
            result.append(contentsOf: replacement)
            if after < source.endIndex && source[after] == " " {
                // Keep space if needed, or preserve cleanly
            }
            searchStart = after
        } else {
            result.append(contentsOf: source[searchStart..<after])
            searchStart = after
        }
    }
    result.append(contentsOf: source[searchStart..<source.endIndex])
    return result
}

private func matchingBraceEnd(in s: String, openBraceBefore start: String.Index) -> String.Index? {
    var depth = 1
    var idx = start
    while idx < s.endIndex {
        let ch = s[idx]
        if ch == "{" {
            depth += 1
        } else if ch == "}" {
            depth -= 1
            if depth == 0 {
                return idx
            }
        }
        idx = s.index(after: idx)
    }
    return nil
}

// MARK: - Inline Markdown, Math & Link Handling

private enum InlineSegment {
    case markdown(String)
    case math(String)
}

/// Splits out `$...$` inline math spans while avoiding backtick code spans and currency amounts like `$10`.
private func splitInlineMathSegments(_ text: String) -> [InlineSegment] {
    var segments: [InlineSegment] = []
    var buffer = ""
    var idx = text.startIndex
    let end = text.endIndex
    var inCodeSpan = false
    var codeTickCount = 0

    func flushMarkdown() {
        guard !buffer.isEmpty else { return }
        segments.append(.markdown(buffer))
        buffer.removeAll(keepingCapacity: true)
    }

    while idx < end {
        let ch = text[idx]

        // Respect backtick code spans so `$VAR` inside code stays untouched
        if ch == "`" {
            var tickCount = 0
            var scan = idx
            while scan < end, text[scan] == "`" {
                tickCount += 1
                scan = text.index(after: scan)
            }
            if !inCodeSpan {
                inCodeSpan = true
                codeTickCount = tickCount
            } else if tickCount == codeTickCount {
                inCodeSpan = false
                codeTickCount = 0
            }
            buffer.append(contentsOf: text[idx..<scan])
            idx = scan
            continue
        }

        if !inCodeSpan, ch == "\\" {
            let next = text.index(after: idx)
            if next < end, text[next] == "$" {
                buffer.append("$")
                idx = text.index(after: next)
                continue
            }
        }

        if !inCodeSpan, ch == "$" {
            let afterOpen = text.index(after: idx)
            let prevIsDollar = idx > text.startIndex && text[text.index(before: idx)] == "$"
            let nextIsDollar = afterOpen < end && text[afterOpen] == "$"
            if !prevIsDollar, !nextIsDollar, afterOpen < end, !text[afterOpen].isWhitespace {
                if let closeIdx = findClosingMathDollar(in: text, from: afterOpen) {
                    let candidate = String(text[afterOpen..<closeIdx])
                    let looksLikeCurrency = candidate.allSatisfy { $0.isNumber || $0 == "." || $0 == "," }
                    if !looksLikeCurrency {
                        flushMarkdown()
                        segments.append(.math(formatLatexMath(candidate)))
                        idx = text.index(after: closeIdx)
                        continue
                    }
                }
            }
        }

        buffer.append(ch)
        idx = text.index(after: idx)
    }

    flushMarkdown()
    return segments
}

private func findClosingMathDollar(in text: String, from start: String.Index) -> String.Index? {
    var idx = start
    let end = text.endIndex
    while idx < end {
        let ch = text[idx]
        if ch == "\n" || ch == "`" {
            return nil
        }
        if ch == "\\" {
            let next = text.index(after: idx)
            if next < end {
                idx = text.index(after: next)
                continue
            }
        }
        if ch == "$" {
            let prev = text.index(before: idx)
            let next = text.index(after: idx)
            let nextIsDollar = next < end && text[next] == "$"
            if !text[prev].isWhitespace && !nextIsDollar {
                return idx
            }
            return nil
        }
        idx = text.index(after: idx)
    }
    return nil
}

/// Renders inline Markdown (bold, italic, inline code, `$math$`, markdown links, and bare URLs).
@MainActor
func renderInlineMarkdown(_ text: String, baseSize: CGFloat? = nil) -> AttributedString {
    let readingSize = baseSize ?? LapisThemeStore.shared.effectiveReadingSize
    let cacheKey = "\(readingSize)|\(LapisThemeStore.shared.visualThemeId)|\(LapisTheme.isLight)|\(text)"
    if let hit = MarkdownRenderCache.inline[cacheKey] {
        return hit
    }
    let segments = splitInlineMathSegments(text)

    if segments.count == 1, case .markdown(let only) = segments[0] {
        let out = renderMarkdownRun(only, readingSize: readingSize)
        MarkdownRenderCache.pruneIfNeeded()
        MarkdownRenderCache.inline[cacheKey] = out
        return out
    }

    var combined = AttributedString()
    for segment in segments {
        switch segment {
        case .markdown(let md):
            combined.append(renderMarkdownRun(md, readingSize: readingSize))
        case .math(let formatted):
            var mathRun = AttributedString(formatted)
            mathRun.font = LapisTheme.codeFont(size: max(11, (readingSize * 0.86).rounded()), weight: .regular).italic()
            mathRun.foregroundColor = inlineCodeInkColor()
            combined.append(mathRun)
        }
    }
    MarkdownRenderCache.pruneIfNeeded()
    MarkdownRenderCache.inline[cacheKey] = combined
    return combined
}

@MainActor
private func renderMarkdownRun(_ text: String, readingSize: CGFloat) -> AttributedString {
    let options = AttributedString.MarkdownParsingOptions(
        interpretedSyntax: .inlineOnlyPreservingWhitespace
    )
    var attributed: AttributedString
    if let parsed = try? AttributedString(markdown: text, options: options) {
        attributed = parsed
    } else {
        attributed = AttributedString(text)
    }

    // Autolink bare http(s):// and file:// URLs that aren't already inside code spans or markdown links
    autolinkBareURLs(in: &attributed)

    let codeSize = max(11, (readingSize * 0.86).rounded())
    let codeInk = inlineCodeInkColor()
    let linkInk = LapisTheme.accent

    for run in attributed.runs {
        let range = run.range

        if let intent = run.inlinePresentationIntent, intent.contains(.code) {
            attributed[range].font = LapisTheme.codeFont(size: codeSize, weight: .regular)
            attributed[range].foregroundColor = codeInk
            attributed[range].backgroundColor = nil
        }

        if run.link != nil {
            attributed[range].foregroundColor = linkInk
            attributed[range].underlineStyle = nil
        }
    }

    return attributed
}

private func autolinkBareURLs(in attributed: inout AttributedString) {
    let plain = String(attributed.characters)
    guard plain.contains("://") else { return }

    let pattern = #"(?:https?|file)://[^\s<>\)\]\}\"']+"#
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return }

    let nsPlain = plain as NSString
    let matches = regex.matches(in: plain, range: NSRange(location: 0, length: nsPlain.length))

    for match in matches {
        guard let swiftRange = Range(match.range, in: plain) else { continue }
        var rawURL = String(plain[swiftRange])
        while let last = rawURL.last, [".", ",", ";", ":", "!", "?"].contains(last) {
            rawURL.removeLast()
        }
        guard !rawURL.isEmpty, let url = URL(string: rawURL) else { continue }

        guard let upperIndex = plain.index(swiftRange.lowerBound, offsetBy: rawURL.count, limitedBy: plain.endIndex) else {
            continue
        }
        let startOffset = plain.distance(from: plain.startIndex, to: swiftRange.lowerBound)
        let endOffset = plain.distance(from: plain.startIndex, to: upperIndex)
        let lower = attributed.characters.index(attributed.startIndex, offsetBy: startOffset)
        let upper = attributed.characters.index(attributed.startIndex, offsetBy: endOffset)
        guard lower < upper else { continue }

        let targetRange = lower..<upper
        let hasCodeOrExistingLink = attributed[targetRange].runs.contains { run in
            if run.link != nil { return true }
            if let intent = run.inlinePresentationIntent, intent.contains(.code) { return true }
            return false
        }
        if !hasCodeOrExistingLink {
            attributed[targetRange].link = url
        }
    }
}

@MainActor
private func inlineCodeInkColor() -> Color {
    let baseNS = NSColor(LapisTheme.textPrimary).usingColorSpace(.sRGB) ?? NSColor.labelColor
    let accentNS = NSColor(LapisTheme.accent).usingColorSpace(.sRGB) ?? NSColor.controlAccentColor
    let fraction: CGFloat = LapisTheme.isLight ? 0.55 : 0.42
    if let blended = baseNS.blended(withFraction: fraction, of: accentNS) {
        return Color(nsColor: blended)
    }
    return LapisTheme.accent.opacity(0.9)
}

// MARK: - Link Opener

private func openLapisURL(_ url: URL) -> OpenURLAction.Result {
    let scheme = url.scheme?.lowercased() ?? ""
    if scheme == "file" {
        let cleanURL = URL(fileURLWithPath: url.path)
        if let editorURL = resolveConfiguredEditorURL() {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.open([cleanURL], withApplicationAt: editorURL, configuration: config)
        } else {
            NSWorkspace.shared.open(cleanURL)
        }
        return .handled
    }

    if scheme == "http" || scheme == "https" {
        NSWorkspace.shared.open(url)
        return .handled
    }

    if NSWorkspace.shared.open(url) {
        return .handled
    }
    return .systemAction
}

private func resolveConfiguredEditorURL() -> URL? {
    if let configured = UserDefaults.standard.string(forKey: "lapis.editor")?.trimmingCharacters(in: .whitespacesAndNewlines),
       !configured.isEmpty
    {
        if configured.hasPrefix("/"), FileManager.default.fileExists(atPath: configured) {
            return URL(fileURLWithPath: configured)
        }
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: configured) {
            return appURL
        }
        let appPath = "/Applications/\(configured).app"
        if FileManager.default.fileExists(atPath: appPath) {
            return URL(fileURLWithPath: appPath)
        }
    }

    for bundleId in ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "dev.zed.Zed"] {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            return url
        }
    }

    let defaultPath = "/Applications/Visual Studio Code.app"
    if FileManager.default.fileExists(atPath: defaultPath) {
        return URL(fileURLWithPath: defaultPath)
    }
    return nil
}

// MARK: - Syntax Highlighter

private enum HighlightLanguage: Sendable {
    case swift
    case rust
    case cFamily
    case python
    case jsTs
    case shell
    case sql
    case json
    case generic

    init(_ raw: String) {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "swift":
            self = .swift
        case "rust", "rs":
            self = .rust
        case "c", "cpp", "c++", "cc", "cxx", "h", "hpp", "objc", "objective-c":
            self = .cFamily
        case "python", "py", "py3":
            self = .python
        case "js", "javascript", "jsx", "ts", "typescript", "tsx", "mjs", "cjs":
            self = .jsTs
        case "sh", "bash", "zsh", "shell", "fish":
            self = .shell
        case "sql", "postgres", "postgresql", "sqlite", "mysql":
            self = .sql
        case "json", "jsonc", "json5":
            self = .json
        default:
            self = .generic
        }
    }

    var keywords: Set<String> {
        switch self {
        case .swift:
            return [
                "actor", "as", "associatedtype", "async", "await", "break", "case", "catch",
                "class", "continue", "default", "defer", "deinit", "do", "else", "enum",
                "extension", "fallthrough", "false", "fileprivate", "for", "func", "guard",
                "if", "import", "in", "init", "inout", "internal", "is", "let", "mutating",
                "nil", "nonisolated", "open", "operator", "override", "private", "protocol",
                "public", "repeat", "required", "rethrows", "return", "self", "Self",
                "some", "any", "static", "struct", "subscript", "super", "switch", "throw",
                "throws", "true", "try", "typealias", "var", "where", "while", "sending",
            ]
        case .rust:
            return [
                "as", "async", "await", "break", "const", "continue", "crate", "dyn",
                "else", "enum", "extern", "false", "fn", "for", "if", "impl", "in",
                "let", "loop", "match", "mod", "move", "mut", "pub", "ref", "return",
                "self", "Self", "static", "struct", "super", "trait", "true", "type",
                "unsafe", "use", "where", "while", "macro_rules",
            ]
        case .cFamily:
            return [
                "alignas", "alignof", "auto", "bool", "break", "case", "catch", "char",
                "class", "const", "constexpr", "consteval", "continue", "default", "delete",
                "do", "double", "else", "enum", "explicit", "export", "extern", "false",
                "float", "for", "friend", "goto", "if", "inline", "int", "long", "mutable",
                "namespace", "new", "noexcept", "nullptr", "operator", "override", "private",
                "protected", "public", "register", "reinterpret_cast", "return", "short",
                "signed", "sizeof", "static", "static_assert", "static_cast", "struct",
                "switch", "template", "this", "throw", "true", "try", "typedef", "typename",
                "union", "unsigned", "using", "virtual", "void", "volatile", "while",
            ]
        case .python:
            return [
                "False", "None", "True", "and", "as", "assert", "async", "await", "break",
                "class", "continue", "def", "del", "elif", "else", "except", "finally",
                "for", "from", "global", "if", "import", "in", "is", "lambda", "match",
                "nonlocal", "not", "or", "pass", "raise", "return", "try", "while",
                "with", "yield", "case", "type",
            ]
        case .jsTs:
            return [
                "abstract", "as", "async", "await", "break", "case", "catch", "class",
                "const", "continue", "debugger", "declare", "default", "delete", "do",
                "else", "enum", "export", "extends", "false", "finally", "for", "from",
                "function", "get", "if", "implements", "import", "in", "instanceof",
                "interface", "keyof", "let", "module", "namespace", "new", "null", "of",
                "package", "private", "protected", "public", "readonly", "return", "set",
                "static", "super", "switch", "this", "throw", "true", "try", "type",
                "typeof", "undefined", "var", "void", "while", "with", "yield",
            ]
        case .shell:
            return [
                "break", "case", "continue", "do", "done", "elif", "else", "esac", "exec",
                "exit", "export", "false", "fi", "for", "function", "if", "in", "local",
                "readonly", "return", "set", "shift", "source", "then", "trap", "true",
                "unset", "until", "while",
            ]
        case .sql:
            return [
                "ALL", "ALTER", "AND", "AS", "ASC", "BEGIN", "BETWEEN", "BY", "CASE",
                "COMMIT", "CREATE", "DELETE", "DESC", "DISTINCT", "DROP", "ELSE", "END",
                "EXISTS", "FALSE", "FROM", "FULL", "GROUP", "HAVING", "IF", "IN", "INDEX",
                "INNER", "INSERT", "INTO", "IS", "JOIN", "KEY", "LEFT", "LIKE", "LIMIT",
                "NOT", "NULL", "OFFSET", "ON", "OR", "ORDER", "OUTER", "PRIMARY", "RIGHT",
                "ROLLBACK", "SELECT", "SET", "TABLE", "THEN", "TRUE", "UNION", "UNIQUE",
                "UPDATE", "VALUES", "VIEW", "WHEN", "WHERE", "WITH",
            ]
        case .json:
            return ["true", "false", "null"]
        case .generic:
            return [
                "async", "await", "break", "case", "class", "const", "continue", "def",
                "else", "enum", "false", "fn", "for", "func", "function", "if", "import",
                "in", "let", "match", "nil", "null", "pub", "return", "self", "struct",
                "switch", "true", "type", "use", "var", "while",
            ]
        }
    }

    var builtinTypes: Set<String> {
        switch self {
        case .swift:
            return ["Bool", "Character", "Data", "Date", "Double", "Float", "Int", "Int8", "Int16", "Int32", "Int64", "Never", "Optional", "Result", "Set", "String", "Substring", "Task", "UInt", "UInt8", "UInt16", "UInt32", "UInt64", "URL", "UUID", "Void", "CGFloat", "Color", "View", "AttributedString"]
        case .rust:
            return ["bool", "char", "f32", "f64", "i8", "i16", "i32", "i64", "i128", "isize", "str", "u8", "u16", "u32", "u64", "u128", "usize", "Box", "Option", "Result", "String", "Vec", "HashMap", "HashSet", "Arc", "Mutex", "Pin", "Path", "PathBuf"]
        case .cFamily:
            return ["bool", "char", "double", "float", "int", "int8_t", "int16_t", "int32_t", "int64_t", "size_t", "ssize_t", "uint8_t", "uint16_t", "uint32_t", "uint64_t", "string", "vector", "map", "unordered_map", "unique_ptr", "shared_ptr", "span", "string_view"]
        case .python:
            return ["bool", "bytes", "dict", "float", "frozenset", "int", "list", "object", "set", "str", "tuple", "Any", "Callable", "Dict", "List", "Optional", "Sequence", "Tuple", "Union"]
        case .jsTs:
            return ["Array", "BigInt", "Boolean", "Date", "Error", "Map", "Number", "Object", "Promise", "Record", "RegExp", "Set", "String", "Symbol", "boolean", "number", "string", "unknown", "never", "any", "object", "bigint"]
        case .sql:
            return ["BIGINT", "BOOLEAN", "CHAR", "DATE", "DECIMAL", "DOUBLE", "FLOAT", "INT", "INTEGER", "JSON", "JSONB", "NUMERIC", "REAL", "SERIAL", "SMALLINT", "TEXT", "TIMESTAMP", "UUID", "VARCHAR"]
        case .shell, .json, .generic:
            return []
        }
    }

    var supportsSlashSlashComments: Bool {
        switch self {
        case .swift, .rust, .cFamily, .jsTs, .json, .generic: return true
        case .python, .shell, .sql: return false
        }
    }

    var supportsHashComments: Bool {
        switch self {
        case .python, .shell, .generic: return true
        case .swift, .rust, .cFamily, .jsTs, .sql, .json: return false
        }
    }

    var supportsDashDashComments: Bool {
        self == .sql
    }

    var supportsBlockComments: Bool {
        switch self {
        case .swift, .rust, .cFamily, .jsTs, .sql, .json, .generic: return true
        case .python, .shell: return false
        }
    }
}

/// Fast single-pass syntax highlighter using calm, theme-adaptive dark/light tokens.
@MainActor
func highlightCode(_ code: String, language: String) -> AttributedString {
    guard !code.isEmpty else { return AttributedString("") }
    let cacheKey = "\(LapisTheme.isLight)|\(language)|\(code)"
    if let hit = MarkdownRenderCache.code[cacheKey] {
        return hit
    }
    let out = highlightCodeUncached(code, language: language)
    MarkdownRenderCache.pruneIfNeeded()
    MarkdownRenderCache.code[cacheKey] = out
    return out
}

@MainActor
private func highlightCodeUncached(_ code: String, language: String) -> AttributedString {

    let lang = HighlightLanguage(language)
    let keywords = lang.keywords
    let builtinTypes = lang.builtinTypes
    let palette = SyntaxColors.current

    var output = AttributedString()
    var plainBuffer = ""

    func flushPlain() {
        guard !plainBuffer.isEmpty else { return }
        var seg = AttributedString(plainBuffer)
        seg.foregroundColor = palette.plain
        output.append(seg)
        plainBuffer.removeAll(keepingCapacity: true)
    }

    func appendColored(_ slice: Substring, color: Color) {
        flushPlain()
        var seg = AttributedString(String(slice))
        seg.foregroundColor = color
        output.append(seg)
    }

    var idx = code.startIndex
    let end = code.endIndex

    while idx < end {
        let ch = code[idx]
        let nextIdx = code.index(after: idx)

        if lang.supportsSlashSlashComments, ch == "/", nextIdx < end, code[nextIdx] == "/" {
            let lineEnd = code[idx...].firstIndex(of: "\n") ?? end
            appendColored(code[idx..<lineEnd], color: palette.comment)
            idx = lineEnd
            continue
        }

        if lang.supportsBlockComments, ch == "/", nextIdx < end, code[nextIdx] == "*" {
            var scan = code.index(after: nextIdx)
            while scan < end {
                if code[scan] == "*" {
                    let afterStar = code.index(after: scan)
                    if afterStar < end, code[afterStar] == "/" {
                        scan = code.index(after: afterStar)
                        break
                    }
                }
                scan = code.index(after: scan)
            }
            appendColored(code[idx..<scan], color: palette.comment)
            idx = scan
            continue
        }

        if lang.supportsDashDashComments, ch == "-", nextIdx < end, code[nextIdx] == "-" {
            let lineEnd = code[idx...].firstIndex(of: "\n") ?? end
            appendColored(code[idx..<lineEnd], color: palette.comment)
            idx = lineEnd
            continue
        }

        if ch == "#" {
            if lang == .cFamily {
                var scan = nextIdx
                while scan < end, isIdentContinue(code[scan]) {
                    scan = code.index(after: scan)
                }
                appendColored(code[idx..<scan], color: palette.keyword)
                idx = scan
                continue
            } else if lang.supportsHashComments {
                let lineEnd = code[idx...].firstIndex(of: "\n") ?? end
                appendColored(code[idx..<lineEnd], color: palette.comment)
                idx = lineEnd
                continue
            }
        }

        if (lang == .python || lang == .swift),
           (ch == "\"" || ch == "'"),
           let quoteEnd = scanTripleQuoted(in: code, from: idx, quote: ch)
        {
            appendColored(code[idx..<quoteEnd], color: palette.string)
            idx = quoteEnd
            continue
        }

        if ch == "\"" {
            let strEnd = scanQuoted(in: code, from: idx, quote: "\"", multiline: false)
            if lang == .json, isJSONPropertyKey(in: code, after: strEnd) {
                appendColored(code[idx..<strEnd], color: palette.type)
            } else {
                appendColored(code[idx..<strEnd], color: palette.string)
            }
            idx = strEnd
            continue
        }

        if ch == "'" {
            if lang == .rust {
                if let charLitEnd = scanRustCharLiteral(in: code, from: idx) {
                    appendColored(code[idx..<charLitEnd], color: palette.string)
                    idx = charLitEnd
                    continue
                }
            } else if lang != .generic {
                let strEnd = scanQuoted(in: code, from: idx, quote: "'", multiline: false)
                appendColored(code[idx..<strEnd], color: palette.string)
                idx = strEnd
                continue
            }
        }

        if ch == "`", (lang == .jsTs || lang == .shell) {
            let strEnd = scanQuoted(in: code, from: idx, quote: "`", multiline: true)
            appendColored(code[idx..<strEnd], color: palette.string)
            idx = strEnd
            continue
        }

        if ch == "@", (lang == .swift || lang == .python || lang == .jsTs),
           nextIdx < end, isIdentStart(code[nextIdx])
        {
            var scan = code.index(after: nextIdx)
            while scan < end, isIdentContinue(code[scan]) {
                scan = code.index(after: scan)
            }
            appendColored(code[idx..<scan], color: palette.keyword)
            idx = scan
            continue
        }

        if ch.isASCII, ch.isNumber {
            let prevIsIdent = idx > code.startIndex && isIdentContinue(code[code.index(before: idx)])
            if !prevIsIdent {
                let numEnd = scanNumber(in: code, from: idx)
                appendColored(code[idx..<numEnd], color: palette.number)
                idx = numEnd
                continue
            }
        }

        if isIdentStart(ch) {
            var scan = nextIdx
            while scan < end, isIdentContinue(code[scan]) {
                scan = code.index(after: scan)
            }
            let word = String(code[idx..<scan])
            let lookup = lang == .sql ? word.uppercased() : word

            if keywords.contains(lookup) {
                appendColored(code[idx..<scan], color: palette.keyword)
            } else if builtinTypes.contains(lookup) || isPascalCaseType(word) {
                appendColored(code[idx..<scan], color: palette.type)
            } else {
                plainBuffer.append(contentsOf: word)
            }
            idx = scan
            continue
        }

        plainBuffer.append(ch)
        idx = nextIdx
    }

    flushPlain()
    return output
}

private struct SyntaxColors {
    let plain: Color
    let keyword: Color
    let string: Color
    let comment: Color
    let number: Color
    let type: Color

    @MainActor
    static var current: SyntaxColors {
        if LapisTheme.isLight {
            return SyntaxColors(
                plain: LapisTheme.textPrimary,
                keyword: LapisTheme.color(hex: "#9B4D2B"),
                string: LapisTheme.color(hex: "#2F6F4E"),
                comment: LapisTheme.textTertiary,
                number: LapisTheme.color(hex: "#9C5B12"),
                type: LapisTheme.color(hex: "#30658E")
            )
        }
        return SyntaxColors(
            plain: LapisTheme.textPrimary,
            keyword: LapisTheme.color(hex: "#D98A6C"),
            string: LapisTheme.color(hex: "#98B88C"),
            comment: LapisTheme.textTertiary,
            number: LapisTheme.color(hex: "#DEC078"),
            type: LapisTheme.color(hex: "#8BB2C9")
        )
    }
}

private func isIdentStart(_ ch: Character) -> Bool {
    ch == "_" || (ch.isASCII && ch.isLetter)
}

private func isIdentContinue(_ ch: Character) -> Bool {
    ch == "_" || (ch.isASCII && (ch.isLetter || ch.isNumber))
}

private func isPascalCaseType(_ word: String) -> Bool {
    guard let first = word.first, first.isASCII, first.isUppercase else { return false }
    return word.dropFirst().contains(where: { $0.isASCII && $0.isLowercase })
}

private func scanTripleQuoted(in code: String, from start: String.Index, quote: Character) -> String.Index? {
    let end = code.endIndex
    guard let second = code.index(start, offsetBy: 1, limitedBy: end), second < end, code[second] == quote,
          let third = code.index(start, offsetBy: 2, limitedBy: end), third < end, code[third] == quote
    else {
        return nil
    }
    var scan = code.index(after: third)
    var escaped = false
    while scan < end {
        let ch = code[scan]
        if escaped {
            escaped = false
            scan = code.index(after: scan)
            continue
        }
        if ch == "\\" {
            escaped = true
            scan = code.index(after: scan)
            continue
        }
        if ch == quote,
           let s2 = code.index(scan, offsetBy: 1, limitedBy: end), s2 < end, code[s2] == quote,
           let s3 = code.index(scan, offsetBy: 2, limitedBy: end), s3 < end, code[s3] == quote
        {
            return code.index(after: s3)
        }
        scan = code.index(after: scan)
    }
    return end
}

private func scanQuoted(in code: String, from start: String.Index, quote: Character, multiline: Bool) -> String.Index {
    let end = code.endIndex
    var scan = code.index(after: start)
    var escaped = false
    while scan < end {
        let ch = code[scan]
        if escaped {
            escaped = false
            scan = code.index(after: scan)
            continue
        }
        if ch == "\\" {
            escaped = true
            scan = code.index(after: scan)
            continue
        }
        if !multiline && ch == "\n" {
            return scan
        }
        if ch == quote {
            return code.index(after: scan)
        }
        scan = code.index(after: scan)
    }
    return end
}

private func scanRustCharLiteral(in code: String, from start: String.Index) -> String.Index? {
    let end = code.endIndex
    let afterOpen = code.index(after: start)
    guard afterOpen < end else { return nil }
    if code[afterOpen] == "\\" {
        var scan = code.index(after: afterOpen)
        var steps = 0
        while scan < end, steps < 8, code[scan] != "\n" {
            if code[scan] == "'" {
                return code.index(after: scan)
            }
            scan = code.index(after: scan)
            steps += 1
        }
        return nil
    }
    let afterChar = code.index(after: afterOpen)
    if afterChar < end, code[afterChar] == "'" {
        return code.index(after: afterChar)
    }
    return nil
}

private func isJSONPropertyKey(in code: String, after idx: String.Index) -> Bool {
    var scan = idx
    while scan < code.endIndex {
        let ch = code[scan]
        if ch == " " || ch == "\t" {
            scan = code.index(after: scan)
            continue
        }
        return ch == ":"
    }
    return false
}

private func scanNumber(in code: String, from start: String.Index) -> String.Index {
    let end = code.endIndex
    var scan = start

    if code[scan] == "0", let second = code.index(scan, offsetBy: 1, limitedBy: end), second < end {
        let prefix = code[second]
        if prefix == "x" || prefix == "X" || prefix == "b" || prefix == "B" || prefix == "o" || prefix == "O" {
            scan = code.index(after: second)
            while scan < end {
                let ch = code[scan]
                if ch == "_" || (ch.isASCII && (ch.isHexDigit || ch.isNumber)) {
                    scan = code.index(after: scan)
                } else {
                    break
                }
            }
            while scan < end, isIdentStart(code[scan]) || (code[scan].isASCII && code[scan].isNumber) {
                scan = code.index(after: scan)
            }
            return scan
        }
    }

    var seenDot = false
    while scan < end {
        let ch = code[scan]
        if (ch.isASCII && ch.isNumber) || ch == "_" {
            scan = code.index(after: scan)
        } else if ch == ".", !seenDot {
            let next = code.index(after: scan)
            if next < end, code[next].isASCII && code[next].isNumber {
                seenDot = true
                scan = next
            } else {
                break
            }
        } else {
            break
        }
    }

    if scan < end, code[scan] == "e" || code[scan] == "E" {
        let afterE = code.index(after: scan)
        if afterE < end {
            var expDigits = afterE
            if code[expDigits] == "+" || code[expDigits] == "-" {
                expDigits = code.index(after: expDigits)
            }
            if expDigits < end, code[expDigits].isASCII && code[expDigits].isNumber {
                scan = expDigits
                while scan < end, (code[scan].isASCII && code[scan].isNumber) || code[scan] == "_" {
                    scan = code.index(after: scan)
                }
            }
        }
    }

    while scan < end, isIdentContinue(code[scan]) {
        scan = code.index(after: scan)
    }

    return scan
}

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
        ViewThatFits(in: .horizontal) {
            borderedCard(tableGrid(wrapCells: false))
            borderedCard(tableGrid(wrapCells: true))
            borderedCard(
                ScrollView(.horizontal, showsIndicators: true) {
                    tableGrid(wrapCells: true)
                        .quietScrollbars()
                }
            )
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
