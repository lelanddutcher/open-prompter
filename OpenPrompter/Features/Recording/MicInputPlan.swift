//
//  MicInputPlan.swift
//  OpenPrompter
//
//  Decides which microphone the shared audio session should route to, from
//  the user's "preferred input" pin and the ports the session reports.
//
//  On iOS there is ONE audio `AVCaptureDevice`. It records whatever input the
//  shared `AVAudioSession` is routed to. So the mic is chosen on the audio
//  session (`setPreferredInput`), not by picking a capture device.
//  `AudioSessionCoordinator` applies this plan; it is pure so it can be
//  unit-tested without audio hardware.
//

import Foundation

/// A snapshot of one audio-session input port. The SDK type
/// (`AVAudioSessionPortDescription`) is not `Sendable` and does not exist on
/// macOS, so the plan works on this copy.
struct MicPort: Equatable, Sendable {
    /// `AVAudioSessionPortDescription.uid`. This is what the pin stores.
    let uid: String
    /// Port-class raw value (see `AudioPortType`).
    let portType: String
    /// True when the port reports Bluetooth high-quality (full-bandwidth)
    /// recording support (iOS 26+, e.g. recent AirPods).
    let supportsHighQualityRecording: Bool

    /// Bluetooth ports that can carry a microphone. A2DP is output-only.
    var isBluetoothMic: Bool {
        portType == AudioPortType.bluetoothHFP || portType == AudioPortType.bluetoothLE
    }
}

struct MicInputPlan: Equatable, Sendable {
    /// Pin value: follow the system route (a connected headset wins).
    static let autoPin = "auto"
    /// Pin value, and the default: always the built-in mic.
    static let builtInPin = "builtin"

    /// The port UID to pass to `setPreferredInput`. `nil` clears the
    /// preference so iOS uses its own route choice.
    let preferredPortUID: String?

    /// True when the session should enable Bluetooth high-quality recording.
    /// That option only works with the `.default` mode, so the coordinator
    /// switches mode only when the chosen mic can use it.
    let usesHighQualityBluetooth: Bool

    /// - Parameters:
    ///   - pin: `Prefs.recordingMicSource` — "auto", "builtin", a port UID, or
    ///     nil (never set; treated as the "builtin" default).
    ///   - ports: `AVAudioSession.availableInputs`, snapshotted.
    static func resolve(pin: String?, ports: [MicPort]) -> MicInputPlan {
        let pin = pin ?? builtInPin
        let builtIn = ports.first { $0.portType == AudioPortType.builtInMic }

        if pin == autoPin {
            // No preference: iOS routes to the newest headset (AirPods when
            // connected). Use high quality if a Bluetooth mic can do it; the
            // option falls back to HFP when the route cannot.
            let hq = ports.contains { $0.isBluetoothMic && $0.supportsHighQualityRecording }
            return MicInputPlan(preferredPortUID: nil, usesHighQualityBluetooth: hq)
        }

        // "builtin", or a pinned accessory. A pinned accessory that is not
        // connected falls back to the built-in mic, not to whatever headset
        // happens to be nearby.
        let target: MicPort?
        if pin == builtInPin {
            target = builtIn
        } else {
            target = ports.first { $0.uid == pin } ?? builtIn
        }
        let hq = target.map { $0.isBluetoothMic && $0.supportsHighQualityRecording } ?? false
        return MicInputPlan(preferredPortUID: target?.uid, usesHighQualityBluetooth: hq)
    }
}
