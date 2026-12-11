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
enum MarkdownRenderCache {
    static var blocks: [String: [MarkdownBlock]] = [:]
    static var inline: [String: AttributedString] = [:]
    static var code: [String: AttributedString] = [:]

    static func pruneIfNeeded() {
        if blocks.count > 2048 {
            for key in blocks.keys.prefix(1024) { blocks.removeValue(forKey: key) }
        }
        if inline.count > 8192 {
            for key in inline.keys.prefix(4096) { inline.removeValue(forKey: key) }
        }
        if code.count > 2048 {
            for key in code.keys.prefix(1024) { code.removeValue(forKey: key) }
        }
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
