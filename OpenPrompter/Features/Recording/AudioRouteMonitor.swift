//
//  AudioRouteMonitor.swift
//  OpenPrompter
//
//  Observes `AVAudioSession.routeChangeNotification` and exposes the current
//  input route name in a SwiftUI-readable form. The Settings status row
//  displays this so the user can see what the OS is actually picking up
//  right now — distinct from their "preferred" pick, which may not be
//  connected.
//
//  The replacement for the auto-fallback warning chip we considered and
//  scrapped (V2 Design 02 review note 1). The user gets passive observation,
//  not a noisy warning.
//

import AVFoundation
import Foundation
import Observation

#if canImport(UIKit)
#if canImport(UIKit)
import UIKit
#endif
#endif

/// Port-class strings. iOS reads them from `AVAudioSession.Port`; macOS has
/// no audio session, so it carries the same raw values as literals.
enum AudioPortType {
    #if os(iOS)
    static let builtInMic = AVAudioSession.Port.builtInMic.rawValue
    static let bluetoothHFP = AVAudioSession.Port.bluetoothHFP.rawValue
    static let bluetoothA2DP = AVAudioSession.Port.bluetoothA2DP.rawValue
    static let bluetoothLE = AVAudioSession.Port.bluetoothLE.rawValue
    static let usbAudio = AVAudioSession.Port.usbAudio.rawValue
    static let headsetMic = AVAudioSession.Port.headsetMic.rawValue
    #else
    static let builtInMic = "MicrophoneBuiltIn"
    static let bluetoothHFP = "BluetoothHFP"
    static let bluetoothA2DP = "BluetoothA2DPOutput"
    static let bluetoothLE = "BluetoothLE"
    static let usbAudio = "USBAudio"
    static let headsetMic = "MicrophoneWired"
    #endif
}

@Observable
@MainActor
final class AudioRouteMonitor {

    /// Human-readable name of the currently-routed input. Falls back to
    /// "Built-in microphone" when the session has no recognizable input
    /// (e.g. before audio session activation).
    private(set) var currentRouteName: String = "Built-in microphone"

    /// Stable port-class identifier ("BuiltInMic", "BluetoothHFP",
    /// "BluetoothA2DP", "USBAudio", etc.). Used for the picker's "device
    /// class" label so we can prefix bluetooth / USB sources distinctly.
    private(set) var currentRoutePortType: String = AudioPortType.builtInMic

    /// All currently-available input ports. Refreshed on every route change
    /// so the picker reflects what the user can actually pick right now.
    /// Empty before activation; populated by `start()`.
    private(set) var availableInputs: [AudioInputDescriptor] = []

    /// The "preferred" input the user pinned in Settings, persisted across
    /// reconnects. May not be currently connected — the picker handles the
    /// disconnected case by surfacing it in italic.
    var preferredInputUID: String? {
        Prefs.recordingMicSource
    }

    /// The inputs the picker lists below its fixed "auto" and "built-in"
    /// rows. The built-in mic is dropped because the fixed "built-in" row
    /// already selects it; listing it twice read as two different mics.
    var selectableInputs: [AudioInputDescriptor] {
        Self.selectableInputs(from: availableInputs)
    }

    nonisolated static func selectableInputs(from inputs: [AudioInputDescriptor]) -> [AudioInputDescriptor] {
        inputs.filter { $0.portType != AudioPortType.builtInMic }
    }

    /// Picker label for a pinned accessory that is not connected. Never the
    /// raw port UID: before this, an unplugged USB mic showed as its UID and
    /// read as a live choice.
    nonisolated static func disconnectedPinLabel(name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return "\(trimmed.isEmpty ? "pinned mic" : trimmed) — not connected"
    }

    /// Lightweight wrapper around an `AVAudioSessionPortDescription` — the
    /// SDK type isn't `Sendable` and trying to publish it through the
    /// observable model triggers strict-concurrency warnings. We snapshot
    /// the fields we need.
    struct AudioInputDescriptor: Identifiable, Hashable, Sendable {
        let id: String              // portUID — unique across reconnects
        let portName: String        // human-readable
        let portType: String        // port-class (BuiltInMic, BluetoothHFP, …)

        var displayName: String {
            // Lowercase house-style label. For known-class types we prefix
            // the class so the user can tell "AirPods Pro (Bluetooth)" vs
            // "VideoMic NTG (USB)" vs the built-in mic.
            switch portType {
            case AudioPortType.builtInMic:    return "built-in microphone"
            case AudioPortType.bluetoothHFP,
                 AudioPortType.bluetoothA2DP,
                 AudioPortType.bluetoothLE:
                return "bluetooth — \(portName.lowercased())"
            case AudioPortType.usbAudio:      return "usb — \(portName.lowercased())"
            case AudioPortType.headsetMic:    return "headset — \(portName.lowercased())"
            default:                                          return portName.lowercased()
            }
        }
    }

    // `nonisolated(unsafe)` because `deinit` is implicitly nonisolated and
    // needs to read this token to remove the observer. Mirrors the pattern
    // in `KeyboardConnectionMonitor` (Feature 7) — assigned exactly once
    // on MainActor in `start()` and cleared on `stop()`, so there's no
    // actual race for the compiler check to protect against.
    @ObservationIgnored
    private nonisolated(unsafe) var observerToken: NSObjectProtocol?

    /// iOS 26+ `availableInputsChangeNotification` observer. Same lifetime
    /// rules as `observerToken`.
    @ObservationIgnored
    private nonisolated(unsafe) var inputsObserverToken: NSObjectProtocol?

    init() {}

    /// Start observing route changes. Idempotent — calling twice is a no-op.
    /// Caller is the prompter view (which only needs route info while open)
    /// or the Settings view; the observer is torn down on `stop()` to avoid
    /// retaining state for views that are no longer on screen.
    func start() {
        if observerToken != nil { return }
        let center = NotificationCenter.default
        #if os(iOS)
        let routeChange = AVAudioSession.routeChangeNotification
        #else
        // macOS has no audio session. A mic plugging in or out is the
        // closest equivalent to an iOS route change.
        let routeChange = AVCaptureDevice.wasConnectedNotification
        #endif
        observerToken = center.addObserver(
            forName: routeChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // The notification fires on a background thread. Hop to main.
            Task { @MainActor in
                self?.refresh()
            }
        }
        #if os(iOS)
        // A headset can become available without changing the current route
        // (for example AirPods connect while the built-in mic is pinned).
        if #available(iOS 26.0, *) {
            inputsObserverToken = center.addObserver(
                forName: AVAudioSession.availableInputsChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.refresh()
                }
            }
        }
        #endif
        // Seed the current state immediately so SwiftUI doesn't show a
        // stale "Built-in microphone" until the first route change.
        refresh()
    }

    /// Stop observing. Safe to call repeatedly.
    func stop() {
        if let token = observerToken {
            NotificationCenter.default.removeObserver(token)
            observerToken = nil
        }
        if let token = inputsObserverToken {
            NotificationCenter.default.removeObserver(token)
            inputsObserverToken = nil
        }
    }

    /// Re-read the audio session's current route + available inputs. Pure
    /// — no side effects beyond the @Observable property writes — so the
    /// notification handler can call this freely.
    func refresh() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        let route = session.currentRoute
        if let input = route.inputs.first {
            currentRouteName = input.portName
            currentRoutePortType = input.portType.rawValue
        } else {
            currentRouteName = "Built-in microphone"
            currentRoutePortType = AudioPortType.builtInMic
        }
        let inputs = session.availableInputs ?? []
        availableInputs = inputs.map {
            AudioInputDescriptor(
                id: $0.uid,
                portName: $0.portName,
                portType: $0.portType.rawValue
            )
        }
        #else
        // macOS: inputs are capture devices. The system default is the
        // "current route", which is what `CameraStore` attaches for "auto".
        let mics = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone],
            mediaType: .audio,
            position: .unspecified
        ).devices
        let current = AVCaptureDevice.default(for: .audio)
        currentRouteName = current?.localizedName ?? "Built-in microphone"
        currentRoutePortType = AudioPortType.builtInMic
        availableInputs = mics.map {
            AudioInputDescriptor(id: $0.uniqueID, portName: $0.localizedName, portType: "")
        }
        #endif
    }

    // Teardown on dealloc — mirrors `KeyboardConnectionMonitor.deinit`
    // (Feature 7). Capture the token locally so the nonisolated `deinit`
    // body doesn't reach for main-actor-isolated state, then hop to
    // MainActor for the actual `removeObserver` call. Fire-and-forget is
    // safe here — the closure already weakens self, so any leftover
    // notification just no-ops.
    deinit {
        let tokens = [observerToken, inputsObserverToken].compactMap { $0 }
        Task { @MainActor in
            for token in tokens { NotificationCenter.default.removeObserver(token) }
        }
    }
}
