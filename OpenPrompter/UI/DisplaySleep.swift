//
//  DisplaySleep.swift
//  OpenPrompter
//
//  Keeps the display awake while a script is open. A reader deliberately
//  does not touch the screen, so auto-lock (iOS) or display sleep (macOS)
//  would otherwise fire mid-take.
//

import Foundation
#if canImport(UIKit)
import UIKit
#endif

@MainActor
enum DisplaySleep {
    #if os(macOS)
    /// macOS has no idle-timer flag; an activity assertion is the
    /// equivalent. Held while the prompter is on screen.
    private static var activity: NSObjectProtocol?
    #endif

    static func setPrevented(_ prevented: Bool) {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = prevented
        #else
        if prevented, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.idleDisplaySleepDisabled, .userInitiated],
                reason: "Reading a teleprompter script"
            )
        } else if !prevented, let token = activity {
            ProcessInfo.processInfo.endActivity(token)
            activity = nil
        }
        #endif
    }
}
