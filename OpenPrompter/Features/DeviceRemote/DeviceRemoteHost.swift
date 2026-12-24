//
//  DeviceRemoteHost.swift
//  OpenPrompter
//
//  The prompter side: when "Allow control from your other devices" is on,
//  advertise over Bonjour, accept paired controllers, turn their messages
//  into `RemoteEvent`s on the open prompter's bus, and send back status.
//
//  Off by default. Starting the listener is what triggers the iOS
//  local-network permission prompt, so it only ever appears after the user
//  turns the feature on.
//

import Foundation
import Network
import Observation

@MainActor
@Observable
final class DeviceRemoteHost {

    enum State: Equatable {
        case off
        case starting
        case advertising
        case failed(String)
    }

    private(set) var state: State = .off
    /// Names of controllers connected right now.
    private(set) var controllers: [String] = []
    /// The code a controller types to pair. Persisted; resetting it
    /// disconnects and un-pairs every controller.
    private(set) var code: String
    /// The port the listener got. Read by tests that connect over loopback.
    private(set) var port: NWEndpoint.Port?
    /// The system took the listener but not its Bonjour name, so no other
    /// device can find this one. The usual cause is that local network
    /// access was refused, or its prompt is not answered yet.
    private(set) var isHidden = false
    /// The Bonjour name other devices see. Read by tests.
    private(set) var announcedEndpoint: NWEndpoint?

    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var connections: [ObjectIdentifier: Peer] = [:]
    @ObservationIgnored private var lastStatus: PrompterStatus = .idle
    @ObservationIgnored private var bus: RemoteEventBus?
    @ObservationIgnored private var jumpToSection: ((Int) -> Void)?
    @ObservationIgnored private var advertises = true
    @ObservationIgnored private var hiddenCheck: Task<Void, Never>?
    /// Registering the name takes well under a second when it is allowed.
    private static let announceTimeout: Duration = .seconds(4)
    @ObservationIgnored private let codeAccount: String?
    @ObservationIgnored private let limits: DeviceRemoteGate.Limits
    @ObservationIgnored private var gate: DeviceRemoteGate
    @ObservationIgnored private var arrivals = 0

    /// Connections that have not greeted. Read by tests.
    var unfinishedCount: Int { connections.values.filter { $0.name == nil }.count }

    private final class Peer {
        let connection: DeviceRemoteConnection
        let address: DeviceRemoteGate.Address
        /// Arrival order, to replace the oldest first.
        let number: Int
        /// The handshake is done, so the device has the code.
        var hasCode = false
        /// Set by the greeting; from then on it is a controller.
        var name: String?
        /// Waits for its turn, then for the greeting.
        var patience: Task<Void, Never>?

        init(_ connection: DeviceRemoteConnection, address: DeviceRemoteGate.Address, number: Int) {
            self.connection = connection
            self.address = address
            self.number = number
        }
    }

    /// - Parameter codeAccount: Keychain account for the persisted code; nil
    ///   keeps the code in memory only (tests).
    init(codeAccount: String? = "host-code", code: String? = nil, limits: DeviceRemoteGate.Limits = .init()) {
        self.codeAccount = codeAccount
        self.limits = limits
        self.gate = DeviceRemoteGate(limits: limits)
        if let code {
            self.code = code
        } else if let account = codeAccount, let saved = DeviceRemoteKeychain.string(for: account),
                  DeviceRemotePairing.isValid(saved) {
            self.code = saved
        } else {
            self.code = DeviceRemotePairing.newCode()
            if let codeAccount { DeviceRemoteKeychain.set(self.code, for: codeAccount) }
        }
    }

    static let shared = DeviceRemoteHost()

    // MARK: - Lifecycle

    /// Start listening. `advertise: false` skips Bonjour (loopback tests).
    func start(advertise: Bool = true) {
        guard listener == nil else { return }
        advertises = advertise
        state = .starting
        do {
            let listener = try NWListener(using: .deviceRemote(code: code))
            if advertise {
                listener.service = NWListener.Service(
                    name: DeviceRemoteIdentity.localName,
                    type: DeviceRemote.serviceType
                )
                listener.serviceRegistrationUpdateHandler = { [weak self, weak listener] change in
                    MainActor.assumeIsolated {
                        guard let self, let listener, listener === self.listener else { return }
                        self.announcementChanged(change)
                    }
                }
                // Network.framework reports a refusal nowhere: the listener
                // is ready and the registration simply never arrives.
                hiddenCheck = Task { [weak self] in
                    try? await Task.sleep(for: Self.announceTimeout)
                    if !Task.isCancelled { self?.isHidden = true }
                }
            }
            listener.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated { self?.listenerChanged(state) }
            }
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.accept(connection) }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        hiddenCheck?.cancel()
        isHidden = false
        announcedEndpoint = nil
        port = nil
        connections.keys.forEach(drop)
        gate = DeviceRemoteGate(limits: limits)
        controllers = []
        state = .off
    }

    /// New code: every paired controller must enter the new one.
    func resetCode() {
        code = DeviceRemotePairing.newCode()
        if let codeAccount { DeviceRemoteKeychain.set(code, for: codeAccount) }
        if listener != nil {
            stop()
            start(advertise: advertises)
        }
    }

    // MARK: - Prompter wiring

    /// Called by the open prompter. Events go to its bus until `detach()`.
    func attach(bus: RemoteEventBus, jumpToSection: @escaping (Int) -> Void) {
        self.bus = bus
        self.jumpToSection = jumpToSection
    }

    func detach(bus: RemoteEventBus) {
        guard self.bus === bus else { return }
        self.bus = nil
        jumpToSection = nil
        update(.idle)
    }

    /// Send status to every controller when it changed.
    func update(_ status: PrompterStatus) {
        guard status != lastStatus else { return }
        lastStatus = status
        for peer in connections.values where peer.name != nil {
            peer.connection.send(.status(status))
        }
    }

    // MARK: - Listener

    private func announcementChanged(_ change: NWListener.ServiceRegistrationChange) {
        hiddenCheck?.cancel()
        switch change {
        case .add(let endpoint):
            isHidden = false
            announcedEndpoint = endpoint
        case .remove:
            isHidden = true
            announcedEndpoint = nil
        @unknown default: break
        }
    }

    private func listenerChanged(_ newState: NWListener.State) {
        switch newState {
        case .ready:
            port = listener?.port
            state = .advertising
        case .failed(let error):
            // Most often the network went away; try again shortly.
            state = .failed(error.localizedDescription)
            listener?.cancel()
            listener = nil
            hiddenCheck?.cancel()
            isHidden = false
            let advertise = advertises
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, case .failed = self.state else { return }
                    self.start(advertise: advertise)
                }
            }
        case .cancelled:
            break
        default:
            break
        }
    }

    private func accept(_ nwConnection: NWConnection) {
        // A handful of controllers is plenty; refuse beyond that.
        guard connections.values.filter({ $0.name != nil }).count < limits.controllers else {
            nwConnection.cancel()
            return
        }
        if unfinishedCount >= limits.unfinished { makeRoom() }
        let connection = DeviceRemoteConnection(nwConnection)
        arrivals += 1
        let peer = Peer(connection, address: DeviceRemoteGate.address(of: nwConnection.endpoint), number: arrivals)
        let id = ObjectIdentifier(connection)
        connections[id] = peer
        let wait = gate.wait(for: peer.address, now: Self.now)
        if wait == 0 { begin(peer, id: id) }
        peer.patience = Task { [weak self, limits] in
            if wait > 0 {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                self?.begin(peer, id: id)
            }
            try? await Task.sleep(for: .seconds(limits.greeting))
            guard !Task.isCancelled, peer.name == nil else { return }
            self?.drop(id)
        }
    }

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func begin(_ peer: Peer, id: ObjectIdentifier) {
        peer.connection.start { [weak self] event in
            self?.handle(event, from: peer, id: id)
        }
    }

    private func drop(_ id: ObjectIdentifier) {
        guard let peer = connections.removeValue(forKey: id) else { return }
        peer.patience?.cancel()
        peer.connection.close()
    }

    /// Ends one unfinished connection: the oldest from the address that has
    /// the most of them, and one that showed the code only when all did.
    private func makeRoom() {
        let unfinished = connections.filter { $0.value.name == nil }
        let strangers = unfinished.filter { !$0.value.hasCode }
        let candidates = strangers.isEmpty ? unfinished : strangers
        let crowd = Dictionary(grouping: candidates, by: { $0.value.address }).mapValues(\.count)
        let next = candidates.max {
            (crowd[$0.value.address] ?? 0, -$0.value.number) < (crowd[$1.value.address] ?? 0, -$1.value.number)
        }
        if let next { drop(next.key) }
    }

    private func handle(_ event: DeviceRemoteConnection.Event, from peer: Peer, id: ObjectIdentifier) {
        switch event {
        case .ready:
            peer.hasCode = true
        case .message(let message):
            handle(message, from: peer)
        case .closed(let error):
            // One the prompter closed itself ends without an error.
            if !peer.hasCode, let error, case .tls = error {
                gate.wrongCode(from: peer.address, now: Self.now)
            }
            drop(id)
            refreshControllers()
        }
    }

    private func handle(_ message: DeviceRemoteMessage, from peer: Peer) {
        switch message {
        case .hello(let version, let name):
            guard version == DeviceRemote.protocolVersion else {
                peer.connection.sendAndClose(.refused(
                    "This device runs a different version of Open Prompter. Update both devices."
                ))
                return
            }
            // Several can finish the handshake while one place is left.
            guard connections.values.filter({ $0.name != nil && $0 !== peer }).count < limits.controllers else {
                peer.connection.sendAndClose(.refused(
                    "\(limits.controllers) devices already control this one. Disconnect one of them first."
                ))
                return
            }
            gate.greeted(from: peer.address)
            peer.name = name
            refreshControllers()
            peer.connection.send(.status(lastStatus))
        case .event(let event):
            // Nothing is accepted before hello.
            guard peer.name != nil else { return }
            bus?.publish(event)
        case .jumpToSection(let index):
            guard peer.name != nil else { return }
            jumpToSection?(index)
        case .status, .refused:
            break   // controller-bound messages; ignore
        }
    }

    private func refreshControllers() {
        controllers = connections.values.compactMap(\.name).sorted()
    }
}
