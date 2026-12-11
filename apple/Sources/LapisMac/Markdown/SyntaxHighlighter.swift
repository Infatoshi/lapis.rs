import AppKit
import Foundation
import SwiftUI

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
