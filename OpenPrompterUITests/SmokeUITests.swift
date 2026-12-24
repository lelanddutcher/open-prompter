//
//  SmokeUITests.swift
//  OpenPrompterUITests
//
//  End-to-end smoke tests: launch the app, open the bundled demo script,
//  play and pause it, leave the prompter, and open and close Settings.
//  They catch "the app no longer gets to the prompter" regressions that
//  unit tests cannot see.
//
//  Launch arguments:
//  - `-skipPermissionPrimer` (DEBUG-only) stops the camera / mic / speech
//    prompts that would otherwise cover the first screen.
//  - `-pref.onboardingCompleted YES` sets the preference through the
//    UserDefaults argument domain, so the run starts past onboarding without
//    touching the simulator's saved preferences.
//  - `-autoDemo` (DEBUG-only) opens the demo script at launch.
//

import XCTest

final class SmokeUITests: XCTestCase {

    private let timeout: TimeInterval = 15

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private func launchApp(extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-skipPermissionPrimer",
            "-pref.onboardingCompleted", "YES",
            "-pref.coachMarkPlayShown", "YES",
            "-pref.coachMarkMirrorShown", "YES",
            "-pref.coachMarkCameraStyleShown", "YES",
            "-pref.coachMarkFormatShown", "YES",
        ] + extraArguments
        app.launch()
        return app
    }

    /// The first screen with no folder picked offers the demo script; the
    /// demo opens in the prompter, plays, pauses, and returns to the library.
    func testDemoScriptOpensPlaysAndReturnsToLibrary() {
        let app = launchApp()

        let demo = app.buttons["try the demo script"]
        XCTAssertTrue(demo.waitForExistence(timeout: timeout), "demo-script button missing on first screen")
        demo.tap()

        assertPrompterShowsDemo(app)
        playThenPause(app)

        let back = app.buttons["Back to library"]
        XCTAssertTrue(back.waitForExistence(timeout: timeout))
        back.tap()

        XCTAssertTrue(app.buttons["library.menu"].waitForExistence(timeout: timeout), "library did not appear")
    }

    /// `-autoDemo` launches straight into the prompter. From there: back to
    /// the library, open Settings from the menu, close it with Done.
    func testSettingsOpensAndClosesFromLibrary() {
        let app = launchApp(extraArguments: ["-autoDemo"])

        assertPrompterShowsDemo(app)
        app.buttons["Back to library"].tap()

        let menu = app.buttons["library.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: timeout), "library did not appear")
        menu.tap()

        let settingsItem = app.buttons["Settings"]
        XCTAssertTrue(settingsItem.waitForExistence(timeout: timeout), "Settings menu item missing")
        settingsItem.tap()

        let done = app.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: timeout), "Settings sheet did not open")
        XCTAssertTrue(app.navigationBars["settings"].exists)
        done.tap()

        XCTAssertTrue(done.waitForNonExistence(timeout: timeout), "Settings sheet did not close")
        XCTAssertTrue(menu.waitForExistence(timeout: timeout))
    }

    // MARK: - Scroll while playing

    /// Setting ON: a drag during playback moves the script back, and
    /// auto-scroll carries on from there.
    func testDragWhilePlayingMovesScriptWhenEnabled() {
        let (before, after, later) = dragDuringPlayback(scrollWhilePlaying: true)
        XCTAssertGreaterThan(after - before, 60, "drag back should move the script down (before \(before), after \(after))")
        XCTAssertLessThan(later, after, "auto-scroll should resume after the drag (after \(after), later \(later))")
    }

    /// Setting OFF (default): the script stays locked while it plays.
    func testDragWhilePlayingIsIgnoredByDefault() {
        let (before, after, _) = dragDuringPlayback(scrollWhilePlaying: false)
        XCTAssertLessThanOrEqual(after, before + 2, "a drag must not move the script while it plays (before \(before), after \(after))")
    }

    /// A 30-minute script draws only the blocks near the screen. Jumping
    /// far while PAUSED (the scroll ticker is stopped then) must still land
    /// on drawn text, never a blank screen.
    func testLongScriptShowsTextAfterPausedJumps() {
        let app = launchApp(extraArguments: ["-longScriptMinutes", "30"])
        XCTAssertTrue(app.buttons["prompter.play"].waitForExistence(timeout: timeout))
        sleep(2)
        app.typeKey(XCUIKeyboardKey.downArrow, modifierFlags: .command)      // End of Script
        sleep(1)
        XCTAssertGreaterThan(readingBlock(app), 100, "End of Script should jump far down a 156-block script")
        XCTAssertTrue(textNearMiddle(app), "no drawn text after jumping to the end")
        app.typeKey(XCUIKeyboardKey.upArrow, modifierFlags: .command)        // Top of Script
        sleep(1)
        XCTAssertLessThan(readingBlock(app), 3)
        XCTAssertTrue(textNearMiddle(app), "no drawn text after jumping back to the top")
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
        for _ in 0..<4 { bottom.press(forDuration: 0.01, thenDragTo: top, withVelocity: .fast, thenHoldForDuration: 0) }
        sleep(1)
        XCTAssertTrue(textNearMiddle(app), "no drawn text after paused flicks")
    }

    private func readingBlock(_ app: XCUIApplication) -> Int {
        let value = (app.otherElements["prompter.debug.drawn"].value as? String) ?? ""
        return Int(value.components(separatedBy: "reading=").last ?? "") ?? -1
    }

    /// DEBUG readout: is the block at the reading line drawn?
    private func textNearMiddle(_ app: XCUIApplication) -> Bool {
        let probe = app.otherElements["prompter.debug.drawn"]
        guard probe.waitForExistence(timeout: timeout) else { return false }
        let value = (probe.value as? String) ?? ""
        print("DRAWN-READOUT \(value)")
        return value.hasPrefix("reading-drawn")
    }

    /// Plays the demo, drags downward mid-play, and returns the heading's
    /// on-screen Y before the drag, just after it, and 2 s later.
    private func dragDuringPlayback(scrollWhilePlaying: Bool) -> (CGFloat, CGFloat, CGFloat) {
        let app = launchApp(extraArguments: ["-autoDemo", "-pref.scrollWhilePlaying", scrollWhilePlaying ? "YES" : "NO"])
        assertPrompterShowsDemo(app)
        let heading = app.staticTexts["Welcome to Open Prompter"]
        let play = app.buttons["prompter.play"]
        XCTAssertTrue(play.waitForExistence(timeout: timeout))
        play.tap()
        sleep(2)
        let before = heading.frame.minY
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        let after = heading.frame.minY
        sleep(2)
        let later = heading.frame.minY
        XCTAssertTrue(play.label.contains("PAUSE"), "playback should keep running through a drag")
        return (before, after, later)
    }

    // MARK: - New script name

    /// Next stays disabled until a name is typed (the placeholder is not a name).
    func testNewScriptNextNeedsAName() {
        // Library on the app's own scripts folder (what paste / start typing
        // adopts), as in the field report.
        let app = launchApp(extraArguments: ["-pref.usesAppScriptsFolder", "YES"])
        let newButton = app.buttons["library.new"]
        guard newButton.waitForExistence(timeout: timeout) else {
            XCTFail("new-script button missing (identifier library.new)"); return
        }
        newButton.tap()
        let newScript = app.buttons["New Script…"]
        if newScript.waitForExistence(timeout: 3) { newScript.tap() }
        let alert = app.alerts["Name your script"]
        XCTAssertTrue(alert.waitForExistence(timeout: timeout))
        XCTAssertFalse(alert.buttons["Next"].isEnabled, "Next must be disabled with an empty name")
        alert.textFields.firstMatch.typeText("my-take")
        XCTAssertTrue(alert.buttons["Next"].isEnabled)
        alert.buttons["Cancel"].tap()
    }

    // MARK: - Error alert

    /// A failure message must reach the user. Voice tracking with a language
    /// whose on-device model is missing used to start, stop and say nothing.
    /// (Simulator: forcing an unsupported recognizer locale fails at start.)
    func testVoiceFailureShowsAnAlert() {
        let app = launchApp(extraArguments: ["-autoDemo", "-voiceLocale", "zz-ZZ", "-pref.voice.useSpeechAnalyzer", "NO"])
        assertPrompterShowsDemo(app)
        let voice = app.buttons["Start voice tracking"]
        XCTAssertTrue(voice.waitForExistence(timeout: timeout))
        voice.tap()
        allowSystemPromptsIfAny(app)
        let alert = app.alerts["Open Prompter"]
        XCTAssertTrue(alert.waitForExistence(timeout: timeout), "voice failure produced no visible message")
        alert.buttons["OK"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: timeout))
    }

    /// Speech / microphone permission prompts belong to SpringBoard.
    private func allowSystemPromptsIfAny(_ app: XCUIApplication) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<3 {
            let allow = springboard.buttons["Allow"]
            let ok = springboard.buttons["OK"]
            if allow.waitForExistence(timeout: 2) { allow.tap() } else if ok.exists { ok.tap() } else { break }
        }
    }

    // MARK: - Helpers

    private func assertPrompterShowsDemo(_ app: XCUIApplication) {
        let heading = app.staticTexts["Welcome to Open Prompter"]
        XCTAssertTrue(heading.waitForExistence(timeout: timeout), "demo script text did not render")
        XCTAssertTrue(app.buttons["Back to library"].exists)
    }

    private func playThenPause(_ app: XCUIApplication) {
        let play = app.buttons["prompter.play"]
        XCTAssertTrue(play.waitForExistence(timeout: timeout), "play button missing")
        XCTAssertEqual(play.label.contains("PLAY"), true, "expected PLAY, got \(play.label)")
        play.tap()

        let playing = NSPredicate(format: "label CONTAINS 'PAUSE'")
        expectation(for: playing, evaluatedWith: play)
        waitForExpectations(timeout: timeout)

        play.tap()
        let paused = NSPredicate(format: "label CONTAINS 'PLAY'")
        expectation(for: paused, evaluatedWith: play)
        waitForExpectations(timeout: timeout)
    }

    // MARK: - Recording combinations

    /// The gated picker row is a labelled row with its menu at the end.
    /// Touch the value like a finger does: on iOS 26 the button inside the
    /// row is listed but reported as not hittable.
    private func openMenu(_ row: XCUIElement) {
        XCTAssertTrue(row.waitForExistence(timeout: timeout))
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
    }

    private func openRecordingSettings(_ app: XCUIApplication) {
        assertPrompterShowsDemo(app)
        app.buttons["Back to library"].tap()
        let menu = app.buttons["library.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: timeout))
        menu.tap()
        app.buttons["Settings"].tap()
        let capture = app.staticTexts["camera & recording"].firstMatch
        XCTAssertTrue(capture.waitForExistence(timeout: timeout), "camera & recording row missing")
        capture.tap()
    }

    /// On iPhone 17 Pro Max, open gate cannot run at 60 fps: the 60 fps row
    /// is greyed out while open gate is picked, and open gate and cinematic
    /// are greyed out once 60 fps is picked with another shape. Starts from
    /// the defaults (open gate, 30 fps): prefs passed as launch arguments
    /// would override every write the screen makes.
    func testOpenGateAt60FpsIsGreyedOut() {
        let app = launchApp(extraArguments: ["-autoDemo", "-fakeCameraIPhone17ProMax"])
        openRecordingSettings(app)

        let framerate = app.buttons["settings.framerate"]
        XCTAssertTrue(framerate.waitForExistence(timeout: timeout), "framerate picker missing")
        openMenu(framerate)
        let sixty = app.buttons["60 fps — not with open gate"]
        XCTAssertTrue(sixty.waitForExistence(timeout: timeout), "60 fps row is not marked")
        XCTAssertFalse(sixty.isEnabled, "60 fps must be greyed out with open gate")
        app.buttons["30 fps"].tap()

        let aspect = app.buttons["settings.aspect"]
        openMenu(aspect)
        app.buttons["16:9 widescreen"].tap()
        openMenu(framerate)
        let sixtyNow = app.buttons["60 fps"]
        XCTAssertTrue(sixtyNow.waitForExistence(timeout: timeout))
        XCTAssertTrue(sixtyNow.isEnabled)
        sixtyNow.tap()

        // ... and greys out open gate and cinematic at 60 fps.
        openMenu(aspect)
        let openGate = app.buttons["open gate (full sensor) — 30 fps max"]
        XCTAssertTrue(openGate.waitForExistence(timeout: timeout), "open gate row is not marked at 60 fps")
        XCTAssertFalse(openGate.isEnabled)
        app.buttons["16:9 widescreen"].tap()

        let stabilization = app.buttons["settings.stabilization"]
        for _ in 0..<4 where !stabilization.isHittable { app.swipeUp() }
        openMenu(stabilization)
        let cinematic = app.buttons["cinematic — not at 60 fps"]
        XCTAssertTrue(cinematic.waitForExistence(timeout: timeout), "cinematic row is not marked at 60 fps")
        XCTAssertFalse(cinematic.isEnabled)
    }
}
