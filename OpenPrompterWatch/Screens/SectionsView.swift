//
//  SectionsView.swift
//  OpenPrompterWatch
//
//  Jump to a section heading of the current script.
//

import SwiftUI

struct SectionsView: View {
    @Environment(WatchPrompterModel.self) private var model

    var body: some View {
        List {
            Section {
                HStack {
                    Button { model.send(.prevSection) } label: {
                        Label("Prev", systemImage: "backward.end.fill")
                    }
                    Button { model.send(.nextSection) } label: {
                        Label("Next", systemImage: "forward.end.fill")
                    }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.bordered)

                Button { model.send(.jumpToStart) } label: {
                    Label("Start of take", systemImage: "arrow.uturn.backward")
                }
            }

            Section {
                ForEach(Array(model.currentScript.sections.enumerated()), id: \.element.id) { index, section in
                    Button {
                        jump(to: section)
                    } label: {
                        HStack(alignment: .firstTextBaseline) {
                            MonoLabel(String(format: "%02d", index + 1),
                                      color: isCurrent(section) ? WatchTheme.green : .secondary)
                            Text(section.heading)
                                .fontWeight(isCurrent(section) ? .semibold : .regular)
                                .lineLimit(2)
                        }
                    }
                    .listItemTint(isCurrent(section) ? WatchTheme.green.opacity(0.25) : nil)
                }
            } header: {
                MonoLabel(model.currentScript.title)
            }
        }
        .navigationTitle("Sections")
    }

    private func isCurrent(_ section: WatchScriptSection) -> Bool {
        section.id == model.currentSection.id
    }

    /// Steps with next/prev section actions so the phone sees only
    /// `RemoteEvent` cases it already understands.
    private func jump(to section: WatchScriptSection) {
        let ids = model.currentScript.sections.map(\.id)
        guard let target = ids.firstIndex(of: section.id),
              var here = ids.firstIndex(of: model.currentSection.id) else { return }
        while here < target {
            model.send(.nextSection)
            here += 1
        }
        if here > target || model.lineIndex != model.startLine(of: section) {
            // prevSection first returns to the top of the current section.
            while model.lineIndex != model.startLine(of: section) {
                let before = model.lineIndex
                model.send(.prevSection)
                if model.lineIndex == before { break }
            }
        }
        model.selectedTab = .nowReading
    }
}

#Preview("Sections") {
    let model = WatchPrompterModel.mock()
    model.lineIndex = 5
    return NavigationStack { SectionsView() }
        .environment(model)
}
