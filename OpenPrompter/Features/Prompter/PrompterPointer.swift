//
//  PrompterPointer.swift
//  OpenPrompter
//
//  Mouse, trackpad and keyboard input for the prompter.
//
//  iPhone / iPad: tap toggles play, a drag of 10 points or more scrubs.
//
//  Mac, one meaning per input:
//    - click                 play / pause
//    - hold and move         scroll the script by hand (auto-scroll waits
//                            and carries on from there on release)
//    - scroll wheel, two-finger scroll    scroll the script
//    - keys                  the remote-control bindings
//
//  The Mac does not use the GameController sources (`GCMouseSource`,
//  `GameControllerKeyboardSource`). They exist for Bluetooth remotes that
//  look like a trackpad on iPhone. On a Mac they see the everyday mouse and
//  keyboard: plain pointer movement scrolled the script, every click counted
//  twice (play, then straight back to pause), and typing in the script
//  editor drove the prompter behind it.
//

import SwiftUI
import GameController

/// Pure input rules, platform-neutral so the iOS test suite covers them.
enum PrompterPointer {
    /// Pointer travel (points) that turns a press into a scroll. Below it,
    /// the press is a click however unsteady the hand.
    static let dragSlop: CGFloat = 4

    static func isDrag(_ translation: CGSize) -> Bool {
        hypot(translation.width, translation.height) >= dragSlop
    }

    /// The new script offset for a wheel / two-finger scroll. Trackpads
    /// report points; a notched wheel reports lines.
    static func offset(from current: CGFloat, scrollDeltaY: CGFloat, precise: Bool, lineHeight: CGFloat) -> CGFloat {
        current - scrollDeltaY * (precise ? 1 : lineHeight)
    }

    /// Displays of 240 Hz and up scroll on every second (third, …) refresh:
    /// 120 steps a second look the same for half the work. Always a whole
    /// number of refreshes, or the text would judder. nil = every refresh.
    static func scrollInterval(refreshRate: Int) -> Double? {
        let refreshes = refreshRate / 120
        return refreshes > 1 ? Double(refreshes) / Double(refreshRate) : nil
    }

    /// Mac virtual key code → the USB HID usage GameController uses, so a
    /// key learned in Settings and a key pressed in the prompter are the
    /// same `RemoteKey`. ANSI positions; nil for modifiers and media keys.
    static func hidUsage(macKeyCode: UInt16) -> Int? { hidUsages[macKeyCode] }

    private static let hidUsages: [UInt16: Int] = [
        // letters
        0: 0x04, 11: 0x05, 8: 0x06, 2: 0x07, 14: 0x08, 3: 0x09, 5: 0x0A, 4: 0x0B, 34: 0x0C,
        38: 0x0D, 40: 0x0E, 37: 0x0F, 46: 0x10, 45: 0x11, 31: 0x12, 35: 0x13, 12: 0x14,
        15: 0x15, 1: 0x16, 17: 0x17, 32: 0x18, 9: 0x19, 13: 0x1A, 7: 0x1B, 16: 0x1C, 6: 0x1D,
        // digits 1…9, 0
        18: 0x1E, 19: 0x1F, 20: 0x20, 21: 0x21, 23: 0x22, 22: 0x23, 26: 0x24, 28: 0x25, 25: 0x26, 29: 0x27,
        // return, escape, delete, tab, space
        36: 0x28, 53: 0x29, 51: 0x2A, 48: 0x2B, 49: 0x2C,
        // - = [ ] \ ; ' ` , . /
        27: 0x2D, 24: 0x2E, 33: 0x2F, 30: 0x30, 42: 0x31, 41: 0x33, 39: 0x34, 50: 0x35, 43: 0x36, 47: 0x37, 44: 0x38,
        // F1…F12
        122: 0x3A, 120: 0x3B, 99: 0x3C, 118: 0x3D, 96: 0x3E, 97: 0x3F, 98: 0x40, 100: 0x41, 101: 0x42, 109: 0x43, 103: 0x44, 111: 0x45,
        // home, page up, forward delete, end, page down
        115: 0x4A, 116: 0x4B, 117: 0x4C, 119: 0x4D, 121: 0x4E,
        // right, left, down, up
        124: 0x4F, 123: 0x50, 125: 0x51, 126: 0x52,
        // keypad: clear / * - + enter 1…9 0 . =
        71: 0x53, 75: 0x54, 67: 0x55, 78: 0x56, 69: 0x57, 76: 0x58,
        83: 0x59, 84: 0x5A, 85: 0x5B, 86: 0x5C, 87: 0x5D, 88: 0x5E, 89: 0x5F, 91: 0x60, 92: 0x61, 82: 0x62, 65: 0x63, 81: 0x67
    ]
}

/// Click / tap to play, drag to scrub.
struct PrompterPointerGestures: ViewModifier {
    let dragging: GestureState<Bool>
    let onTap: () -> Void
    let onDrag: (DragGesture.Value) -> Void
    let onDragEnd: (DragGesture.Value) -> Void

    #if os(macOS)
    /// One recognizer decides between click and drag, so a press can never
    /// be both, or neither.
    @State private var isScrubbing = false

    func body(content: Content) -> some View {
        content.gesture(
            DragGesture(minimumDistance: 0)
                .updating(dragging) { _, state, _ in state = true }
                .onChanged { value in
                    if isScrubbing || PrompterPointer.isDrag(value.translation) {
                        isScrubbing = true
                        onDrag(value)
                    }
                }
                .onEnded { value in
                    if isScrubbing { onDragEnd(value) } else { onTap() }
                    isScrubbing = false
                }
        )
    }
    #else
    func body(content: Content) -> some View {
        content
            .onTapGesture(perform: onTap)
            .gesture(
                DragGesture(minimumDistance: 10)
                    .updating(dragging) { _, state, _ in state = true }
                    .onChanged(onDrag)
                    .onEnded(onDragEnd)
            )
    }
    #endif
}

#if os(macOS)
import AppKit

/// Wheel and key events for the window this view sits in. Ignores events
/// while a sheet is up, and keys while text is being edited or a command
/// modifier is down (the menu owns those).
struct MacPrompterInput: NSViewRepresentable {
    /// (vertical delta, precise)
    let onScroll: (CGFloat, Bool) -> Void
    /// Returns true when the key did something, which swallows it.
    let onKey: (GCKeyCode) -> Bool

    func makeNSView(context: Context) -> MonitorView { MonitorView() }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.onScroll = onScroll
        view.onKey = onKey
    }

    final class MonitorView: NSView {
        var onScroll: ((CGFloat, Bool) -> Void)?
        var onKey: ((GCKeyCode) -> Bool)?
        private var monitor: Any?

        /// Listens only. Without this the view takes every click meant for
        /// the script.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .keyDown]) { [weak self] event in
                // Not `self?.handle(event) ?? event`: that turns "swallowed"
                // (nil) back into the event, and the key acts twice.
                guard let self else { return event }
                return MainActor.assumeIsolated { self.handle(event) }
            }
        }

        private func handle(_ event: NSEvent) -> NSEvent? {
            guard let window, event.window === window, window.attachedSheet == nil else { return event }
            if event.type == .scrollWheel {
                guard event.scrollingDeltaY != 0 else { return event }
                onScroll?(event.scrollingDeltaY, event.hasPreciseScrollingDeltas)
                return nil
            }
            guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                  !(window.firstResponder is NSText),
                  let usage = PrompterPointer.hidUsage(macKeyCode: event.keyCode) else { return event }
            let isArrow = (123...126).contains(event.keyCode)
            // Holding an arrow keeps moving; any other held key acts once.
            if event.isARepeat, !isArrow { return nil }
            return onKey?(GCKeyCode(rawValue: usage)) == true ? nil : event
        }
    }
}
#endif
