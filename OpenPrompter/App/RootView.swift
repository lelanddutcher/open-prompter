//
//  RootView.swift
//  OpenPrompter
//
//  Routes between onboarding, picker, library, and prompter. One place to
//  add new top-level destinations as the app grows.
//

import SwiftUI

struct RootView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()

            switch state.route {
            case .onboarding:
                OnboardingView()
            case .picker:
                FolderPickerView()
            case .library:
                LibraryView()
            case .prompter(let file):
                TeleprompterView(file: file)
                    .id(file.id)   // another script is another prompter
            }
        }
        .animation(.easeInOut(duration: 0.2), value: routeKey)
        #if os(macOS)
        .modifier(MacRootBehavior(appState: state))
        #endif
        .modifier(ReviewMoment(state: state))
        // `userFacingError` was set by voice, folder and remote failures but
        // never displayed, so those failures were silent: voice tracking
        // "started then stopped" with its reason (e.g. no on-device speech
        // model for the language) recorded and never shown. Field report
        // 2026-12-14.
        #if DEBUG
        .overlay(alignment: .topLeading) {
            if FakeCamera.isEnabled {
                Color.clear.frame(width: 1, height: 1)
                    .accessibilityElement()
                    .accessibilityIdentifier("fake.verify")
                    .accessibilityValue(FakeCameraVerifier.shared.summary)
                GeometryReader { window in
                    let t = FakeCameraVerifier.shared.tileFrame
                    let w = window.frame(in: .global)
                    Color.clear.frame(width: 1, height: 1)
                        .accessibilityElement()
                        .accessibilityIdentifier("fake.tile")
                        .accessibilityValue("\(Int(t.minX)) \(Int(t.minY)) \(Int(t.width)) \(Int(t.height)) \(Int(w.width)) \(Int(w.height))")
                }
                .ignoresSafeArea()
            }
        }
        #endif
        .alert(
            "Open Prompter",
            isPresented: Binding(
                get: { state.userFacingError != nil },
                set: { if !$0 { state.userFacingError = nil } }
            )
        ) {
            Button("OK", role: .cancel) { state.userFacingError = nil }
        } message: {
            Text(state.userFacingError ?? "")
        }
    }

    private var routeKey: String {
        switch state.route {
        case .onboarding: return "onboarding"
        case .picker: return "picker"
        case .library: return "library"
        case .prompter(let file): return "prompter-\(file.url.absoluteString)"
        }
    }
}
