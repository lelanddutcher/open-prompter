//
//  ScriptOutline.swift
//  OpenPrompter
//
//  The editor's section outline: every Markdown heading becomes a section
//  that runs to the next heading. Sections can be reordered as whole
//  blocks of source text, and each carries a word count and read time so
//  the writer can plan a take.
//
//  Text before the first heading (the preamble) is not a section and never
//  moves. Headings inside fenced code blocks are ignored.
//

import Foundation

struct ScriptOutline: Equatable {

    struct Section: Equatable, Identifiable {
        /// Index in `sections`; stable for one parse only.
        let id: Int
        let level: Int
        let title: String
        /// UTF-16 range in the source, from the heading line to the start of
        /// the next heading (or the end of the text).
        let range: NSRange
        /// Spoken words in the section, heading excluded.
        let wordCount: Int

        /// UTF-16 offset of the heading, for jumping the cursor there.
        var offset: Int { range.location }

        func readSeconds(wordsPerMinute: Double) -> Int {
            guard wordsPerMinute > 0 else { return 0 }
            return Int((Double(wordCount) / wordsPerMinute * 60).rounded())
        }
    }

    /// Typical spoken pace for a prepared read; used for read-time estimates.
    static let defaultWordsPerMinute: Double = 150

    let source: String
    let preambleRange: NSRange
    let sections: [Section]

    var totalWordCount: Int {
        let preamble = (source as NSString).substring(with: preambleRange)
        return Self.wordCount(of: Self.removingFrontmatter(preamble))
            + sections.reduce(0) { $0 + $1.wordCount }
    }

    /// YAML front matter (`---` … `---` at the very top) is metadata, not
    /// something the reader says.
    static func removingFrontmatter(_ text: String) -> String {
        guard text.hasPrefix("---\n") else { return text }
        let rest = text.dropFirst(4)
        guard let close = rest.range(of: "\n---", options: []) else { return text }
        return String(rest[close.upperBound...])
    }

    init(source: String) {
        self.source = source
        let ns = source as NSString
        var starts: [(location: Int, level: Int, title: String)] = []
        var inFence = false
        source.enumerateSubstrings(
            in: source.startIndex..<source.endIndex,
            options: [.byLines, .substringNotRequired]
        ) { _, lineRange, _, _ in
            let line = String(source[lineRange])
            let nsLocation = NSRange(lineRange, in: source).location
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inFence.toggle()
            } else if !inFence, let heading = Self.heading(in: line) {
                starts.append((nsLocation, heading.level, heading.title))
            }
        }

        let end = ns.length
        preambleRange = NSRange(location: 0, length: starts.first?.location ?? end)
        sections = starts.enumerated().map { i, start in
            let upper = i + 1 < starts.count ? starts[i + 1].location : end
            let range = NSRange(location: start.location, length: upper - start.location)
            let body = ns.substring(with: range)
            let bodyWithoutHeading = body.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
                .dropFirst().joined()
            return Section(
                id: i,
                level: start.level,
                title: start.title,
                range: range,
                wordCount: Self.wordCount(of: bodyWithoutHeading)
            )
        }
    }

    /// The section containing a UTF-16 offset, if any (nil in the preamble).
    func section(containing offset: Int) -> Section? {
        sections.last { $0.range.location <= offset }
    }

    /// Index one past the last subsection of `index`: the sections after it
    /// with a deeper heading level belong to it.
    func subtreeEnd(of index: Int) -> Int {
        var end = index + 1
        while end < sections.count, sections[end].level > sections[index].level { end += 1 }
        return end
    }

    /// The source with sections reordered, in `List.onMove` terms. Each
    /// section moves as one block of text and takes its subsections with
    /// it, so dragging a `##` carries its `###`s. A drop inside another
    /// section's subsections lands after them, keeping the hierarchy
    /// intact. A section that had no blank line after it gets one so
    /// headings never run into the previous paragraph.
    func moving(fromOffsets source: IndexSet, toOffset destination: Int) -> String {
        var expanded = IndexSet()
        for index in source where sections.indices.contains(index) {
            expanded.insert(integersIn: index..<subtreeEnd(of: index))
        }
        guard let movedLevel = source.compactMap({ sections.indices.contains($0) ? sections[$0].level : nil }).min()
        else { return self.source }
        var destination = min(max(destination, 0), sections.count)
        while destination < sections.count,
              sections[destination].level > movedLevel,
              !expanded.contains(destination) {
            destination += 1
        }
        // Dropping a section into its own subsections changes nothing.
        if let first = expanded.first, destination > first, destination <= (expanded.last ?? first),
           expanded.contains(destination) {
            return self.source
        }

        let ns = self.source as NSString
        var chunks = sections.map { ns.substring(with: $0.range) }
        let moved = expanded.sorted().map { chunks[$0] }
        for index in expanded.sorted(by: >) { chunks.remove(at: index) }
        let insertAt = destination - expanded.filter { $0 < destination }.count
        chunks.insert(contentsOf: moved, at: insertAt)

        for i in chunks.indices where i < chunks.count - 1 {
            if !chunks[i].hasSuffix("\n\n") {
                chunks[i] += chunks[i].hasSuffix("\n") ? "\n" : "\n\n"
            }
        }
        return ns.substring(with: preambleRange) + chunks.joined()
    }

    // MARK: - Helpers

    static func heading(in line: String) -> (level: Int, title: String)? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes) else { return nil }
        let rest = line.dropFirst(hashes)
        guard rest.first == " " || rest.first == "\t" else { return nil }
        let title = rest.trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            .trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        return (hashes, title)
    }

    /// Words a reader says aloud: stage directions in brackets or
    /// parentheses, callout markers, and Markdown punctuation don't count.
    static func wordCount(of text: String) -> Int {
        var spoken = text
        // Callouts first: the bracket rule would eat their `[!cue]` marker.
        for pattern in [#"(?m)^>\s*\[![^\]]*\].*$"#, #"\[[^\]\n]*\]"#, #"\([^)\n]*\)"#] {
            spoken = spoken.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        return spoken.split { $0.isWhitespace }
            .filter { $0.contains(where: \.isLetter) || $0.contains(where: \.isNumber) }
            .count
    }

    /// "0:45", "2:05".
    static func formatDuration(seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
