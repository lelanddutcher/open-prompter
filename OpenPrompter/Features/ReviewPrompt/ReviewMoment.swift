//
//  ReviewMoment.swift
//  OpenPrompter
//
//  WHEN to ask for an App Store rating. `ReviewPromptCounter` decides who
//  has used the app enough to be asked.
//
//  The request used to run whenever the app became active with a script
//  open, which is the moment before a take. Now it waits for the script
//  list: either you just came back from the prompter, or you opened the app
//  and nothing else is going on. Never over the prompter, never while a take
//  is being saved, and not after a take that failed to save.
//

import SwiftUI

struct ReviewMoment: ViewModifier {
    let state: AppState
    @Environment(\.scenePhase) private var scenePhase

    /// Everything that can make this a good or a bad moment. A change
    /// restarts the wait, so tapping a script cancels a pending request.
    struct Situation: Equatable {
        var showsScriptList: Bool
        var isActive: Bool
        var isRecorderIdle: Bool
        var lastTakeFailed: Bool
        /// A take that is saved after leaving the prompter restarts the wait.
        var takesSaved: Int = 0

        var isGoodMoment: Bool {
            showsScriptList && isActive && isRecorderIdle && !lastTakeFailed
        }
    }

    private var situation: Situation {
        Situation(
            showsScriptList: state.route == .library,
            isActive: scenePhase == .active,
            isRecorderIdle: state.recordingState.phase == .idle,
            lastTakeFailed: state.recordingState.lastError != nil,
            takesSaved: state.reviewPromptCounter.recordingsCompleted
        )
    }

    func body(content: Content) -> some View {
        content.task(id: situation) {
            guard situation.isGoodMoment else { return }
            // Let the list settle before anything covers it.
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, state.userFacingError == nil else { return }
            ReviewPromptController.requestReviewIfAppropriate(counter: state.reviewPromptCounter)
        }
    }
}
