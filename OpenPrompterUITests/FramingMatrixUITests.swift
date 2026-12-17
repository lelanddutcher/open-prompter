//
//  FramingMatrixUITests.swift
//  OpenPrompterUITests
//
//  Simulator confidence for camera framing. With `-fakeCamera` the app
//  runs its real capture choice (on iPhone 17 Pro Max's measured formats),
//  its real preview-tile shaping and its real writer on synthetic frames
//  that carry an orientation pattern. Each case records a short take and
//  the app checks the saved file (see `FakeCameraVerifier`):
//
//    - the file's shape and size,
//    - that its upright first frame is not rotated or mirrored,
//    - that the preview tile had the file's shape.
//
//  The expected sizes below are the spec, written by hand from the format
//  list, not computed by app code.
//

import XCTest

final class FramingMatrixUITests: XCTestCase {

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    /// Expected playback size (what a player shows) on iPhone 17 Pro Max.
    /// Same for every hold: the shape is the file. Open gate is square on
    /// this sensor; at 60 fps open gate is clamped to 30 fps.
    private let expected: [String: [String: String]] = [
        "fps30": ["ratio16x9": "3840x2160", "vertical9x16": "2160x3840", "ratio4x3": "3840x2880",
                  "ratio1x1": "3840x3840", "openGate": "3840x3840"],
        "fps60": ["ratio16x9": "3840x2160", "vertical9x16": "2160x3840", "ratio4x3": "2880x2160",
                  "ratio1x1": "2160x2160", "openGate": "3840x3840"]
    ]

    func testUpright() { runMatrix(.portrait) }
    func testSidewaysLeft() { runMatrix(.landscapeLeft) }
    func testSidewaysRight() { runMatrix(.landscapeRight) }

    private func runMatrix(_ orientation: UIDeviceOrientation) {
        for fps in ["fps30", "fps60"] {
            for shape in ["ratio16x9", "vertical9x16", "ratio4x3", "ratio1x1", "openGate"] {
                let label = "\(shape) \(fps) \(orientation.rawValue)"
                XCUIDevice.shared.orientation = orientation
                let app = XCUIApplication()
                app.launchArguments = [
                    "-fakeCamera", "-autoDemo", "-skipPermissionPrimer",
                    "-pref.onboardingCompleted", "YES",
                    "-pref.coachMarkPlayShown", "YES",
                    "-pref.coachMarkMirrorShown", "YES",
                    "-pref.coachMarkCameraStyleShown", "YES",
                    "-pref.coachMarkFormatShown", "YES",
                    "-pref.camera.style", "pip",
                    "-pref.recording.aspect", shape,
                    "-pref.recording.framerate", fps,
                    "-pref.recording.resolution", "full",
                    "-pref.recording.mirrorVideo", "NO",
                    "-soakRecordSeconds", "3"
                ]
                app.launch()
                XCUIDevice.shared.orientation = orientation
                dismissSystemAlerts()

                let readout = app.descendants(matching: .any)["fake.verify"]
                XCTAssertTrue(readout.waitForExistence(timeout: 20), "\(label): no readout")
                let done = NSPredicate(format: "value BEGINSWITH 'PASS' OR value BEGINSWITH 'FAIL'")
                let result = XCTWaiter.wait(for: [expectation(for: done, evaluatedWith: readout)], timeout: 60)
                let value = readout.value as? String ?? ""
                XCTAssertEqual(result, .completed, "\(label): no verdict (\(value))")
                XCTAssertTrue(value.hasPrefix("PASS"), "\(label): \(value)")
                let want = expected[fps]![shape]!
                XCTAssertTrue(value.contains("file=\(want)"), "\(label): want \(want), got \(value)")

                // The preview as LAID OUT on screen (screenshots of a
                // sideways simulator come back clipped and turned, so they
                // cannot be measured). The preview layer fills this frame.
                let tile = app.descendants(matching: .any)["fake.tile"].value as? String ?? ""
                let n = tile.split(separator: " ").compactMap { Double($0) }
                if n.count == 6, n[2] > 0, n[3] > 0 {
                    let parts = want.split(separator: "x").compactMap { Double($0) }
                    let file = parts[0] / parts[1]
                    XCTAssertEqual(n[2] / n[3], file, accuracy: file * 0.03,
                                   "\(label): tile \(Int(n[2]))x\(Int(n[3])) is not the file's shape")
                    XCTAssertTrue(n[0] >= 0 && n[1] >= 0 && n[0] + n[2] <= n[4] + 1 && n[1] + n[3] <= n[5] + 1,
                                  "\(label): tile \(tile) is not fully on screen")
                } else {
                    XCTFail("\(label): no tile frame (\(tile))")
                }
                let screenshot = app.screenshot()

                let shot = XCTAttachment(screenshot: screenshot)
                shot.name = label
                shot.lifetime = .keepAlways
                add(shot)
                app.terminate()
            }
        }
    }

    /// A permission alert left up by an earlier test in the same simulator
    /// run would cover the screen (the system keeps it after the app quits).
    private func dismissSystemAlerts() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["Allow", "OK", "Allow While Using App"] {
            let button = springboard.alerts.buttons[label]
            if button.waitForExistence(timeout: 1) { button.tap() }
        }
    }
}
