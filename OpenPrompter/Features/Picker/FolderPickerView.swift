//
//  FolderPickerView.swift
//  OpenPrompter
//
//  Empty-state invitation to pick a folder. Leads with the `[open] prompter`
//  wordmark per design-language.md §7.1, mono ghost path as a subtitle
//  label, primary + ghost buttons per §7.2.
//

import SwiftUI

struct FolderPickerView: View {
    @Environment(AppState.self) private var state
    @State private var showPicker: Bool = false
    @State private var startTyping: Bool = false
    @State private var pasteError: String?

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            OpenPrompterWordmark(height: 32)
                .padding(.bottom, 8)

            HStack(spacing: 4) {
                Text("$").foregroundStyle(Theme.green)
                Text("open ").foregroundStyle(Theme.ghost)
                Text("~/scripts").foregroundStyle(Theme.muted)
            }
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .tracking(0.6)
            .padding(.top, 4)

            Text("Paste your script, type one, or pick a folder of markdown scripts.")
                .font(.system(size: 17))
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
                .padding(.top, 24)

            Text("Pasted and typed scripts are saved on this device. You can switch to iCloud Drive or an Obsidian vault any time.")
                .font(.system(size: 14))
                .foregroundStyle(Theme.ghost)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
                .padding(.top, 8)

            Spacer()

            // Primary CTA — paste. The system PasteButton reads the
            // clipboard without the iOS "Allow Paste" prompt; its label
            // and shape are fixed by the system, so only tint and size
            // are styled.
            PasteButton(payloadType: String.self) { strings in
                let text = strings.joined(separator: "\n\n")
                Task { @MainActor in paste(text) }
            }
            .tint(Theme.green)
            .controlSize(.large)
            .buttonBorderShape(.roundedRectangle(radius: Theme.radiusMd))
            .labelStyle(.titleAndIcon)
            .accessibilityIdentifier("picker.paste")

            Text("paste a script from the clipboard")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .tracking(0.4)
                .foregroundStyle(Theme.ghost)
                .padding(.top, 6)
                .padding(.bottom, 14)

            // Start typing — blank script straight into the editor.
            Button(action: { startTyping = true }) {
                HStack(spacing: 8) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 13, weight: .bold))
                    Text("$ start typing")
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .tracking(0.5)
                }
                .frame(maxWidth: .infinity)
                .frame(height: Theme.hitCTA)
                .background(Theme.green)
                .foregroundStyle(Color(red: 0.03, green: 0.09, blue: 0.05))
                .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMd, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 24)
            .accessibilityIdentifier("picker.startTyping")

            // Folder — the original path for iCloud Drive / Obsidian users.
            Button(action: { showPicker = true }) {
                HStack(spacing: 8) {
                    Image(systemName: "folder")
                        .font(.system(size: 13, weight: .bold))
                    Text("$ pick folder")
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .tracking(0.5)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .foregroundStyle(Theme.fg)
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.radiusMd, style: .continuous)
                        .stroke(Theme.border, lineWidth: 1)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 24)
            .padding(.top, 10)

            // Ghost CTA — transparent, hairline border.
            Button(action: { state.openDemoScript() }) {
                Text("try the demo script")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .tracking(0.5)
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .foregroundStyle(Theme.muted)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 24)
            .padding(.top, 6)
            .padding(.bottom, 22)
        }
        .background(Theme.bg)
        .scriptFolderPicker(isPresented: $showPicker)
        .blankScriptEditor(isPresented: $startTyping)
        .alert("Couldn't paste", isPresented: .constant(pasteError != nil), presenting: pasteError) { _ in
            Button("OK") { pasteError = nil }
        } message: { message in
            Text(message)
        }
    }

    private func paste(_ text: String) {
        do {
            try state.createScript(fromPasted: text)
            Haptics.tap()
        } catch {
            pasteError = error.localizedDescription
        }
    }
}

extension View {
    /// Present the system folder picker and adopt the chosen folder as the
    /// script library. Shared by the first-run picker screen and the
    /// library's "folder not connected" state.
    func scriptFolderPicker(isPresented: Binding<Bool>) -> some View {
        modifier(ScriptFolderPicker(isPresented: isPresented))
    }
}

private struct ScriptFolderPicker: ViewModifier {
    @Environment(AppState.self) private var state
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        #if os(iOS)
        content.sheet(isPresented: $isPresented) {
            DocumentPickerRepresentable(
                onPick: { url in
                    state.adoptFolder(url)
                    isPresented = false
                },
                onCancel: {
                    isPresented = false
                }
            )
            .ignoresSafeArea()
        }
        #else
        // macOS: the system open panel, folders only. The sandbox grants
        // access to what the user picks; `adoptFolder` opens the security
        // scope and saves a `.withSecurityScope` bookmark (BookmarkStore).
        content.fileImporter(isPresented: $isPresented, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                state.adoptFolder(url)
            }
        }
        #endif
    }
}
