//
//  PastedScriptTests.swift
//  OpenPrompterTests
//
//  Clipboard text → script file: normalisation of Google Docs / Word
//  artefacts, paragraph separation for plain text, title extraction and
//  file naming.
//

import XCTest
@testable import OpenPrompter

final class PastedScriptTests: XCTestCase {

    // MARK: - Normalize

    func testCRLFAndCRBecomeLF() {
        let out = PastedScript.normalize("One\r\n\r\nTwo\rThree")
        XCTAssertFalse(out.contains("\r"))
        XCTAssertEqual(out, "One\n\nTwo\nThree\n")
    }

    func testNonBreakingSpacesBecomeSpaces() {
        let out = PastedScript.normalize("Hello\u{00A0}world\u{202F}and\u{2007}more")
        XCTAssertEqual(out, "Hello world and more\n")
    }

    func testZeroWidthAndSoftHyphenRemoved() {
        let out = PastedScript.normalize("\u{FEFF}tele\u{200B}prom\u{00AD}pter\u{200C}\u{200D}\u{2060}")
        XCTAssertEqual(out, "teleprompter\n")
    }

    func testSmartQuotesKept() {
        let out = PastedScript.normalize("\u{201C}Hi,\u{201D} she said \u{2014} it\u{2019}s fine.")
        XCTAssertEqual(out, "\u{201C}Hi,\u{201D} she said \u{2014} it\u{2019}s fine.\n")
    }

    func testPlainLinesBecomeParagraphs() {
        // Google Docs copies one paragraph per line, with no blank lines.
        let out = PastedScript.normalize("First paragraph.\nSecond paragraph.\nThird.")
        XCTAssertEqual(out, "First paragraph.\n\nSecond paragraph.\n\nThird.\n")
    }

    func testExistingBlankLinesKeepSoftWraps() {
        // Already Markdown-shaped: blank lines separate paragraphs, so a
        // single line end is a soft wrap and stays.
        let input = "# Title\n\nLine one\nstill paragraph one.\n\nParagraph two."
        XCTAssertEqual(PastedScript.normalize(input), input + "\n")
    }

    func testListItemsStayTogetherWhenSeparating() {
        let out = PastedScript.normalize("Intro\n- one\n- two\n1. a\n2. b\nOutro")
        XCTAssertEqual(out, "Intro\n\n- one\n- two\n1. a\n2. b\n\nOutro\n")
    }

    func testBulletGlyphsBecomeListItems() {
        let out = PastedScript.normalize("Points\n● first\n•\tsecond")
        XCTAssertEqual(out, "Points\n\n- first\n- second\n")
    }

    func testLeadingEmDashIsNotABullet() {
        let out = PastedScript.normalize("\u{2014} and then we left.")
        XCTAssertEqual(out, "\u{2014} and then we left.\n")
    }

    func testCodeFenceNotSplit() {
        let out = PastedScript.normalize("Before\n```\na\nb\n```\nAfter")
        XCTAssertEqual(out, "Before\n\n```\na\nb\n```\n\nAfter\n")
    }

    func testTrailingWhitespaceAndExtraBlankLinesCollapsed() {
        let out = PastedScript.normalize("  \n\nOne  \n\n\n\n\nTwo\t\n\n")
        XCTAssertEqual(out, "One\n\nTwo\n")
    }

    func testUnicodeSeparatorsAndVerticalTab() {
        let out = PastedScript.normalize("A\u{2029}B\u{2028}C\u{0B}D")
        XCTAssertEqual(out, "A\n\nB\nC\nD\n")
    }

    func testWhitespaceOnlyIsEmpty() {
        XCTAssertEqual(PastedScript.normalize(" \u{00A0}\n\u{200B}\r\n\t"), "")
    }

    // MARK: - Title

    func testTitleFromFirstHeading() {
        XCTAssertEqual(PastedScript.title(from: "Some intro\n\n## **Launch** day ##\n\nBody"), "Launch day")
    }

    func testTitleFromFirstLineWhenNoHeading() {
        XCTAssertEqual(PastedScript.title(from: "\n\n> Hello *there*, friends.\n\nMore."), "Hello there, friends.")
    }

    func testHashtagIsNotHeading() {
        XCTAssertEqual(PastedScript.title(from: "#launch is trending"), "#launch is trending")
    }

    func testTitleIgnoresFencedCode() {
        XCTAssertEqual(PastedScript.title(from: "```\n# not a title\n```\nReal line"), "Real line")
    }

    func testLongTitleTruncatedAtWord() {
        let line = "This is a very long first line that keeps going well past the limit we set for titles"
        let title = PastedScript.title(from: line, maxLength: 40)
        XCTAssertLessThanOrEqual(title.count, 40)
        XCTAssertTrue(line.hasPrefix(title))
        XCTAssertFalse(title.hasSuffix(" "))
    }

    func testEmptyTextUsesFallbackTitle() {
        XCTAssertEqual(PastedScript.title(from: "\n  \n"), PastedScript.fallbackTitle)
    }

    // MARK: - File name

    func testFrontMatterStaysOneBlock() {
        let out = PastedScript.normalize("---\ntitle: Launch\n---\n# Intro\nHello")
        XCTAssertTrue(out.hasPrefix("---\ntitle: Launch\n---\n"), out)
        XCTAssertTrue(out.contains("# Intro\n\nHello"), out)
    }

    func testSetextUnderlineStaysAttached() {
        let out = PastedScript.normalize("Title\n=====\nBody line")
        XCTAssertTrue(out.hasPrefix("Title\n=====\n\nBody line"), out)
    }

    func testSlug() {
        XCTAssertEqual(PastedScript.slug(for: "My Launch: Take 2!"), "my-launch-take-2")
        XCTAssertEqual(PastedScript.slug(for: "Café crème"), "cafe-creme")
        XCTAssertEqual(PastedScript.slug(for: "!!!"), "pasted-script")
    }

    func testWriteNamesFileAfterTitleAndAvoidsCollisions() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("PastedScriptTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let first = try PastedScript.write("Hello world\r\nSecond line", to: folder)
        XCTAssertEqual(first.lastPathComponent, "hello-world.md")
        XCTAssertEqual(try String(contentsOf: first, encoding: .utf8), "Hello world\n\nSecond line\n")

        let second = try PastedScript.write("Hello world", to: folder)
        XCTAssertEqual(second.lastPathComponent, "hello-world-2.md")
    }

    func testWriteRejectsEmptyClipboard() {
        let folder = FileManager.default.temporaryDirectory
        XCTAssertThrowsError(try PastedScript.write("\u{200B}  \n", to: folder))
    }
}
