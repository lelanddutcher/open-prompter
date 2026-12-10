//
//  BlankScriptEditor.swift
//  OpenPrompter
//
//  "Start typing": open the script editor on a new, empty script without
//  first picking a folder. The draft file goes into the connected library
//  folder, or the app-owned Scripts folder when none is connected yet.
//
//  On Save the file is renamed after its title (first heading or first
//  line), the app folder is adopted if needed, and the script opens in the
//  prompter, the same place a script created from a template lands. On
//  Cancel the empty draft is deleted, and nothing else changes.
//
//  The folder is adopted only after the sheet closes: adopting switches
//  the root route to the library, which would tear down the presenting
//  screen and its sheet mid-edit.
//

import SwiftUI

extension View {
    /// Present the editor on a new blank script while `isPresented` is true.
    func blankScriptEditor(isPresented: Binding<Bool>) -> some View {
        modifier(BlankScriptEditor(isPresented: isPresented))
    }
}

private struct BlankScriptEditor: ViewModifier {
    @Environment(AppState.self) private var state
    @Binding var isPresented: Bool

    @State private var draft: ScriptFile?
    @State private var draftURL: URL?
    @State private var saved: Bool = false
    @State private var error: String?

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented) { _, presented in
                if presented { begin() }
            }
            .sheet(item: $draft, onDismiss: finish) { file in
                ScriptEditorSheet(
                    file: file,
                    cachedSource: "",
                    initialOffset: 0,
                    onSaved: { saved = true }
                )
                .editorSheetSizing()
            }
            .alert("Couldn't start a script", isPresented: .constant(error != nil), presenting: error) { _ in
                Button("OK") { error = nil }
            } message: { message in
                Text(message)
            }
    }

    private func begin() {
        saved = false
        do {
            let folder: URL
            if state.watcher.isRunning, let scope = state.watcher.scopeURL {
                folder = scope
            } else {
                folder = try AppScriptsFolder.ensure()
            }
            let url = PastedScript.availableURL(for: "untitled", in: folder)
            try Data().write(to: url, options: [.atomic])
            draftURL = url
            draft = ScriptFile.newlyCreated(at: url)
        } catch {
            self.error = error.localizedDescription
            isPresented = false
        }
    }

    private func finish() {
        isPresented = false
        guard let url = draftURL else { return }
        draftURL = nil

        guard saved else {
            try? FileManager.default.removeItem(at: url)
            return
        }

        let finalURL = renamedAfterTitle(url)
        do {
            if !state.watcher.isRunning {
                try state.adoptAppScriptsFolder()
            }
            state.watcher.refresh()
            state.open(ScriptFile.newlyCreated(at: finalURL))
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// `untitled.md` → `<title-slug>.md`, when the text has a title and
    /// the new name is free. Keeps the draft name on any failure.
    private func renamedAfterTitle(_ url: URL) -> URL {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return url }
        let title = PastedScript.title(from: text)
        guard title != PastedScript.fallbackTitle else { return url }
        let target = PastedScript.availableURL(for: title, in: url.deletingLastPathComponent())
        do {
            try FileManager.default.moveItem(at: url, to: target)
            return target
        } catch {
            return url
        }
    }
}
