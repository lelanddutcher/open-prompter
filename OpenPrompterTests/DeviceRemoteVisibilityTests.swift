//
//  DeviceRemoteVisibilityTests.swift
//  OpenPrompterTests
//
//  "Waiting for a device" must be true: when the system does not announce
//  the prompter (local network access refused or not answered yet), the
//  settings screen says so and says what to allow.
//

import Network
import XCTest
@testable import OpenPrompter

@MainActor
final class DeviceRemoteVisibilityTests: XCTestCase {

    func testSettingsSaysWhenNoDeviceCanFindThisOne() {
        let hidden = DeviceRemoteSettingsView.hostStateText(.advertising, connected: false, hidden: true)
        XCTAssertTrue(hidden.contains("Local Network"), hidden)
        XCTAssertFalse(hidden.contains("Waiting"), hidden)
        XCTAssertTrue(DeviceRemoteSettingsView.hostStateText(.advertising, connected: false, hidden: false)
            .hasPrefix("Waiting for a device"))
        XCTAssertEqual(DeviceRemoteSettingsView.hostStateText(.advertising, connected: true, hidden: true), "Connected.")
        XCTAssertEqual(DeviceRemoteSettingsView.hostStateText(.failed("no"), connected: false, hidden: false), "Not available: no")
    }

    /// Real Bonjour: an announced prompter is never called hidden, also
    /// after a new code restarts the listener.
    func testAnnouncedPrompterIsNotHidden() async throws {
        let host = DeviceRemoteHost(codeAccount: nil, code: "424242")
        host.start()
        defer { host.stop() }
        host.resetCode()
        try await Task.sleep(for: .seconds(6))
        XCTAssertEqual(host.state, .advertising)
        XCTAssertFalse(host.isHidden)
    }

    /// A wrong code must end in the question for the code, also when the
    /// prompter was found by its Bonjour name (one name, many addresses).
    /// It used to stay on "Connecting…" for ever; only the loopback path,
    /// one plain address, reported the refusal.
    func testWrongCodeOverBonjourAsksAgainAndTheRightOneConnects() async throws {
        let host = DeviceRemoteHost(codeAccount: nil, code: "424242")
        host.start()
        defer { host.stop() }
        try await waitUntil("announced") { host.announcedEndpoint != nil }
        let peer = DeviceRemotePeer(name: "Test prompter", endpoint: try XCTUnwrap(host.announcedEndpoint))
        let controller = DeviceRemoteController(remembersCodes: false)
        defer { controller.disconnect() }

        controller.connect(to: peer, code: "424243")
        try await waitUntil("asks again") { controller.state == .needsCode("Test prompter") }
        XCTAssertEqual(host.controllers, [])

        controller.submitCode("424242")
        try await waitUntil("connected") { controller.state == .connected("Test prompter") }
        XCTAssertEqual(host.controllers.count, 1)
    }

    private func waitUntil(_ what: String, _ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("never: \(what)")
        throw CancellationError()
    }

    /// Without Bonjour (loopback tests) there is nothing to be hidden from.
    func testUnannouncedPrompterIsNotCalledHidden() async throws {
        let host = DeviceRemoteHost(codeAccount: nil, code: "424242")
        host.start(advertise: false)
        defer { host.stop() }
        try await Task.sleep(for: .seconds(5))
        XCTAssertFalse(host.isHidden)
    }
}
