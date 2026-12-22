//
//  PlatformModifiers.swift
//  OpenPrompter
//
//  Shared spellings for SwiftUI modifiers whose iOS and macOS forms differ.
//  Each iOS branch is exactly the modifier it replaces, so iOS behaviour is
//  unchanged; the macOS branch is the closest native equivalent.
//

import SwiftUI

extension View {
    /// Inline navigation title. macOS windows have no large-title mode.
    @ViewBuilder
    func inlineNavigationTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    /// Plain text entry: no auto-capitalisation (iOS only — macOS never
    /// auto-capitalises).
    @ViewBuilder
    func noAutocapitalization() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never)
        #else
        self
        #endif
    }

    /// Buttons that draw their own surface. iOS buttons are borderless by
    /// default; a Mac button adds a grey system box behind the label.
    @ViewBuilder
    func selfDrawnButtons() -> some View {
        #if os(iOS)
        self
        #else
        buttonStyle(.plain)
        #endif
    }

    /// Hide the status bar. macOS has none inside a window.
    @ViewBuilder
    func hiddenStatusBar() -> some View {
        #if os(iOS)
        statusBarHidden()
        #else
        self
        #endif
    }
}

extension ToolbarItemPlacement {
    /// Leading navigation-bar slot on iOS (Done / Cancel). On macOS the
    /// cancellation slot is where a sheet's dismiss button belongs.
    static var leadingBar: ToolbarItemPlacement {
        #if os(iOS)
        .topBarLeading
        #else
        .cancellationAction
        #endif
    }

    /// Trailing navigation-bar slot on iOS. On macOS the confirmation slot.
    static var trailingBar: ToolbarItemPlacement {
        #if os(iOS)
        .topBarTrailing
        #else
        .confirmationAction
        #endif
    }

    /// iOS bottom toolbar. macOS has no bottom bar; the primary-action slot
    /// keeps the control visible in the window toolbar.
    static var bottomBarCompat: ToolbarItemPlacement {
        #if os(iOS)
        .bottomBar
        #else
        .primaryAction
        #endif
    }
}

extension View {
    /// The script editor wants a large sheet on iPad so the live preview can
    /// sit beside the text; the default form sheet is too narrow for both.
    @ViewBuilder
    func editorSheetSizing() -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            self.presentationSizing(.page)
        } else {
            self
        }
    }
}
