//
//  MacWindowBehavior.swift
//  OpenPrompter
//
//  macOS window behaviour for the prompter: float above other apps, stay
//  out of screen capture while floating, and snap to the edges of the
//  screen and of other apps' windows.
//
//  Why edges: the camera is not always the built-in one. A creator often
//  mounts a webcam on top of, or behind, an external monitor to hold their
//  eyeline, so the script has to sit against whichever edge the lens is
//  on — top centre under a notch, the top of a second display, or flush
//  against the call window next to a clamp-mounted camera.
//

import CoreGraphics

/// Pure snapping math, kept platform-neutral so the iOS test suite covers it.
enum EdgeSnap {
    /// How close (points) an edge must be before the window snaps to it.
    static let distance: CGFloat = 28

    /// The smallest shift that puts one of `edges` on one of `lines`, if any
    /// pair is within `distance`. Nil means "leave it where it is".
    static func nearestShift(edges: [CGFloat], lines: [CGFloat]) -> CGFloat? {
        var best: CGFloat?
        for edge in edges {
            for line in lines {
                let shift = line - edge
                guard abs(shift) <= distance else { continue }
                if best.map({ abs(shift) < abs($0) }) ?? true { best = shift }
            }
        }
        return best
    }
}

#if os(macOS)
import AppKit
import SwiftUI

/// Posted by the "Move Under Camera" menu command.
extension Notification.Name {
    static let prompterMoveUnderCamera = Notification.Name("app.openprompter.moveUnderCamera")
}

/// Attach to the scene's root view. Finds the hosting `NSWindow` and
/// applies the float / capture / snapping behaviour from preferences.
struct MacWindowBehavior: NSViewRepresentable {
    var floats: Bool
    var hiddenFromCapture: Bool

    func makeCoordinator() -> WindowEdgeSnapper { WindowEdgeSnapper() }

    func makeNSView(context: Context) -> WindowProbeView {
        let view = WindowProbeView()
        let snapper = context.coordinator
        view.onWindow = { window in
            snapper.attach(to: window)
            snapper.apply(floats: floats, hiddenFromCapture: hiddenFromCapture)
        }
        return view
    }

    func updateNSView(_ nsView: WindowProbeView, context: Context) {
        context.coordinator.apply(floats: floats, hiddenFromCapture: hiddenFromCapture)
    }
}

/// Zero-size view that reports the window it lands in.
final class WindowProbeView: NSView {
    var onWindow: ((NSWindow) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window { onWindow?(window) }
    }
}

@MainActor
final class WindowEdgeSnapper: NSObject {
    private weak var window: NSWindow?
    private var floats = false
    private var observers: [NSObjectProtocol] = []
    private var pendingSnap: DispatchWorkItem?
    private var isSnapping = false

    func attach(to window: NSWindow) {
        guard window !== self.window else { return }
        observers.forEach(NotificationCenter.default.removeObserver)
        self.window = window
        observers = [
            NotificationCenter.default.addObserver(
                forName: NSWindow.didMoveNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.windowDidMove() }
            },
            NotificationCenter.default.addObserver(
                forName: .prompterMoveUnderCamera, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.moveUnderCamera() }
            },
        ]
    }

    func apply(floats: Bool, hiddenFromCapture: Bool) {
        self.floats = floats
        guard let window else { return }
        window.level = floats ? .floating : .normal
        if floats {
            // Follow the user across Spaces and sit over full-screen apps
            // (a full-screen Zoom or Keynote is the common case).
            window.collectionBehavior.insert([.canJoinAllSpaces, .fullScreenAuxiliary])
        } else {
            window.collectionBehavior.remove([.canJoinAllSpaces, .fullScreenAuxiliary])
        }
        // `.none` removes the window from screen sharing, recordings and
        // screenshots. Only while floating: a normal window should stay
        // capturable so people can screenshot the app itself.
        window.sharingType = (floats && hiddenFromCapture) ? .none : .readOnly
    }

    // MARK: - Snapping

    /// `didMove` fires continuously during a drag. Wait until the mouse is
    /// released, then snap once.
    private func windowDidMove() {
        guard floats, !isSnapping else { return }
        pendingSnap?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.snapIfReleased() }
        }
        pendingSnap = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    private func snapIfReleased() {
        if NSEvent.pressedMouseButtons != 0 {
            windowDidMove()   // still dragging; check again shortly
            return
        }
        snap()
    }

    private func snap() {
        guard let window, let screen = window.screen else { return }
        let frame = window.frame
        let visible = screen.visibleFrame
        let others = Self.otherWindowFrames(excluding: window)

        // Vertical lines our left/right edges may meet, and horizontal lines
        // our bottom/top edges may meet. Other windows contribute both of
        // their edges so the prompter can dock beside, above, or flush with
        // them.
        let xLines = [visible.minX, visible.maxX] + others.flatMap { [$0.minX, $0.maxX] }
        let yLines = [visible.minY, visible.maxY] + others.flatMap { [$0.minY, $0.maxY] }

        var origin = frame.origin
        if let dx = EdgeSnap.nearestShift(edges: [frame.minX, frame.maxX], lines: xLines) {
            origin.x += dx
        }
        // Centre under the camera when the window is near the middle of the
        // screen's top edge.
        if abs(frame.midX - visible.midX) <= EdgeSnap.distance {
            origin.x = visible.midX - frame.width / 2
        }
        if let dy = EdgeSnap.nearestShift(edges: [frame.minY, frame.maxY], lines: yLines) {
            origin.y += dy
        }

        guard origin != frame.origin else { return }
        setOrigin(origin)
    }

    /// Top of the screen, centred: where a built-in or monitor-top camera is.
    private func moveUnderCamera() {
        guard let window, let screen = window.screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        setOrigin(NSPoint(
            x: visible.midX - window.frame.width / 2,
            y: visible.maxY - window.frame.height
        ))
    }

    private func setOrigin(_ origin: NSPoint) {
        guard let window else { return }
        isSnapping = true
        let target = NSRect(origin: origin, size: window.frame.size)
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.15
            window.animator().setFrame(target, display: true)
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.isSnapping = false }
        })
    }

    /// Frames of other apps' normal windows on screen, in AppKit
    /// coordinates. Window bounds need no Screen Recording permission
    /// (only titles do), so this works in the sandbox.
    private static func otherWindowFrames(excluding window: NSWindow) -> [CGRect] {
        guard let info = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] else { return [] }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        // CoreGraphics measures from the top-left of the primary display;
        // AppKit from the bottom-left.
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? 0
        return info.compactMap { entry in
            guard (entry[kCGWindowLayer as String] as? Int) == 0,
                  (entry[kCGWindowOwnerPID as String] as? pid_t) != ownPID,
                  let dict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let cg = CGRect(dictionaryRepresentation: dict),
                  cg.width > 80, cg.height > 80
            else { return nil }
            return CGRect(
                x: cg.minX,
                y: primaryHeight - cg.maxY,
                width: cg.width,
                height: cg.height
            )
        }
    }
}

/// Window menu additions.
enum DeviceRemoteWindow {
    static let id = "device-remote"
}

struct MacWindowCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    @AppStorage(PrefKey.macFloatWindow.rawValue) private var floats = false
    @AppStorage(PrefKey.macHideFromCapture.rawValue) private var hideFromCapture = true

    var body: some Commands {
        CommandGroup(after: .windowArrangement) {
            Divider()
            Toggle("Float Above Other Windows", isOn: $floats)
                .keyboardShortcut("f", modifiers: [.command, .option])
            Toggle("Hide from Screen Sharing While Floating", isOn: $hideFromCapture)
            Button("Move Under Camera") {
                NotificationCenter.default.post(name: .prompterMoveUnderCamera, object: nil)
            }
            .keyboardShortcut("u", modifiers: [.command, .option])
            Divider()
            Button("Control iPhone or iPad…") {
                openWindow(id: DeviceRemoteWindow.id)
            }
            .keyboardShortcut("r", modifiers: [.command, .option])
        }
    }
}
#endif
