//
//  EdgeSnapTests.swift
//  OpenPrompterTests
//
//  The macOS floating prompter snaps its edges to screen and window edges.
//  The window code is macOS-only; the math is shared and tested here.
//

import XCTest
@testable import OpenPrompter

final class EdgeSnapTests: XCTestCase {

    func testEdgeWithinDistanceSnapsOntoLine() {
        // Left edge at 10, screen edge at 0: shift left by 10.
        XCTAssertEqual(EdgeSnap.nearestShift(edges: [10, 410], lines: [0, 1440]), -10)
    }

    func testEdgeOutsideDistanceDoesNotSnap() {
        XCTAssertNil(EdgeSnap.nearestShift(edges: [200, 600], lines: [0, 1440]))
    }

    func testExactlyAtDistanceStillSnaps() {
        let d = EdgeSnap.distance
        XCTAssertEqual(EdgeSnap.nearestShift(edges: [d], lines: [0]), -d)
    }

    func testNearestOfSeveralCandidatesWins() {
        // Right edge 1430 is 10 from the screen edge; left edge 1015 is 5
        // from another window's edge at 1020. The closer one wins.
        XCTAssertEqual(EdgeSnap.nearestShift(edges: [1015, 1430], lines: [0, 1440, 1020]), 5)
    }

    func testAlreadyFlushIsZeroShift() {
        XCTAssertEqual(EdgeSnap.nearestShift(edges: [0, 400], lines: [0, 1440]), 0)
    }

    func testNoLinesNoSnap() {
        XCTAssertNil(EdgeSnap.nearestShift(edges: [0, 400], lines: []))
    }
}
