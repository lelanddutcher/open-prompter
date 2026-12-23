//
//  AppState.swift
//  OpenPrompter
//
//  Observable global state. Tracks the chosen folder, the current watcher,
//  the selected script, and high-level navigation state. Owned by
//  OpenPrompterApp and passed down via .environment.
//

import Foundation
import Observation
import SwiftData

@Observable
@MainActor
final class AppState {
    enum Route: Equatable {
        case onboarding
        case picker
        case library
        case prompter(ScriptFile)
    }

    // MARK: - Navigation

    var route: Route = .picker

    // MARK: - Folder

    private(set) var folderURL: URL?
    private(set) var folderIsAccessible: Bool = false

    // MARK: - Watcher

    let watcher = ICloudWatcher()

    // MARK: - Remote control (Feature 7)

    /// App-wide store of (RemoteKey → RemoteEvent) bindings. Settings opens
    /// from the library — outside any prompter session — so the binding
    /// editor needs an instance that exists before/after the prompter view
    /// has been on screen. The active prompter session reads through to
    /// this same instance.
    let remoteBindings = RemoteBindingStore()

    /// `GCKeyboard.coalesced` presence indicator, used by Settings and the
    /// (future) prompter top-bar chip.
    let keyboardMonitor = KeyboardConnectionMonitor()

    // MARK: - Camera (V2 Feature 1)

    /// App-wide camera owner. The prompter view binds this to the chip,
    /// the preview, and the PiP tile. Lives on AppState (not on the
    /// per-VM PrompterViewModel) so the AVCaptureSession lifecycle survives
    /// the prompter open/close cycle and so Settings can render a section
    /// for camera prefs without a live prompter.
    let cameraStore = CameraStore()

    /// Recording-state flag (V2 Design 01 §"Tally-light border indicator")
    /// promoted in Feature 2 to a full state machine via `RecordingPhase`.
    /// `isRecording` is still computed from `phase == .recording(_)` so
    /// the existing tally-light wiring is unchanged.
    let recordingState = RecordingState()

    /// Audio-route monitor for the recording feature's microphone status
    /// row. Owned by AppState so the route observer survives Settings sheet
    /// presentation cycles. Started lazily — the prompter view triggers
    /// `start()` on appear so non-recording users don't pay the listener.
    let audioRouteMonitor = AudioRouteMonitor()

    /// Recording session — drives the writer pipeline + Live Activity.
    /// Initialized in `init` once the camera store + recording state are
    /// available. Stored on AppState so the session lifecycle survives
    /// the prompter open/close cycle (a force-quit during finalize would
    /// otherwise lose the take).
    let recordingSession: RecordingSession

    /// App Store review-prompt counters (Feature 8). Tracks completed
    /// recordings + meaningful play sessions; the trigger lives in
    /// `RootView`/`OpenPrompterApp` on `scenePhase == .active`. Stored
    /// on AppState so increments from anywhere in the app flow into a
    /// single source of truth.
    let reviewPromptCounter = ReviewPromptCounter()

    /// Voice-tracked auto-scroll (V2 Feature 5). Single instance held
    /// here so the SFSpeechRecognizer lifetime survives prompter
    /// open/close cycles. Per-script tokens are loaded via
    /// `loadScript` when the prompter opens. Its speech backend owns the
    /// mic tap.
    let voiceTracker = VoiceTracker()

    // MARK: - Banner

    enum BannerKind: Equatable {
        case reloadAvailable(URL)
        case syncing
        case stale(String)
    }
    var banner: BannerKind?

    // MARK: - Error surface

    var userFacingError: String?

    // MARK: - Lifecycle

    init() {
        Prefs.register()
        // The session needs both the camera store and the recording state,
        // both of which are stored properties initialized above. Init this
        // before bookmark resolution so a recovery scan that immediately
        // posts to the state machine has a session ready to handle it.
        //
        // The `onRecordingSaved` closure is the wiring for Feature 8 —
        // every successful Photos write increments the review-prompt
        // counter. We capture an unowned reference because AppState
        // outlives the recording session for the lifetime of the app.
        let counter = self.reviewPromptCounter
        self.recordingSession = RecordingSession(
            state: self.recordingState,
            cameraStore: self.cameraStore,
            onRecordingSaved: { [counter] in
                counter.recordSuccessfulRecording()
            }
        )
        resolveBookmarkAndStart()
        scanForInterruptedRecording()
        // Debug-only: launch flag `-autoDemo 1` opens the demo prompter
        // immediately, bypassing folder pick. Used by simulator runs.
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-autoDemo") {
            openDemoScript()
        }
        LongScriptProbe.openIfRequested(appState: self)
        #if os(macOS)
        // `-openScriptFile cold-open.md -openScriptAfter 6`: what a file dropped
        // on the window does, without a drag. The file is in Documents.
        let defaults = UserDefaults.standard
        if let name = defaults.string(forKey: "openScriptFile") {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(defaults.double(forKey: "openScriptAfter")))
                self?.openDocument(URL.documentsDirectory.appending(path: name))
            }
        }
        #endif
        #endif
    }

    /// Recovery scan — if there's a stale `.mov` in Documents/Recordings/
    /// at launch, the previous run was force-quit mid-take. Surface a
    /// banner so the user can recover or discard. Per V2 Design 02 review
    /// note 8.
    private func scanForInterruptedRecording() {
        if let stale = RecordingFileStore.mostRecentStaleRecording() {
            recordingState.surfaceRecovery(url: stale)
        }
    }

    // MARK: - Navigation actions

    func open(_ file: ScriptFile) {
        guard isPrompterReplaced(file) else { return show(file) }
        // Another script is open (Mac: a dropped file, File > Open or New).
        // Finish its take and its voice tracking first. The camera keeps
        // running for the next one.
        Task {
            voiceTracker.stop()
            await recordingSession.teardown()
            show(file)
        }
    }

    private func show(_ file: ScriptFile) {
        route = .prompter(file)
        Prefs.lastFileURL = file.url.absoluteString
    }

    #if os(macOS)
    /// File → New Script. The root view presents the editor.
    var wantsNewScript = false

    /// A single script opened from the File menu or dropped on the window.
    /// The sandbox grant covers that file only; the library folder is
    /// untouched. The previous file's grant is released first.
    private var openDocumentURL: URL?
    func openDocument(_ url: URL) {
        openDocumentURL?.stopAccessingSecurityScopedResource()
        openDocumentURL = url.startAccessingSecurityScopedResource() ? url : nil
        open(ScriptFile.newlyCreated(at: url))
    }
    #endif

    /// True while a prompter other than `file`'s is the current screen.
    func isPrompterReplaced(_ file: ScriptFile) -> Bool {
        if case .prompter(let current) = route { return current.id != file.id }
        return false
    }

    func closeScript() {
        route = .library
    }

    func returnToPicker() {
        stopWatcher()
        BookmarkStore.clear()
        usesAppScriptsFolder = false
        folderURL = nil
        folderIsAccessible = false
        route = .picker
    }

    func completeOnboarding() {
        Prefs.onboardingCompleted = true
        if folderIsAccessible {
            route = .library
        } else {
            route = .picker
        }
    }

    /// Jump straight into the prompter with the bundled demo script.
    /// Useful for first-run exploration without requiring folder selection,
    /// and as a test harness for the markdown parsing pipeline.
    func openDemoScript() {
        guard let url = Bundle.main.url(forResource: "demo-everything", withExtension: "md") else {
            userFacingError = "Demo script is missing from the app bundle."
            return
        }
        let name = url.lastPathComponent
        let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .now
        let file = ScriptFile(id: url, name: name, mtime: mtime, downloadState: .current)
        route = .prompter(file)
    }

    // MARK: - Folder adoption

    /// Track whether we currently hold an active security scope so every
    /// startAccessingSecurityScopedResource is balanced with a stop.
    private var folderAccessActive: Bool = false

    /// True while the library is the app-owned Documents/Scripts folder
    /// (see `AppScriptsFolder`) rather than a folder the user picked. That
    /// folder needs no security scope, and its container path can change
    /// across installs, so launch recomputes it instead of resolving a
    /// bookmark.
    private static let usesAppScriptsFolderKey = "pref.usesAppScriptsFolder"
    private(set) var usesAppScriptsFolder: Bool {
        get { UserDefaults.standard.bool(forKey: Self.usesAppScriptsFolderKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.usesAppScriptsFolderKey) }
    }

    /// Adopt the app-owned scripts folder as the library. Used when the
    /// user pastes or types a script before picking a folder. Same end
    /// state as `adoptFolder`: watcher running, route at the library.
    /// The user can still switch to iCloud Drive or any folder later via
    /// Change Folder.
    func adoptAppScriptsFolder() throws {
        let url = try AppScriptsFolder.ensure()
        stopWatcher()
        // Keep a saved folder's bookmark. The paste / start-typing buttons
        // also show on the picker when the saved folder is only TEMPORARILY
        // unreachable (iCloud not ready at launch); making the app folder
        // permanent there would silently drop the user's real library. So
        // the app folder becomes the remembered library only when no folder
        // was ever saved; otherwise it is used for this session and the
        // saved folder is retried at the next launch. Picking a folder later
        // replaces both.
        if !BookmarkStore.hasBookmark {
            usesAppScriptsFolder = true
        }
        folderURL = url
        folderIsAccessible = true
        watcher.start(scope: url)
        route = .library
    }

    /// The folder new scripts go into. Adopts the app-owned folder when
    /// no folder is connected yet.
    func folderForNewScript() throws -> URL {
        if watcher.isRunning, let scope = watcher.scopeURL {
            return scope
        }
        try adoptAppScriptsFolder()
        return AppScriptsFolder.url
    }

    /// Paste flow (Library and first-run screen): clean the clipboard
    /// text, save it as a `.md` file in the library folder, and open it in
    /// the prompter, like a script created from a template.
    func createScript(fromPasted raw: String) throws {
        guard !PastedScript.normalize(raw).isEmpty else {
            throw PastedScript.Failure.emptyClipboard
        }
        let folder = try folderForNewScript()
        let url = try PastedScript.write(raw, to: folder)
        watcher.refresh()
        open(ScriptFile.newlyCreated(at: url))
    }

    /// Called from the document picker delegate when the user selects a folder.
    /// Saves a security-scoped bookmark and spins up the watcher.
    func adoptFolder(_ url: URL) {
        // Picking the app's own Scripts folder in Files: it has no
        // security scope to open, so take the app-folder path.
        if AppScriptsFolder.contains(url) {
            do { try adoptAppScriptsFolder() } catch {
                userFacingError = "Could not open the folder: \(error.localizedDescription)"
            }
            return
        }

        // Release any prior scope before opening a new one.
        stopWatcher()

        guard url.startAccessingSecurityScopedResource() else {
            userFacingError = "Could not access the selected folder. Pick it again?"
            folderIsAccessible = false
            return
        }
        folderAccessActive = true

        do {
            try BookmarkStore.save(url)
            usesAppScriptsFolder = false
            folderURL = url
            folderIsAccessible = true
            watcher.start(scope: url)
            route = .library
        } catch {
            // Failed to save the bookmark — release the scope we just opened.
            url.stopAccessingSecurityScopedResource()
            folderAccessActive = false
            userFacingError = "Could not save folder: \(error.localizedDescription)"
            folderIsAccessible = false
        }
    }

    // MARK: - Private

    private func resolveBookmarkAndStart() {
        let onboardingDone = Prefs.onboardingCompleted
        if !onboardingDone {
            route = .onboarding
            return
        }

        if usesAppScriptsFolder {
            do {
                try adoptAppScriptsFolder()
            } catch {
                userFacingError = error.localizedDescription
                usesAppScriptsFolder = false
                route = .picker
            }
            return
        }

        do {
            guard let url = try BookmarkStore.resolve() else {
                route = .picker
                return
            }
            guard url.startAccessingSecurityScopedResource() else {
                userFacingError = "Saved folder is no longer accessible. Pick it again."
                folderIsAccessible = false
                route = .picker
                return
            }
            folderAccessActive = true
            folderURL = url
            folderIsAccessible = true
            watcher.start(scope: url)
            route = .library
        } catch {
            userFacingError = error.localizedDescription
            folderIsAccessible = false
            route = .picker
        }
    }

    private func stopWatcher() {
        watcher.stop()
        if folderAccessActive, let url = folderURL {
            url.stopAccessingSecurityScopedResource()
            folderAccessActive = false
        }
    }
}
