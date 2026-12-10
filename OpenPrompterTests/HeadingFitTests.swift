//
//  HeadingFitTests.swift
//  OpenPrompterTests
//
//  Title headings shrink so their longest word fits the script column,
//  instead of breaking mid-word ("Welcom / e to") on a phone.
//

import XCTest
@testable import OpenPrompter

final class HeadingFitTests: XCTestCase {

    private func size(_ text: String, level: Int = 1, font: CGFloat = 64, width: CGFloat?) -> CGFloat {
        PrompterBlockView.titleHeadingSize(level: level, fontSize: font, text: text, availableWidth: width)
    }

    func testUnknownWidthKeepsTheOldSizes() {
        XCTAssertEqual(size("Welcome", level: 1, width: nil), 64 * 1.45, accuracy: 0.001)
        XCTAssertEqual(size("Welcome", level: 2, width: nil), 64 * 1.25, accuracy: 0.001)
        XCTAssertEqual(size("Welcome", level: 3, width: nil), 64 * 1.1, accuracy: 0.001)
        XCTAssertEqual(size("Welcome", font: 200, width: nil), 180, accuracy: 0.001)
    }

    func testWideColumnKeepsFullSize() {
        XCTAssertEqual(size("Welcome to Open Prompter", width: 900), 64 * 1.45, accuracy: 0.001)
    }

    func testLongestWordFitsANarrowColumn() {
        // iPhone 17e column at font 64: the case that broke "Welcom / e".
        let width: CGFloat = 342
        let fitted = size("Welcome to Open Prompter", width: width)
        XCTAssertLessThan(fitted, 64 * 1.45)
        let wordWidth = CGFloat("Prompter".count) * PrompterBlockView.monospacedAdvance * fitted
        XCTAssertLessThanOrEqual(wordWidth, width + 0.5)
    }

    func testNeverSmallerThanSeventyPercentOfBody() {
        XCTAssertEqual(size("Supercalifragilisticexpialidocious", width: 300), 64 * 0.7, accuracy: 0.001)
    }

    func testAdvanceIsAPlausibleMonospaceWidth() {
        XCTAssertGreaterThan(PrompterBlockView.monospacedAdvance, 0.5)
        XCTAssertLessThan(PrompterBlockView.monospacedAdvance, 0.75)
    }
}
