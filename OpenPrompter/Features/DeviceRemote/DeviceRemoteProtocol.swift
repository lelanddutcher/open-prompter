//
//  DeviceRemoteProtocol.swift
//  OpenPrompter
//
//  One OpenPrompter controls another: a Mac, iPad or second iPhone drives
//  the iPhone on the rig. This file is the wire format, kept pure so it is
//  fully unit-tested. Transport is in DeviceRemoteTransport.swift; the
//  design is `V4 Design 10 — Device-to-Device Remote.md` (private state).
//
//  Frames are a 4-byte big-endian length followed by one JSON-encoded
//  `DeviceRemoteMessage`. The connection is TLS with a pre-shared key
//  derived from the prompter's 6-digit pairing code, so framing needs no
//  integrity checks of its own.
//

import CryptoKit
import Foundation

enum DeviceRemote {
    /// Bonjour service type. Must match `NSBonjourServices` in Info.plist.
    static let serviceType = "_openprompter._tcp"
    /// Bumped on any incompatible message change. A mismatch is refused
    /// with a "update both devices" message instead of misbehaving.
    static let protocolVersion = 1
    /// Largest frame either side accepts. A status with a few hundred
    /// section titles is well under this.
    static let maxFrameLength = 256 * 1024
}

/// Everything either side sends.
enum DeviceRemoteMessage: Codable, Equatable, Sendable {
    /// Controller → prompter, first frame on a connection.
    case hello(version: Int, name: String)
    /// Controller → prompter: the same actions a Bluetooth remote sends.
    case event(RemoteEvent)
    /// Controller → prompter: scroll to the n-th section heading.
    case jumpToSection(Int)
    /// Prompter → controller, on connect and whenever something changes.
    case status(PrompterStatus)
    /// Prompter → controller, then the prompter closes the connection.
    case refused(String)
}

/// What the controller shows. Sent whole each time; it is small.
struct PrompterStatus: Codable, Equatable, Sendable {
    /// Nil while the prompter device is not showing a script.
    var scriptTitle: String?
    var sections: [String] = []
    var currentSection: Int?
    /// 0 (top) … 1 (end).
    var progress: Double = 0
    var isPlaying: Bool = false
    var speed: Double = 0
    var voiceActive: Bool = false
    /// The record button is on screen on the prompter, so `recordToggle`
    /// will do something.
    var recordingAvailable: Bool = false
    var recordingStartedAt: Date?

    var isRecording: Bool { recordingStartedAt != nil }

    static let idle = PrompterStatus()
}

// MARK: - Framing

enum DeviceRemoteFrameError: Error, Equatable {
    case frameTooLarge(Int)
    case undecodable
}

enum DeviceRemoteFraming {
    static func encode(_ message: DeviceRemoteMessage) throws -> Data {
        let body = try JSONEncoder.deviceRemote.encode(message)
        var length = UInt32(body.count).bigEndian
        var frame = Data(bytes: &length, count: 4)
        frame.append(body)
        return frame
    }
}

/// Accumulates bytes from the socket and yields whole messages. TCP
/// delivers arbitrary chunks, so a frame may arrive split or several may
/// arrive together.
struct DeviceRemoteFrameDecoder {
    private var buffer = Data()

    mutating func append(_ data: Data) throws -> [DeviceRemoteMessage] {
        buffer.append(data)
        var messages: [DeviceRemoteMessage] = []
        while buffer.count >= 4 {
            let header = buffer.prefix(4)
            let length = header.reduce(0) { ($0 << 8) | Int($1) }
            guard length <= DeviceRemote.maxFrameLength else {
                throw DeviceRemoteFrameError.frameTooLarge(length)
            }
            guard buffer.count >= 4 + length else { break }
            let body = buffer.subdata(in: buffer.startIndex + 4 ..< buffer.startIndex + 4 + length)
            buffer.removeSubrange(buffer.startIndex ..< buffer.startIndex + 4 + length)
            do {
                messages.append(try JSONDecoder.deviceRemote.decode(DeviceRemoteMessage.self, from: body))
            } catch {
                throw DeviceRemoteFrameError.undecodable
            }
        }
        // Re-base so indices stay small after many frames.
        buffer = Data(buffer)
        return messages
    }
}

extension JSONEncoder {
    static var deviceRemote: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }
}

extension JSONDecoder {
    static var deviceRemote: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }
}

// MARK: - Pairing code

enum DeviceRemotePairing {
    /// Six digits, shown on the prompter and typed once on the controller.
    static func newCode() -> String {
        String(format: "%06d", Int.random(in: 0...999_999))
    }

    static func isValid(_ code: String) -> Bool {
        code.count == 6 && code.allSatisfy(\.isASCII) && code.allSatisfy(\.isNumber)
    }

    /// The TLS pre-shared key for a code: HMAC-SHA256 of a fixed label,
    /// keyed by the code. Both sides derive the same 32 bytes; a wrong code
    /// fails the TLS handshake, so nothing is exchanged with an unpaired
    /// device.
    static func preSharedKey(for code: String) -> Data {
        let key = SymmetricKey(data: Data(code.utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: Data("OpenPrompter device remote v1".utf8), using: key)
        return Data(mac)
    }
}
