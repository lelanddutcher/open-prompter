//
//  PastedScript.swift
//  OpenPrompter
//
//  Turns text from the clipboard into a script file. Text copied from
//  Google Docs, Word, Notes or a web page carries characters that break
//  the prompter: non-breaking spaces that stop line wrapping, zero-width
//  characters that split words for voice tracking, and Windows line ends.
//  `normalize` removes them. Plain text with one line per paragraph (the
//  usual Google Docs copy) gets a blank line between paragraphs, so each
//  one stays a paragraph in Markdown. `title` picks a name for the file.
//
//  Pure functions: no UI, no file system except `write`. Covered by
//  PastedScriptTests.
//

import Foundation

enum PastedScript {

    // MARK: - Normalize

    /// Clean clipboard text so the prompter renders it as written.
    /// Returns an empty string when nothing readable is left.
    static func normalize(_ raw: String) -> String {
        var text = raw

        // Line ends: CRLF and CR (Word, Windows) become LF. Unicode line
        // and paragraph separators (Pages, some web copies) and the
        // vertical tab Word uses for a manual line break do the same.
        text = text.replacingOccurrences(of: "\r\n", with: "\n")
        text = text.replacingOccurrences(of: "\r", with: "\n")
        text = text.replacingOccurrences(of: "\u{2029}", with: "\n\n")
        text = text.replacingOccurrences(of: "\u{2028}", with: "\n")
        text = text.replacingOccurrences(of: "\u{0B}", with: "\n")
        text = text.replacingOccurrences(of: "\u{0C}", with: "\n")

        // Spaces that do not break: become ordinary spaces so lines wrap.
        for nbsp in ["\u{00A0}", "\u{202F}", "\u{2007}"] {
            text = text.replacingOccurrences(of: nbsp, with: " ")
        }

        // Invisible characters: zero-width space / joiners, word joiner,
        // byte-order mark, soft hyphen. They split words without showing.
        // Filter scalars, not Characters: a joiner fuses with the letter
        // before it into one Character and would survive a Character filter.
        let invisible: Set<Unicode.Scalar> = [
            "\u{200B}", "\u{200C}", "\u{200D}", "\u{2060}", "\u{FEFF}", "\u{00AD}",
        ]
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: text.unicodeScalars.filter { !invisible.contains($0) })
        text = String(scalars)

        // Trim trailing whitespace on each line; a trailing double space
        // is a hard break in Markdown and Docs leaves them everywhere.
        var lines = text.components(separatedBy: "\n").map { line -> String in
            var l = line
            while let last = l.last, last == " " || last == "\t" { l.removeLast() }
            return l
        }

        // Bullets typed as characters (Google Docs and Word copy them that
        // way) become Markdown list items.
        lines = lines.map(convertBulletGlyph)

        // One line per paragraph, with no blank lines anywhere: put a
        // blank line between paragraphs so Markdown does not join them.
        let hasBlankLine = lines.dropFirst().dropLast().contains { $0.trimmingCharacters(in: .whitespaces).isEmpty }
        if !hasBlankLine {
            lines = separateParagraphs(lines)
        }

        text = lines.joined(separator: "\n")

        // Collapse runs of three or more line ends to one blank line.
        while text.contains("\n\n\n") {
            text = text.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }

        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "" : text + "\n"
    }

    private static let bulletGlyphs: Set<Character> = ["•", "●", "◦", "○", "▪", "■", "‣"]

    private static func convertBulletGlyph(_ line: String) -> String {
        let indent = line.prefix { $0 == " " || $0 == "\t" }
        let rest = line.dropFirst(indent.count)
        guard let first = rest.first, bulletGlyphs.contains(first) else { return line }
        let afterGlyph = rest.dropFirst()
        guard let next = afterGlyph.first, next == " " || next == "\t" else { return line }
        return indent + "- " + afterGlyph.drop { $0 == " " || $0 == "\t" }
    }

    /// Insert a blank line between lines, except between lines that belong
    /// together in Markdown: list items, table rows, and code fences.
    /// `Title` + `===` / `---` underline: the underline must stay attached.
    private static func isSetextUnderline(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2 else { return false }
        return t.allSatisfy { $0 == "=" } || t.allSatisfy { $0 == "-" }
    }

    private static func separateParagraphs(_ lines: [String]) -> [String] {
        var out: [String] = []
        var inFence = false
        // YAML front matter (`---` on the first line … closing `---`) stays
        // one block, or its fences would become two thematic breaks.
        var frontMatterEnd = -1
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
           let close = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
            frontMatterEnd = close
        }
        for (index, line) in lines.enumerated() {
            if index > 0 {
                let previous = lines[index - 1]
                let keepTogether = inFence
                    || index <= frontMatterEnd
                    || isSetextUnderline(line)
                    || (isListItem(previous) && isListItem(line))
                    || (isTableRow(previous) && isTableRow(line))
                if !keepTogether { out.append("") }
            }
            out.append(line)
            if isFence(line) { inFence.toggle() }
        }
        return out
    }

    private static func isFence(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return t.hasPrefix("```") || t.hasPrefix("~~~")
    }

    private static func isTableRow(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces).hasPrefix("|")
    }

    private static func isListItem(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("- ") || t.hasPrefix("* ") || t.hasPrefix("+ ") { return true }
        // Ordered: digits then ". " or ") ".
        let digits = t.prefix { $0.isNumber }
        guard !digits.isEmpty else { return false }
        let rest = t.dropFirst(digits.count)
        return rest.hasPrefix(". ") || rest.hasPrefix(") ")
    }

    // MARK: - Title

    static let fallbackTitle = "Pasted script"

    /// The script's title: the first Markdown heading if there is one,
    /// otherwise the first non-empty line, cut to `maxLength` at a word.
    static func title(from text: String, maxLength: Int = 60) -> String {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }

        var inFence = false
        var firstLine: String?
        for line in lines {
            if isFence(line) { inFence.toggle(); continue }
            if inFence || line.isEmpty { continue }
            if let heading = headingText(line) {
                let cleaned = stripInlineMarkup(heading)
                if !cleaned.isEmpty { return truncate(cleaned, to: maxLength) }
                continue
            }
            if firstLine == nil {
                let cleaned = stripInlineMarkup(stripBlockMarker(line))
                if !cleaned.isEmpty { firstLine = cleaned }
            }
        }
        guard let firstLine else { return fallbackTitle }
        return truncate(firstLine, to: maxLength)
    }

    /// `# Title` → `Title`. Nil when the line is not an ATX heading.
    private static func headingText(_ line: String) -> String? {
        let hashes = line.prefix { $0 == "#" }
        guard (1...6).contains(hashes.count) else { return nil }
        let rest = line.dropFirst(hashes.count)
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        var text = rest.trimmingCharacters(in: .whitespaces)
        // Closing hashes: "# Title ##".
        while text.hasSuffix("#") { text.removeLast() }
        return text.trimmingCharacters(in: .whitespaces)
    }

    private static func stripBlockMarker(_ line: String) -> String {
        var t = line
        while t.hasPrefix(">") { t = String(t.dropFirst()).trimmingCharacters(in: .whitespaces) }
        for marker in ["- ", "* ", "+ "] where t.hasPrefix(marker) {
            t = String(t.dropFirst(marker.count))
        }
        return t
    }

    private static func stripInlineMarkup(_ text: String) -> String {
        var t = text
        for mark in ["**", "__", "*", "_", "`", "~~"] {
            t = t.replacingOccurrences(of: mark, with: "")
        }
        return t.trimmingCharacters(in: .whitespaces)
    }

    private static func truncate(_ text: String, to maxLength: Int) -> String {
        guard text.count > maxLength else { return text }
        let cut = text.prefix(maxLength)
        if let space = cut.lastIndex(of: " "), cut.distance(from: cut.startIndex, to: space) > maxLength / 2 {
            return String(cut[..<space]).trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        }
        return String(cut)
    }

    // MARK: - File name

    /// `My Launch: Take 2!` → `my-launch-take-2`. Falls back to
    /// `pasted-script` when nothing usable is left.
    static func slug(for title: String, maxLength: Int = 50) -> String {
        let folded = title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        var slug = ""
        var lastWasHyphen = false
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                slug.unicodeScalars.append(scalar)
                lastWasHyphen = false
            } else if !lastWasHyphen && !slug.isEmpty {
                slug.append("-")
                lastWasHyphen = true
            }
        }
        if slug.count > maxLength { slug = String(slug.prefix(maxLength)) }
        while slug.hasSuffix("-") { slug.removeLast() }
        return slug.isEmpty ? "pasted-script" : slug
    }

    /// A `.md` URL in `folder` named after `title` that does not exist yet:
    /// `name.md`, then `name-2.md`, `name-3.md`, …
    static func availableURL(for title: String, in folder: URL, fileManager: FileManager = .default) -> URL {
        let base = slug(for: title)
        var candidate = folder.appendingPathComponent(base + ".md")
        var n = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base)-\(n).md")
            n += 1
        }
        return candidate
    }

    // MARK: - Write

    enum Failure: LocalizedError {
        case emptyClipboard

        var errorDescription: String? {
            switch self {
            case .emptyClipboard:
                return "The clipboard has no text. Copy your script, then try again."
            }
        }
    }

    /// Normalize `raw`, name it from its title, and write it to `folder`.
    /// Returns the new file's URL.
    @discardableResult
    static func write(_ raw: String, to folder: URL) throws -> URL {
        let text = normalize(raw)
        guard !text.isEmpty else { throw Failure.emptyClipboard }
        let url = availableURL(for: title(from: text), in: folder)
        try Data(text.utf8).write(to: url, options: [.atomic])
        return url
    }
}
