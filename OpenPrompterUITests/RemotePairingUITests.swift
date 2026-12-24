//
//  RemotePairingUITests.swift
//  OpenPrompterUITests
//
//  The iPhone's half of the pairing check. `scripts/remote-pairing/run.sh`
//  runs it against the real Mac app: it walks from a fresh install to the
//  remote control, finds the Mac over Bonjour, types its code and drives it.
//  The script judges the Mac's half by what the Mac app shows.
//
//  The two halves take turns through files in one folder: `say` leaves a
//  note for the script, `hear` waits for one from it. Without that folder
//  (Xcode, CI) the test skips.
//

import XCTest

final class RemotePairingUITests: XCTestCase {

    private let timeout: TimeInterval = 30
    private var folder: URL!
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    func testPhoneFindsPairsWithAndControlsTheMac() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["REMOTE_PAIRING_DIR"], let mac = environment["REMOTE_PAIRING_MAC"] else {
            throw XCTSkip("needs the Mac app: run scripts/remote-pairing/run.sh")
        }
        folder = URL(fileURLWithPath: path)
        app = XCUIApplication()
        app.launchArguments = ["-skipPermissionPrimer", "-deviceRemoteName", "iPhone"]
        app.launch()

        openRemoteControl()
        let row = app.buttons[mac]
        XCTAssertFalse(row.waitForExistence(timeout: 4), "the Mac is listed while its switch is off")
        say("not-listed")

        // Found over Bonjour, then a wrong code.
        let codes = try hear("codes").split(separator: " ").map(String.init)
        XCTAssertTrue(row.waitForExistence(timeout: timeout), "the Mac did not appear in the list")
        say("found")
        row.tap()
        type(code: codes[0], for: mac)
        XCTAssertTrue(codeAlert(mac).waitForExistence(timeout: timeout), "a wrong code must ask again")
        XCTAssertFalse(app.buttons["Disconnect"].exists)
        say("wrong-code-refused")

        // The right code.
        _ = try hear("wrong-code-checked")
        type(code: codes[1], for: mac)
        XCTAssertTrue(app.buttons["Disconnect"].waitForExistence(timeout: timeout), "the right code did not connect")
        say("paired")

        // Drive the script the Mac opens now.
        _ = try hear("script-open")
        tap("Play")
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: timeout), "the Mac did not report playing")
        say("play")
        _ = try hear("play-checked")
        tap("Pause")
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: timeout), "the Mac did not report a pause")
        say("pause")
        _ = try hear("pause-checked")
        tap("Faster")
        tap("Faster")
        say("faster")
        _ = try hear("faster-checked")
        tap("Back to take start")
        say("back-to-start")

        // "New code" on the Mac: cut off, and the old code is worth nothing.
        let newCode = try hear("new-code")
        XCTAssertTrue(app.staticTexts["Lost the connection to \(mac)."].waitForExistence(timeout: timeout),
                      "a new code must end the connection")
        say("cut-off")
        XCTAssertTrue(row.waitForExistence(timeout: timeout), "the Mac did not come back to the list")
        row.tap()   // tries the remembered code first
        XCTAssertTrue(codeAlert(mac).waitForExistence(timeout: timeout), "the old code must be refused")
        say("old-code-refused")
        _ = try hear("old-code-checked")
        type(code: newCode, for: mac)
        XCTAssertTrue(app.buttons["Disconnect"].waitForExistence(timeout: timeout), "the new code did not connect")
        say("paired-again")

        // The Mac's switch goes off.
        _ = try hear("switched-off")
        XCTAssertTrue(app.staticTexts["Lost the connection to \(mac)."].waitForExistence(timeout: timeout),
                      "the switch must end the connection")
        XCTAssertTrue(row.waitForNonExistence(timeout: timeout), "the Mac is still listed after its switch went off")
        say("gone")
    }

    // MARK: - Steps

    /// Fresh install to the list of devices, as a new customer gets there.
    /// Settings is in the library's menu, and the library opens once there
    /// is a script: the demo script is the shortest way.
    private func openRemoteControl() {
        tap("next")
        tap("next")
        tap("$ pick my folder")
        tap("try the demo script")
        tap("Back to library")
        tap("library.menu")
        tap("Settings")
        tap("other devices")
        tap("control another device")
        XCTAssertTrue(app.navigationBars["remote control"].waitForExistence(timeout: timeout))
    }

    /// First button whose label starts with `label` (rows read their
    /// subtitle too), or whose identifier is `label`.
    private func tap(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let match = NSPredicate(format: "identifier == %@ OR label BEGINSWITH %@", label, label)
        let button = app.buttons.matching(match).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: timeout), "no button \(label)", file: file, line: line)
        button.tap()
    }

    private func codeAlert(_ mac: String) -> XCUIElement { app.alerts["Code for \(mac)"] }

    private func type(code: String, for mac: String) {
        let alert = codeAlert(mac)
        XCTAssertTrue(alert.waitForExistence(timeout: timeout), "the phone did not ask for a code")
        alert.textFields.firstMatch.typeText(code)
        alert.buttons["Connect"].tap()
        // The same alert may come back at once, empty: it was refused.
        _ = alert.waitForNonExistence(timeout: 3)
    }

    // MARK: - Taking turns with the script

    private func say(_ step: String) {
        let picture = XCUIScreen.main.screenshot().pngRepresentation
        try? picture.write(to: folder.appendingPathComponent("phone-\(step).png"))
        FileManager.default.createFile(atPath: folder.appendingPathComponent("phone-\(step)").path, contents: Data())
    }

    private func hear(_ step: String) throws -> String {
        let note = folder.appendingPathComponent("mac-\(step)")
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline {
            if let text = try? String(contentsOf: note, encoding: .utf8) { return text }
            usleep(100_000)
        }
        XCTFail("no word from the Mac: \(step)")
        throw CancellationError()
    }
}
