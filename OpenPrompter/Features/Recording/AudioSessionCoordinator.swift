//
//  AudioSessionCoordinator.swift
//  OpenPrompter
//
//  Single owner of the process-wide `AVAudioSession.sharedInstance()`.
//
//  ╭───────────────────────────── WHY THIS EXISTS ──────────────────────────╮
//  │ There is exactly ONE audio session per process and the last            │
//  │ `setCategory` wins. Three subsystems used to race it independently:    │
//  │   • RecordingSession → .playAndRecord / .videoRecording                │
//  │   • VoiceTracker     → .playAndRecord / .videoRecording                │
//  │   • VolumeEventSource → .ambient / .mixWithOthers                       │
//  │ VolumeEventSource armed its `outputVolume` KVO once against `.ambient`  │
//  │ and never reconciled when recording or voice flipped the category to   │
//  │ `.playAndRecord`. The result was the founder's "volume as play/pause   │
//  │ often doesn't fire" — a dead toggle with no re-arm. (Remote Input      │
//  │ Audit §2a, root cause A1/A5.)                                          │
//  │                                                                        │
//  │ This coordinator makes ownership explicit: each subsystem CLAIMS a     │
//  │ role and RELEASES it. The coordinator computes the winning category    │
//  │ by priority (recording ≥ voice > volume), applies it once, and — the   │
//  │ load-bearing part — notifies interested parties (the volume source)    │
//  │ whenever the effective session changes so they can re-arm their KVO.   │
//  │ It also re-applies on interruption / route-change / media-services     │
//  │ reset, the other cases that silently killed the volume observer.       │
//  ╰────────────────────────────────────────────────────────────────────────╯
//
//  The coordinator also owns INPUT ROUTING (GitHub issue #12). The camera's
//  `AVCaptureSession` used to configure the shared session itself
//  (`automaticallyConfiguresApplicationAudioSession`, default true): it
//  picked the built-in mic and dropped the Bluetooth options, so AirPods
//  never appeared or recorded. `CameraStore` now turns that off and claims
//  `.camera` here, and every capture apply also routes the input from the
//  user's "preferred input" pin (`MicInputPlan`): `setPreferredInput`, the
//  front built-in data source, and iOS 26 high-quality Bluetooth recording.
//  Do NOT reach into `AVAudioSession.sharedInstance()` directly from a
//  subsystem again; route through here.
//

import AVFoundation
import Foundation

/// The three subsystems that contend for the shared audio session. Ordered
/// by priority: a recording claim outranks a voice claim, which outranks a
/// volume-observation claim. `rawValue` doubles as the priority (higher wins).
enum AudioSessionRole: Int, CaseIterable, Sendable {
    /// Passive `outputVolume` KVO for the volume-button remote. Lowest
    /// priority — it yields the category to any active capture consumer.
    case volumeObservation = 0
    /// The Settings "preferred input" picker. `availableInputs` only lists
    /// ports for the CURRENT category, so the picker needs the capture
    /// category (with Bluetooth allowed) to list AirPods. It does not
    /// activate the session.
    case inputDiscovery = 1
    /// The camera's capture session is running with a mic input attached.
    /// The capture session no longer configures the audio session itself
    /// (see `CameraStore`), so it must be set up for input while it runs.
    case camera = 2
    /// Voice-tracked auto-scroll owns the mic via AVAudioEngine.
    case voiceTracking = 3
    /// Active video recording owns the mic + speaker route.
    case recording = 4
}

/// The concrete category/mode/options a role needs when it wins. Kept as a
/// small value type so the coordinator can compare and apply without knowing
/// which subsystem asked.
struct AudioSessionConfiguration: Equatable, Sendable {
    #if os(iOS)
    let category: AVAudioSession.Category
    let mode: AVAudioSession.Mode
    let options: AVAudioSession.CategoryOptions
    /// False only for `inputDiscovery`: set the category so the input list
    /// is complete, but do not activate (which would stop the user's music).
    var activates: Bool = true

    /// What recording, voice tracking and the running camera request:
    /// full-duplex capture in the video-recording mode, with Bluetooth
    /// headset mics (HFP) allowed as inputs. The coordinator may switch the
    /// mode to `.default` and add iOS 26 high-quality Bluetooth recording
    /// when the chosen mic supports it (see `applyCapture`).
    static let capture = AudioSessionConfiguration(
        category: .playAndRecord,
        mode: .videoRecording,
        options: [.allowBluetoothHFP, .allowBluetoothA2DP, .defaultToSpeaker]
    )

    /// The Settings picker's request: the capture category so
    /// `availableInputs` lists Bluetooth mics, without activation.
    static let inputDiscovery = AudioSessionConfiguration(
        category: capture.category,
        mode: capture.mode,
        // `.mixWithOthers`: if the session is already active (the volume
        // remote's ambient observer), changing the category must not
        // interrupt the user's music while Settings is open.
        options: capture.options.union(.mixWithOthers),
        activates: false
    )

    /// What the volume observer requests: silent, non-interrupting so the
    /// user's music keeps playing while we just watch `outputVolume`.
    static let ambientObservation = AudioSessionConfiguration(
        category: .ambient,
        mode: .default,
        options: [.mixWithOthers]
    )
    #else
    /// macOS has no shared audio session to configure. The roles still
    /// arbitrate, so each configuration is only a tag.
    let name: String

    static let capture = AudioSessionConfiguration(name: "capture")
    static let inputDiscovery = AudioSessionConfiguration(name: "inputDiscovery")
    static let ambientObservation = AudioSessionConfiguration(name: "ambientObservation")
    #endif
}

/// Coordinates the single shared `AVAudioSession`. `@MainActor` because all
/// three callers already run on the main actor (RecordingSession, VoiceTracker,
/// VolumeEventSource) and audio-session mutation wants a single serialization
/// point anyway.
///
/// A process-wide singleton is deliberate: there is exactly one shared session,
/// so there must be exactly one coordinator. RecordingSession and VoiceTracker
/// live on `AppState`; VolumeEventSource is created per-prompter in
/// `TeleprompterView`. Threading a coordinator instance through all three
/// initializers would touch far more surface than fix 1a warrants, and the
/// singleton matches the one-shared-session reality.
@MainActor
final class AudioSessionCoordinator {

    static let shared = AudioSessionCoordinator()

    /// Callback invoked on the main actor whenever the effective session has
    /// changed underneath an observer — a claim/release that alters the
    /// winning category, an interruption ending, a route change, or a
    /// media-services reset. The volume source subscribes so it can re-arm
    /// its `outputVolume` KVO against the freshly-applied category. Multiple
    /// subscribers are supported (keyed by an opaque token).
    private var reArmHandlers: [ObjectIdentifier: () -> Void] = [:]

    /// Active claims by role → the configuration that role wants. Recording
    /// and voice both map to `.capture`; volume maps to `.ambientObservation`.
    private var claims: [AudioSessionRole: AudioSessionConfiguration] = [:]

    /// The configuration currently applied to the shared session, or nil if
    /// we've never applied one (nothing has claimed yet).
    private var appliedConfiguration: AudioSessionConfiguration?
    /// When `apply` last touched the session. Route changes it causes itself
    /// arrive just after; see the route-change observer.
    private var lastApplyAt: Date?

    /// Guards `configureNotificationsIfNeeded` so we register the
    /// interruption / route-change observers exactly once.
    private var notificationsRegistered = false

    /// When true (unit tests), skip every real `AVAudioSession` call and
    /// notification registration. The claim bookkeeping and re-arm dispatch
    /// still run so tests can assert the coordination logic without device
    /// audio hardware.
    private let suppressSessionWork: Bool

    /// Designated initializer. The app uses `.shared`; tests construct their
    /// own instance with `suppressSessionWork: true`.
    init(suppressSessionWork: Bool = false) {
        self.suppressSessionWork = suppressSessionWork
    }

    // MARK: - Re-arm subscription

    /// Register a re-arm handler and return a token to unregister with. The
    /// handler fires on the main actor whenever the effective session may
    /// have changed under the subscriber's feet.
    @discardableResult
    func addReArmHandler(_ handler: @escaping () -> Void, for owner: AnyObject) -> ObjectIdentifier {
        let token = ObjectIdentifier(owner)
        reArmHandlers[token] = handler
        return token
    }

    /// Remove a previously-registered re-arm handler.
    func removeReArmHandler(_ token: ObjectIdentifier) {
        reArmHandlers.removeValue(forKey: token)
    }

    // MARK: - Claim / release

    /// Claim the shared session for `role`, applying `role`'s configuration if
    /// it now wins by priority. Idempotent per role. Recording and voice call
    /// this with `.capture`; the volume source calls it with
    /// `.ambientObservation`.
    ///
    /// Returns the error thrown by `setCategory` / `setActive`, or nil on
    /// success. Callers that used to swallow the failure (the volume source)
    /// can now surface it.
    @discardableResult
    func claim(_ role: AudioSessionRole, configuration: AudioSessionConfiguration) -> Error? {
        configureNotificationsIfNeeded()
        claims[role] = configuration
        return applyEffectiveConfiguration()
    }

    /// Release `role`'s claim. If a lower-priority claim remains (e.g. the
    /// volume observer is still active after recording stops), its category is
    /// re-established and subscribers are re-armed — this is the fix for "turn
    /// volume on → record → stop, nothing re-arms" (audit A5).
    func release(_ role: AudioSessionRole) {
        guard claims[role] != nil else { return }
        claims.removeValue(forKey: role)
        _ = applyEffectiveConfiguration()
    }

    /// The role whose configuration is currently winning, if any. Exposed for
    /// tests and for the volume source to decide whether its KVO can trust the
    /// active category.
    var effectiveRole: AudioSessionRole? {
        claims.keys.max { $0.rawValue < $1.rawValue }
    }

    // MARK: - Applying the effective configuration

    /// Compute the highest-priority claim, apply it to the shared session if
    /// it differs from what's applied, and re-arm subscribers when the applied
    /// configuration changes. Returns any activation error.
    @discardableResult
    private func applyEffectiveConfiguration() -> Error? {
        guard let role = effectiveRole, let config = claims[role] else {
            // Nothing wants the session. We intentionally do NOT deactivate —
            // a naked `setActive(false)` can blip the route for whatever the
            // OS falls back to, and there's nothing to gain. Drop the applied
            // marker so the next claim always re-applies + re-arms.
            appliedConfiguration = nil
            return nil
        }

        // Even when the winning configuration is unchanged, a caller may be
        // re-claiming after an interruption where iOS silently deactivated us;
        // re-activating is cheap and idempotent. But only fire the re-arm
        // signal when the applied configuration actually changed, so we don't
        // spam observers on every idempotent recording re-activation.
        let changed = appliedConfiguration != config

        let error = apply(config)
        if error == nil {
            appliedConfiguration = config
        }
        if changed {
            fireReArm()
        }
        return error
    }

    /// Push a configuration onto the real shared session. No-op (returns nil)
    /// in suppressed / test mode.
    private func apply(_ config: AudioSessionConfiguration) -> Error? {
        guard !suppressSessionWork else { return nil }
        #if os(iOS)
        lastApplyAt = Date()
        let session = AVAudioSession.sharedInstance()
        do {
            if config.category == .playAndRecord {
                try applyCapture(config, to: session)
            } else {
                try session.setCategory(config.category, mode: config.mode, options: config.options)
            }
            if config.activates {
                try session.setActive(true, options: [])
            }
            if config.category == .playAndRecord {
                routeInput(on: session)
            }
            return nil
        } catch {
            return error
        }
        #else
        return nil
        #endif
    }

    /// Re-route the input after the user changes the "preferred input" pin.
    /// No-op unless a capture configuration is applied (the pin is read again
    /// on the next capture claim anyway).
    func refreshInputRouting() {
        guard !suppressSessionWork else { return }
        #if os(iOS)
        guard let role = effectiveRole, let config = claims[role],
              config.category == .playAndRecord else { return }
        _ = apply(config)
        #endif
    }

    #if os(iOS)
    /// Set the capture category. The mode and options depend on the mic the
    /// user chose: Bluetooth high-quality recording (iOS 26+) is only valid
    /// with the `.default` mode, so it is used only when the chosen mic
    /// supports it. Every other mic keeps the `.videoRecording` mode.
    private func applyCapture(_ config: AudioSessionConfiguration, to session: AVAudioSession) throws {
        // `availableInputs` only lists ports for the current category. Set
        // the base category first if the session is not in it yet, so the
        // plan can see Bluetooth ports. When the session is already in
        // `.playAndRecord`, do not reset the mode first: that would post a
        // route change, which re-applies, which flips it back — a loop.
        if session.category != config.category {
            try session.setCategory(config.category, mode: config.mode, options: config.options)
        }
        let plan = currentInputPlan(session)
        var mode = config.mode
        var options = config.options
        if #available(iOS 26.0, *), plan.usesHighQualityBluetooth {
            mode = .default
            options.insert(.bluetoothHighQualityRecording)
        }
        // Identical values do not post a route change, so re-applying on
        // every route change converges.
        if session.mode != mode || session.categoryOptions != options || session.category != config.category {
            try session.setCategory(config.category, mode: mode, options: options)
        }
    }

    /// Point the session at the user's chosen mic. Best-effort: a failure
    /// leaves iOS on its own route choice, which still records.
    private func routeInput(on session: AVAudioSession) {
        let plan = currentInputPlan(session)
        let ports = session.availableInputs ?? []
        let preferred = plan.preferredPortUID.flatMap { uid in ports.first { $0.uid == uid } }
        if session.preferredInput?.uid != preferred?.uid {
            try? session.setPreferredInput(preferred)
        }
        // The camera is always the front camera. With automatic audio
        // configuration off, the capture session no longer selects the
        // matching mic, so select the front data source of the built-in mic
        // ourselves. It only takes effect while the built-in mic is in use.
        if let builtIn = ports.first(where: { $0.portType == .builtInMic }),
           let front = builtIn.dataSources?.first(where: { $0.orientation == .front }) {
            if let patterns = front.supportedPolarPatterns,
               patterns.contains(.cardioid),
               front.preferredPolarPattern != .cardioid {
                try? front.setPreferredPolarPattern(.cardioid)
            }
            if builtIn.preferredDataSource?.dataSourceID != front.dataSourceID {
                try? builtIn.setPreferredDataSource(front)
            }
        }
    }

    private func currentInputPlan(_ session: AVAudioSession) -> MicInputPlan {
        let ports = (session.availableInputs ?? []).map { port -> MicPort in
            var hq = false
            if #available(iOS 26.0, *) {
                hq = port.bluetoothMicrophoneExtension?.highQualityRecording.isSupported ?? false
            }
            return MicPort(uid: port.uid, portType: port.portType.rawValue, supportsHighQualityRecording: hq)
        }
        return MicInputPlan.resolve(pin: Prefs.recordingMicSource, ports: ports)
    }
    #endif

    /// Invoke every registered re-arm handler on the main actor.
    private func fireReArm() {
        for handler in reArmHandlers.values {
            handler()
        }
    }

    // MARK: - Interruption / route-change re-arm

    /// Register once for the notifications that silently invalidate an
    /// `outputVolume` observer: an interruption ending, a route change, or a
    /// media-services reset. On each, re-apply the winning configuration and
    /// re-arm subscribers.
    private func configureNotificationsIfNeeded() {
        guard !notificationsRegistered, !suppressSessionWork else { return }
        notificationsRegistered = true

        #if os(iOS)
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()

        center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: session,
            queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                self?.handleInterruption(note)
            }
        }

        center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: session,
            queue: .main
        ) { [weak self] note in
            let rawReason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            MainActor.assumeIsolated {
                guard let self else { return }
                // Our own setCategory / setPreferredInput / data-source calls
                // post `.categoryChange` / `.routeConfigurationChange` route
                // changes. Re-applying on those could feed itself if a read-back
                // ever differs from what was set. Device changes (AirPods in or
                // out: `.newDeviceAvailable`, `.oldDeviceUnavailable`) and
                // changes long after our last apply still re-apply.
                if let rawReason,
                   let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason),
                   reason == .categoryChange || reason == .routeConfigurationChange,
                   let last = self.lastApplyAt, Date().timeIntervalSince(last) < 1.0 {
                    return
                }
                self.handleSessionDisruption()
            }
        }

        center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: session,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleSessionDisruption()
            }
        }
        #endif
    }

    #if os(iOS)
    /// On interruption end, re-apply + re-arm. On interruption begin we do
    /// nothing — iOS has taken the session and there's nothing to re-arm until
    /// it comes back.
    private func handleInterruption(_ note: Notification) {
        guard
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
            let type = AVAudioSession.InterruptionType(rawValue: raw)
        else { return }
        if type == .ended {
            handleSessionDisruption()
        }
    }
    #endif

    /// Re-establish the winning configuration on the live session and re-arm
    /// subscribers unconditionally — the observer they hold is presumed dead
    /// after a disruption, so we always want them to rebuild it.
    func handleSessionDisruption() {
        guard effectiveRole != nil else { return }
        // Force a re-apply by clearing the applied marker so the (possibly
        // unchanged) configuration is pushed again and the re-arm fires.
        appliedConfiguration = nil
        _ = applyEffectiveConfiguration()
        // `applyEffectiveConfiguration` fires re-arm because we cleared the
        // marker above (config now "differs" from nil).
    }
}
