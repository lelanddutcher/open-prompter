//
//  DeviceRemoteGate.swift
//  OpenPrompter
//
//  How many connections the prompter takes, and how soon it answers one
//  after several wrong codes. Pure, with the time passed in, so the rules
//  are unit-tested; DeviceRemoteHost applies them.
//
//  The gate only ever makes a connection wait, it never turns one away. So
//  the right code always gets in: at once from a device that was paired
//  since control was turned on, after at most one pause from any other.
//

import Foundation
import Network

struct DeviceRemoteGate {

    struct Limits {
        /// Paired controllers at the same time.
        var controllers = 4
        /// Connections that have not greeted yet. They take no controller's
        /// place; a new one replaces an old one when there are too many.
        var unfinished = 12
        /// Seconds a connection has for its handshake and greeting.
        var greeting: TimeInterval = 10
        /// Wrong codes from one address before it has to wait. One typed
        /// code counts up to a few times: a controller tries it on every
        /// address the prompter has.
        var wrongCodes = 10
        /// Wrong codes from all addresses together before devices that were
        /// never paired have to wait.
        var wrongCodesTogether = 40
        /// Seconds of that wait.
        var pause: TimeInterval = 30
    }

    /// An IP address without port and interface. Empty stands for everyone.
    typealias Address = Data

    private struct Tally {
        var wrong = 0
        var last: TimeInterval
        var pausedUntil: TimeInterval = 0
    }

    private static let everyone = Address()
    /// Wrong codes this long ago no longer count.
    private static let memory: TimeInterval = 600
    private static let maxTallies = 200

    let limits: Limits
    private var tallies: [Address: Tally] = [:]
    private var paired: Set<Address> = []

    init(limits: Limits = Limits()) {
        self.limits = limits
    }

    /// Seconds a new connection from this address waits for its handshake.
    func wait(for address: Address, now: TimeInterval) -> TimeInterval {
        let own = tallies[address]?.pausedUntil ?? 0
        let shared = paired.contains(address) ? 0 : tallies[Self.everyone]?.pausedUntil ?? 0
        return max(0, max(own, shared) - now)
    }

    mutating func wrongCode(from address: Address, now: TimeInterval) {
        count(address, limit: limits.wrongCodes, now: now)
        count(Self.everyone, limit: limits.wrongCodesTogether, now: now)
    }

    /// The device showed the right code and greeted.
    mutating func greeted(from address: Address) {
        paired.insert(address)
        tallies[address] = nil
    }

    private mutating func count(_ address: Address, limit: Int, now: TimeInterval) {
        var tally = tallies[address] ?? Tally(last: now)
        if now - tally.last > Self.memory { tally.wrong = 0 }
        tally.wrong += 1
        tally.last = now
        if tally.wrong >= limit {
            tally.wrong = 0
            tally.pausedUntil = now + limits.pause
        }
        tallies[address] = tally
        if tallies.count > Self.maxTallies,
           let oldest = tallies.filter({ $0.key != Self.everyone }).min(by: { $0.value.last < $1.value.last }) {
            tallies[oldest.key] = nil
        }
    }

    static func address(of endpoint: NWEndpoint) -> Address {
        guard case .hostPort(let host, _) = endpoint else { return Data([0]) }
        switch host {
        case .ipv4(let address): return address.rawValue
        case .ipv6(let address): return address.asIPv4?.rawValue ?? address.rawValue
        case .name(let name, _): return Data(name.utf8)
        @unknown default: return Data([0])
        }
    }
}
