//
//  ParagraphDiff.swift
//  OpenPrompter
//
//  Compares two versions of a script paragraph by paragraph. Paragraphs
//  match by the hash of their text (see `ScriptParagraph.hash`). The diff
//  is a longest common subsequence (LCS) over those hashes. Between two
//  matched paragraphs, a removed paragraph and an added paragraph count as
//  one edit when at least half of their words are shared.
//
//  Direction: `old` is the earlier version (a snapshot), `new` is the later
//  one (usually the editor's current text). `.unchanged` and `.added` carry
//  the `new` paragraph, `.removed` carries the `old` one, and `.edited`
//  carries both.
//
//  `ParagraphRestore` is the matching text surgery: it rebuilds the `new`
//  text with chosen changes taken back from `old`.
//

import Foundation

enum ParagraphChange: Hashable, Sendable {
    case unchanged(ScriptParagraph)
    case added(ScriptParagraph)
    case removed(ScriptParagraph)
    case edited(old: ScriptParagraph, new: ScriptParagraph)

    /// The section shown for this change: the new side's when it has one.
    var section: String? {
        switch self {
        case .unchanged(let p), .added(let p), .removed(let p): return p.section
        case .edited(_, let new): return new.section
        }
    }

    /// True when `ParagraphRestore` can take this change back from `old`.
    var isRestorable: Bool {
        switch self {
        case .removed, .edited: return true
        case .unchanged, .added: return false
        }
    }

    var isChange: Bool {
        if case .unchanged = self { return false }
        return true
    }
}

struct ParagraphDiffSummary: Hashable, Sendable {
    var edited = 0
    var added = 0
    var removed = 0
    var unchanged = 0

    var hasChanges: Bool { edited + added + removed > 0 }

    /// "3 paragraphs edited, 1 added". "no changes" when nothing changed.
    var description: String {
        var parts: [String] = []
        let noun = { (n: Int) in n == 1 ? "paragraph" : "paragraphs" }
        for (count, verb) in [(edited, "edited"), (added, "added"), (removed, "removed")] where count > 0 {
            parts.append(parts.isEmpty ? "\(count) \(noun(count)) \(verb)" : "\(count) \(verb)")
        }
        return parts.isEmpty ? "no changes" : parts.joined(separator: ", ")
    }
}

/// A run of consecutive changes that share one section heading.
struct ParagraphDiffSection: Identifiable, Hashable, Sendable {
    /// Ordinal of this group in the grouped list.
    let id: Int
    let title: String?
    /// Indices into the full change array, so restores can address them.
    let changeIndices: [Int]
    let changes: [ParagraphChange]

    var hasChanges: Bool { changes.contains(where: \.isChange) }
    var restorableIndices: [Int] {
        zip(changeIndices, changes).filter { $0.1.isRestorable }.map(\.0)
    }
}

enum ParagraphDiff {

    /// Word overlap at or above this pairs a removed and an added paragraph
    /// as one edit.
    static let editSimilarityThreshold = 0.5

    static func diff(old oldText: String, new newText: String) -> [ParagraphChange] {
        diff(old: ParagraphSplitter.split(oldText), new: ParagraphSplitter.split(newText))
    }

    /// Leading blank-line placeholders (`isBlank`) are ignored.
    static func diff(old oldAll: [ScriptParagraph], new newAll: [ScriptParagraph]) -> [ParagraphChange] {
        let old = oldAll.filter { !$0.isBlank }
        let new = newAll.filter { !$0.isBlank }
        let a = old.map(\.hash)
        let b = new.map(\.hash)
        let n = a.count, m = b.count

        // lcs[i][j] = LCS length of a[i...] and b[j...].
        var lcs = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        if n > 0 && m > 0 {
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    lcs[i][j] = a[i] == b[j] ? lcs[i + 1][j + 1] + 1 : max(lcs[i + 1][j], lcs[i][j + 1])
                }
            }
        }

        var result: [ParagraphChange] = []
        var removedRun: [ScriptParagraph] = []
        var addedRun: [ScriptParagraph] = []
        func flush() {
            result += pairEdits(removed: removedRun, added: addedRun)
            removedRun = []
            addedRun = []
        }

        var i = 0, j = 0
        while i < n || j < m {
            if i < n, j < m, a[i] == b[j] {
                flush()
                result.append(.unchanged(new[j]))
                i += 1; j += 1
            } else if j < m, i == n || lcs[i][j + 1] >= lcs[i + 1][j] {
                addedRun.append(new[j]); j += 1
            } else {
                removedRun.append(old[i]); i += 1
            }
        }
        flush()
        return result
    }

    /// Pairs removed and added paragraphs between two matched anchors, in
    /// order. Unpaired ones stay `.removed` / `.added`.
    private static func pairEdits(removed: [ScriptParagraph], added: [ScriptParagraph]) -> [ParagraphChange] {
        var result: [ParagraphChange] = []
        var next = 0
        for old in removed {
            if let k = added[next...].firstIndex(where: {
                similarity(old.text, $0.text) >= editSimilarityThreshold
            }) {
                result += added[next..<k].map { .added($0) }
                result.append(.edited(old: old, new: added[k]))
                next = k + 1
            } else {
                result.append(.removed(old))
            }
        }
        result += added[next...].map { .added($0) }
        return result
    }

    /// Shared words (counting repeats) divided by the longer word count.
    static func similarity(_ lhs: String, _ rhs: String) -> Double {
        let l = ParagraphSplitter.words(in: lhs)
        let r = ParagraphSplitter.words(in: rhs)
        guard !l.isEmpty || !r.isEmpty else { return 1 }
        var counts: [String: Int] = [:]
        for w in l { counts[w, default: 0] += 1 }
        var shared = 0
        for w in r where (counts[w] ?? 0) > 0 {
            counts[w]! -= 1
            shared += 1
        }
        return Double(shared) / Double(max(l.count, r.count))
    }

    static func summary(of changes: [ParagraphChange]) -> ParagraphDiffSummary {
        var s = ParagraphDiffSummary()
        for change in changes {
            switch change {
            case .unchanged: s.unchanged += 1
            case .added: s.added += 1
            case .removed: s.removed += 1
            case .edited: s.edited += 1
            }
        }
        return s
    }

    /// Groups consecutive changes that share a section heading.
    static func sections(of changes: [ParagraphChange]) -> [ParagraphDiffSection] {
        var groups: [ParagraphDiffSection] = []
        var title: String?
        var indices: [Int] = []
        func close() {
            guard !indices.isEmpty else { return }
            groups.append(ParagraphDiffSection(
                id: groups.count, title: title,
                changeIndices: indices, changes: indices.map { changes[$0] }))
            indices = []
        }
        for (index, change) in changes.enumerated() {
            if !indices.isEmpty && change.section != title { close() }
            if indices.isEmpty { title = change.section }
            indices.append(index)
        }
        close()
        return groups
    }
}

enum ParagraphRestore {

    /// Rebuilds the `new` text of `changes` with the changes at `selected`
    /// taken back from `old`:
    /// - `.edited`: the current paragraph gets the old text back. Its blank
    ///   lines stay as they are now.
    /// - `.removed`: the old paragraph goes back in at its diff position,
    ///   after the paragraph that precedes it.
    /// - `.unchanged` / `.added`: kept as they are now.
    ///
    /// `current` must be `ParagraphSplitter.split` of the text the diff's
    /// `new` side came from. With an empty selection, the result is exactly
    /// that text.
    static func apply(selected: Set<Int>, of changes: [ParagraphChange], current: [ScriptParagraph]) -> String {
        // The diff skips a leading blank-line placeholder; keep it.
        var out: [ScriptParagraph] = current.first.map { $0.isBlank ? [$0] : [] } ?? []
        var lastInserted: ScriptParagraph?

        for (index, change) in changes.enumerated() {
            let take = selected.contains(index)
            switch change {
            case .unchanged(let p), .added(let p):
                out.append(p)
            case .edited(let old, let new):
                var p = new
                if take { p.text = old.text }
                out.append(p)
            case .removed(let old):
                guard take else { continue }
                insert(old.text, into: &out)
                lastInserted = old
            }
        }
        // When the current text has no paragraphs, nothing follows the
        // restored ones: end the file the way the old version ended it.
        if let lastInserted, !current.contains(where: { !$0.isBlank }), !out.isEmpty {
            out[out.count - 1].separator = lastInserted.separator
        }
        return ParagraphSplitter.join(out)
    }

    /// Convenience: restore one change.
    static func apply(changeAt index: Int, of changes: [ParagraphChange], currentText: String) -> String {
        apply(selected: [index], of: changes, current: ParagraphSplitter.split(currentText))
    }

    /// Convenience: restore every restorable change in a section.
    static func apply(section: ParagraphDiffSection, of changes: [ParagraphChange], currentText: String) -> String {
        apply(selected: Set(section.restorableIndices), of: changes,
              current: ParagraphSplitter.split(currentText))
    }

    /// Appends `text` as a paragraph. The paragraph before it gets one blank
    /// line after it; the new paragraph takes over what used to follow.
    private static func insert(_ text: String, into out: inout [ScriptParagraph]) {
        guard let last = out.indices.last else {
            out.append(ScriptParagraph(text: text, separator: "\n\n", section: nil, index: 0))
            return
        }
        if out[last].isBlank {
            // Leading blank lines stay in front of the restored paragraph.
            out.append(ScriptParagraph(text: text, separator: "\n\n", section: nil, index: out.count))
            return
        }
        let following = out[last].separator
        out[last].separator = "\n\n"
        out.append(ScriptParagraph(text: text, separator: following, section: nil, index: out.count))
    }
}
