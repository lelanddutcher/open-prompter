//
//  OpenPrompterWatchApp.swift
//  OpenPrompterWatch
//
//  Entry point of the mock-data watch companion. See WatchPrompterModel.swift
//  for how the mock link will be replaced by WatchConnectivity.
//

import SwiftUI

@main
struct OpenPrompterWatchApp: App {
    @State private var model = Self.launchModel()

    /// DEBUG: `-watchTab <name>` opens a screen and `-watchRecording YES`
    /// starts mid-take, so screenshots need no taps on the simulator.
    private static func launchModel() -> WatchPrompterModel {
        #if DEBUG
        let defaults = UserDefaults.standard
        let model = defaults.bool(forKey: "watchRecording") ? WatchPrompterModel.mockRecording() : .mock()
        let tabs: [String: WatchTab] = [
            "nowReading": .nowReading, "library": .library, "sections": .sections,
            "record": .record, "coaching": .coaching, "about": .about,
        ]
        if let name = defaults.string(forKey: "watchTab"), let tab = tabs[name] {
            model.selectedTab = tab
        }
        return model
        #else
        return .mock()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environment(model)
        }
    }
}

/// Vertically paged screens; the Digital Crown pages between them except on
/// Now Reading, where it scrubs lines instead.
struct WatchRootView: View {
    @Environment(WatchPrompterModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.selectedTab) {
            NavigationStack { NowReadingView() }.tag(WatchTab.nowReading)
            NavigationStack { LibraryView() }.tag(WatchTab.library)
            NavigationStack { SectionsView() }.tag(WatchTab.sections)
            NavigationStack { RecordView() }.tag(WatchTab.record)
            NavigationStack { CoachingView() }.tag(WatchTab.coaching)
            NavigationStack { AboutView() }.tag(WatchTab.about)
        }
        .tabViewStyle(.verticalPage)
        .overlay { TallyGlow(isOn: model.isRecording) }
    }
}

/// The red tally: the whole screen edge glows while recording.
struct TallyGlow: View {
    let isOn: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 40, style: .continuous)
            .strokeBorder(WatchTheme.red, lineWidth: 5)
            .shadow(color: WatchTheme.red, radius: 10)
            .shadow(color: WatchTheme.red.opacity(0.6), radius: 20)
            .opacity(isOn ? 1 : 0)
            .animation(.easeInOut(duration: 0.3), value: isOn)
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }
}

#Preview("Root") {
    WatchRootView()
        .environment(WatchPrompterModel.mock())
}

#Preview("Root, recording") {
    WatchRootView()
        .environment(WatchPrompterModel.mockRecording())
}
