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
    #if os(macOS)
    @AppStorage(PrefKey.recordingSaveToPhotos.rawValue) private var saveToPhotos: Bool = true
    @AppStorage(RecordingFolder.nameKey) private var recordingFolderName: String = ""
    @State private var folderError: String? = nil
    #endif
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

                GatedMenuPicker(
                    title: "framerate",
                    identifier: "settings.framerate",
                    selection: $framerateRaw,
                    options: RecordingFramerate.allCases.map { f in
                        .init(value: f.rawValue, label: f.displayName,
                              note: capabilities.framerateNote(f, shape: aspect))
                    }
                )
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
                GatedMenuPicker(
                    title: "aspect",
                    identifier: "settings.aspect",
                    selection: $aspectRaw,
                    options: availableAspects.map { shape in
                        .init(value: shape.rawValue, label: shape.displayName,
                              note: capabilities.shapeNote(shape, framerate: framerate))
                    }
                )
                Text(aspectFootnote)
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
                    #if os(macOS)
                    // Both iPhone rows mean "the system default" on a Mac.
                    Text("system default").tag("builtin")
                    #else
                    Text("auto").tag("auto")
                    Text("built-in").tag("builtin")
                    #endif
                    ForEach(routeMonitor.selectableInputs) { input in
                        Text(input.displayName).tag(input.id)
                    }
                    // A pinned accessory that is unplugged stays pinned, so
                    // it is used again when it comes back. Name it as not
                    // connected; recording uses the built-in mic meanwhile.
                    if pinIfNotConnected() != nil {
                        Text(AudioRouteMonitor.disconnectedPinLabel(name: Prefs.recordingMicSourceName))
                            .tag(pinnedMic)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("settings.micSource")
                .onChange(of: pinnedMic) { _, new in
                    Prefs.recordingMicSource = new
                    if let picked = routeMonitor.selectableInputs.first(where: { $0.id == new }) {
                        Prefs.recordingMicSourceName = picked.displayName
                    }
                    // Re-route a live capture session to the new pick now,
                    // not at the next take.
                    AudioSessionCoordinator.shared.refreshInputRouting()
                }
                // `availableInputs` only lists ports for the session's
                // current category. Put the session in the capture category
                // (Bluetooth allowed, not activated) while the picker is on
                // screen so AirPods and other headsets are listed.
                .onAppear {
                    #if os(macOS)
                    if pinnedMic == "auto" { pinnedMic = "builtin" }
                    #endif
                    AudioSessionCoordinator.shared.claim(.inputDiscovery, configuration: .inputDiscovery)
                    routeMonitor.refresh()
                    rememberPinnedMicName()
                    // 3.1 listed the built-in mic as its own row, so a user may
                    // have pinned its port UID. 3.2 lists it once, as
                    // "built-in"; map the old pin so the picker shows it.
                    if routeMonitor.availableInputs.contains(where: {
                        $0.id == pinnedMic && $0.portType == AudioPortType.builtInMic
                    }) {
                        pinnedMic = MicInputPlan.builtInPin
                    }
                }
                .onChange(of: routeMonitor.availableInputs) { _, _ in rememberPinnedMicName() }
                .onDisappear {
                    AudioSessionCoordinator.shared.release(.inputDiscovery)
                }
                if pinIfNotConnected() != nil {
                    Text("that mic isn't connected. recordings use the built-in mic until you plug it back in.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.dim)
                        .accessibilityIdentifier("settings.micSource.disconnected")
                }
                #if os(macOS)
                Text("recording and voice tracking both use this mic. system default follows System Settings → Sound.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)
                #else
                Text("auto lets ios pick — it can grab whatever bluetooth headset you have nearby. built-in is safer if you keep airpods on your desk.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)
                #endif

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

                #if os(iOS)   // Mac cameras have no stabilization modes
                GatedMenuPicker(
                    title: "stabilization",
                    identifier: "settings.stabilization",
                    selection: $stabilizationRaw,
                    options: RecordingStabilization.allCases.map { s in
                        .init(value: s.rawValue, label: s.displayName,
                              note: capabilities.allows(stabilization: s, framerate: framerate)
                                ? nil : "not at \(framerate.displayName)")
                    }
                )
                Text("off is best when the phone is mounted. standard helps for hand-held.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)
                #endif

                Picker("countdown", selection: $countdownRaw) {
                    ForEach(RecordingCountdown.allCases, id: \.rawValue) { c in
                        Text(c.displayName).tag(c.rawValue)
                    }
                }
                .pickerStyle(.menu)

                // Save destinations
                #if os(macOS)
                LabeledContent("recordings folder") {
                    HStack(spacing: 8) {
                        Text(recordingFolderName.isEmpty ? "none" : recordingFolderName)
                            .foregroundStyle(Theme.dim)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button(recordingFolderName.isEmpty ? "choose…" : "change…") { chooseRecordingFolder() }
                            .accessibilityIdentifier("settings.recordingFolder.choose")
                        if !recordingFolderName.isEmpty {
                            Button("remove") { RecordingFolder.clear() }
                                .accessibilityIdentifier("settings.recordingFolder.remove")
                        }
                    }
                }
                if let folderError {
                    Text(folderError)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.amber)
                }
                Toggle("photos library", isOn: recordingFolderName.isEmpty ? .constant(true) : $saveToPhotos)
                    .disabled(recordingFolderName.isEmpty)
                Text(recordingFolderName.isEmpty
                     ? "recordings go to photos. choose a folder to save them there too, or there only."
                     : "if the folder can't be reached, the recording goes to photos so it isn't lost.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)
                #else
                Toggle("photos library", isOn: .constant(true))
                    .disabled(true)
                #endif
                Toggle("also save next to script", isOn: $saveToScriptFolder)
                Text("saves a copy of each recording into the same folder as your script. if that folder is in icloud drive, icloud uploads it for you.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)

                #if os(iOS)   // the tally light is the only indicator on a Mac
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
                #endif
            }
        }
        .onAppear { settleCombination() }
        .onChange(of: aspectRaw) { _, _ in settleCombination() }
        .onChange(of: framerateRaw) { _, _ in settleCombination() }
    }

    #if os(macOS)
    private func chooseRecordingFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
        panel.message = "Choose the folder for your recordings."
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try RecordingFolder.choose(url)
            folderError = nil
        } catch {
            folderError = "couldn't use that folder: \(error.localizedDescription)"
        }
    }
    #endif

    private var framerate: RecordingFramerate {
        RecordingFramerate(rawValue: framerateRaw) ?? .fps30
    }

    private var aspect: RecordingAspect {
        RecordingAspect(rawValue: aspectRaw)?.canonicalShape ?? .default
    }

    private var capabilities: RecordingCapabilities { CameraStore.recordingCapabilities() }

    #if os(macOS)
    private static let openGateNote = "open gate keeps everything the camera sees. reframe in post."
    private static let shapeNote = "the shape is the video you get, cut from the middle of the camera's picture."
    #else
    private static let openGateNote = "open gate keeps the whole sensor and follows how you hold the phone. reframe in post."
    private static let shapeNote = "the shape is the video you get, upright or sideways. the crop is set when you press record."
    #endif

    private var aspectFootnote: String {
        aspect == .openGate
            ? Self.openGateNote
            : Self.shapeNote
    }

    /// Settles a stored combination the camera cannot do (a pick made in an
    /// older build, or synced from another device): the shape wins, the
    /// frame rate drops to the best one the shape allows, and cinematic
    /// steps down to standard where the camera has no cinematic mode. The
    /// capture path clamps the same way, so this only keeps the screen
    /// honest about what will be recorded.
    private func settleCombination() {
        let rate = capabilities.effectiveFramerate(shape: aspect, requested: framerate)
        if rate != framerate { framerateRaw = rate.rawValue }
        let stab = RecordingStabilization(rawValue: stabilizationRaw) ?? .off
        let settled = capabilities.effectiveStabilization(stab, framerate: rate)
        if settled != stab { stabilizationRaw = settled.rawValue }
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

    /// Pins saved before 3.5.1 have no stored name; learn it the next time
    /// the accessory is connected while Settings is open.
    private func rememberPinnedMicName() {
        if let input = routeMonitor.selectableInputs.first(where: { $0.id == pinnedMic }) {
            Prefs.recordingMicSourceName = input.displayName
        }
    }

    private func pinIfNotConnected() -> String? {
        guard pinnedMic != "auto", pinnedMic != "builtin" else { return nil }
        let connected = Set(routeMonitor.selectableInputs.map { $0.id })
        if connected.contains(pinnedMic) { return nil }
        return pinnedMic
    }
}

/// A menu picker whose unavailable rows are disabled buttons. A
/// `.menu`-style `Picker` ignores `.disabled` on its rows, so an impossible
/// combination stayed tappable there.
struct GatedMenuPicker: View {
    struct Option: Identifiable {
        let value: String
        let label: String
        /// Why the row is unavailable; nil when it can be picked.
        let note: String?
        var id: String { value }
    }

    let title: String
    let identifier: String
    @Binding var selection: String
    let options: [Option]

    var body: some View {
        LabeledContent(title) {
            Menu {
                ForEach(options) { option in
                    Button {
                        selection = option.value
                    } label: {
                        if option.value == selection {
                            Label(rowText(option), systemImage: "checkmark")
                        } else {
                            Text(rowText(option))
                        }
                    }
                    .disabled(option.note != nil)
                }
            } label: {
                Text(options.first { $0.value == selection }?.label ?? selection)
            }
            .accessibilityIdentifier(identifier)
        }
    }

    private func rowText(_ option: Option) -> String {
        option.note.map { "\(option.label) — \($0)" } ?? option.label
    }
}
