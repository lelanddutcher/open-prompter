//
//  LibraryView.swift
//  OpenPrompter
//
//  Lists markdown files from the chosen folder. Header shows a mono
//  `$ ls <folder>` path using the actual picked folder so it's obvious
//  which directory you're in. Includes a "Change Folder" menu entry and a
//  primary "New Script" action that creates a .md file and opens the
//  editor on it directly.
//

import SwiftUI

struct LibraryView: View {
    @Environment(AppState.self) private var state
    @State private var isCreating: Bool = false
    @State private var newScriptName: String = ""
    @State private var choosingTemplate: Bool = false
    @State private var createError: String?
    @State private var showSettings: Bool = false
    @State private var showFolderPicker: Bool = false
    @State private var startTyping: Bool = false
    @State private var showPasteSheet: Bool = false

    var body: some View {
        NavigationStack {
            List {
                if state.watcher.files.isEmpty {
                    emptyState
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                } else {
                    ForEach(state.watcher.files) { file in
                        LibraryRow(file: file)
                            .listRowBackground(Theme.bg)
                            .listRowSeparatorTint(Theme.border)
                            .onTapGesture {
                                state.open(file)
                                Haptics.tap()
                            }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .padListWidth()
            .frame(maxWidth: .infinity)
            .background(Theme.bg)
            .navigationTitle("scripts")
            .inlineNavigationTitle()
            .refreshable {
                state.watcher.refresh()
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
            .toolbar {
                ToolbarItem(placement: .leadingBar) {
                    OpenPrompterLogo(height: 24)
                }
                ToolbarItem(placement: .trailingBar) {
                    HStack(spacing: 10) {
                        Menu {
                            Button("New Script…", systemImage: "doc.badge.plus") {
                                startNewScript()
                            }
                            Button("Start Typing", systemImage: "square.and.pencil") {
                                startTyping = true
                            }
                            // A menu item cannot host the system PasteButton,
                            // and a programmatic clipboard read from a menu
                            // action runs while the menu is dismissing: iOS
                            // can refuse it or never show "Allow Paste", and
                            // the read returns nil ("The clipboard has no
                            // text" with text on the clipboard). Open a small
                            // sheet that holds the real PasteButton instead.
                            Button("Paste a Script", systemImage: "doc.on.clipboard") {
                                showPasteSheet = true
                            }
                        } label: {
                            Image(systemName: "square.and.pencil")
                                .foregroundStyle(Theme.green)
                        }
                        .accessibilityLabel("New script")
                        .accessibilityIdentifier("library.new")

                        Menu {
                            #if os(macOS)
                            SettingsLink { Label("Settings…", systemImage: "gearshape") }
                            #else
                            Button("Settings", systemImage: "gearshape") {
                                showSettings = true
                            }
                            #endif
                            Button("Change Folder", systemImage: "folder") {
                                state.returnToPicker()
                            }
                            Button("Refresh Now", systemImage: "arrow.clockwise") {
                                state.watcher.refresh()
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .foregroundStyle(Theme.fg)
                        }
                        .accessibilityIdentifier("library.menu")
                    }
                }
            }
            .alert("Name your script", isPresented: $isCreating) {
                TextField("launch-announcement", text: $newScriptName)
                    .noAutocapitalization()
                    .autocorrectionDisabled()
                // Disabled until a name is typed: the grey placeholder
                // looks like a filled-in name, and tapping Next on it led
                // straight to "Couldn't create script" (field report).
                Button("Next") { chooseTemplate() }
                    .disabled(newScriptName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("A new .md file will be created in your folder.")
            }
            .confirmationDialog("Start from", isPresented: $choosingTemplate, titleVisibility: .visible) {
                ForEach(ScriptTemplate.all) { template in
                    Button(template.name) { createScript(template: template) }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Couldn't create script", isPresented: .constant(createError != nil), presenting: createError) { _ in
                Button("OK") { createError = nil }
            } message: { err in
                Text(err)
            }
            .sheet(isPresented: $showPasteSheet) {
                VStack(spacing: 18) {
                    Text("Paste a script")
                        .font(.system(size: 17, weight: .bold, design: .monospaced))
                        .foregroundStyle(Theme.fg)
                    Text("Copy your script in any app, then tap Paste. It opens in the prompter.")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.dim)
                        .multilineTextAlignment(.center)
                    PasteButton(payloadType: String.self) { strings in
                        let text = strings.joined(separator: "\n\n")
                        Task { @MainActor in
                            showPasteSheet = false
                            paste(text)
                        }
                    }
                    .tint(Theme.green)
                    .labelStyle(.titleAndIcon)
                    .accessibilityIdentifier("library.pasteSheet.paste")
                    Button("Cancel") { showPasteSheet = false }
                        .foregroundStyle(Theme.dim)
                }
                .padding(24)
                .frame(maxWidth: 420)
                .presentationDetents([.height(260)])
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
            .scriptFolderPicker(isPresented: $showFolderPicker)
            .blankScriptEditor(isPresented: $startTyping)
        }
    }

    // MARK: - Sub-views

    @ViewBuilder
    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer().frame(height: 40)
            Image(systemName: "doc.text")
                .font(.system(size: 42))
                .foregroundStyle(Theme.ghost)

            Text(loadingText)
                .font(.system(size: 15))
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)

            if !state.watcher.isRunning {
                // No folder yet (typically right after leaving the demo):
                // offer the picker here instead of sending the user to the
                // menu → Change Folder → pick folder detour.
                Button {
                    showFolderPicker = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "folder.badge.plus")
                        Text("Pick your scripts folder")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(Theme.green)
                    .foregroundStyle(Color(red: 0.03, green: 0.09, blue: 0.05))
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMd))
                }
                // Several buttons share one List row here; without a
                // borderless style a tap anywhere fires the row's last button.
                .buttonStyle(.borderless)
                .padding(.top, 8)

                pasteButton

                Text("Any folder of .md files works: iCloud Drive, an Obsidian vault, Files on this device. Pasted scripts are saved on this device.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.ghost)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)

                Button("try the demo script") { state.openDemoScript() }
                    .buttonStyle(.borderless)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.muted)
                    .padding(.top, 4)
            } else {
                Button {
                    startNewScript()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "plus.circle.fill")
                        Text("Create new script")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(Theme.green)
                    .foregroundStyle(Color(red: 0.03, green: 0.09, blue: 0.05))
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMd))
                }
                .buttonStyle(.borderless)
                .padding(.top, 8)

                pasteButton
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// System paste control: reads the clipboard without the iOS
    /// "Allow Paste" prompt.
    private var pasteButton: some View {
        PasteButton(payloadType: String.self) { strings in
            let text = strings.joined(separator: "\n\n")
            Task { @MainActor in paste(text) }
        }
        .tint(Theme.green)
        .labelStyle(.titleAndIcon)
        .buttonStyle(.borderless)
        .accessibilityIdentifier("library.paste")
    }

    private var loadingText: String {
        if !state.watcher.isRunning {
            return "No scripts folder connected yet."
        }
        if state.watcher.files.isEmpty {
            return "No markdown files in this folder yet."
        }
        return ""
    }

    // MARK: - Actions

    /// New script needs a folder to write into. Without one, ask for the
    /// folder first instead of failing with "No folder selected".
    private func startNewScript() {
        guard state.watcher.isRunning else {
            showFolderPicker = true
            return
        }
        newScriptName = ""
        createError = nil
        isCreating = true
    }

    /// Save clipboard text as a new script and open it in the prompter.
    /// With no folder connected, the app's own Scripts folder is adopted.
    private func paste(_ text: String) {
        do {
            try state.createScript(fromPasted: text)
            Haptics.tap()
        } catch {
            createError = error.localizedDescription
        }
    }

    private func chooseTemplate() {
        guard !newScriptName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            createError = "Please enter a filename."
            return
        }
        choosingTemplate = true
    }

    private func createScript(template: ScriptTemplate) {
        let trimmed = newScriptName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            createError = "Please enter a filename."
            return
        }
        guard let folder = state.watcher.scopeURL else {
            createError = "No folder selected."
            return
        }
        let filename = trimmed.hasSuffix(".md") ? trimmed : trimmed + ".md"
        let url = folder.appendingPathComponent(filename)

        let title = trimmed.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        let body = template.render(title: title)

        do {
            try Data(body.utf8).write(to: url, options: [.atomic])
            state.watcher.refresh()
            // Open the newly-created file directly in the prompter, which
            // already has a pencil edit button next to the reload chip.
            state.open(ScriptFile.newlyCreated(at: url))
        } catch {
            createError = error.localizedDescription
        }
    }
}
