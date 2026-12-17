//
//  PrompterDefaultsCarryOverTests.swift
//  OpenPrompterTests
//
//  Field report: "the speed and font size keep resetting to default each
//  time I use the app". Speed and size set in the prompter must be what
//  the next script opens with.
//

import XCTest
@testable import OpenPrompter

@MainActor
final class PrompterDefaultsCarryOverTests: XCTestCase {
    private var savedSpeed = 0.0
    private var savedFont = 0.0

    override func setUp() {
        super.setUp()
        savedSpeed = Prefs.defaultSpeed
        savedFont = Prefs.defaultFont
    }

    override func tearDown() {
        Prefs.defaultSpeed = savedSpeed
        Prefs.defaultFont = savedFont
        super.tearDown()
    }

    private func makeViewModel() -> PrompterViewModel {
        let url = URL(fileURLWithPath: "/tmp/open-prompter-test-\(UUID().uuidString).md")
        return PrompterViewModel(file: ScriptFile(id: url, name: url.lastPathComponent, mtime: .now, downloadState: .current))
    }

    func testSliderSpeedAndSizeCarryToTheNextScript() {
        let first = makeViewModel()
        first.setSpeed(72)
        first.setFontSize(88)
        let next = makeViewModel()
        XCTAssertEqual(next.speed, 72, accuracy: 0.001)
        XCTAssertEqual(next.fontSize, 88, accuracy: 0.001)
    }

    func testRemoteSpeedStepsCarryOver() {
        let first = makeViewModel()
        first.setSpeed(50)
        first.handleRemoteEvent(.speedUp)
        XCTAssertEqual(makeViewModel().speed, 55, accuracy: 0.001)
    }

    func testClampedValueIsWhatPersists() {
        makeViewModel().setSpeed(999)
        XCTAssertEqual(Prefs.defaultSpeed, 200, accuracy: 0.001)
    }
}
