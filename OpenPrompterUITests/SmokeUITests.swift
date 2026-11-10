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
}
