//
//  ScriptHistoryTests.swift
//  OpenPrompterTests
//
//  Paragraph splitter, SQLite history store, paragraph diff, and restore.
//

import XCTest
@testable import OpenPrompter

final class ScriptHistoryTests: XCTestCase {

    // MARK: - Splitter

    func testSplitterRoundTripsEdgeCases() {
        let cases = [
            "",
            "one line",
            "one line\n",
            "a\n\nb",
            "a\n\nb\n",
            "a\nstill a\n\n\n\nb\n\n",
            "\n\n\nleading blanks\n\nthen more",
            "trailing blanks\n\n\n",
            "\n",
            "\n\n",
            "   \n\t\nwhitespace-only blank lines\n  \nb",
            "# Title\n\nIntro.\n\n## Part\nline one\nline two\n\nend",
            "no newline at end\n\n# Heading",
        ]
        for source in cases {
            let paragraphs = ParagraphSplitter.split(source)
            XCTAssertEqual(ParagraphSplitter.join(paragraphs), source, "round trip of \(source.debugDescription)")
        }
    }

    func testSplitterSplitsOnBlankLinesOnly() {
        let paragraphs = ParagraphSplitter.split("a\nb\n\nc\n\n\nd")
        XCTAssertEqual(paragraphs.map(\.text), ["a\nb", "c", "d"])
        XCTAssertEqual(paragraphs.map(\.separator), ["\n\n", "\n\n\n", ""])
        XCTAssertEqual(paragraphs.map(\.index), [0, 1, 2])
    }

    func testLeadingBlankLinesBecomeAPlaceholder() {
        let paragraphs = ParagraphSplitter.split("\n\nfirst\n")
        XCTAssertEqual(paragraphs.count, 2)
        XCTAssertTrue(paragraphs[0].isBlank)
        XCTAssertEqual(paragraphs[0].separator, "\n\n")
        XCTAssertEqual(paragraphs[1].text, "first")
        XCTAssertEqual(paragraphs[1].separator, "\n")
    }

    func testParagraphsKnowTheirSection() {
        let source = "Preamble.\n\n# Intro\n\nHello.\n\n## Middle ##\nInline body.\n\nMore.\n\n### C#\n\nLast."
        let p = ParagraphSplitter.split(source)
        XCTAssertEqual(p.map(\.section), [nil, "Intro", "Intro", "Middle", "Middle", "C#", "C#"])
    }

    func testHeadingTitleParsing() {
        XCTAssertEqual(ParagraphSplitter.headingTitle("# Hi"), "Hi")
        XCTAssertEqual(ParagraphSplitter.headingTitle("###   Spaced  ###"), "Spaced")
        XCTAssertNil(ParagraphSplitter.headingTitle("#hashtag"))
        XCTAssertNil(ParagraphSplitter.headingTitle("####### seven"))
        XCTAssertNil(ParagraphSplitter.headingTitle("    # indented code"))
    }

    // MARK: - Store

    func testSnapshotRoundTripsTextExactly() throws {
        let store = try ScriptHistoryStore.inMemory()
        let text = "\n# Title\n\nOne.\nTwo.\n\n\nThree"
        let snap = try XCTUnwrap(try store.saveSnapshot(scriptKey: "k", text: text, label: "first"))
        XCTAssertEqual(store.text(of: snap.id), text)
        XCTAssertEqual(snap.label, "first")
        XCTAssertEqual(snap.wordCount, 4)
        XCTAssertEqual(store.paragraphs(of: snap.id).map(\.text), ["", "# Title", "One.\nTwo.", "Three"])
        XCTAssertNil(store.text(of: 9999))
    }

    func testIdenticalSnapshotWritesNothing() throws {
        let store = try ScriptHistoryStore.inMemory()
        XCTAssertNotNil(try store.saveSnapshot(scriptKey: "k", text: "a\n\nb", label: nil))
        let rows = store.paragraphRowCount()
        XCTAssertNil(try store.saveSnapshot(scriptKey: "k", text: "a\n\nb", label: "again"))
        XCTAssertEqual(store.snapshots(scriptKey: "k").count, 1)
        XCTAssertEqual(store.paragraphRowCount(), rows)
        // Same text under another key is a separate history.
        XCTAssertNotNil(try store.saveSnapshot(scriptKey: "other", text: "a\n\nb", label: nil))
    }

    func testEditedSnapshotReusesUnchangedParagraphRows() throws {
        let store = try ScriptHistoryStore.inMemory()
        try store.saveSnapshot(scriptKey: "k", text: "alpha\n\nbeta\n\ngamma\n", label: nil)
        XCTAssertEqual(store.paragraphRowCount(), 3)
        try store.saveSnapshot(scriptKey: "k", text: "alpha\n\nBETA changed\n\ngamma\n", label: nil)
        XCTAssertEqual(store.paragraphRowCount(), 4, "only the edited paragraph adds a row")
        // Blank-line changes alone add no paragraph row.
        try store.saveSnapshot(scriptKey: "k", text: "alpha\n\n\n\nBETA changed\n\ngamma\n", label: nil)
        XCTAssertEqual(store.paragraphRowCount(), 4)
        XCTAssertEqual(store.snapshots(scriptKey: "k").count, 3)
    }

    func testSnapshotsAreNewestFirst() throws {
        let store = try ScriptHistoryStore.inMemory()
        let t0 = Date(timeIntervalSince1970: 1_000)
        try store.saveSnapshot(scriptKey: "k", text: "v1", label: "one", date: t0)
        try store.saveSnapshot(scriptKey: "k", text: "v2", label: "two", date: t0.addingTimeInterval(60))
        try store.saveSnapshot(scriptKey: "k", text: "v3", label: nil, date: t0.addingTimeInterval(120))
        let snaps = store.snapshots(scriptKey: "k")
        XCTAssertEqual(snaps.map(\.label), [nil, "two", "one"])
        XCTAssertEqual(snaps.last?.created, t0)
        XCTAssertEqual(snaps.map { store.text(of: $0.id) }, ["v3", "v2", "v1"])
    }

    func testPruneKeepsNewestAndDropsOrphanParagraphs() throws {
        let store = try ScriptHistoryStore.inMemory()
        try store.saveSnapshot(scriptKey: "k", text: "shared\n\nold one", label: nil)
        try store.saveSnapshot(scriptKey: "k", text: "shared\n\nold two", label: nil)
        try store.saveSnapshot(scriptKey: "k", text: "shared\n\nnew", label: nil)
        try store.saveSnapshot(scriptKey: "other", text: "old one", label: nil)
        XCTAssertEqual(store.paragraphRowCount(), 4)

        try store.prune(scriptKey: "k", keep: 1)
        XCTAssertEqual(store.snapshots(scriptKey: "k").map { store.text(of: $0.id) }, ["shared\n\nnew"])
        XCTAssertEqual(store.snapshots(scriptKey: "other").count, 1, "other scripts are untouched")
        // "old two" is gone; "old one" survives because "other" still uses it.
        XCTAssertEqual(store.paragraphRowCount(), 3)
        XCTAssertEqual(store.text(of: store.snapshots(scriptKey: "other")[0].id), "old one")
    }

    func testStorePersistsAcrossReopen() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScriptHistoryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("history.sqlite")
        do {
            let store = try ScriptHistoryStore(url: url)
            try store.saveSnapshot(scriptKey: "k", text: "persist me\n", label: "disk")
        }
        let reopened = try ScriptHistoryStore(url: url)
        let snaps = reopened.snapshots(scriptKey: "k")
        XCTAssertEqual(snaps.count, 1)
        XCTAssertEqual(reopened.text(of: snaps[0].id), "persist me\n")
        XCTAssertEqual(ScriptHistoryStore.key(for: URL(fileURLWithPath: "/a/b/../c.md")), "/a/c.md")
    }

    // MARK: - Diff

    func testDiffClassifiesChanges() {
        let old = "# Intro\n\nKeep this.\n\nThe quick brown fox jumps over the dog.\n\nDelete me entirely please."
        let new = "# Intro\n\nKeep this.\n\nThe quick brown fox leaps over the lazy dog.\n\nA brand new closing line."
        let changes = ParagraphDiff.diff(old: old, new: new)
        XCTAssertEqual(changes.count, 5)
        guard case .unchanged(let h) = changes[0], h.text == "# Intro" else { return XCTFail("\(changes[0])") }
        guard case .unchanged = changes[1] else { return XCTFail("\(changes[1])") }
        guard case .edited(let o, let n) = changes[2] else { return XCTFail("\(changes[2])") }
        XCTAssertTrue(o.text.contains("jumps"))
        XCTAssertTrue(n.text.contains("leaps"))
        guard case .removed(let r) = changes[3], r.text.hasPrefix("Delete") else { return XCTFail("\(changes[3])") }
        guard case .added(let a) = changes[4], a.text.hasPrefix("A brand") else { return XCTFail("\(changes[4])") }

        let summary = ParagraphDiff.summary(of: changes)
        XCTAssertEqual(summary, ParagraphDiffSummary(edited: 1, added: 1, removed: 1, unchanged: 2))
        XCTAssertEqual(summary.description, "1 paragraph edited, 1 added, 1 removed")
        XCTAssertEqual(ParagraphDiffSummary(edited: 3, added: 1).description, "3 paragraphs edited, 1 added")
        XCTAssertEqual(ParagraphDiffSummary().description, "no changes")
    }

    func testDiffDetectsMovedParagraphAsRemoveAndAdd() {
        let changes = ParagraphDiff.diff(old: "one\n\ntwo\n\nthree", new: "two\n\nthree\n\none")
        let summary = ParagraphDiff.summary(of: changes)
        XCTAssertEqual(summary.unchanged, 2)
        // A moved paragraph shows as removed from its old place and added
        // at its new one.
        XCTAssertEqual(summary.removed, 1)
        XCTAssertEqual(summary.added, 1)
    }

    func testDiffIgnoresBlankLineOnlyChanges() {
        let changes = ParagraphDiff.diff(old: "a\n\nb\n", new: "\n\na\n\n\n\nb")
        XCTAssertFalse(ParagraphDiff.summary(of: changes).hasChanges)
    }

    func testSectionsGroupConsecutiveChanges() {
        let new = "Intro text.\n\n# One\n\nA.\n\nB.\n\n# Two\n\nC."
        let changes = ParagraphDiff.diff(old: "", new: new)
        let sections = ParagraphDiff.sections(of: changes)
        XCTAssertEqual(sections.map(\.title), [nil, "One", "Two"])
        XCTAssertEqual(sections.map(\.changeIndices), [[0], [1, 2, 3], [4, 5]])
        XCTAssertTrue(sections.allSatisfy(\.hasChanges))
    }

    // MARK: - Restore

    func testRestoreSingleEditedParagraph() throws {
        let old = "# A\n\nThe cat sat on the mat today.\n\nTail.\n"
        let current = "# A\n\nThe cat sat on the red mat today.\n\n\nTail.\n"
        let changes = ParagraphDiff.diff(old: old, new: current)
        let index = try XCTUnwrap(changes.firstIndex { if case .edited = $0 { return true }; return false })
        let restored = ParagraphRestore.apply(changeAt: index, of: changes, currentText: current)
        // Old words back, current blank lines kept.
        XCTAssertEqual(restored, "# A\n\nThe cat sat on the mat today.\n\n\nTail.\n")
    }

    func testRestoreRemovedParagraphAfterPrecedingNeighbor() throws {
        let old = "one\n\ntwo\n\nthree\n"
        let current = "one\n\nthree\n"
        let changes = ParagraphDiff.diff(old: old, new: current)
        let index = try XCTUnwrap(changes.firstIndex { if case .removed = $0 { return true }; return false })
        XCTAssertEqual(ParagraphRestore.apply(changeAt: index, of: changes, currentText: current), old)
    }

    func testRestoreRemovedParagraphAtEndAndStart() {
        // At the end of a file with no final newline.
        let atEnd = ParagraphDiff.diff(old: "one\n\ntwo", new: "one")
        XCTAssertEqual(ParagraphRestore.apply(changeAt: 1, of: atEnd, currentText: "one"), "one\n\ntwo")
        // At the start, ahead of everything, keeping leading blank lines.
        let atStart = ParagraphDiff.diff(old: "zero\n\none\n", new: "\none\n")
        XCTAssertEqual(ParagraphRestore.apply(changeAt: 0, of: atStart, currentText: "\none\n"), "\nzero\n\none\n")
        // Into an empty document.
        let intoEmpty = ParagraphDiff.diff(old: "only\n", new: "")
        XCTAssertEqual(ParagraphRestore.apply(changeAt: 0, of: intoEmpty, currentText: ""), "only\n")
    }

    func testEmptySelectionReproducesCurrentText() {
        let current = "\n\n# H\n\nx y z\n\n\nw"
        let changes = ParagraphDiff.diff(old: "# H\n\nsomething else\n", new: current)
        XCTAssertEqual(
            ParagraphRestore.apply(selected: [], of: changes, current: ParagraphSplitter.split(current)),
            current)
    }

    func testRestoreWholeSection() throws {
        let old = "# One\n\nalpha beta gamma delta\n\nkept\n\n# Two\n\nleave two alone\n"
        let current = "# One\n\nalpha beta gamma epsilon\n\n# Two\n\nleave two alone now changed\n"
        let changes = ParagraphDiff.diff(old: old, new: current)
        let sectionOne = try XCTUnwrap(ParagraphDiff.sections(of: changes).first { $0.title == "One" })
        XCTAssertEqual(sectionOne.restorableIndices.count, 2)
        let restored = ParagraphRestore.apply(section: sectionOne, of: changes, currentText: current)
        XCTAssertEqual(restored, "# One\n\nalpha beta gamma delta\n\nkept\n\n# Two\n\nleave two alone now changed\n")
    }
}
