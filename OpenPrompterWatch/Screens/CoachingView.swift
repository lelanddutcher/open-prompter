//
//  CoachingView.swift
//  OpenPrompterWatch
//
//  Haptic coaching settings. Each cue has a Preview button that plays it.
//

import SwiftUI

struct CoachingView: View {
    @Environment(WatchPrompterModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List {
            Section {
                Toggle("Countdown taps", isOn: $model.countdownEnabled)
                if model.countdownEnabled {
                    Stepper("\(model.countdownBeats) beats",
                            value: $model.countdownBeats, in: 1...10)
                }
                previewButton { WatchHaptics.playCountdown(beats: model.countdownBeats) }
            } header: {
                MonoLabel("before a take")
            }

            Section {
                Toggle("Pace drift", isOn: $model.paceDriftEnabled)
                if model.paceDriftEnabled {
                    Stepper("±\(model.paceDriftTolerance)%",
                            value: $model.paceDriftTolerance, in: 5...30, step: 5)
                }
                HStack {
                    Button("Behind") { WatchHaptics.play(.paceSlow) }
                    Button("Ahead") { WatchHaptics.play(.paceFast) }
                }
                .buttonStyle(.bordered)
                .tint(WatchTheme.amber)
            } header: {
                MonoLabel("pace · \(model.wordsPerMinute) wpm")
            }

            Section {
                Toggle("Line before section", isOn: $model.sectionCueEnabled)
                previewButton { WatchHaptics.play(.sectionCue) }
            } header: {
                MonoLabel("section change")
            }

            Section {
                Toggle("Time left", isOn: $model.timeLeftEnabled)
                if model.timeLeftEnabled {
                    Stepper("Target \(TimeInterval(model.targetLengthSeconds).clock)",
                            value: $model.targetLengthSeconds, in: 15...600, step: 15)
                    Stepper("Warn \(model.timeLeftWarningSeconds)s left",
                            value: $model.timeLeftWarningSeconds, in: 5...120, step: 5)
                }
                HStack {
                    Button("Warn") { WatchHaptics.play(.timeLeft) }
                    Button("End") { WatchHaptics.play(.targetReached) }
                }
                .buttonStyle(.bordered)
                .tint(WatchTheme.amber)
            } header: {
                MonoLabel("target length")
            }
        }
        .navigationTitle("Coaching")
    }

    private func previewButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label("Preview", systemImage: "waveform")
        }
        .tint(WatchTheme.amber)
    }
}

#Preview("Coaching") {
    NavigationStack { CoachingView() }
        .environment(WatchPrompterModel.mock())
}
