import AppKit
import Foundation
import SwiftUI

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
            mathRun.foregroundColor = tintedReadingInk(accentFraction: 0.28)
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
    let codeInk = tintedReadingInk(accentFraction: 0.28)
    let linkInk = tintedReadingInk(accentFraction: 0.76)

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

private let bareURLAutolinkRegex: NSRegularExpression? = try? NSRegularExpression(
    pattern: #"(?:https?|file)://[^\s<>\)\]\}\"']+"#
)

private func autolinkBareURLs(in attributed: inout AttributedString) {
    let plain = String(attributed.characters)
    guard plain.contains("://") else { return }

    guard let regex = bareURLAutolinkRegex else { return }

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
private func tintedReadingInk(accentFraction: CGFloat) -> Color {
    let baseNS = NSColor(LapisTheme.textPrimary).usingColorSpace(.sRGB) ?? NSColor.labelColor
    let accentNS = NSColor(LapisTheme.accent).usingColorSpace(.sRGB) ?? NSColor.controlAccentColor
    if let blended = baseNS.blended(withFraction: accentFraction, of: accentNS) {
        return Color(nsColor: blended)
    }
    return LapisTheme.accent.opacity(0.9)
}

// MARK: - Link Opener

func openLapisURL(_ url: URL) -> OpenURLAction.Result {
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
