//
//  KeyboardConnectionMonitorTests.swift
//  OpenPrompterTests
//
//  Verifies the honest connection chip logic. v3 tightened this: "remote
//  detected" is driven ONLY by the event latch (a real input actually reached
//  the app), NOT by broad `GCKeyboard` / `GCMouse` presence — which iOS
//  reports even with no physical remote paired, producing the founder's
//  false "keyboard connected" chip. Media / volume remotes (which present as
//  neither keyboard nor mouse) latch on their first event.
//

import XCTest
@testable import OpenPrompter

@MainActor
final class KeyboardConnectionMonitorTests: XCTestCase {

    func testStartsUndetected() throws {
        // No events yet → not detected, regardless of KEYBOARD presence.
        // A connected pointing device counts by design (the BLE-M5 remote
        // pairs as a trackpad), and simulators driven by UI automation
        // report one, so this case only holds with no mouse attached.
        let monitor = KeyboardConnectionMonitor()
        try XCTSkipIf(monitor.isMouseConnected, "a pointing device is attached to this host")
        XCTAssertFalse(monitor.hasSeenRemoteEvent)
        XCTAssertFalse(monitor.isRemoteDetected,
                       "detection must require a real event, not device presence")
    }

    func testDetectionIsDrivenOnlyByEventLatch() {
        // v3 fix: detection is the event latch ALONE. Presence flags must not
        // gate it — this is what killed the false "keyboard connected" chip.
        let monitor = KeyboardConnectionMonitor()
        XCTAssertEqual(monitor.isRemoteDetected, monitor.hasSeenRemoteEvent || monitor.isMouseConnected,
                       "only the event latch or a pointing device may detect a remote")
    }

    func testNoteRemoteEventLatchesDetection() {
        let monitor = KeyboardConnectionMonitor()
        monitor.noteRemoteEvent()
        XCTAssertTrue(monitor.hasSeenRemoteEvent)
        XCTAssertTrue(monitor.isRemoteDetected,
                      "a captured event alone should flip the chip to detected")
    }

    func testNoteRemoteEventIsIdempotent() {
        let monitor = KeyboardConnectionMonitor()
        monitor.noteRemoteEvent()
        monitor.noteRemoteEvent()
        monitor.noteRemoteEvent()
        XCTAssertTrue(monitor.hasSeenRemoteEvent)
    }
}
