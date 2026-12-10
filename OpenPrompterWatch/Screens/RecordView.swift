//
//  RecordView.swift
//  OpenPrompterWatch
//
//  Record/stop, drop marker, take time, and this take's markers. The red
//  edge glow (tally) is drawn by the root view so it shows on every page.
//

import SwiftUI

struct RecordView: View {
    @Environment(WatchPrompterModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                HStack {
                    Circle()
                        .fill(model.isRecording ? WatchTheme.red : .gray)
                        .frame(width: 8, height: 8)
                    MonoLabel(statusText,
                              color: model.isRecording ? WatchTheme.red : .secondary)
                    Spacer()
                }

                Text(model.takeElapsed.clock)
                    .font(.system(size: 34, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(model.isRecording ? .white : .secondary)

                if model.timeLeftEnabled {
                    MonoLabel("target \(TimeInterval(model.targetLengthSeconds).clock)")
                }

                HStack(spacing: 6) {
                    Button {
                        model.send(.recordToggle)
                    } label: {
                        Image(systemName: model.isRecording ? "stop.fill" : "record.circle")
                            .font(.title2)
                            .frame(maxWidth: .infinity)
                    }
                    .tint(WatchTheme.red)
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel(model.isRecording ? "Stop recording" : "Start recording")

                    Button {
                        model.send(.dropMarker)
                        WatchHaptics.play(.marker)
                    } label: {
                        Image(systemName: "flag.fill")
                            .font(.title3)
                            .frame(maxWidth: .infinity)
                    }
                    .tint(WatchTheme.amber)
                    .buttonStyle(.bordered)
                    .disabled(!model.isRecording)
                    .accessibilityLabel("Drop marker")
                }

                if !model.markers.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        MonoLabel("markers · \(model.markers.count)")
                        ForEach(model.markers.reversed()) { marker in
                            HStack {
                                Image(systemName: "flag.fill")
                                    .foregroundStyle(WatchTheme.amber)
                                    .font(.caption2)
                                MonoLabel("#\(marker.number)", color: .primary)
                                MonoLabel(marker.time.clock)
                                Text(marker.section)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 4)
        }
        .overlay {
            if let beat = model.countdownRemaining {
                Text("\(beat)")
                    .font(.system(size: 80, weight: .bold, design: .monospaced))
                    .foregroundStyle(WatchTheme.red)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.black.opacity(0.85))
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.default, value: beat)
            }
        }
        .navigationTitle("Record")
    }

    private var statusText: String {
        if model.countdownRemaining != nil { return "starting" }
        return model.isRecording ? "rec" : "standby"
    }
}

#Preview("Record, idle") {
    NavigationStack { RecordView() }
        .environment(WatchPrompterModel.mock())
}

#Preview("Record, recording") {
    NavigationStack { RecordView() }
        .overlay { TallyGlow(isOn: true) }
        .environment(WatchPrompterModel.mockRecording())
}
