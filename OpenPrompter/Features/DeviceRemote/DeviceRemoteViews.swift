//
//  DeviceRemoteViews.swift
//  OpenPrompter
//
//  Settings → other devices (be controlled, or control another device),
//  and the remote control itself.
//

import SwiftUI

// MARK: - Settings

struct DeviceRemoteSettingsView: View {
    @AppStorage(PrefKey.deviceRemoteHostEnabled.rawValue) private var hostEnabled = false
    private var host: DeviceRemoteHost { .shared }

    var body: some View {
        Form {
            Section {
                Toggle("allow control from my other devices", isOn: $hostEnabled)
                if hostEnabled {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("pairing code")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Theme.muted)
                        Text(spaced(host.code))
                            .font(.system(size: 34, weight: .bold, design: .monospaced))
                            .foregroundStyle(Theme.green)
                            // Selectable text with its own label sends
                            // macOS accessibility into endless recursion and
                            // crashes the app, so only iOS can select it.
                            #if os(iOS)
                            .textSelection(.enabled)
                            #endif
                            .accessibilityLabel("Pairing code \(host.code.map(String.init).joined(separator: " "))")
                        Text(hostStateText)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.dim)
                    }
                    .padding(.vertical, 4)

                    if !host.controllers.isEmpty {
                        ForEach(host.controllers, id: \.self) { name in
                            Label(name, systemImage: "dot.radiowaves.left.and.right")
                                .foregroundStyle(Theme.fg)
                        }
                    }

                    Button("New code", role: .destructive) { host.resetCode() }
                }
            } header: {
                Text("this device is the prompter")
            } footer: {
                Text("Open Prompter on your Mac, iPad or another iPhone finds this device nearby, even when the two aren't on the same Wi-Fi. Type the code there once. A new code disconnects every device that used the old one.")
            }

            Section {
                NavigationLink {
                    DeviceRemoteControlView()
                } label: {
                    Label("control another device", systemImage: "appletvremote.gen4")
                }
            } footer: {
                Text("Drive the prompter on another device: play, speed, sections, record and markers.")
            }
        }
        .padListWidth()
        .frame(maxWidth: .infinity)
        .navigationTitle("other devices")
        .inlineNavigationTitle()
        .onChange(of: hostEnabled) { _, on in
            if on { host.start() } else { host.stop() }
        }
    }

    private var hostStateText: String {
        Self.hostStateText(host.state, connected: !host.controllers.isEmpty, hidden: host.isHidden)
    }

    static func hostStateText(_ state: DeviceRemoteHost.State, connected: Bool, hidden: Bool) -> String {
        switch state {
        case .off, .starting: return "Starting…"
        case .advertising where connected: return "Connected."
        case .advertising where hidden:
            #if os(macOS)
            return "Other devices can't find this Mac. Allow Open Prompter in System Settings → Privacy & Security → Local Network."
            #else
            return "Other devices can't find this device. Allow Open Prompter in Settings → Privacy & Security → Local Network."
            #endif
        case .advertising: return "Waiting for a device. Keep Open Prompter open on this device."
        case .failed(let message): return "Not available: \(message)"
        }
    }

    private func spaced(_ code: String) -> String {
        guard code.count == 6 else { return code }
        return "\(code.prefix(3)) \(code.suffix(3))"
    }
}

// MARK: - Remote control

struct DeviceRemoteControlView: View {
    @State private var controller = DeviceRemoteController()
    @State private var codeEntry = ""
    @State private var showCodeEntry = false

    var body: some View {
        Group {
            switch controller.state {
            case .connected(let name):
                DeviceRemotePanel(controller: controller, peerName: name)
            case .connecting(let name):
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Connecting to \(name)…")
                        .foregroundStyle(Theme.muted)
                    Button("Cancel") { controller.disconnect() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            default:
                peerList
            }
        }
        .background(Theme.bg)
        .navigationTitle("remote control")
        .inlineNavigationTitle()
        .onAppear { controller.startBrowsing() }
        .onDisappear {
            controller.disconnect()
            controller.stopBrowsing()
        }
        .onChange(of: controller.state) { _, state in
            if case .needsCode = state {
                codeEntry = ""
                showCodeEntry = true
            }
        }
        .alert(codePrompt, isPresented: $showCodeEntry) {
            TextField("123456", text: $codeEntry)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
            Button("Connect") {
                controller.submitCode(codeEntry.filter(\.isNumber))
            }
            Button("Cancel", role: .cancel) { controller.disconnect() }
        } message: {
            Text("On the prompter: Settings → other devices. Turn on control and type the code shown there.")
        }
    }

    private var codePrompt: String {
        if case .needsCode(let name) = controller.state { return "Code for \(name)" }
        return "Pairing code"
    }

    private var peerList: some View {
        List {
            if case .failed(let message) = controller.state {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Theme.amber)
                }
            }
            Section {
                if controller.peers.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Looking for devices…")
                            .foregroundStyle(Theme.muted)
                    }
                } else {
                    ForEach(controller.peers) { peer in
                        Button {
                            controller.connect(to: peer)
                        } label: {
                            Label(peer.name, systemImage: "iphone.gen3")
                                .foregroundStyle(Theme.fg)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                    }
                }
            } header: {
                Text("nearby")
            } footer: {
                Text("On the device with the script: Settings → other devices → allow control. It shows up here when Open Prompter is open on it.")
            }
        }
    }
}

/// The connected control surface.
struct DeviceRemotePanel: View {
    let controller: DeviceRemoteController
    let peerName: String

    private var status: PrompterStatus { controller.status }

    var body: some View {
        VStack(spacing: 0) {
            header
            if status.scriptTitle == nil {
                Spacer()
                Text("No script open on \(peerName).")
                    .foregroundStyle(Theme.muted)
                Spacer()
            } else {
                sectionList
                controls
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(peerName, systemImage: "dot.radiowaves.left.and.right")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.green)
                Spacer()
                if let started = status.recordingStartedAt {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let seconds = max(0, Int(context.date.timeIntervalSince(started)))
                        Label(String(format: "REC %d:%02d", seconds / 60, seconds % 60), systemImage: "record.circle")
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundStyle(Theme.red)
                    }
                }
                Button("Disconnect") { controller.disconnect() }
                    .font(.system(size: 13))
            }
            Text(status.scriptTitle ?? " ")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Theme.fg)
                .lineLimit(1)
            ProgressView(value: status.progress)
                .tint(Theme.green)
        }
        .padding(16)
        .background(Theme.surface)
    }

    private var sectionList: some View {
        ScrollViewReader { proxy in
            List {
                ForEach(Array(status.sections.enumerated()), id: \.offset) { index, title in
                    Button {
                        controller.jumpToSection(index)
                    } label: {
                        HStack {
                            Text(title)
                                .foregroundStyle(index == status.currentSection ? Theme.green : Theme.fg)
                                .fontWeight(index == status.currentSection ? .semibold : .regular)
                            Spacer()
                            if index == status.currentSection {
                                Image(systemName: "chevron.left")
                                    .foregroundStyle(Theme.green)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .id(index)
                }
            }
            .onChange(of: status.currentSection) { _, index in
                guard let index else { return }
                withAnimation { proxy.scrollTo(index, anchor: .center) }
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                control("Previous section", "backward.end.fill") { controller.send(.prevSection) }
                control("Line up", "chevron.up") { controller.send(.lineUp) }
                Button {
                    controller.send(.playPause)
                } label: {
                    Image(systemName: status.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 28, weight: .bold))
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .foregroundStyle(Color.black)
                        .background(status.voiceActive ? Theme.muted : Theme.green, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(status.voiceActive)
                .accessibilityLabel(status.isPlaying ? "Pause" : "Play")
                .keyboardShortcut(.space, modifiers: [])
                control("Line down", "chevron.down") { controller.send(.lineDown) }
                control("Next section", "forward.end.fill") { controller.send(.nextSection) }
            }
            HStack(spacing: 10) {
                control("Slower", "tortoise.fill") { controller.send(.speedDown) }
                Text(String(format: "%.0f", status.speed))
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.muted)
                    .frame(minWidth: 44)
                control("Faster", "hare.fill") { controller.send(.speedUp) }
                Spacer(minLength: 8)
                control("Back to take start", "arrow.uturn.backward") { controller.send(.jumpToStart) }
                if status.recordingAvailable {
                    control(
                        status.isRecording ? "Stop recording" : "Record",
                        status.isRecording ? "stop.fill" : "record.circle",
                        tint: Theme.red
                    ) { controller.send(.recordToggle) }
                    control("Drop marker", "flag.fill", tint: Theme.amber) { controller.send(.dropMarker) }
                        .disabled(!status.isRecording)
                }
            }
            if status.voiceActive {
                Text("Voice follow is on: the prompter follows your voice, so play is off.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)
            }
        }
        .padding(16)
        .background(Theme.surface)
    }

    private func control(
        _ label: String,
        _ systemImage: String,
        tint: Color = Theme.fg,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 52, height: 52)
                .background(Theme.bg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }
}
