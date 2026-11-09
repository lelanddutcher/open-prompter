//
//  SmartStackMockView.swift
//  OpenPrompterWatch
//
//  What the iPhone's recording Live Activity could look like in the watch
//  Smart Stack, in the `.small` activity family. This is a plain SwiftUI
//  mock, not a widget: the real view would live in the Live Activity
//  extension behind `.supplementalActivityFamilies([.small])`.
//

import SwiftUI

struct SmartStackMockView: View {
    @Environment(WatchPrompterModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                MonoLabel("smart stack · .small")
                SmallActivityCard(
                    isRecording: true,
                    elapsed: model.isRecording ? model.takeElapsed : 47,
                    title: model.currentScript.title,
                    section: model.currentSection.heading,
                    markers: model.isRecording ? model.markers.count : 2
                )
                MonoLabel("paused")
                SmallActivityCard(
                    isRecording: false,
                    elapsed: 83,
                    title: model.currentScript.title,
                    section: model.currentSection.heading,
                    markers: 3
                )
            }
            .padding(.horizontal, 2)
        }
        .navigationTitle("Smart Stack")
    }
}

/// One Smart Stack tile. Sized to roughly match a watch widget slot.
struct SmallActivityCard: View {
    let isRecording: Bool
    let elapsed: TimeInterval
    let title: String
    let section: String
    let markers: Int

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(isRecording ? WatchTheme.red : Color.gray.opacity(0.4))
                    .frame(width: 30, height: 30)
                Image(systemName: isRecording ? "record.circle" : "pause.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    MonoLabel(isRecording ? "rec" : "paused",
                              color: isRecording ? WatchTheme.red : .secondary, size: 10)
                    Spacer(minLength: 0)
                    Image(systemName: "flag.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(WatchTheme.amber)
                    MonoLabel("\(markers)", color: WatchTheme.amber, size: 10)
                }
                Text(elapsed.clock)
                    .font(.system(size: 20, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                Text("\(title) · \(section)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(WatchTheme.black)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(isRecording ? WatchTheme.red.opacity(0.6) : Color.white.opacity(0.1),
                              lineWidth: 1)
        )
    }
}

#Preview("Smart Stack") {
    NavigationStack { SmartStackMockView() }
        .environment(WatchPrompterModel.mock())
}
