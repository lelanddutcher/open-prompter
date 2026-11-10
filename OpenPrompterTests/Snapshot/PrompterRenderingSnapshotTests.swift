//
//  PrompterRenderingSnapshotTests.swift
//  OpenPrompterTests
//
//  Snapshot tests for how the prompter draws a script: heading styles,
//  alignment, stage-direction highlights (cue block and inline cue), list
//  rows, mirroring, and both color schemes. The blocks come from the real
//  parser and render through `PrompterBlockView`, the same view
//  `TeleprompterView` uses. References live in `__Snapshots__/`.
//
//  Re-record after an intended visual change: set SNAPSHOT_RECORD=1 (from the
//  command line, TEST_RUNNER_SNAPSHOT_RECORD=1), run once, review the PNGs in
//  the diff, then run again without it.
//

import SwiftUI
import XCTest
@testable import OpenPrompter

@MainActor
final class PrompterRenderingSnapshotTests: XCTestCase {

    /// Covers every block type and the inline styles: H1, H2, a paragraph
    /// with bold, italic, and an inline cue, a whole-line cue, a bullet, and
    /// a numbered item.
    static let fixture = """
    # Opening

    Welcome back. Today we **ship** the *new* rig (beat) and test it.

    [look camera left]

    ## The setup

    - Mount the phone.
    1. Press record.
    """

    private static let fontSize: CGFloat = 32

    private func blocks() -> [ScriptBlock] {
        MarkdownCleaner.clean(
            text: Self.fixture,
            rules: .resolved(aggressive: true, stageDirections: .highlight)
        ).blocks
    }

    /// Guards the fixture itself: if the parser stops producing these block
    /// kinds, the snapshots would silently stop covering them.
    func testFixtureProducesEveryBlockKind() {
        let b = blocks()
        XCTAssertTrue(b.contains { if case .heading(1, _) = $0 { return true }; return false })
        XCTAssertTrue(b.contains { if case .heading(2, _) = $0 { return true }; return false })
        XCTAssertTrue(b.contains { if case .cue = $0 { return true }; return false })
        XCTAssertTrue(b.contains { if case .bullet = $0 { return true }; return false })
        XCTAssertTrue(b.contains { if case .numbered = $0 { return true }; return false })
        XCTAssertTrue(b.contains {
            if case .paragraph(let styled) = $0 {
                return styled.runs.contains(where: \.cue) && styled.runs.contains(where: \.bold)
            }
            return false
        })
    }

    func testTitleHeadingsCentered() {
        assertSnapshot(of: script(heading: .title, alignment: .center), named: "title-center-dark")
    }

    func testLabelHeadingsCentered() {
        assertSnapshot(of: script(heading: .label, alignment: .center), named: "label-center-dark")
    }

    func testTitleHeadingsLeftAligned() {
        assertSnapshot(of: script(heading: .title, alignment: .leading), named: "title-leading-dark")
    }

    func testLabelHeadingsLeftAligned() {
        assertSnapshot(of: script(heading: .label, alignment: .leading), named: "label-leading-dark")
    }

    func testMirroredHorizontally() {
        assertSnapshot(
            of: script(heading: .title, alignment: .center, mirrorH: true),
            named: "title-center-mirrorH-dark"
        )
    }

    func testMirroredBothAxes() {
        assertSnapshot(
            of: script(heading: .title, alignment: .center, mirrorH: true, mirrorV: true),
            named: "title-center-mirrorHV-dark"
        )
    }

    func testLightScheme() {
        var config = SnapshotConfig()
        config.colorScheme = .light
        assertSnapshot(of: script(heading: .title, alignment: .center), named: "title-center-light", config: config)
    }

    /// The cue block and inline cue on their own, at a larger size, so a
    /// change to the amber highlight shows up as a large share of pixels.
    func testStageDirectionHighlights() {
        let cues = blocks().filter {
            switch $0 {
            case .cue: return true
            case .paragraph(let s): return s.runs.contains(where: \.cue)
            default: return false
            }
        }
        XCTAssertEqual(cues.count, 2)
        assertSnapshot(
            of: ScriptColumn(blocks: cues, fontSize: 44, heading: .title, alignment: .leading),
            named: "cues-leading-dark"
        )
    }

    // MARK: - Composition

    private func script(
        heading: PrompterBlockView.HeadingStyle,
        alignment: TextAlignment,
        mirrorH: Bool = false,
        mirrorV: Bool = false
    ) -> some View {
        ScriptColumn(blocks: blocks(), fontSize: Self.fontSize, heading: heading, alignment: alignment)
            .scaleEffect(x: mirrorH ? -1 : 1, y: mirrorV ? -1 : 1)
            .background(Theme.bg)
    }
}

/// The prompter's script column without the scroll, camera, and view-model
/// machinery: the same block spacing, side padding, and font
/// `TeleprompterView.scrollingText` uses, with a fixed body font so the
/// snapshot does not depend on the simulator's saved preferences.
private struct ScriptColumn: View {
    let blocks: [ScriptBlock]
    let fontSize: CGFloat
    let heading: PrompterBlockView.HeadingStyle
    let alignment: TextAlignment

    var body: some View {
        VStack(alignment: .center, spacing: fontSize * 0.45) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                PrompterBlockView(
                    block: block,
                    fontSize: fontSize,
                    headingStyle: heading,
                    textAlignment: alignment,
                    prompterFont: .atkinsonHyperlegible
                )
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 24)
        .background(Theme.bg)
    }
}
