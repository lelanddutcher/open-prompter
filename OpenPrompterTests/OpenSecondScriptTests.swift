//
//  OpenSecondScriptTests.swift
//  OpenPrompterTests
//
//  On the Mac a script can be dropped on the window while another is open.
//

import XCTest
@testable import OpenPrompter

@MainActor
final class OpenSecondScriptTests: XCTestCase {

    private func script(_ name: String) -> ScriptFile {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        return ScriptFile(id: url, name: name, mtime: .now, downloadState: .current)
    }

    func testASecondScriptReplacesTheOpenOne() async throws {
        let last = Prefs.lastFileURL
        defer { Prefs.lastFileURL = last }
        let state = AppState()
        let first = script("first.md"), second = script("second.md")

        state.open(first)
        XCTAssertFalse(state.isPrompterReplaced(first))
        XCTAssertTrue(state.isPrompterReplaced(second), "opening it means replacing the first")

        state.open(second)
        for _ in 0..<100 where state.isPrompterReplaced(second) {
            try await Task.sleep(for: .milliseconds(20))
        }
        guard case .prompter(let file) = state.route else { return XCTFail("no prompter: \(state.route)") }
        XCTAssertEqual(file.id, second.id)
        XCTAssertTrue(state.isPrompterReplaced(first), "the first prompter leaves the camera alone when it goes")
    }
}
