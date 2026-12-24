//
//  DeviceRemoteGateTests.swift
//  OpenPrompterTests
//
//  How many connections the prompter takes, how long an unfinished one may
//  stay, and the wait after several wrong codes: first the rules alone,
//  then over loopback. A paired device gets in all the time.
//

import Network
import XCTest
@testable import OpenPrompter

final class DeviceRemoteGateRuleTests: XCTestCase {

    private let a = DeviceRemoteGate.Address([192, 168, 1, 10])
    private let b = DeviceRemoteGate.Address([192, 168, 1, 11])

    func testPauseAfterSeveralWrongCodesOnlyForThatAddress() {
        var gate = DeviceRemoteGate()
        for _ in 1..<gate.limits.wrongCodes { gate.wrongCode(from: a, now: 100) }
        XCTAssertEqual(gate.wait(for: a, now: 100), 0)
        gate.wrongCode(from: a, now: 100)
        XCTAssertEqual(gate.wait(for: a, now: 100), gate.limits.pause)
        XCTAssertEqual(gate.wait(for: b, now: 100), 0)
        XCTAssertEqual(gate.wait(for: a, now: 110), gate.limits.pause - 10)
        XCTAssertEqual(gate.wait(for: a, now: 100 + gate.limits.pause), 0)
    }

    func testAFewTypingMistakesDoNotAddUpForEver() {
        var gate = DeviceRemoteGate()
        for round in 0..<20 {
            gate.wrongCode(from: a, now: Double(round) * 700)
        }
        XCTAssertEqual(gate.wait(for: a, now: 19 * 700), 0)
    }

    func testTheRightCodeClearsTheCount() {
        var gate = DeviceRemoteGate()
        for _ in 0..<3 {
            for _ in 1..<gate.limits.wrongCodes { gate.wrongCode(from: a, now: 0) }
            gate.greeted(from: a)
        }
        XCTAssertEqual(gate.wait(for: a, now: 0), 0)
    }

    /// Changing the address does not help, and it does not hold up a device
    /// that was paired before.
    func testManyAddressesTogetherPauseOnlyDevicesNeverPaired() {
        var gate = DeviceRemoteGate()
        gate.greeted(from: b)
        for number in 0..<gate.limits.wrongCodesTogether {
            gate.wrongCode(from: DeviceRemoteGate.Address([10, 0, 0, UInt8(number)]), now: 50)
        }
        XCTAssertEqual(gate.wait(for: a, now: 50), gate.limits.pause)
        XCTAssertEqual(gate.wait(for: b, now: 50), 0)
    }

    func testAddressLeavesOutPortAndInterface() throws {
        let port = NWEndpoint.Port(rawValue: 1234)!
        let other = NWEndpoint.Port(rawValue: 999)!
        let plain = try XCTUnwrap(IPv6Address("fe80::1"))
        XCTAssertEqual(DeviceRemoteGate.address(of: .hostPort(host: .ipv6(plain), port: port)),
                       DeviceRemoteGate.address(of: .hostPort(host: "fe80::1%lo0", port: other)))
        XCTAssertEqual(DeviceRemoteGate.address(of: .hostPort(host: "::ffff:10.0.0.1", port: port)),
                       DeviceRemoteGate.address(of: .hostPort(host: "10.0.0.1", port: port)))
    }
}

@MainActor
final class DeviceRemoteGateLoopbackTests: XCTestCase {

    private var host: DeviceRemoteHost!
    private var open: [NWConnection] = []

    override func tearDown() async throws {
        open.forEach { $0.cancel() }
        open = []
        host?.stop()
        host = nil
    }

    // MARK: - Unfinished connections

    /// Silent connections take no controller's place, stay few, and end.
    func testSilentConnectionsDoNotKeepAPairedDeviceOut() async throws {
        var limits = DeviceRemoteGate.Limits()
        limits.greeting = 3
        try await start(limits)
        for _ in 0..<30 { try connectSilently() }
        try await waitUntil("silent ones arrive") { host.unfinishedCount == limits.unfinished }

        let owner = try controller(code: "424242")
        try await waitUntil("the paired device gets in") { owner.isIn }
        XCTAssertLessThanOrEqual(host.unfinishedCount, limits.unfinished)
        try await waitUntil("silent ones end") { host.unfinishedCount == 0 }
        XCTAssertTrue(owner.isIn)
        owner.controller.disconnect()
    }

    /// The right code without a greeting does not hold a connection open.
    func testAConnectionThatNeverGreetsEnds() async throws {
        var limits = DeviceRemoteGate.Limits()
        limits.greeting = 1
        try await start(limits)
        let guest = guest()
        var isReady = false, isClosed = false
        guest.start { event in
            if case .ready = event { isReady = true }
            if case .closed = event { isClosed = true }
        }
        try await waitUntil("handshake") { isReady }
        XCTAssertEqual(host.controllers, [])
        try await waitUntil("closed") { isClosed }
        XCTAssertEqual(host.unfinishedCount, 0)
    }

    /// Five devices finish the handshake while no place is taken yet: four
    /// get one, the fifth hears why not.
    func testPlacesAreGivenAtTheGreeting() async throws {
        try await start()
        var ready = 0, answers = 0, refusals = 0
        let guests = (0..<5).map { _ in guest() }
        for guest in guests {
            guest.start { event in
                switch event {
                case .ready: ready += 1
                case .message(.status): answers += 1
                case .message(.refused): refusals += 1
                default: break
                }
            }
        }
        try await waitUntil("all five have the code") { ready == 5 }
        for (number, guest) in guests.enumerated() {
            guest.send(.hello(version: DeviceRemote.protocolVersion, name: "Guest \(number)"))
        }
        try await waitUntil("all five are answered") { answers + refusals == 5 }
        XCTAssertEqual(answers, 4)
        XCTAssertEqual(host.controllers.count, 4)
        guests.forEach { $0.close() }
    }

    // MARK: - Wrong codes

    /// After several wrong codes the next try waits; the right code then
    /// gets in without typing it again.
    func testWrongCodesAreSlowedAndTheRightOneStillGetsIn() async throws {
        var limits = DeviceRemoteGate.Limits()
        limits.wrongCodes = 3
        limits.pause = 3
        try await start(limits)
        for number in 1...3 { try await typeWrongCode(number) }

        let asked = Date()
        let next = try controller(code: "424242")
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertFalse(next.isIn, "the next try must wait")
        try await waitUntil("the right code gets in after the wait") { next.isIn }
        XCTAssertGreaterThan(Date().timeIntervalSince(asked), 2)
        next.controller.disconnect()
    }

    /// Someone else types wrong codes without a break (127.0.0.1). The
    /// owner's device (::1) comes and goes as if nobody did.
    func testAPairedDeviceGetsInWhileSomeoneElseGuesses() async throws {
        var limits = DeviceRemoteGate.Limits()
        limits.wrongCodes = 3
        limits.wrongCodesTogether = 6
        limits.pause = 60
        limits.greeting = 60
        try await start(limits)
        let first = try controller(code: "424242", host: "::1")
        try await waitUntil("paired") { first.isIn }
        first.controller.disconnect()
        try await waitUntil("left") { host.controllers.isEmpty }

        for number in 1...3 { try await typeWrongCode(number) }
        for _ in 0..<30 { connect(code: "999999") }
        try await waitUntil("guesses pile up") { host.unfinishedCount == limits.unfinished }

        for _ in 0..<3 {
            let asked = Date()
            let owner = try controller(code: "424242", host: "::1")
            try await waitUntil("the owner gets in") { owner.isIn }
            XCTAssertLessThan(Date().timeIntervalSince(asked), 5)
            owner.controller.disconnect()
            try await waitUntil("left") { host.controllers.isEmpty }
        }
    }

    // MARK: - Helpers

    @MainActor
    private struct Remote {
        let controller: DeviceRemoteController
        var isIn: Bool { controller.state == .connected("Test prompter") }
    }

    private func start(_ limits: DeviceRemoteGate.Limits = .init()) async throws {
        host = DeviceRemoteHost(codeAccount: nil, code: "424242", limits: limits)
        host.start(advertise: false)
        try await waitUntil("listening") { host.port != nil }
    }

    private func endpoint(_ address: NWEndpoint.Host = "127.0.0.1") throws -> NWEndpoint {
        .hostPort(host: address, port: try XCTUnwrap(host.port))
    }

    private func controller(code: String, host address: NWEndpoint.Host = "127.0.0.1") throws -> Remote {
        let controller = DeviceRemoteController(remembersCodes: false)
        controller.connect(to: DeviceRemotePeer(name: "Test prompter", endpoint: try endpoint(address)), code: code)
        return Remote(controller: controller)
    }

    private func typeWrongCode(_ number: Int) async throws {
        let guess = try controller(code: String(format: "%06d", number))
        try await waitUntil("wrong code \(number) is refused") { guess.controller.state == .needsCode("Test prompter") }
    }

    private func guest() -> DeviceRemoteConnection {
        DeviceRemoteConnection(NWConnection(
            to: .hostPort(host: "127.0.0.1", port: host.port!), using: .deviceRemote(code: "424242")
        ))
    }

    private func connectSilently() throws {
        let connection = NWConnection(to: try endpoint(), using: .tcp)
        connection.start(queue: .main)
        open.append(connection)
    }

    private func connect(code: String) {
        let connection = NWConnection(
            to: .hostPort(host: "127.0.0.1", port: host.port!), using: .deviceRemote(code: code)
        )
        connection.start(queue: .main)
        open.append(connection)
    }

    private func waitUntil(_ what: String, _ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("never: \(what)")
        throw CancellationError()
    }
}
