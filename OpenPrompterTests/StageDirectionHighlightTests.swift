//
//  StageDirectionHighlightTests.swift
//  OpenPrompterTests
//
//  "Highlight" stage-direction mode: cues stay on screen in cue styling but
//  leave the spoken text, so voice tracking and word count never wait for
//  the reader to say them.
//

import XCTest
@testable import OpenPrompter

final class StageDirectionHighlightTests: XCTestCase {

    private func parse(_ md: String, aggressive: Bool = true) -> ParsedScript {
        MarkdownCleaner.clean(
            text: md,
            rules: .resolved(aggressive: aggressive, stageDirections: .highlight)
        )
    }

    private func paragraph(_ block: ScriptBlock?) -> StyledText? {
        if case .paragraph(let styled) = block { return styled }
        return nil
    }

    // MARK: - Whole-line cues

    func testParentheticalLineBecomesCueBlock() {
        let script = parse("So here is the thing.\n\n(beat)\n\nWe shipped it.")
        XCTAssertEqual(script.blocks.count, 3)
        XCTAssertEqual(script.blocks[1], .cue("beat"))
    }

    func testBracketLineBecomesCueWithoutBrackets() {
        let script = parse("[pause — look at camera]")
        XCTAssertEqual(script.blocks, [.cue("pause — look at camera")])
    }

    func testCapsTransitionLineKeepsItsText() {
        let script = parse("CUT TO: the anchor desk")
        XCTAssertEqual(script.blocks, [.cue("CUT TO: the anchor desk")])
    }

    func testCueCalloutBecomesCueBlock() {
        let script = parse("> [!cue] look camera left, then smile")
        XCTAssertEqual(script.blocks, [.cue("look camera left, then smile")])
    }

    func testConsecutiveCueLinesBecomeOneMultiLineCue() {
        let script = parse("[B-roll: wide shot of the rig]\n[Cut to: close-up of the phone]")
        XCTAssertEqual(script.blocks, [.cue("B-roll: wide shot of the rig\nCut to: close-up of the phone")])
    }

    func testCueBlocksAreNotSpoken() {
        let script = parse("(beat)\n\nHello there friend.")
        XCTAssertEqual(script.blocks.first?.text, "")
        XCTAssertEqual(script.wordCount, 3)
        XCTAssertEqual(script.bodyText.trimmingCharacters(in: .whitespacesAndNewlines), "Hello there friend.")
    }

    func testCueBlockKeepsSourceTextForEditTeleport() {
        XCTAssertEqual(ScriptBlock.cue("beat").sourceText, "beat")
    }

    // MARK: - Inline cues

    func testInlineCueStaysVisibleButLeavesSpokenText() throws {
        let script = parse("We shipped it (beat) in eleven days.")
        let styled = try XCTUnwrap(paragraph(script.blocks.first))
        XCTAssertEqual(styled.plain, "We shipped it in eleven days.")
        XCTAssertEqual(styled.runs.filter(\.cue).map(\.text), ["(beat)"])
        XCTAssertEqual(styled.runs.map(\.text).joined(), "We shipped it (beat) in eleven days.")
    }

    func testInlineCueKeepsSurroundingEmphasis() throws {
        let script = parse("We shipped it in *eleven* days. (look camera left)")
        let styled = try XCTUnwrap(paragraph(script.blocks.first))
        XCTAssertEqual(styled.plain, "We shipped it in eleven days.")
        XCTAssertTrue(styled.runs.contains { $0.italic && $0.text == "eleven" })
        XCTAssertEqual(styled.runs.filter(\.cue).map(\.text), ["(look camera left)"])
    }

    func testOrdinaryParentheticalIsNotACue() throws {
        let script = parse("It shipped in (roughly) 2020.")
        let styled = try XCTUnwrap(paragraph(script.blocks.first))
        XCTAssertFalse(styled.runs.contains(where: \.cue))
        XCTAssertEqual(styled.plain, "It shipped in (roughly) 2020.")
    }

    // MARK: - The bundled demo

    /// The demo script shows every cue form; all three must highlight.
    func testDemoScriptStageDirectionsHighlight() throws {
        let bundle = Bundle(for: Self.self)
        let url = try XCTUnwrap(
            bundle.url(forResource: "demo-everything", withExtension: "md", subdirectory: "Fixtures")
                ?? bundle.url(forResource: "demo-everything", withExtension: "md")
        )
        let script = parse(try String(contentsOf: url, encoding: .utf8))
        let i = try XCTUnwrap(script.blocks.firstIndex { $0.text == "So here is the thing nobody tells you." })
        XCTAssertEqual(script.blocks[i + 1], .cue("pause — look at camera"))
        XCTAssertEqual(script.blocks[i + 3], .cue("lean in, slow down"), "got \(script.blocks[i + 3])")
    }

    // MARK: - Modes

    func testGentleModeHighlightsToo() {
        let script = parse("(beat)", aggressive: false)
        XCTAssertEqual(script.blocks, [.cue("beat")])
    }

    func testHideModeStillDropsCues() {
        let script = MarkdownCleaner.clean(
            text: "(beat)\n\nWe shipped it (beat) in eleven days.",
            rules: .resolved(aggressive: true, stageDirections: .hide)
        )
        XCTAssertEqual(script.blocks.count, 1)
        XCTAssertEqual(script.blocks.first?.text, "We shipped it in eleven days.")
    }

    func testShowModeKeepsCuesAsText() {
        let script = MarkdownCleaner.clean(
            text: "We shipped it (beat) in eleven days.",
            rules: .resolved(aggressive: true, stageDirections: .show)
        )
        XCTAssertEqual(script.blocks.first?.text, "We shipped it (beat) in eleven days.")
    }

    func testSpokenTextCollapsesTheGapACueLeaves() {
        let runs = [
            InlineRun(text: "it "),
            InlineRun(text: "(beat)", cue: true),
            InlineRun(text: " in"),
        ]
        XCTAssertEqual(StyledText.spokenText(of: runs), "it in")
        XCTAssertEqual(StyledText(runs: runs).plain, "it in")
    }
}
