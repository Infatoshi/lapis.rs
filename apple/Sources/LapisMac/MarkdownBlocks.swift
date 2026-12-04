import AppKit
import Foundation
import SwiftUI

// MARK: - GFM Block Model & Parser

enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case codeBlock(language: String, code: String)
    case table(headers: [String], rows: [[String]])
    case blockquote(text: String)
    case bulletList(items: [String])
    case paragraph(text: String)
}

/// Zero-dependency GitHub Flavored Markdown block parser.
/// Handles headings, fenced code blocks (including unclosed streaming blocks),
/// pipe tables, blockquotes, ordered/unordered lists, and paragraphs.
func parseMarkdownBlocks(_ text: String) -> [MarkdownBlock] {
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

        // 2. ATX Heading (# ... ######)
        if let heading = parseHeading(trimmed) {
            blocks.append(.heading(level: heading.level, text: heading.text))
            i += 1
            continue
        }

        // 3. GFM Pipe Table (header + | --- | separator)
        if i + 1 < count,
           line.contains("|"),
           isTableSeparatorRow(lines[i + 1])
        {
            let headers = splitTableRow(line)
            if !headers.isEmpty {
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
                blocks.append(.table(headers: headers, rows: rows))
                continue
            }
        }

        // 4. Blockquote (> ...)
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

        // 5. Bullet / Ordered List (- , * , + , 1. )
        if let firstItem = parseListItem(line) {
            var items: [String] = [firstItem]
            i += 1
            while i < count {
                let nextLine = lines[i]
                let nextTrimmed = nextLine.trimmingCharacters(in: .whitespaces)
                if nextTrimmed.isEmpty {
                    // Keep loose lists together when the next non-empty line is another list item.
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
                    if let last = items.indices.last {
                        items[last] += " " + nextTrimmed
                    }
                    i += 1
                    continue
                }
                break
            }
            blocks.append(.bulletList(items: items))
            continue
        }

        // 6. Paragraph
        var paraLines: [String] = [line]
        i += 1
        while i < count {
            let nextLine = lines[i]
            let nextTrimmed = nextLine.trimmingCharacters(in: .whitespaces)
            if nextTrimmed.isEmpty
                || parseFenceOpen(nextTrimmed) != nil
                || parseHeading(nextTrimmed) != nil
                || nextTrimmed.hasPrefix(">")
                || parseListItem(nextLine) != nil
            {
                break
            }
            if i + 1 < count, nextLine.contains("|"), isTableSeparatorRow(lines[i + 1]) {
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

private func parseListItem(_ line: String) -> String? {
    var idx = line.startIndex
    var leadingSpaces = 0
    while idx < line.endIndex, line[idx] == " " || line[idx] == "\t" {
        leadingSpaces += (line[idx] == "\t") ? 2 : 1
        idx = line.index(after: idx)
    }
    guard idx < line.endIndex else { return nil }

    let sub = line[idx...]
    let indentPrefix = leadingSpaces >= 2 ? "  " : ""

    // Unordered: - , * , +
    if let first = sub.first, first == "-" || first == "*" || first == "+" {
        let afterMarker = sub.index(after: sub.startIndex)
        if afterMarker < sub.endIndex, sub[afterMarker] == " " || sub[afterMarker] == "\t" {
            let content = sub[afterMarker...].trimmingCharacters(in: .whitespaces)
            return indentPrefix + content
        }
    }

    // Ordered: 1. , 2)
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
                let content = sub[afterDelim...].trimmingCharacters(in: .whitespaces)
                return indentPrefix + content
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

private func isTableSeparatorRow(_ line: String) -> Bool {
    guard line.contains("|") else { return false }
    let cells = splitTableRow(line)
    guard !cells.isEmpty else { return false }

    for cell in cells {
        let s = cell.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return false }
        var dashCount = 0
        for (idx, ch) in s.enumerated() {
            if ch == "-" {
                dashCount += 1
            } else if ch == ":" && (idx == 0 || idx == s.count - 1) {
                continue
            } else {
                return false
            }
        }
        if dashCount == 0 {
            return false
        }
    }
    return true
}

// MARK: - Inline Markdown & Link Handling

/// Renders inline Markdown (bold, italic, inline code, links) into a styled AttributedString.
func renderInlineMarkdown(_ text: String) -> AttributedString {
    let options = AttributedString.MarkdownParsingOptions(
        interpretedSyntax: .inlineOnlyPreservingWhitespace
    )
    var attributed: AttributedString
    if let parsed = try? AttributedString(markdown: text, options: options) {
        attributed = parsed
    } else {
        attributed = AttributedString(text)
    }

    for run in attributed.runs {
        let range = run.range

        if let intent = run.inlinePresentationIntent, intent.contains(.code) {
            attributed[range].font = .system(size: 12.5, design: .monospaced)
            attributed[range].foregroundColor = MarkdownPalette.inlineCodeText
            attributed[range].backgroundColor = MarkdownPalette.inlineCodeBg
        }

        if let url = run.link {
            let isFileLink = url.scheme?.lowercased() == "file"
            let linkColor = isFileLink ? MarkdownPalette.fileLinkMint : MarkdownPalette.linkTeal
            attributed[range].foregroundColor = linkColor
            attributed[range].underlineStyle = Text.LineStyle(
                pattern: .solid,
                color: linkColor.opacity(0.6)
            )
        }
    }

    return attributed
}

private func openLapisURL(_ url: URL) -> OpenURLAction.Result {
    let scheme = url.scheme?.lowercased() ?? ""
    if scheme == "file" {
        let cleanURL = URL(fileURLWithPath: url.path)
        if let vscodeURL = resolveVSCodeApplicationURL() {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.open([cleanURL], withApplicationAt: vscodeURL, configuration: config)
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

private func resolveVSCodeApplicationURL() -> URL? {
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.VSCode") {
        return url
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

/// Fast single-pass syntax highlighter for Swift, Rust, C/C++, Python, JS/TS, Shell, SQL, and JSON.
func highlightCode(_ code: String, language: String) -> AttributedString {
    guard !code.isEmpty else { return AttributedString("") }

    let lang = HighlightLanguage(language)
    let keywords = lang.keywords
    let builtinTypes = lang.builtinTypes

    var output = AttributedString()
    var plainBuffer = ""

    func flushPlain() {
        guard !plainBuffer.isEmpty else { return }
        var seg = AttributedString(plainBuffer)
        seg.foregroundColor = MarkdownPalette.codePlain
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

        // Line comments: //
        if lang.supportsSlashSlashComments, ch == "/", nextIdx < end, code[nextIdx] == "/" {
            let lineEnd = code[idx...].firstIndex(of: "\n") ?? end
            appendColored(code[idx..<lineEnd], color: MarkdownPalette.synComment)
            idx = lineEnd
            continue
        }

        // Block comments: /* ... */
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
            appendColored(code[idx..<scan], color: MarkdownPalette.synComment)
            idx = scan
            continue
        }

        // Line comments: -- (SQL)
        if lang.supportsDashDashComments, ch == "-", nextIdx < end, code[nextIdx] == "-" {
            let lineEnd = code[idx...].firstIndex(of: "\n") ?? end
            appendColored(code[idx..<lineEnd], color: MarkdownPalette.synComment)
            idx = lineEnd
            continue
        }

        // Line comments: # (Python, Shell, Generic) or C preprocessor (#include, #define)
        if ch == "#" {
            if lang == .cFamily {
                var scan = nextIdx
                while scan < end, isIdentContinue(code[scan]) {
                    scan = code.index(after: scan)
                }
                appendColored(code[idx..<scan], color: MarkdownPalette.synKeyword)
                idx = scan
                continue
            } else if lang.supportsHashComments {
                let lineEnd = code[idx...].firstIndex(of: "\n") ?? end
                appendColored(code[idx..<lineEnd], color: MarkdownPalette.synComment)
                idx = lineEnd
                continue
            }
        }

        // Triple-quoted strings: """...""" or '''...''' (Swift, Python)
        if (lang == .python || lang == .swift),
           (ch == "\"" || ch == "'"),
           let quoteEnd = scanTripleQuoted(in: code, from: idx, quote: ch)
        {
            appendColored(code[idx..<quoteEnd], color: MarkdownPalette.synString)
            idx = quoteEnd
            continue
        }

        // Double-quoted strings
        if ch == "\"" {
            let strEnd = scanQuoted(in: code, from: idx, quote: "\"", multiline: false)
            if lang == .json, isJSONPropertyKey(in: code, after: strEnd) {
                appendColored(code[idx..<strEnd], color: MarkdownPalette.synType)
            } else {
                appendColored(code[idx..<strEnd], color: MarkdownPalette.synString)
            }
            idx = strEnd
            continue
        }

        // Single-quoted strings (handle Rust lifetimes cleanly so 'static isn't treated as a string)
        if ch == "'" {
            if lang == .rust {
                if let charLitEnd = scanRustCharLiteral(in: code, from: idx) {
                    appendColored(code[idx..<charLitEnd], color: MarkdownPalette.synString)
                    idx = charLitEnd
                    continue
                }
            } else if lang != .generic {
                let strEnd = scanQuoted(in: code, from: idx, quote: "'", multiline: false)
                appendColored(code[idx..<strEnd], color: MarkdownPalette.synString)
                idx = strEnd
                continue
            }
        }

        // Backtick template/command strings (JS/TS, Shell)
        if ch == "`", (lang == .jsTs || lang == .shell) {
            let strEnd = scanQuoted(in: code, from: idx, quote: "`", multiline: true)
            appendColored(code[idx..<strEnd], color: MarkdownPalette.synString)
            idx = strEnd
            continue
        }

        // Swift @attributes / Python @decorators
        if ch == "@", (lang == .swift || lang == .python || lang == .jsTs),
           nextIdx < end, isIdentStart(code[nextIdx])
        {
            var scan = code.index(after: nextIdx)
            while scan < end, isIdentContinue(code[scan]) {
                scan = code.index(after: scan)
            }
            appendColored(code[idx..<scan], color: MarkdownPalette.synKeyword)
            idx = scan
            continue
        }

        // Numbers (not immediately preceded by an identifier character)
        if ch.isASCII, ch.isNumber {
            let prevIsIdent = idx > code.startIndex && isIdentContinue(code[code.index(before: idx)])
            if !prevIsIdent {
                let numEnd = scanNumber(in: code, from: idx)
                appendColored(code[idx..<numEnd], color: MarkdownPalette.synNumber)
                idx = numEnd
                continue
            }
        }

        // Identifiers (keywords, builtin types, PascalCase types)
        if isIdentStart(ch) {
            var scan = nextIdx
            while scan < end, isIdentContinue(code[scan]) {
                scan = code.index(after: scan)
            }
            let word = String(code[idx..<scan])
            let lookup = lang == .sql ? word.uppercased() : word

            if keywords.contains(lookup) {
                appendColored(code[idx..<scan], color: MarkdownPalette.synKeyword)
            } else if builtinTypes.contains(lookup) || isPascalCaseType(word) {
                appendColored(code[idx..<scan], color: MarkdownPalette.synType)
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

    // Scientific notation exponent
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

    // Numeric type suffix (e.g. u64, f32, ull)
    while scan < end, isIdentContinue(code[scan]) {
        scan = code.index(after: scan)
    }

    return scan
}

// MARK: - SwiftUI Views

struct MarkdownContentView: View {
    let text: String

    var body: some View {
        let blocks = parseMarkdownBlocks(text)
        VStack(alignment: .leading, spacing: 10) {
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

        case .table(let headers, let rows):
            MarkdownTableCard(headers: headers, rows: rows)

        case .blockquote(let quoteText):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(MarkdownPalette.linkTeal.opacity(0.75))
                    .frame(width: 3)
                Text(renderInlineMarkdown(quoteText))
                    .font(.system(size: 13.5))
                    .italic()
                    .foregroundStyle(LapisTheme.textSecondary)
                    .lineSpacing(3.5)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(MarkdownPalette.cardBg)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(MarkdownPalette.cardBorder, lineWidth: 1)
            )

        case .bulletList(let items):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    let isIndented = item.hasPrefix("  ")
                    let display = isIndented ? String(item.dropFirst(2)) : item
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(isIndented ? "◦" : "•")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(MarkdownPalette.linkTeal.opacity(isIndented ? 0.65 : 0.9))
                        Text(renderInlineMarkdown(display))
                            .font(.system(size: 13.5))
                            .foregroundStyle(LapisTheme.textPrimary)
                            .lineSpacing(3.5)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.leading, isIndented ? 18 : 2)
                }
            }

        case .paragraph(let paraText):
            if isTLDRParagraph(paraText) {
                tldrParagraphView(paraText)
            } else {
                Text(renderInlineMarkdown(paraText))
                    .font(.system(size: 13.5))
                    .foregroundStyle(LapisTheme.textPrimary)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func isTLDRParagraph(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("TLDR:") || trimmed.hasPrefix("**TLDR:**")
    }

    @ViewBuilder
    private func tldrParagraphView(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 1)
                .fill(MarkdownPalette.tldrAmber)
                .frame(width: 2)

            Text(renderTLDRMarkdown(text))
                .font(.system(size: 13.5))
                .foregroundStyle(LapisTheme.textPrimary)
                .lineSpacing(4)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(MarkdownPalette.tldrAmber.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(MarkdownPalette.tldrAmber.opacity(0.18), lineWidth: 1)
        )
    }

    private func renderTLDRMarkdown(_ text: String) -> AttributedString {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let body: String
        if trimmed.hasPrefix("**TLDR:**") {
            body = String(trimmed.dropFirst("**TLDR:**".count)).trimmingCharacters(in: .whitespaces)
        } else if trimmed.hasPrefix("TLDR:") {
            body = String(trimmed.dropFirst("TLDR:".count)).trimmingCharacters(in: .whitespaces)
        } else {
            return renderInlineMarkdown(text)
        }

        var prefix = AttributedString("TLDR:")
        prefix.font = .system(size: 13.5, weight: .bold)
        prefix.foregroundColor = MarkdownPalette.tldrAmber

        guard !body.isEmpty else { return prefix }
        var result = prefix
        result.append(AttributedString(" "))
        result.append(renderInlineMarkdown(body))
        return result
    }

    @ViewBuilder
    private func headingView(level: Int, text: String) -> some View {
        let size: CGFloat = switch level {
        case 1: 19
        case 2: 16
        case 3: 14.5
        default: 13.5
        }
        let weight: Font.Weight = level == 1 ? .bold : .semibold

        VStack(alignment: .leading, spacing: 6) {
            Text(renderInlineMarkdown(text))
                .font(.system(size: size, weight: weight))
                .foregroundStyle(LapisTheme.textPrimary)
                .textSelection(.enabled)
            if level == 1 {
                Rectangle()
                    .fill(MarkdownPalette.cardBorder)
                    .frame(height: 1)
            }
        }
        .padding(.top, level <= 2 ? 4 : 2)
    }
}

struct CodeBlockCard: View {
    let language: String
    let code: String

    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header bar
            HStack(spacing: 8) {
                Text(language.isEmpty ? "CODE" : language.uppercased())
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .tracking(0.6)
                    .foregroundStyle(LapisTheme.textSecondary)

                Spacer()

                Button {
                    copyCode()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10.5, weight: .medium))
                        Text(copied ? "Copied" : "Copy")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(copied ? MarkdownPalette.synString : LapisTheme.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(copied ? MarkdownPalette.synString.opacity(0.12) : Color.white.opacity(0.04))
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(MarkdownPalette.headerBg)

            Rectangle()
                .fill(MarkdownPalette.cardBorder)
                .frame(height: 1)

            // Syntax-highlighted scrollable code body
            ScrollView(.horizontal, showsIndicators: true) {
                Text(highlightCode(code, language: language))
                    .font(.system(size: 12.5, design: .monospaced))
                    .lineSpacing(3.5)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(MarkdownPalette.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(MarkdownPalette.cardBorder, lineWidth: 1)
        )
    }

    private func copyCode() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code, forType: .string)

        resetTask?.cancel()
        withAnimation(.easeOut(duration: 0.16)) {
            copied = true
        }
        resetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                copied = false
            }
        }
    }
}

struct MarkdownTableCard: View {
    let headers: [String]
    let rows: [[String]]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                // Header row
                GridRow {
                    ForEach(Array(headers.enumerated()), id: \.offset) { colIndex, header in
                        Text(renderInlineMarkdown(header))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(LapisTheme.textPrimary)
                            .monospacedDigit()
                            .textSelection(.enabled)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                            .background(MarkdownPalette.headerBg)
                            .overlay(alignment: .trailing) {
                                if colIndex < headers.count - 1 {
                                    Rectangle()
                                        .fill(MarkdownPalette.cardBorder.opacity(0.65))
                                        .frame(width: 1)
                                }
                            }
                    }
                }

                Rectangle()
                    .fill(MarkdownPalette.cardBorder)
                    .frame(height: 1)
                    .gridCellUnsizedAxes(.horizontal)

                // Body rows
                ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                    GridRow {
                        ForEach(Array(headers.indices), id: \.self) { colIndex in
                            let cell = colIndex < row.count ? row[colIndex] : ""
                            Text(renderInlineMarkdown(cell))
                                .font(.system(size: 12.5))
                                .foregroundStyle(LapisTheme.textSecondary)
                                .monospacedDigit()
                                .textSelection(.enabled)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                .background(rowIndex.isMultiple(of: 2) ? Color.clear : Color.white.opacity(0.018))
                                .overlay(alignment: .trailing) {
                                    if colIndex < headers.count - 1 {
                                        Rectangle()
                                            .fill(MarkdownPalette.cardBorder.opacity(0.45))
                                            .frame(width: 1)
                                    }
                                }
                        }
                    }

                    if rowIndex < rows.count - 1 {
                        Rectangle()
                            .fill(MarkdownPalette.cardBorder.opacity(0.7))
                            .frame(height: 1)
                            .gridCellUnsizedAxes(.horizontal)
                    }
                }
            }
        }
        .background(MarkdownPalette.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(MarkdownPalette.cardBorder, lineWidth: 1)
        )
    }
}

// MARK: - Palette Constants

private enum MarkdownPalette {
    static let cardBg = Color(red: 0x11 / 255.0, green: 0x16 / 255.0, blue: 0x20 / 255.0)       // #111620
    static let headerBg = Color(red: 0x16 / 255.0, green: 0x1D / 255.0, blue: 0x2B / 255.0)     // #161D2B
    static let cardBorder = Color(red: 0x23 / 255.0, green: 0x2D / 255.0, blue: 0x3F / 255.0)   // #232D3F
    static let inlineCodeBg = Color(red: 0x16 / 255.0, green: 0x1E / 255.0, blue: 0x2E / 255.0)   // #161E2E
    static let inlineCodeText = Color(red: 0x93 / 255.0, green: 0xC5 / 255.0, blue: 0xFD / 255.0) // #93C5FD
    static let linkTeal = Color(red: 0x38 / 255.0, green: 0xBD / 255.0, blue: 0xF8 / 255.0)       // #38BDF8
    static let fileLinkMint = Color(red: 0x6E / 255.0, green: 0xE7 / 255.0, blue: 0xB7 / 255.0)   // #6EE7B7
    static let tldrAmber = Color(red: 0xE5 / 255.0, green: 0x9B / 255.0, blue: 0x4B / 255.0)      // #E59B4B
    static let codePlain = Color(red: 0xE2 / 255.0, green: 0xE8 / 255.0, blue: 0xF0 / 255.0)

    static let synKeyword = Color(red: 0xC0 / 255.0, green: 0x84 / 255.0, blue: 0xFC / 255.0)   // #C084FC
    static let synString = Color(red: 0x6E / 255.0, green: 0xE7 / 255.0, blue: 0xB7 / 255.0)    // #6EE7B7
    static let synComment = Color(red: 0x64 / 255.0, green: 0x74 / 255.0, blue: 0x8B / 255.0)   // #64748B
    static let synNumber = Color(red: 0xFB / 255.0, green: 0xBF / 255.0, blue: 0x24 / 255.0)    // #FBBF24
    static let synType = Color(red: 0x38 / 255.0, green: 0xBD / 255.0, blue: 0xF8 / 255.0)      // #38BDF8
}
