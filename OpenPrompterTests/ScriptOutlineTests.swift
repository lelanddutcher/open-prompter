//
//  ScriptOutlineTests.swift
//  OpenPrompterTests
//
//  The editor's section outline, drag-to-reorder, read times, templates
//  and formatting-bar snippets.
//

import XCTest
@testable import OpenPrompter

final class ScriptOutlineTests: XCTestCase {

    private let script = """
    # Launch

    Intro line before any section.

    ## Hook

    Most teleprompters fight you.

    ## Problem

    You paste text (beat) and fiddle.

    ## Fix
    Point it at a folder.
    """

    // MARK: - Parsing

    func testHeadingsBecomeSections() {
        let outline = ScriptOutline(source: script)
        XCTAssertEqual(outline.sections.map(\.title), ["Launch", "Hook", "Problem", "Fix"])
        XCTAssertEqual(outline.sections.map(\.level), [1, 2, 2, 2])
    }

    func testPreambleIsNotASection() {
        let outline = ScriptOutline(source: "Just a note.\n\n## One\n\nText.")
        XCTAssertEqual(outline.sections.map(\.title), ["One"])
        XCTAssertEqual((outline.source as NSString).substring(with: outline.preambleRange), "Just a note.\n\n")
    }

    func testHeadingsInCodeFencesAreIgnored() {
        let outline = ScriptOutline(source: "## Real\n\n```\n# not a heading\n```\n\n## Also real")
        XCTAssertEqual(outline.sections.map(\.title), ["Real", "Also real"])
    }

    func testHashtagWithoutSpaceIsNotAHeading() {
        XCTAssertNil(ScriptOutline.heading(in: "#hashtag"))
        XCTAssertNil(ScriptOutline.heading(in: "####### seven"))
        XCTAssertEqual(ScriptOutline.heading(in: "### Closing ###")?.title, "Closing")
    }

    func testSectionRangesCoverTheWholeSource() {
        let outline = ScriptOutline(source: script)
        let ns = script as NSString
        let rebuilt = ns.substring(with: outline.preambleRange)
            + outline.sections.map { ns.substring(with: $0.range) }.joined()
        XCTAssertEqual(rebuilt, script)
    }

    func testSectionContainingOffset() {
        let outline = ScriptOutline(source: script)
        let problem = (script as NSString).range(of: "fiddle").location
        XCTAssertEqual(outline.section(containing: problem)?.title, "Problem")
        XCTAssertEqual(outline.section(containing: 0)?.title, "Launch")
        XCTAssertNil(ScriptOutline(source: "intro\n\n## A").section(containing: 0))
    }

    // MARK: - Word counts and read time

    func testStageDirectionsDoNotCount() {
        XCTAssertEqual(ScriptOutline.wordCount(of: "You paste text (beat) and fiddle."), 5)
        XCTAssertEqual(ScriptOutline.wordCount(of: "[look at camera] Hello there."), 2)
        XCTAssertEqual(ScriptOutline.wordCount(of: "> [!cue] lean in\nHi."), 1)
        XCTAssertEqual(ScriptOutline.wordCount(of: "- one\n- two — three"), 3)
    }

    func testSectionWordCountExcludesHeading() {
        let outline = ScriptOutline(source: script)
        XCTAssertEqual(outline.sections[1].wordCount, 4)   // "Most teleprompters fight you."
        XCTAssertEqual(outline.sections[3].wordCount, 5)   // "Point it at a folder."
    }

    func testFrontmatterDoesNotCount() {
        let outline = ScriptOutline(source: "---\ntitle: Demo\ntags:\n  - a\n---\n\nHello there.\n\n## A\n\nOne two.")
        XCTAssertEqual(outline.totalWordCount, 4)
    }

    func testReadTime() {
        let outline = ScriptOutline(source: "## A\n\n" + Array(repeating: "word", count: 150).joined(separator: " "))
        XCTAssertEqual(outline.sections[0].readSeconds(wordsPerMinute: 150), 60)
        XCTAssertEqual(ScriptOutline.formatDuration(seconds: 125), "2:05")
    }

    // MARK: - Reordering

    func testMoveSectionDown() {
        let outline = ScriptOutline(source: script)
        // Move "Hook" (1) to after "Problem" (List.onMove destination 3).
        let moved = ScriptOutline(source: outline.moving(fromOffsets: [1], toOffset: 3))
        XCTAssertEqual(moved.sections.map(\.title), ["Launch", "Problem", "Hook", "Fix"])
    }

    func testMoveLastSectionUpAddsSeparator() {
        let outline = ScriptOutline(source: script)
        let result = outline.moving(fromOffsets: [3], toOffset: 1)
        XCTAssertEqual(ScriptOutline(source: result).sections.map(\.title), ["Launch", "Fix", "Hook", "Problem"])
        XCTAssertTrue(result.contains("Point it at a folder.\n\n## Hook"), result)
    }

    func testMovePreservesEveryWord() {
        let outline = ScriptOutline(source: script)
        let result = outline.moving(fromOffsets: [0, 2], toOffset: 4)
        XCTAssertEqual(ScriptOutline(source: result).totalWordCount, outline.totalWordCount)
        XCTAssertEqual(
            result.split { $0.isWhitespace }.sorted(),
            script.split { $0.isWhitespace }.sorted()
        )
    }

    func testMoveKeepsPreambleFirst() {
        let source = "Note to self.\n\n## A\n\na\n\n## B\n\nb\n"
        let result = ScriptOutline(source: source).moving(fromOffsets: [1], toOffset: 0)
        XCTAssertTrue(result.hasPrefix("Note to self.\n\n## B"), result)
    }

    private let nested = """
    ## A

    a

    ### A1

    a1

    ## B

    b

    ### B1

    b1

    ### B2

    b2

    ## C

    c
    """

    func testMovingAParentCarriesItsSubsections() {
        let outline = ScriptOutline(source: nested)
        XCTAssertEqual(outline.sections.map(\.title), ["A", "A1", "B", "B1", "B2", "C"])
        // Drag "B" (2) above "A" (0).
        let result = ScriptOutline(source: outline.moving(fromOffsets: [2], toOffset: 0))
        XCTAssertEqual(result.sections.map(\.title), ["B", "B1", "B2", "A", "A1", "C"])
    }

    func testDropInsideAnotherSectionsSubsectionsLandsAfterThem() {
        let outline = ScriptOutline(source: nested)
        // Drag "C" (5) to between "B1" and "B2" (destination 4): it must not
        // split B; it lands after B's subsections, which is where it already is.
        let result = ScriptOutline(source: outline.moving(fromOffsets: [5], toOffset: 4))
        XCTAssertEqual(result.sections.map(\.title), ["A", "A1", "B", "B1", "B2", "C"])
        // Drag "A" (0) to between "B" and "B1" (destination 3): lands after B2.
        let moved = ScriptOutline(source: outline.moving(fromOffsets: [0], toOffset: 3))
        XCTAssertEqual(moved.sections.map(\.title), ["B", "B1", "B2", "A", "A1", "C"])
    }

    func testSubsectionStillMovesOnItsOwn() {
        let outline = ScriptOutline(source: nested)
        // Drag "B2" (4) above "B1" (3).
        let result = ScriptOutline(source: outline.moving(fromOffsets: [4], toOffset: 3))
        XCTAssertEqual(result.sections.map(\.title), ["A", "A1", "B", "B2", "B1", "C"])
    }

    func testDropIntoOwnSubsectionsIsANoOp() {
        let outline = ScriptOutline(source: nested)
        XCTAssertEqual(outline.moving(fromOffsets: [2], toOffset: 4), nested)
    }

    // MARK: - Templates and snippets

    func testTemplatesRenderTitleAndParseIntoSections() {
        for template in ScriptTemplate.all {
            let rendered = template.render(title: "My Video")
            XCTAssertFalse(rendered.contains("{{"), template.id)
            let outline = ScriptOutline(source: rendered)
            XCTAssertEqual(outline.sections.first?.title, "My Video", template.id)
        }
    }

    func testTemplateCuesParseAsCues() {
        let script = MarkdownCleaner.clean(
            text: ScriptTemplate.hookBodyCTA.render(title: "T"),
            rules: .resolved(aggressive: true, stageDirections: .highlight)
        )
        XCTAssertTrue(script.blocks.contains(.cue("beat")))
        XCTAssertTrue(script.blocks.contains(.cue("look at camera")))
    }

    func testOwnLineSnippetGetsBlankLineBefore() {
        let section = EditorSnippet.all.first { $0.id == "section" }!
        XCTAssertEqual(section.insertion(in: "Hello", at: 5), "\n\n## ")
        XCTAssertEqual(section.insertion(in: "Hello\n", at: 6), "\n## ")
        XCTAssertEqual(section.insertion(in: "Hello\n\n", at: 7), "## ")
        XCTAssertEqual(section.insertion(in: "", at: 0), "## ")
    }

    func testInlineSnippetInsertsAsIs() {
        let beat = EditorSnippet.all.first { $0.id == "beat" }!
        XCTAssertEqual(beat.insertion(in: "Hello", at: 5), "(beat)")
    }
}
