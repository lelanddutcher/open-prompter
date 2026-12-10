//
//  RecordingSettingsView.swift
//  OpenPrompter
//
//  Settings section for the recording feature (V2 Design 02 §"Settings UI").
//  Sits in `SettingsView` between Camera and Remote Control. Shown when
//  EITHER `labs.recording` is on OR the user has previously interacted with
//  the recording feature (we infer that from the photo-permission flag —
//  asking for photo permission is conclusive proof the user has touched
//  recording at least once).
//

import AVFoundation
import SwiftUI

struct RecordingSettingsView: View {
    /// Live audio-route monitor so the status row can show what iOS is
    /// actually picking up right now. Owned by AppState so the routing
    /// observer survives sheet presentation cycles.
    @Bindable var routeMonitor: AudioRouteMonitor

    // @AppStorage so picker changes here propagate to a foreground prompter
    // view without re-mounting the prompter.
    @AppStorage(PrefKey.recordingQuality.rawValue) private var qualityRaw: String = "high"
    @AppStorage(PrefKey.recordingFramerate.rawValue) private var framerateRaw: String = "fps30"
    @AppStorage(PrefKey.recordingResolution.rawValue) private var resolutionRaw: String = "full"
    @AppStorage(PrefKey.recordingAspect.rawValue) private var aspectRaw: String = "ratio16x9"
    @AppStorage(PrefKey.recordingStabilization.rawValue) private var stabilizationRaw: String = "off"
    @AppStorage(PrefKey.recordingCountdown.rawValue) private var countdownRaw: String = "three"
    @AppStorage(PrefKey.recordingIndicator.rawValue) private var indicatorRaw: String = "both"
    @AppStorage(PrefKey.recordingSaveToScriptFolder.rawValue) private var saveToScriptFolder: Bool = false
    /// 3.1 item 3 — mirror the RECORDED FILE selfie-style. Default off (true
    /// image), which is what every build before 3.1 wrote.
    @AppStorage(PrefKey.recordingMirrorVideo.rawValue) private var mirrorRecordedVideo: Bool = false

    /// Pinned mic source — port UID, "auto", or "builtin". Read live so the
    /// status row updates when route changes flip the available list.
    @State private var pinnedMic: String

    init(routeMonitor: AudioRouteMonitor) {
        self.routeMonitor = routeMonitor
        _pinnedMic = State(initialValue: Prefs.recordingMicSource ?? "builtin")
    }

    var body: some View {
        Group {
            Section("recording") {
                Picker("quality", selection: $qualityRaw) {
                    ForEach(RecordingQuality.allCases, id: \.rawValue) { q in
                        Text(q.descriptionWithStorageEstimate(framerate: framerate))
                            .tag(q.rawValue)
                    }
                }
                .pickerStyle(.menu)
                Text("standard is fine for social. high gives more headroom for editing.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)

                Picker("resolution", selection: $resolutionRaw) {
                    ForEach(RecordingResolution.allCases, id: \.rawValue) { r in
                        Text(r.displayName).tag(r.rawValue)
                    }
                }
                .pickerStyle(.menu)
                Text("full keeps every pixel the camera gives you, for reframing in post. 4k and 1080p make smaller files that upload faster.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)

                Picker("framerate", selection: $framerateRaw) {
                    ForEach(RecordingFramerate.allCases, id: \.rawValue) { f in
                        Text(f.displayName).tag(f.rawValue)
                    }
                }
                .pickerStyle(.menu)
                Text("30 is the social-platform standard. 60 is for slow-mo in post.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)

                // Aspect (shape). V3 §07: the picker sets SHAPE ONLY — the
                // recording orientation follows how the phone is held.
                // `availableAspects` filters by OS — 1:1 requires the iOS 26
                // dynamic-aspect API to crop from the front sensor, so we hide
                // it on older iOS rather than silently demoting the user's
                // choice. The other three (4:3, 16:9, open gate) work
                // everywhere via the existing largest-area fallback.
                Picker("aspect", selection: $aspectRaw) {
                    ForEach(availableAspects, id: \.rawValue) { aspect in
                        Text(aspect.displayName).tag(aspect.rawValue)
                    }
                }
                .pickerStyle(.menu)
                Text("aspect sets the shape. hold the phone upright for tall, sideways for wide — the recording follows.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)

                // Microphone — status row + picker
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("current source")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .tracking(0.5)
                            .foregroundStyle(Theme.dim)
                        Spacer()
                        Text(routeMonitor.currentRouteName.lowercased())
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Theme.fg)
                    }
                }

                Picker("preferred input", selection: $pinnedMic) {
                    Text("auto").tag("auto")
                    Text("built-in").tag("builtin")
                    ForEach(routeMonitor.selectableInputs) { input in
                        Text(input.displayName).tag(input.id)
                    }
                    // If the user pinned an accessory that isn't currently
                    // present, show it in italic so they know the pin is
                    // preserved for when it reconnects.
                    if let pinnedUID = pinIfNotConnected() {
                        Text("\(pinnedUID) (not connected)")
                            .italic()
                            .tag(pinnedMic)
                    }
                }
                .pickerStyle(.menu)
                .onChange(of: pinnedMic) { _, new in
                    Prefs.recordingMicSource = new
                    // Re-route a live capture session to the new pick now,
                    // not at the next take.
                    AudioSessionCoordinator.shared.refreshInputRouting()
                }
                // `availableInputs` only lists ports for the session's
                // current category. Put the session in the capture category
                // (Bluetooth allowed, not activated) while the picker is on
                // screen so AirPods and other headsets are listed.
                .onAppear {
                    AudioSessionCoordinator.shared.claim(.inputDiscovery, configuration: .inputDiscovery)
                    routeMonitor.refresh()
                    // 3.1 listed the built-in mic as its own row, so a user may
                    // have pinned its port UID. 3.2 lists it once, as
                    // "built-in"; map the old pin so the picker shows it.
                    if routeMonitor.availableInputs.contains(where: {
                        $0.id == pinnedMic && $0.portType == AudioPortType.builtInMic
                    }) {
                        pinnedMic = MicInputPlan.builtInPin
                    }
                }
                .onDisappear {
                    AudioSessionCoordinator.shared.release(.inputDiscovery)
                }
                Text("auto lets ios pick — it can grab whatever bluetooth headset you have nearby. built-in is safer if you keep airpods on your desk.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)

                // Selfie-mirror for the FILE. Worded to keep it clearly apart
                // from the in-prompter mirror chip, which flips only what is
                // on screen for beam-splitter rigs and never touches the
                // recording — the help text says so explicitly because the
                // two live in different places and would otherwise read as
                // the same setting.
                Toggle("mirror recorded video", isOn: $mirrorRecordedVideo)
                Text("flips the saved file left-to-right, like snapchat and the stock selfie camera — so text you hold up reads backwards. off records the true image. this is not the on-screen mirror chip in the prompter, which only flips what you see.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)

                Picker("stabilization", selection: $stabilizationRaw) {
                    ForEach(RecordingStabilization.allCases, id: \.rawValue) { s in
                        Text(s.displayName).tag(s.rawValue)
                    }
                }
                .pickerStyle(.menu)
                Text("off is best when the phone is mounted. standard helps for hand-held.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)

                Picker("countdown", selection: $countdownRaw) {
                    ForEach(RecordingCountdown.allCases, id: \.rawValue) { c in
                        Text(c.displayName).tag(c.rawValue)
                    }
                }
                .pickerStyle(.menu)

                // Save destinations
                Toggle("photos library", isOn: .constant(true))
                    .disabled(true)
                Toggle("also save next to script", isOn: $saveToScriptFolder)
                Text("saves a copy of each recording into the same folder as your script. files app handles uploading to icloud automatically if your script lives there.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)

                // Recording indicator
                Picker("recording indicator", selection: $indicatorRaw) {
                    if RecordingIndicatorPref.deviceSupportsLiveActivity {
                        Text("dynamic island only").tag("islandOnly")
                        Text("both dynamic island and tally light").tag("both")
                    }
                    Text("tally light only").tag("tallyOnly")
                }
                .pickerStyle(.menu)
                Text(RecordingIndicatorPref.deviceSupportsLiveActivity
                     ? "dynamic island shows the recording state across apps. tally light is the in-app red border."
                     : "this device doesn't support dynamic island, so only the in-app tally light is available.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)
            }
        }
    }

    private var framerate: RecordingFramerate {
        RecordingFramerate(rawValue: framerateRaw) ?? .fps30
    }

    /// SHAPE cases the picker should show (V3 §07). Four rows, orientation-
    /// agnostic — the downgrade-safety alias `.legacyVertical9x16` is never
    /// listed (it is not in the canonical list). Filtered to shapes the
    /// device's front camera actually supports (via `supportedDynamicAspectRatios`
    /// on iOS 26+, or the pre-iOS-26 native-aspect fallback set), so the user
    /// can only select a shape their hardware can deliver — no silent
    /// demotions to openGate for unsupported picks.
    ///
    /// Order comes from `RecordingAspect.surfacedCases` — the SINGLE source of
    /// truth — so the picker cannot drift from the enum again. It used to
    /// duplicate the list locally, which silently swallowed the 3.1 reorder
    /// that put open gate (the new default) first: the enum changed, the
    /// picker didn't. `supportedRecordingAspects()` returns a Set, so the
    /// device filter is order-agnostic and leaves `surfacedCases`' order
    /// intact. `.wide` is always supported; only `.square` is gated on the
    /// device declaring 1:1.
    private var availableAspects: [RecordingAspect] {
        let canonical: [RecordingAspect] = RecordingAspect.surfacedCases
        let supported = CameraStore.supportedRecordingAspects()
        return canonical.filter { supported.contains($0) }
    }

    private func pinIfNotConnected() -> String? {
        guard pinnedMic != "auto", pinnedMic != "builtin" else { return nil }
        let connected = Set(routeMonitor.selectableInputs.map { $0.id })
        if connected.contains(pinnedMic) { return nil }
        return pinnedMic
    }
}
