//
//  MacInputSelfTest.swift
//  OpenPrompter
//
//  DEBUG-only. Launch the Mac app with `-autoDemo -macInputSelfTest` and it
//  sends real mouse events through its own window, then writes
//  `Documents/MacInputSelfTest.json`. The user's pointer is never moved.
//
//  Guards the field report "left click sometimes plays, sometimes pauses,
//  sometimes stutters": every click must flip play exactly once, moving the
//  pointer must do nothing, and hold-and-move must scroll by the distance
//  moved without changing play.
//

#if DEBUG && os(macOS)
import AppKit

@MainActor
enum MacInputSelfTest {
    private static var started = false

    static func runIfRequested(in window: NSWindow, vm: PrompterViewModel) async {
        guard !started, ProcessInfo.processInfo.arguments.contains("-macInputSelfTest") else { return }
        started = true
        try? await Task.sleep(for: .seconds(2))
        // A background window swallows the first click to come forward, so
        // the checks only mean something while the app is in front.
        // macOS refuses to activate over a busy user, so bring it forward
        // from outside too.
        NSApp.activate(ignoringOtherApps: true)
        for _ in 0..<40 where !NSApp.isActive { try? await Task.sleep(for: .milliseconds(200)) }
        var lostFocus = !NSApp.isActive
        var checks: [String: Any] = [:]
        var failures: [String] = []
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            checks[name] = detail
            if !ok { failures.append("\(name): \(detail)") }
        }
        // Middle of the script, clear of the controls.
        let spot = NSPoint(x: window.frame.width * 0.5, y: window.frame.height * 0.6)
        func send(_ type: NSEvent.EventType, _ p: NSPoint) async {
            if let e = NSEvent.mouseEvent(
                with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ) { window.sendEvent(e) }
            try? await Task.sleep(for: .milliseconds(16))
        }
        func settle() async {
            try? await Task.sleep(for: .milliseconds(250))
            if !NSApp.isActive { lostFocus = true }
        }

        vm.scroller.seek(to: 600, maxOffset: vm.maxScrollOffset)
        if vm.isPlaying { vm.togglePlay() }

        var flips = 0
        var missed: [String] = []
        for i in 0..<10 {
            let before = vm.isPlaying
            await send(.leftMouseDown, spot)
            // An unsteady click: 0-3 points of travel still counts.
            let wobble = NSPoint(x: spot.x, y: spot.y + CGFloat(i % 4))
            await send(.leftMouseDragged, wobble)
            await send(.leftMouseUp, wobble)
            await settle()
            if vm.isPlaying != before { flips += 1 } else { missed.append("#\(i + 1)") }
        }
        check("clicks", flips == 10, "\(flips) of 10 clicks flipped play \(missed)")
        if vm.isPlaying { vm.togglePlay() }
        await settle()

        var before = vm.scroller.offset
        for i in 0..<40 { await send(.mouseMoved, NSPoint(x: spot.x, y: spot.y + CGFloat(i * 4))) }
        await settle()
        check("move", vm.scroller.offset == before, "moved pointer 160 pt, script moved \(vm.scroller.offset - before)")

        func drag(by dy: CGFloat) async {
            await send(.leftMouseDown, spot)
            for i in 1...20 { await send(.leftMouseDragged, NSPoint(x: spot.x, y: spot.y + dy * CGFloat(i) / 20)) }
            await settle()
        }
        before = vm.scroller.offset
        await drag(by: 200)      // AppKit y is up: pulls later text in
        let held = vm.scroller.offset - before
        await send(.leftMouseUp, NSPoint(x: spot.x, y: spot.y + 200))
        await settle()
        check("dragPaused", abs(held - 200) < 2 && vm.scroller.offset - before == held && !vm.isPlaying,
              "dragged 200 pt, script moved \(held), playing \(vm.isPlaying)")

        if !vm.isPlaying { vm.togglePlay() }
        await settle()
        before = vm.scroller.offset
        await drag(by: -150)
        let whileHeld = vm.scroller.offset
        try? await Task.sleep(for: .milliseconds(500))
        let stillHeld = vm.scroller.offset
        await send(.leftMouseUp, NSPoint(x: spot.x, y: spot.y - 150))
        try? await Task.sleep(for: .milliseconds(600))
        check("dragPlaying", whileHeld < before - 100 && stillHeld == whileHeld && vm.scroller.offset > stillHeld && vm.isPlaying,
              "from \(before) to \(whileHeld), held \(stillHeld), then \(vm.scroller.offset), playing \(vm.isPlaying)")
        vm.togglePlay()

        let report: [String: Any] = ["pass": failures.isEmpty && !lostFocus, "inconclusive": lostFocus, "failures": failures, "checks": checks]
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacInputSelfTest.json")
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url, options: .atomic)
        }
        RemoteInputLog.selfTest(lostFocus ? "INCONCLUSIVE, app was not in front \(checks)" : failures.isEmpty ? "PASS \(checks)" : "FAIL \(failures) \(checks)")
    }
}

import os
private enum RemoteInputLog {
    static func selfTest(_ line: String) {
        Logger(subsystem: "app.openprompter", category: "macinput").notice("MACINPUT \(line, privacy: .public)")
    }
}
#endif
