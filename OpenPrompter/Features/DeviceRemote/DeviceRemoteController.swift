//
//  DeviceRemoteController.swift
//  OpenPrompter
//
//  The controlling side: find prompters nearby over Bonjour, connect with
//  the pairing code, send remote actions, and mirror the prompter's status.
//  A code that worked is remembered per prompter, so the next connection
//  needs no typing.
//

import Foundation
import Network
import Observation

struct DeviceRemotePeer: Identifiable, Hashable {
    let name: String
    let endpoint: NWEndpoint
    var id: String { name }
}

@MainActor
@Observable
final class DeviceRemoteController {

    enum State: Equatable {
        case disconnected
        case connecting(String)
        case connected(String)
        /// A pairing code is needed (none saved, or the saved one failed).
        case needsCode(String)
        case failed(String)
    }

    private(set) var peers: [DeviceRemotePeer] = []
    private(set) var state: State = .disconnected
    private(set) var status: PrompterStatus = .idle
    private(set) var isBrowsing = false

    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var connection: DeviceRemoteConnection?
    @ObservationIgnored private var pendingPeer: DeviceRemotePeer?
    @ObservationIgnored private let remembersCodes: Bool

    init(remembersCodes: Bool = true) {
        self.remembersCodes = remembersCodes
    }

    // MARK: - Discovery

    func startBrowsing() {
        guard browser == nil else { return }
        let parameters = NWParameters()
        parameters.includePeerToPeer = true
        let browser = NWBrowser(
            for: .bonjour(type: DeviceRemote.serviceType, domain: nil),
            using: parameters
        )
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated { self?.updatePeers(results) }
        }
        browser.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                if case .failed = state {
                    self?.browser?.cancel()
                    self?.browser = nil
                    self?.isBrowsing = false
                }
            }
        }
        browser.start(queue: .main)
        self.browser = browser
        isBrowsing = true
    }

    func stopBrowsing() {
        browser?.cancel()
        browser = nil
        isBrowsing = false
    }

    private func updatePeers(_ results: Set<NWBrowser.Result>) {
        let ownName = DeviceRemoteIdentity.localName
        peers = results.compactMap { result in
            guard case .service(let name, _, _, _) = result.endpoint else { return nil }
            // Don't offer to control yourself.
            if name == ownName, DeviceRemoteHost.shared.state == .advertising { return nil }
            return DeviceRemotePeer(name: name, endpoint: result.endpoint)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: - Connection

    /// Connect with the remembered code, or ask for one.
    func connect(to peer: DeviceRemotePeer) {
        if remembersCodes, let saved = DeviceRemoteKeychain.string(for: Self.account(peer.name)) {
            connect(to: peer, code: saved)
        } else {
            pendingPeer = peer
            state = .needsCode(peer.name)
        }
    }

    func connect(to peer: DeviceRemotePeer, code: String) {
        disconnect()
        pendingPeer = peer
        state = .connecting(peer.name)
        let connection = DeviceRemoteConnection(
            NWConnection(to: peer.endpoint, using: .deviceRemote(code: code))
        )
        self.connection = connection
        connection.start { [weak self, weak connection] event in
            guard let self, let connection, connection === self.connection else { return }
            self.handle(event, peer: peer, code: code)
        }
    }

    /// The code entry sheet's submit.
    func submitCode(_ code: String) {
        guard let peer = pendingPeer else { return }
        connect(to: peer, code: code)
    }

    func disconnect() {
        connection?.close()
        connection = nil
        status = .idle
        if case .connected = state { state = .disconnected }
        if case .connecting = state { state = .disconnected }
    }

    /// Forget the saved code for a prompter.
    func forget(_ peerName: String) {
        DeviceRemoteKeychain.set(nil, for: Self.account(peerName))
    }

    // MARK: - Actions

    func send(_ event: RemoteEvent) {
        connection?.send(.event(event))
    }

    func jumpToSection(_ index: Int) {
        connection?.send(.jumpToSection(index))
    }

    // MARK: - Events

    private func handle(_ event: DeviceRemoteConnection.Event, peer: DeviceRemotePeer, code: String) {
        switch event {
        case .ready:
            connection?.send(.hello(version: DeviceRemote.protocolVersion, name: DeviceRemoteIdentity.localName))
        case .message(.status(let newStatus)):
            if case .connected = state {} else {
                state = .connected(peer.name)
                if remembersCodes { DeviceRemoteKeychain.set(code, for: Self.account(peer.name)) }
            }
            status = newStatus
        case .message(.refused(let reason)):
            state = .failed(reason)
        case .message:
            break
        case .closed(let error):
            connection = nil
            status = .idle
            if case .failed = state { return }
            if let error, case .tls = error {
                // Handshake refused: the code is wrong (or was reset on the
                // prompter). Forget it and ask again.
                forget(peer.name)
                pendingPeer = peer
                state = .needsCode(peer.name)
            } else if case .connected = state {
                state = .failed("Lost the connection to \(peer.name).")
            } else if case .connecting = state {
                state = .failed(error.map { "Couldn't reach \(peer.name): \($0.localizedDescription)" }
                                ?? "Couldn't reach \(peer.name).")
            }
        }
    }

    private static func account(_ peerName: String) -> String { "peer:\(peerName)" }
}
