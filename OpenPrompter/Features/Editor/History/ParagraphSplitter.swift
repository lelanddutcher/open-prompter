//
//  ParagraphSplitter.swift
//  OpenPrompter
//
//  Splits Markdown source into paragraphs for the editor's version history.
//  A paragraph is a block of non-blank lines. One or more blank lines
//  (empty or whitespace-only) separate paragraphs.
//
//  The split is lossless: each paragraph keeps the exact separator that
//  follows it, so `ParagraphSplitter.join(split(s)) == s` for every string.
//  The separator starts with the newline that ends the paragraph's last line
//  and includes every blank line after it. The last paragraph's separator is
//  the file's trailing newline run ("" when the file has no final newline).
//
//  If the source starts with blank lines, the first paragraph has empty
//  `text` and holds those lines as its separator. Diffing ignores it.
//
//  Each paragraph records the nearest heading line (`#` to `######`) at or
//  before its first line. Known limit: a `#` line inside a fenced code
//  block also counts as a heading, and a blank line inside a fence splits
//  the fence into two paragraphs. Round-trip stays exact either way.
//

import Foundation
import CryptoKit

struct ScriptParagraph: Hashable, Sendable {
    /// The paragraph's lines, without the trailing newline.
    var text: String
    /// The newline plus blank lines that follow `text` in the source.
    var separator: String
    /// Title of the nearest preceding heading, without the `#` marks.
    /// `nil` before the first heading.
    var section: String?
    /// Position in the array the splitter returned.
    var index: Int

    /// The exact source slice: `text + separator`.
    var raw: String { text + separator }

    /// SHA-256 hex of `text`. Diffing matches paragraphs by this value, so a
    /// change in the blank lines around a paragraph does not count as an edit.
    var hash: String { ScriptHistoryHash.sha256Hex(text) }

    /// True for the leading-blank-lines placeholder.
    var isBlank: Bool { text.isEmpty }
}

enum ScriptHistoryHash {
    static func sha256Hex(_ string: String) -> String {
        SHA256.hash(data: Data(string.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

enum ParagraphSplitter {

    static func split(_ source: String) -> [ScriptParagraph] {
        guard !source.isEmpty else { return [] }

        var result: [ScriptParagraph] = []
        var currentSection: String?

        func emit(_ text: String, _ separator: String) {
            var sectionAtStart = currentSection
            var first = true
            for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                if let title = headingTitle(Substring(line)) {
                    if first { sectionAtStart = title }
                    currentSection = title
                }
                first = false
            }
            result.append(ScriptParagraph(
                text: text,
                separator: separator,
                section: text.isEmpty ? nil : sectionAtStart,
                index: result.count
            ))
        }

        let pieces = source.split(separator: "\n", omittingEmptySubsequences: false)
        var content: String?          // lines of the open paragraph
        var contentNewline = ""       // newline after its last line
        var blanks = ""               // blank lines seen after it

        for (i, piece) in pieces.enumerated() {
            let newline = i < pieces.count - 1 ? "\n" : ""
            if isBlank(piece) {
                blanks += piece + newline
                continue
            }
            if let open = content {
                if blanks.isEmpty {
                    content = open + contentNewline + piece
                } else {
                    emit(open, contentNewline + blanks)
                    content = String(piece)
                }
            } else {
                if !blanks.isEmpty { emit("", blanks) }   // leading blank lines
                content = String(piece)
            }
            contentNewline = newline
            blanks = ""
        }

        if let open = content {
            emit(open, contentNewline + blanks)
        } else if !blanks.isEmpty {
            emit("", blanks)
        }
        return result
    }

    static func join(_ paragraphs: [ScriptParagraph]) -> String {
        paragraphs.map(\.raw).joined()
    }

    /// Words, for snapshot word counts and edit similarity.
    static func words(in text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "'") })
            .map(String.init)
    }

    /// The heading title when `line` is an ATX heading (`# Title`), else nil.
    static func headingTitle(_ line: Substring) -> String? {
        var rest = line.drop(while: { $0 == " " })
        guard line.count - rest.count <= 3 else { return nil }
        let hashes = rest.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(hashes) else { return nil }
        rest = rest.dropFirst(hashes)
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        var title = rest.trimmingCharacters(in: .whitespaces)
        // Optional closing sequence: "## Title ##". It must follow a space,
        // so "## C#" keeps its hash.
        let closing = title.reversed().prefix(while: { $0 == "#" }).count
        if closing == title.count {
            title = ""
        } else if closing > 0 {
            let beforeClosing = title.index(title.endIndex, offsetBy: -closing - 1)
            if title[beforeClosing] == " " || title[beforeClosing] == "\t" {
                title = String(title[...beforeClosing])
            }
        }
        return title.trimmingCharacters(in: .whitespaces)
    }

    private static func isBlank(_ line: Substring) -> Bool {
        line.allSatisfy { $0.isWhitespace }
    }
}
