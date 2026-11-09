//
//  WatchPrompterModel.swift
//  OpenPrompterWatch
//
//  MOCK-DATA PROTOTYPE OF THE APPLE WATCH COMPANION
//  ================================================
//
//  Every screen in this target reads one `@Observable` object,
//  `WatchPrompterModel`. Today that object holds sample data, and the
//  prompter "runs" on the watch itself so every control does something
//  visible in the simulator.
//
//  The seam
//  --------
//  Views never change the model directly. They call
//  `model.send(_ action: WatchAction)`, which forwards to a `PrompterLink`.
//
//    View ──send(WatchAction)──▶ PrompterLink ──▶ (prompter) ──state──▶ Model
//
//  `MockPrompterLink` closes that loop locally: it applies the action to the
//  model at once, as if the phone had done it and echoed the new state back.
//
//  What the real link must do (a `WatchConnectivity` implementation)
//  ------------------------------------------------------------------
//  1. Talk to the paired iPhone only. `WCSession` never reaches a Mac.
//     Send each `WatchAction` with `WCSession.sendMessage` while the phone is
//     reachable. On the phone, map it to the matching `RemoteEvent` and post
//     it onto `RemoteEventBus`, so the watch is "just another remote".
//     `.loadScript(id:)` has no `RemoteEvent` today and needs its own
//     handler on the phone side.
//  2. Do not try to reach a Mac directly. watchOS forbids raw sockets,
//     WebSockets and `NWConnection` for normal apps, and the simulator does
//     NOT enforce this, so a simulator demo would lie. Mac control must
//     relay through the iPhone (watch → iPhone → Mac over the LAN).
//  3. Receive state from the phone (current script, line, section, playing,
//     recording, elapsed time, markers) and write it into this model. The
//     phone is the source of truth; the watch only renders what it is told.
//     Use `updateApplicationContext` for the latest snapshot, so a watch
//     that wakes up gets current state without asking.
//  4. Expect to sleep. The app goes inactive when the wrist drops. On
//     reactivation, re-read the application context before showing
//     anything, and never assume a message sent while asleep arrived.
//
//  When the real link lands, delete the local timers in this file: the
//  phone, not the watch, advances lines and counts take time.
//

import Foundation
import Observation

// MARK: - Actions the watch sends

/// The watch's outgoing vocabulary. The first ten cases mirror the
/// `RemoteEvent` cases of the same name in the iOS app; `loadScript` is new.
/// Kept local on purpose: this target shares no source with the app target.
enum WatchAction: Hashable, Sendable {
    case playPause
    case lineUp
    case lineDown
    case nextSection
    case prevSection
    case jumpToStart
    case recordToggle
    case dropMarker
    case speedUp
    case speedDown
    case loadScript(id: String)
}

/// Where the watch sends its actions. One mock now, one WatchConnectivity
/// implementation later.
@MainActor
protocol PrompterLink: AnyObject {
    func send(_ action: WatchAction)
}

// MARK: - Sample data types

struct WatchScriptLine: Identifiable, Hashable {
    let id: Int
    let text: String
    var wordCount: Int { text.split(separator: " ").count }
}

struct WatchScriptSection: Identifiable, Hashable {
    let id: Int
    let heading: String
    let lines: [String]
}

struct WatchScript: Identifiable, Hashable {
    let id: String
    let title: String
    let folder: String
    let sections: [WatchScriptSection]

    var lineCount: Int { sections.reduce(0) { $0 + $1.lines.count } }
    var wordCount: Int {
        sections.flatMap(\.lines).reduce(0) { $0 + $1.split(separator: " ").count }
    }
}

struct TakeMarker: Identifiable, Hashable {
    let id = UUID()
    let number: Int
    let time: TimeInterval
    let section: String
}

enum WatchTab: Hashable {
    case nowReading, library, sections, record, coaching, about
}

// MARK: - Model

@MainActor
@Observable
final class WatchPrompterModel {

    // Navigation
    var selectedTab: WatchTab = .nowReading

    // Library
    var library: [WatchScript]
    var currentScript: WatchScript

    // Reading position, as a flat line index across all sections.
    var lineIndex: Int = 0
    var isPlaying = false
    var wordsPerMinute: Int = 150
    /// Line index where the current take started, for `jumpToStart`.
    var takeStartLine: Int = 0

    // Recording
    var isRecording = false
    var takeElapsed: TimeInterval = 0
    var markers: [TakeMarker] = []

    // Haptic coaching settings
    var countdownEnabled = true
    var countdownBeats = 3
    var paceDriftEnabled = true
    var paceDriftTolerance = 10        // percent
    var sectionCueEnabled = true
    var timeLeftEnabled = true
    var targetLengthSeconds = 60
    var timeLeftWarningSeconds = 30

    /// Set by the countdown before a take; the Record screen shows it.
    var countdownRemaining: Int?

    @ObservationIgnored var link: PrompterLink?
    @ObservationIgnored private var readingTask: Task<Void, Never>?
    @ObservationIgnored private var takeTask: Task<Void, Never>?

    init(library: [WatchScript] = SampleScripts.all) {
        self.library = library
        self.currentScript = library[0]
    }

    /// The only way views change prompter state.
    func send(_ action: WatchAction) {
        link?.send(action)
    }

    // MARK: Derived reading state

    var flatLines: [(section: WatchScriptSection, text: String)] {
        currentScript.sections.flatMap { s in s.lines.map { (s, $0) } }
    }

    var totalLines: Int { currentScript.lineCount }

    var currentLine: String {
        let lines = flatLines
        return lines.indices.contains(lineIndex) ? lines[lineIndex].text : ""
    }

    var nextLine: String? {
        let lines = flatLines
        return lines.indices.contains(lineIndex + 1) ? lines[lineIndex + 1].text : nil
    }

    var currentSection: WatchScriptSection {
        let lines = flatLines
        return lines.indices.contains(lineIndex) ? lines[lineIndex].section : currentScript.sections[0]
    }

    /// First flat line index of each section.
    func startLine(of section: WatchScriptSection) -> Int {
        var index = 0
        for s in currentScript.sections {
            if s.id == section.id { return index }
            index += s.lines.count
        }
        return 0
    }

    var progress: Double {
        guard totalLines > 1 else { return 0 }
        return Double(lineIndex) / Double(totalLines - 1)
    }

    var secondsRemaining: TimeInterval {
        let words = flatLines.dropFirst(lineIndex).reduce(0) {
            $0 + $1.text.split(separator: " ").count
        }
        return Double(words) / Double(wordsPerMinute) * 60
    }

    /// True when the next line starts a new section (drives the section cue).
    var nextLineStartsSection: Bool {
        let lines = flatLines
        guard lines.indices.contains(lineIndex + 1) else { return false }
        return lines[lineIndex + 1].section.id != lines[lineIndex].section.id
    }

    // MARK: Local mock behaviour (deleted when the real link lands)

    func applyLocally(_ action: WatchAction) {
        switch action {
        case .playPause:
            isPlaying.toggle()
            isPlaying ? startReading() : stopReading()
        case .lineUp:
            lineIndex = max(0, lineIndex - 1)
        case .lineDown:
            lineIndex = min(totalLines - 1, lineIndex + 1)
        case .nextSection:
            let ids = currentScript.sections.map(\.id)
            if let i = ids.firstIndex(of: currentSection.id), i + 1 < ids.count {
                lineIndex = startLine(of: currentScript.sections[i + 1])
            }
        case .prevSection:
            let ids = currentScript.sections.map(\.id)
            if let i = ids.firstIndex(of: currentSection.id) {
                let start = startLine(of: currentSection)
                // Like a music player: first press returns to the section top.
                if lineIndex > start || i == 0 {
                    lineIndex = start
                } else {
                    lineIndex = startLine(of: currentScript.sections[i - 1])
                }
            }
        case .jumpToStart:
            lineIndex = takeStartLine
        case .recordToggle:
            isRecording ? stopTake() : startTake()
        case .dropMarker:
            guard isRecording else { return }
            markers.append(TakeMarker(number: markers.count + 1,
                                      time: takeElapsed,
                                      section: currentSection.heading))
        case .speedUp:
            wordsPerMinute = min(260, wordsPerMinute + 10)
        case .speedDown:
            wordsPerMinute = max(80, wordsPerMinute - 10)
        case .loadScript(let id):
            guard let script = library.first(where: { $0.id == id }) else { return }
            stopReading()
            isPlaying = false
            currentScript = script
            lineIndex = 0
            takeStartLine = 0
            selectedTab = .nowReading
        }
    }

    private func startReading() {
        readingTask?.cancel()
        readingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let words = max(3, self.currentLine.split(separator: " ").count)
                let seconds = Double(words) / Double(self.wordsPerMinute) * 60
                try? await Task.sleep(for: .seconds(seconds))
                if Task.isCancelled { return }
                if self.sectionCueEnabled && self.nextLineStartsSection {
                    WatchHaptics.play(.sectionCue)
                }
                if self.lineIndex >= self.totalLines - 1 {
                    self.isPlaying = false
                    return
                }
                self.lineIndex += 1
            }
        }
    }

    private func stopReading() {
        readingTask?.cancel()
        readingTask = nil
    }

    private func startTake() {
        takeTask?.cancel()
        markers = []
        takeElapsed = 0
        takeTask = Task { [weak self] in
            guard let self else { return }
            if self.countdownEnabled {
                for beat in stride(from: self.countdownBeats, through: 1, by: -1) {
                    self.countdownRemaining = beat
                    WatchHaptics.play(.countdownBeat)
                    try? await Task.sleep(for: .seconds(1))
                    if Task.isCancelled { self.countdownRemaining = nil; return }
                }
                self.countdownRemaining = nil
            }
            self.isRecording = true
            self.takeStartLine = self.lineIndex
            WatchHaptics.play(.takeStart)
            if !self.isPlaying { self.applyLocally(.playPause) }
            let warnAt = self.targetLengthSeconds - self.timeLeftWarningSeconds
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                self.takeElapsed += 1
                let t = Int(self.takeElapsed)
                if self.timeLeftEnabled && warnAt > 0 && t == warnAt {
                    WatchHaptics.play(.timeLeft)
                }
                if self.timeLeftEnabled && t == self.targetLengthSeconds {
                    WatchHaptics.play(.targetReached)
                }
            }
        }
    }

    private func stopTake() {
        takeTask?.cancel()
        takeTask = nil
        countdownRemaining = nil
        isRecording = false
        WatchHaptics.play(.takeStop)
        if isPlaying { applyLocally(.playPause) }
    }

    /// A model wired to its own mock link. Used by the app and the previews.
    static func mock() -> WatchPrompterModel {
        let model = WatchPrompterModel()
        model.link = MockPrompterLink(model: model)
        return model
    }

    /// A mid-take snapshot for previews.
    static func mockRecording() -> WatchPrompterModel {
        let model = mock()
        model.isRecording = true
        model.takeElapsed = 47
        model.lineIndex = 6
        model.markers = [
            TakeMarker(number: 1, time: 12, section: "Cold open"),
            TakeMarker(number: 2, time: 38, section: "The problem"),
        ]
        return model
    }
}

// MARK: - Mock link

/// Applies every action straight to the model, standing in for the iPhone.
@MainActor
final class MockPrompterLink: PrompterLink {
    private weak var model: WatchPrompterModel?

    init(model: WatchPrompterModel) {
        self.model = model
    }

    func send(_ action: WatchAction) {
        model?.applyLocally(action)
    }
}
