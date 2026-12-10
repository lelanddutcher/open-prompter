//
//  NowReadingView.swift
//  OpenPrompterWatch
//
//  Section heading, current and next line, time left, a big play/pause
//  (Double Tap), and Digital Crown scrubbing line by line.
//

import SwiftUI
import WatchKit

struct NowReadingView: View {
    @Environment(WatchPrompterModel.self) private var model
    @State private var crown: Double = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                MonoLabel(model.currentSection.heading, color: WatchTheme.green)
                Spacer(minLength: 4)
                MonoLabel("-" + model.secondsRemaining.clock, color: .secondary)
            }

            ProgressView(value: model.progress)
                .tint(WatchTheme.green)

            Text(model.currentLine)
                .font(.system(size: 17, weight: .semibold))
                .lineLimit(3)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentTransition(.opacity)
                .animation(.easeInOut(duration: 0.2), value: model.lineIndex)

            if let next = model.nextLine {
                Text(next)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                Button { model.send(.speedDown) } label: {
                    Image(systemName: "tortoise.fill")
                }
                .buttonStyle(.bordered)
                .frame(width: 36)

                Button {
                    model.send(.playPause)
                } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .frame(maxWidth: .infinity)
                }
                .tint(model.isPlaying ? WatchTheme.amber : WatchTheme.green)
                .buttonStyle(.borderedProminent)
                .handGestureShortcut(.primaryAction)
                .accessibilityLabel(model.isPlaying ? "Pause" : "Play")

                Button { model.send(.speedUp) } label: {
                    Image(systemName: "hare.fill")
                }
                .buttonStyle(.bordered)
                .frame(width: 36)
            }
        }
        .padding(.horizontal, 4)
        .focusable()
        .digitalCrownRotation(
            $crown,
            from: 0,
            through: Double(max(0, model.totalLines - 1)),
            by: 1,
            sensitivity: .low,
            isContinuous: false,
            isHapticFeedbackEnabled: false
        )
        .onChange(of: crown) { _, newValue in
            scrub(to: Int(newValue.rounded()))
        }
        .onChange(of: model.lineIndex) { _, newValue in
            if Int(crown.rounded()) != newValue { crown = Double(newValue) }
        }
        .onAppear { crown = Double(model.lineIndex) }
        .navigationTitle(model.currentScript.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Step the prompter one line at a time toward `target`, with a haptic
    /// detent per line, so the phone sees discrete `lineUp`/`lineDown` events.
    private func scrub(to target: Int) {
        guard target != model.lineIndex else { return }
        while model.lineIndex < target {
            let before = model.lineIndex
            model.send(.lineDown)
            if model.lineIndex == before { break }
        }
        while model.lineIndex > target {
            let before = model.lineIndex
            model.send(.lineUp)
            if model.lineIndex == before { break }
        }
        WKInterfaceDevice.current().play(.click)
    }
}

#Preview("Now Reading") {
    NavigationStack { NowReadingView() }
        .environment(WatchPrompterModel.mock())
}

#Preview("Now Reading, playing") {
    let model = WatchPrompterModel.mock()
    model.lineIndex = 4
    model.isPlaying = true
    return NavigationStack { NowReadingView() }
        .environment(model)
}
