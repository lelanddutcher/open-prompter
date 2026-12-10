//
//  AboutView.swift
//  OpenPrompterWatch
//
//  Debug / about page: mock status, link state, and the Smart Stack mock.
//

import SwiftUI

struct AboutView: View {
    @Environment(WatchPrompterModel.self) private var model

    var body: some View {
        List {
            Section {
                NavigationLink {
                    SmartStackMockView()
                } label: {
                    Label("Smart Stack", systemImage: "rectangle.stack")
                }
            } header: {
                MonoLabel("previews")
            }

            Section {
                row("link", "mock")
                row("phone", "not connected")
                row("scripts", "\(model.library.count)")
                row("speed", "\(model.wordsPerMinute) wpm")
            } header: {
                MonoLabel("debug")
            }

            Section {
                Text("Mock data. Controls act on a local copy of the prompter, not on your iPhone.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("About")
    }

    private func row(_ key: String, _ value: String) -> some View {
        HStack {
            MonoLabel(key)
            Spacer()
            MonoLabel(value, color: .primary)
        }
    }
}

#Preview("About") {
    NavigationStack { AboutView() }
        .environment(WatchPrompterModel.mock())
}
