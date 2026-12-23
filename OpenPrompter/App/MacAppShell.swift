//
//  MacAppShell.swift
//  OpenPrompter
//
//  What a Mac app is expected to do around its window: File menu, Help
//  menu, one main window that can always be brought back, and a quit that
//  finishes the recording in progress first.
//

#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class MacAppDelegate: NSObject, NSApplicationDelegate {
    /// Set by the app at launch; read when the user quits mid-take.
    static weak var appState: AppState?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // One script, one window: tabs would show the same prompter twice.
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    /// The app is its one window. Staying alive without it left a running
    /// app with nothing on screen.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Quitting (or closing the window) during a take saves the take first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let state = Self.appState, state.recordingState.isTakeInFlight else { return .terminateNow }
        Task { @MainActor in
            await state.recordingSession.tapStop()
            // Finalize + Photos save. Bounded, so a stuck save cannot trap
            // the user; an unsaved file is offered again at next launch.
            for _ in 0..<120 where state.recordingState.isTakeInFlight {
                try? await Task.sleep(for: .milliseconds(250))
            }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

private extension RecordingState {
    var isTakeInFlight: Bool {
        switch phase {
        case .recording, .finalizing, .saving: return true
        default: return false
        }
    }
}

enum MacMainWindow {
    static let id = "main"

    /// The prompter window, if it exists (SwiftUI names it after the scene).
    @MainActor static var current: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(id) == true && ($0.isVisible || $0.isMiniaturized) }
    }
}

struct MacFileCommands: Commands {
    let appState: AppState
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL

    var body: some Commands {
        // Replaces "New Window": the app has one prompter, and a second
        // window mirrored the first one and drove it.
        CommandGroup(replacing: .newItem) {
            Button("New Script") {
                showMain()
                appState.wantsNewScript = true
            }
            .keyboardShortcut("n")
            Button("Open Script…") { openScript() }
                .keyboardShortcut("o")
            Button("Choose Scripts Folder…") { chooseFolder() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
        }
        CommandGroup(before: .windowList) {
            Button("Prompter") { showMain() }
                .keyboardShortcut("0")
        }
        CommandGroup(replacing: .help) {
            Button("Open Prompter Website") { openURL(URL(string: "https://openprompter.app")!) }
            Button("Report a Problem") { openURL(URL(string: "https://github.com/lelanddutcher/open-prompter/issues")!) }
            Divider()
            Button("Open the Demo Script") {
                showMain()
                appState.openDemoScript()
            }
        }
    }

    private func showMain() {
        if let window = MacMainWindow.current {
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: MacMainWindow.id)
        }
    }

    private func openScript() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ScriptDocument.contentTypes
        panel.message = "Choose a markdown or text script."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        showMain()
        appState.openDocument(url)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.message = "Choose the folder that holds your scripts."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        showMain()
        appState.adoptFolder(url)
    }
}

enum ScriptDocument {
    static let extensions = ["md", "markdown", "txt"]
    static var contentTypes: [UTType] {
        extensions.compactMap { UTType(filenameExtension: $0) } + [.plainText]
    }
    static func isScript(_ url: URL) -> Bool {
        url.isFileURL && extensions.contains(url.pathExtension.lowercased())
    }
}

/// Root-level Mac behaviour: File → New Script, and dropping a script file
/// onto the window.
struct MacRootBehavior: ViewModifier {
    @Bindable var appState: AppState

    func body(content: Content) -> some View {
        content
            .blankScriptEditor(isPresented: $appState.wantsNewScript)
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first(where: ScriptDocument.isScript) else { return false }
                appState.openDocument(url)
                return true
            }
    }
}
#endif
