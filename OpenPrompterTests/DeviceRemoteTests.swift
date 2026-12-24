//
//  DeviceRemoteTests.swift
//  OpenPrompterTests
//
//  One device controlling another: the wire format, pairing keys, and a
//  real TLS-PSK round trip over loopback (right code, wrong code).
//

import Network
import XCTest
@testable import OpenPrompter

final class DeviceRemoteProtocolTests: XCTestCase {

    // MARK: - Framing

    func testRoundTripEveryMessageKind() throws {
        var status = PrompterStatus()
        status.scriptTitle = "Launch video"
        status.sections = ["Cold open", "The fix"]
        status.currentSection = 1
        status.progress = 0.4
        status.isPlaying = true
        status.speed = 48
        status.recordingAvailable = true
        status.recordingStartedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let messages: [DeviceRemoteMessage] = [
            .hello(version: 1, name: "Leland's MacBook Pro"),
            .event(.playPause),
            .event(.dropMarker),
            .jumpToSection(3),
            .status(status),
            .status(.idle),
            .refused("Update both devices."),
        ]
        var decoder = DeviceRemoteFrameDecoder()
        var stream = Data()
        for message in messages { stream.append(try DeviceRemoteFraming.encode(message)) }
        XCTAssertEqual(try decoder.append(stream), messages)
    }

    func testFrameSplitAcrossChunks() throws {
        let frame = try DeviceRemoteFraming.encode(.event(.speedUp))
        var decoder = DeviceRemoteFrameDecoder()
        var received: [DeviceRemoteMessage] = []
        for byte in frame {
            received += try decoder.append(Data([byte]))
        }
        XCTAssertEqual(received, [.event(.speedUp)])
    }

    func testPartialFrameWaitsForTheRest() throws {
        let frame = try DeviceRemoteFraming.encode(.jumpToSection(2))
        var decoder = DeviceRemoteFrameDecoder()
        XCTAssertEqual(try decoder.append(frame.prefix(5)), [])
        XCTAssertEqual(try decoder.append(frame.dropFirst(5)), [.jumpToSection(2)])
    }

    func testOversizedFrameIsRejected() {
        var decoder = DeviceRemoteFrameDecoder()
        let huge = UInt32(DeviceRemote.maxFrameLength + 1).bigEndian
        let header = withUnsafeBytes(of: huge) { Data($0) }
        XCTAssertThrowsError(try decoder.append(header))
    }

    func testGarbageIsRejected() {
        var decoder = DeviceRemoteFrameDecoder()
        let body = Data("not json".utf8)
        var length = UInt32(body.count).bigEndian
        var frame = Data(bytes: &length, count: 4)
        frame.append(body)
        XCTAssertThrowsError(try decoder.append(frame))
    }

    // MARK: - Pairing

    func testCodesAreSixDigits() {
        for _ in 0..<50 {
            XCTAssertTrue(DeviceRemotePairing.isValid(DeviceRemotePairing.newCode()))
        }
        XCTAssertFalse(DeviceRemotePairing.isValid("12345"))
        XCTAssertFalse(DeviceRemotePairing.isValid("12a456"))
        XCTAssertFalse(DeviceRemotePairing.isValid("١٢٣٤٥٦"))   // non-ASCII digits
    }

    func testKeyIsDeterministicAndCodeSpecific() {
        let a = DeviceRemotePairing.preSharedKey(for: "123456")
        XCTAssertEqual(a, DeviceRemotePairing.preSharedKey(for: "123456"))
        XCTAssertNotEqual(a, DeviceRemotePairing.preSharedKey(for: "123457"))
        XCTAssertEqual(a.count, 32)
    }

    func testStatusRecordingFlag() {
        var status = PrompterStatus()
        XCTAssertFalse(status.isRecording)
        status.recordingStartedAt = .now
        XCTAssertTrue(status.isRecording)
    }
}

/// A real listener and connection on 127.0.0.1, no Bonjour.
@MainActor
final class DeviceRemoteLoopbackTests: XCTestCase {

    private func waitUntil(
        _ timeout: TimeInterval = 10,
        _ condition: @MainActor () -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return condition()
    }

    private func startHost(code: String) async throws -> (DeviceRemoteHost, DeviceRemotePeer) {
        let host = DeviceRemoteHost(codeAccount: nil, code: code)
        host.start(advertise: false)
        let ready = await waitUntil { host.port != nil }
        let port = try XCTUnwrap(host.port, "listener never became ready (\(host.state))")
        XCTAssertTrue(ready)
        let peer = DeviceRemotePeer(name: "Test prompter", endpoint: .hostPort(host: "127.0.0.1", port: port))
        return (host, peer)
    }

    func testRightCodeConnectsAndDeliversEventsAndStatus() async throws {
        let (host, peer) = try await startHost(code: "424242")
        defer { host.stop() }
        let bus = RemoteEventBus()
        var jumped: [Int] = []
        host.attach(bus: bus) { jumped.append($0) }
        var status = PrompterStatus()
        status.scriptTitle = "Launch video"
        status.sections = ["Cold open", "The fix"]
        host.update(status)

        let controller = DeviceRemoteController(remembersCodes: false)
        controller.connect(to: peer, code: "424242")
        let connected = await waitUntil { controller.state == .connected("Test prompter") }
        XCTAssertTrue(connected, "state: \(controller.state)")
        XCTAssertEqual(controller.status.scriptTitle, "Launch video")
        XCTAssertEqual(host.controllers.count, 1)

        // Events reach the prompter's bus in order.
        var received: [RemoteEvent] = []
        let listener = Task { @MainActor in
            for await event in bus.events {
                received.append(event)
                if received.count == 2 { break }
            }
        }
        controller.send(.playPause)
        controller.send(.nextSection)
        controller.jumpToSection(1)
        let gotEvents = await waitUntil { received.count == 2 && jumped == [1] }
        listener.cancel()
        XCTAssertTrue(gotEvents, "received \(received), jumped \(jumped)")
        XCTAssertEqual(received, [.playPause, .nextSection])

        // Status changes flow back.
        status.isPlaying = true
        status.currentSection = 1
        host.update(status)
        let updated = await waitUntil { controller.status.isPlaying && controller.status.currentSection == 1 }
        XCTAssertTrue(updated)

        controller.disconnect()
        let gone = await waitUntil { host.controllers.isEmpty }
        XCTAssertTrue(gone)
    }

    func testWrongCodeIsRefusedAndAsksForTheCode() async throws {
        let (host, peer) = try await startHost(code: "111111")
        defer { host.stop() }
        let bus = RemoteEventBus()
        host.attach(bus: bus) { _ in }

        let controller = DeviceRemoteController(remembersCodes: false)
        controller.connect(to: peer, code: "222222")
        let refused = await waitUntil {
            if case .needsCode = controller.state { return true }
            if case .failed = controller.state { return true }
            return false
        }
        XCTAssertTrue(refused, "state: \(controller.state)")
        XCTAssertEqual(controller.state, .needsCode("Test prompter"))
        XCTAssertTrue(host.controllers.isEmpty)
        XCTAssertNil(controller.status.scriptTitle)
    }

    func testResetCodeDisconnectsPairedController() async throws {
        let (host, peer) = try await startHost(code: "333333")
        defer { host.stop() }
        let controller = DeviceRemoteController(remembersCodes: false)
        controller.connect(to: peer, code: "333333")
        let connected = await waitUntil { controller.state == .connected("Test prompter") }
        XCTAssertTrue(connected)

        host.resetCode()
        let dropped = await waitUntil {
            if case .connected = controller.state { return false }
            return true
        }
        XCTAssertTrue(dropped)
        XCTAssertNotEqual(host.code, "333333")
    }

    func testEventsBeforeHelloAreIgnored() async throws {
        // A raw TLS client that skips hello: its events must not reach the bus.
        let (host, peer) = try await startHost(code: "555555")
        defer { host.stop() }
        let bus = RemoteEventBus()
        host.attach(bus: bus) { _ in }
        var received: [RemoteEvent] = []
        let listener = Task { @MainActor in
            for await event in bus.events { received.append(event) }
        }
        defer { listener.cancel() }

        let raw = DeviceRemoteConnection(NWConnection(to: peer.endpoint, using: .deviceRemote(code: "555555")))
        var ready = false
        raw.start { event in if case .ready = event { ready = true } }
        let isReady = await waitUntil { ready }
        XCTAssertTrue(isReady)
        raw.send(.event(.recordToggle))
        try? await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(received, [])
        raw.close()
    }

    /// Once four devices have greeted, a fifth does not get through the
    /// handshake. Connections that have not greeted take no place; their own
    /// limit is in DeviceRemoteGateTests.
    func testAtMostFourPairedDevices() async throws {
        let (host, peer) = try await startHost(code: "666666")
        defer { host.stop() }
        var ready = 0
        var guests: [DeviceRemoteConnection] = []
        defer { guests.forEach { $0.close() } }
        for number in 1...4 {
            let guest = DeviceRemoteConnection(NWConnection(to: peer.endpoint, using: .deviceRemote(code: "666666")))
            guests.append(guest)
            guest.start { event in if case .ready = event { ready += 1 } }
            let isReady = await waitUntil { ready == number }
            XCTAssertTrue(isReady, "connection \(number)")
            guest.send(.hello(version: DeviceRemote.protocolVersion, name: "Guest \(number)"))
        }
        let allIn = await waitUntil { host.controllers.count == 4 }
        XCTAssertTrue(allIn, "\(host.controllers)")

        let fifth = DeviceRemoteConnection(NWConnection(to: peer.endpoint, using: .deviceRemote(code: "666666")))
        defer { fifth.close() }
        var fifthReady = false, fifthClosed = false
        fifth.start { event in
            if case .ready = event { fifthReady = true }
            if case .closed = event { fifthClosed = true }
        }
        _ = await waitUntil(3) { fifthReady || fifthClosed }
        XCTAssertFalse(fifthReady, "a fifth device must not be accepted while four are paired")
        XCTAssertEqual(host.controllers.count, 4, "the first four stay connected")
    }
}
