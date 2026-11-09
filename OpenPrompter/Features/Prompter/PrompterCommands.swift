//
//  PrompterCommands.swift
//  OpenPrompter
//
//  Menu-bar commands for the open prompter. On macOS they live in the menu
//  bar; on iPadOS 26 the same commands appear in the iPad menu bar and in
//  the ⌘-hold shortcut overlay with a hardware keyboard.
//
//  Every shortcut carries ⌘. Remote-control bindings use bare keys (space,
//  arrows, Page Up/Down, F-keys), and a menu shortcut wins over
//  `.onKeyPress`, so a bare-key shortcut here would silently steal a key the
//  user bound to something else in "Learn your remote".
//

import SwiftUI

/// What the menu needs from the prompter that currently has focus. Published
/// by `TeleprompterView` through `focusedSceneValue`; nil when no prompter
/// is open, which disables the whole menu.
struct PrompterCommandTarget {
    /// Perform an action exactly as the on-screen controls would.
    let perform: (RemoteEvent) -> Void
    /// Toggle voice tracking (same path as the VOICE button).
    let toggleVoice: () -> Void
}

private struct PrompterCommandTargetKey: FocusedValueKey {
    typealias Value = PrompterCommandTarget
}

extension FocusedValues {
    var prompterCommands: PrompterCommandTarget? {
        get { self[PrompterCommandTargetKey.self] }
        set { self[PrompterCommandTargetKey.self] = newValue }
    }
}

struct PrompterCommands: Commands {
    @FocusedValue(\.prompterCommands) private var target

    var body: some Commands {
        CommandMenu("Prompter") {
            item("Play / Pause", .playPause, .return)
            Button("Voice Tracking") { target?.toggleVoice() }
                .keyboardShortcut("v", modifiers: [.command, .shift])
                .disabled(target == nil)

            Divider()

            item("Speed Up", .speedUp, "]")
            item("Slow Down", .speedDown, "[")

            Divider()

            item("Line Up", .lineUp, .upArrow, [.command, .option])
            item("Line Down", .lineDown, .downArrow, [.command, .option])
            item("Previous Section", .prevSection, .upArrow, [.command, .shift])
            item("Next Section", .nextSection, .downArrow, [.command, .shift])
            item("Back to Take Start", .jumpToStart, .leftArrow)
            item("Top of Script", .restart, .upArrow)
            item("End of Script", .jumpToEnd, .downArrow)

            Divider()

            item("Mirror Text", .mirrorToggle, "m", [.command, .shift])
            item("Record / Stop", .recordToggle, "r", [.command, .shift])
            item("Drop Marker", .dropMarker, "k", [.command, .shift])
        }
    }

    private func item(
        _ title: String,
        _ event: RemoteEvent,
        _ key: KeyEquivalent,
        _ modifiers: EventModifiers = .command
    ) -> some View {
        Button(title) { target?.perform(event) }
            .keyboardShortcut(key, modifiers: modifiers)
            .disabled(target == nil)
    }
}
