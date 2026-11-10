//
//  DeviceRemoteTransport.swift
//  OpenPrompter
//
//  Network.framework plumbing shared by both ends: TLS-PSK parameters with
//  peer-to-peer on, and a connection wrapper that speaks framed messages.
//
//  Peer-to-peer (`includePeerToPeer`) lets Bonjour use AWDL, the direct
//  radio link AirDrop uses. Two devices then connect without sharing a
//  Wi-Fi network, and through networks that block device-to-device
//  traffic (campus and hotel Wi-Fi). Shape follows Apple's sample
//  "Building a custom peer-to-peer protocol".
//

import Foundation
import Network
import Security
#if os(iOS)
import UIKit
#endif

extension NWParameters {
    /// TCP + TLS with a pre-shared key from the pairing code.
    static func deviceRemote(code: String) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let psk = DeviceRemotePairing.preSharedKey(for: code)
        let keyData = psk.withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Data("OpenPrompter".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(
            tls.securityProtocolOptions,
            keyData as __DispatchData,
            identity as __DispatchData
        )
        sec_protocol_options_append_tls_ciphersuite(
            tls.securityProtocolOptions,
            tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!
        )

        let tcp = NWProtocolTCP.Options()
        // Notice a vanished peer (walked out of range, slept) within seconds.
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 2
        tcp.keepaliveInterval = 2
        tcp.keepaliveCount = 3
        tcp.noDelay = true

        let parameters = NWParameters(tls: tls, tcp: tcp)
        parameters.includePeerToPeer = true
        return parameters
    }
}

/// One framed, encrypted connection. Callbacks arrive on the main queue.
@MainActor
final class DeviceRemoteConnection {
    enum Event {
        case ready
        case message(DeviceRemoteMessage)
        /// The connection is over. `error` is nil for a clean close.
        case closed(error: NWError?)
    }

    let connection: NWConnection
    private var decoder = DeviceRemoteFrameDecoder()
    private var onEvent: ((Event) -> Void)?
    private var isClosed = false

    init(_ connection: NWConnection) {
        self.connection = connection
    }

    func start(onEvent: @escaping (Event) -> Void) {
        self.onEvent = onEvent
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated { self?.handle(state) }
        }
        connection.start(queue: .main)
    }

    func send(_ message: DeviceRemoteMessage) {
        guard !isClosed, let frame = try? DeviceRemoteFraming.encode(message) else { return }
        connection.send(content: frame, completion: .contentProcessed { _ in })
    }

    /// Send, then close once the bytes are out.
    func sendAndClose(_ message: DeviceRemoteMessage) {
        guard !isClosed, let frame = try? DeviceRemoteFraming.encode(message) else { return close() }
        connection.send(content: frame, completion: .contentProcessed { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        })
    }

    func close() {
        guard !isClosed else { return }
        connection.cancel()
    }

    private func handle(_ state: NWConnection.State) {
        switch state {
        case .ready:
            onEvent?(.ready)
            receive()
        case .failed(let error):
            finish(error: error)
        case .waiting(let error):
            // `.waiting` on a TLS error means the handshake was refused (a
            // wrong pairing code); it would retry forever, so stop here.
            if case .tls = error {
                finish(error: error)
            }
        case .cancelled:
            finish(error: nil)
        default:
            break
        }
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self, !self.isClosed else { return }
                if let data, !data.isEmpty {
                    do {
                        for message in try self.decoder.append(data) {
                            self.onEvent?(.message(message))
                        }
                    } catch {
                        // A peer sending garbage is not one of ours.
                        self.close()
                        return
                    }
                }
                if let error {
                    self.finish(error: error)
                } else if isComplete {
                    self.close()
                } else {
                    self.receive()
                }
            }
        }
    }

    private func finish(error: NWError?) {
        guard !isClosed else { return }
        isClosed = true
        connection.cancel()
        let handler = onEvent
        onEvent = nil
        handler?(.closed(error: error))
    }
}

/// This device's name as other devices will see it.
enum DeviceRemoteIdentity {
    @MainActor
    static var localName: String {
        #if os(macOS)
        return Host.current().localizedName ?? "Mac"
        #else
        return UIDevice.current.name
        #endif
    }
}

/// Pairing codes live in the Keychain: the prompter's own code, and the
/// codes this device has used to reach other prompters.
enum DeviceRemoteKeychain {
    private static let service = "app.openprompter.device-remote"

    static func string(for account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ value: String?, for account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard let value else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}
