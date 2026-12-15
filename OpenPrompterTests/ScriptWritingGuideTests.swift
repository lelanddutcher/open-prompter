//
//  ScriptWritingGuideTests.swift
//  OpenPrompterTests
//
//  The script-writing guide for AI agents promises specific behaviour:
//  which lines are spoken, which are stage directions, what is removed, and
//  what drops a chapter marker. These tests pin those promises to the real
//  parser with the default settings, so the guide cannot drift from the app.
//

import XCTest
@testable import OpenPrompter

final class ScriptWritingGuideTests: XCTestCase {

    /// Default settings: aggressive cleanup, directions highlighted.
    private func parse(_ md: String) -> ParsedScript {
        MarkdownCleaner.clean(text: md, rules: .resolved(aggressive: true, stageDirections: .highlight))
    }

    private func spoken(_ md: String) -> String {
        parse(md).blocks.map(\.text).filter { !$0.isEmpty }.joined(separator: " | ")
    }

    func testGuideExampleReadsAsWritten() {
        let script = parse("""
        # Your phone is a teleprompter

        ## Hook

        You can read a script and still look at the camera.

        (beat)

        ## The one idea

        Put the script in Open Prompter. It scrolls at your pace.

        [show the app scrolling]

        ## Loop

        So stop memorizing. **Just read it.**

        [look at camera]
        """)
        let headings = script.blocks.filter(\.isHeading).map(\.text)
        XCTAssertEqual(headings, ["Your phone is a teleprompter", "Hook", "The one idea", "Loop"])
        let cues = script.blocks.compactMap { if case .cue(let c) = $0 { return c } else { return nil } }
        XCTAssertEqual(cues.count, 3, "(beat), [show …] and [look at camera] are directions: \(cues)")
        XCTAssertTrue(script.bodyText.contains("So stop memorizing. Just read it."))
        XCTAssertFalse(script.bodyText.contains("beat"))
    }

    func testDirectionFormsAreNotSpoken() {
        XCTAssertEqual(spoken("Hello there (beat) and welcome."), "Hello there and welcome.")
        XCTAssertEqual(spoken("Hello (to camera) friends."), "Hello friends.")
        XCTAssertEqual(spoken("> [!cue] screen recording of settings\n\nSpoken line."), "Spoken line.")
        XCTAssertEqual(spoken("CUT TO: the desk\n\nSpoken line."), "Spoken line.")
        XCTAssertEqual(spoken("[B-roll: city at night]\n\nSpoken line."), "Spoken line.")
    }

    /// The guide's trap: a short aside that starts with a direction word is
    /// a direction, so its words are not spoken.
    func testParenthesisAsideStartingWithADirectionWordIsNotSpoken() {
        XCTAssertFalse(spoken("It's free (look at the price).").contains("price"))
        XCTAssertTrue(spoken("It's free. Look at the price.").contains("Look at the price."))
    }

    func testRemovedContentNeverShows() {
        let text = spoken("""
        ---
        note: have ice ready
        ---

        # Title

        Hook type: contrarian

        Spoken line.

        ---

        ## Sources

        - a blog post
        """)
        XCTAssertEqual(text, "Title | Spoken line.")
    }

    func testMarkCueAddsAMarkerAndIsHidden() {
        let script = parse("## Make it\n\n[MARK: Reveal]\n\nHere it is.")
        XCTAssertFalse(script.bodyText.contains("MARK"))
        XCTAssertTrue(script.markerCues.values.contains("Reveal"), "\(script.markerCues)")
    }

    /// The guide's fence rule: a fenced script loses its sections.
    func testFencedScriptLosesItsSections() {
        let script = parse("```markdown\n# Title\n\n## Hook\n\nLine.\n```")
        XCTAssertFalse(script.blocks.contains(where: \.isHeading), "\(script.blocks.map(\.text))")
    }

    /// A script written by a small model from the guide (Reel, 2026-12-14):
    /// private note hidden, reveal marker set, directions not spoken.
    func testModelWrittenReelParsesAsIntended() {
        let script = parse("""
        ---
        private-note: For the reader only. Have ice ready before you hit record.
        ---

        # Cold brew at home

        ## Hook

        Cold brew is the easiest coffee you will ever make.

        (beat)

        ## The steps

        Put the grounds in a clean jar. Pour in four cups of cold water.

        [show the jar being filled]

        [text on screen: 12 to 18 hours]

        ## The reveal

        [MARK: Finished cold brew reveal]

        Here it is. Smooth, sweet, and ready to drink.

        [show the finished glass, full frame]
        """)
        XCTAssertFalse(script.bodyText.contains("ice"))
        XCTAssertFalse(script.bodyText.contains("12 to 18"))
        XCTAssertTrue(script.markerCues.values.contains("Finished cold brew reveal"))
        XCTAssertEqual(script.blocks.filter(\.isHeading).count, 4)
    }

    func testGuideTrapExamplesAreDirections() {
        for aside in ["(look at the price)", "(looks good)", "(turns out it works)"] {
            XCTAssertEqual(spoken("It is free \(aside) today."), "It is free today.", aside)
        }
        XCTAssertEqual(spoken("[slow down]\n\nLine."), "Line.")
        XCTAssertEqual(spoken("[wide shot]\n\nLine."), "Line.")
        XCTAssertEqual(spoken("CLOSE UP\n\nLine."), "Line.")
    }

    func testPlanningLabelRemovesTheWholeParagraph() {
        XCTAssertEqual(spoken("Pillar: this is spoken\n\nLine."), "Line.")
        XCTAssertEqual(spoken("Version A: one\n\nLine."), "Line.")
    }

    /// A marker on its own line belongs to the next block (3.5.1). Before,
    /// the stripped line left no block and the marker was lost.
    func testStandaloneMarkerAttachesToTheNextBlock() {
        let script = parse("Before.\n\n[MARK: Reveal]\n\nHere it is.")
        let index = script.blocks.firstIndex { $0.text == "Here it is." }
        XCTAssertNotNil(index)
        XCTAssertEqual(script.markerCues[index!] ?? nil, "Reveal")
        XCTAssertEqual(script.markerCues.count, 1)
    }

    func testGuideEdgeCases() {
        XCTAssertEqual(spoken("Wait (Beat) now."), "Wait now.", "capitals do not matter")
        XCTAssertEqual(spoken("STOP.\n\nLine."), "STOP. | Line.", "other caps lines are spoken")
        XCTAssertEqual(spoken("Last spoken line.\n\n---\n\n## Sources\n\n- https://example.com/article"),
                       "Last spoken line.")
    }
}
