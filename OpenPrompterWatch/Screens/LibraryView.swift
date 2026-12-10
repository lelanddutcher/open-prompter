//
//  LibraryView.swift
//  OpenPrompterWatch
//
//  The script library. Tapping a script loads it and returns to Now Reading.
//

import SwiftUI

struct LibraryView: View {
    @Environment(WatchPrompterModel.self) private var model

    private var folders: [String] {
        var seen: [String] = []
        for s in model.library where !seen.contains(s.folder) { seen.append(s.folder) }
        return seen
    }

    var body: some View {
        List {
            ForEach(folders, id: \.self) { folder in
                Section {
                    ForEach(model.library.filter { $0.folder == folder }) { script in
                        Button {
                            model.send(.loadScript(id: script.id))
                        } label: {
                            row(script)
                        }
                    }
                } header: {
                    MonoLabel(folder)
                }
            }
        }
        .navigationTitle("Library")
    }

    private func row(_ script: WatchScript) -> some View {
        let isCurrent = script.id == model.currentScript.id
        let minutes = Double(script.wordCount) / Double(model.wordsPerMinute) * 60
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(script.title)
                    .font(.headline)
                    .lineLimit(1)
                MonoLabel("\(script.sections.count) sect · \(minutes.clock)")
            }
            Spacer()
            if isCurrent {
                Image(systemName: "text.line.first.and.arrowtriangle.forward")
                    .foregroundStyle(WatchTheme.green)
            }
        }
    }
}

#Preview("Library") {
    NavigationStack { LibraryView() }
        .environment(WatchPrompterModel.mock())
}
