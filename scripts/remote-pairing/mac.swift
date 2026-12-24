// Reads and presses the Mac app through its accessibility tree, the way an
// assistive tool does: no pointer, no typing, no window brought to the front.
//
//   mac away                    seconds without input, and "locked" or "unlocked"
//   mac front                   process id of the app in front
//   mac state <pid>             what the app's windows say, one key=value a line
//   mac menu <pid> <title>      choose a menu item
//   mac press <pid> <label>     press the first button whose label starts so
//   mac switch <pid> <label>    flip the first switch after that label
//   mac windows <pid>           window number and title, one a line
import AppKit

let args = CommandLine.arguments
func fail(_ message: String) -> Never { print(message); exit(1) }
guard args.count > 1 else { fail("usage: see the top of mac.swift") }

func value(_ element: AXUIElement, _ key: String) -> Any? {
    var result: CFTypeRef?
    AXUIElementCopyAttributeValue(element, key as CFString, &result)
    return result
}
func role(_ element: AXUIElement) -> String { value(element, "AXRole") as? String ?? "" }
func labels(_ element: AXUIElement) -> [String] {
    ["AXTitle", "AXDescription", "AXValue"].compactMap { value(element, $0) as? String }.filter { !$0.isEmpty }
}
func top(_ element: AXUIElement) -> Int {
    var frame = CGRect.zero
    if let raw = value(element, "AXFrame") { AXValueGetValue(raw as! AXValue, .cgRect, &frame) }
    return Int(frame.minY)
}
/// Visits the tree until `visit` returns true.
@discardableResult
func walk(_ element: AXUIElement, _ depth: Int = 0, _ visit: (AXUIElement) -> Bool) -> Bool {
    if visit(element) { return true }
    guard depth < 45, let children = value(element, "AXChildren") as? [AXUIElement] else { return false }
    return children.contains { walk($0, depth + 1, visit) }
}
func press(_ element: AXUIElement) -> Bool { AXUIElementPerformAction(element, "AXPress" as CFString) == .success }

switch args[1] {
case "away":
    let anyInput = CGEventType(rawValue: ~0)!
    let idle = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: anyInput)
    let session = CGSessionCopyCurrentDictionary() as? [String: Any]
    print(Int(idle), session?["CGSSessionScreenIsLocked"] as? Bool == true ? "locked" : "unlocked")
    exit(0)
case "front":
    print(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0)
    exit(0)
default: break
}

guard AXIsProcessTrusted() else { fail("this terminal has no Accessibility permission") }
guard args.count > 2, let pid = pid_t(args[2]) else { fail("no process id") }
let app = AXUIElementCreateApplication(pid)
let windows = value(app, "AXWindows") as? [AXUIElement] ?? []
let wanted = args.count > 3 ? args[3] : ""

switch args[1] {
case "state":
    for window in windows {
        print("window=\(value(window, "AXTitle") as? String ?? "")")
        var afterSwitchLabel = false, afterCode = false
        walk(window) { element in
            let kind = role(element)
            for label in labels(element) {
                if label == "allow control from my other devices" { afterSwitchLabel = true }
                if label.hasPrefix("Pairing code ") {
                    print("code=\(label.filter(\.isNumber))")
                    afterCode = true
                } else if afterCode, kind == "AXStaticText" {
                    // Everything between the code and the "New code" button:
                    // the state line, then the name of each connected device.
                    print("says=\(label)")
                }
                if kind == "AXButton", label == "New code" { afterCode = false }
                if label.hasPrefix("SPEED ") { print("speed=\(label.filter(\.isNumber))") }
                if label.hasPrefix("hey. this is a teleprompter") { print("text=\(top(element))") }
                if value(element, "AXIdentifier") as? String == "prompter.play" {
                    if label.contains("PLAY") { print("button=PLAY") }
                    if label.contains("PAUSE") { print("button=PAUSE") }
                }
            }
            if afterSwitchLabel, kind == "AXCheckBox" {
                print("switch=\(value(element, "AXValue") as? Int ?? -1)")
                afterSwitchLabel = false
            }
            return false
        }
    }
case "menu":
    guard let bar = value(app, "AXMenuBar") else { fail("no menu bar") }
    guard walk(bar as! AXUIElement, 0, { role($0) == "AXMenuItem" && labels($0).contains(wanted) && press($0) })
    else { fail("no menu item \(wanted)") }
case "press":
    guard windows.contains(where: { walk($0) { e in
        role(e) == "AXButton" && labels(e).contains { $0.hasPrefix(wanted) } && press(e)
    } }) else { fail("no button \(wanted)") }
case "switch":
    var seen = false
    guard windows.contains(where: { walk($0) { e in
        if labels(e).contains(wanted) { seen = true }
        return seen && role(e) == "AXCheckBox" && press(e)
    } }) else { fail("no switch \(wanted)") }
case "windows":
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    for window in all where window["kCGWindowOwnerPID"] as? Int32 == pid && window["kCGWindowLayer"] as? Int == 0 {
        print(window["kCGWindowNumber"] ?? 0, window["kCGWindowName"] ?? "")
    }
default: fail("unknown command \(args[1])")
}
