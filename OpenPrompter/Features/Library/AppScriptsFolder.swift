//
//  AppScriptsFolder.swift
//  OpenPrompter
//
//  The scripts folder the app owns: Documents/Scripts inside the app
//  container. A user who pastes or types a script before picking a folder
//  gets this one. On iOS it shows in the Files app under
//  "On My iPhone › Open Prompter › Scripts" (UIFileSharingEnabled and
//  LSSupportsOpeningDocumentsInPlace in Info.plist). It needs no security
//  scope, so AppState adopts it without a bookmark round-trip.
//
//  Also holds the one clipboard read the app does, behind the platform
//  split, for menus where SwiftUI's PasteButton cannot go.
//

import Foundation
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

enum AppScriptsFolder {
    /// Documents/Scripts in the app container. The container path can
    /// change across installs, so never persist this URL; compute it.
    static var url: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("Scripts", isDirectory: true)
    }

    /// Create the folder if needed and return it.
    @discardableResult
    static func ensure(fileManager: FileManager = .default) throws -> URL {
        let folder = url
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// True when `candidate` is this folder, compared by standardized path.
    static func contains(_ candidate: URL) -> Bool {
        candidate.standardizedFileURL.resolvingSymlinksInPath().path
            == url.standardizedFileURL.resolvingSymlinksInPath().path
    }
}

enum Clipboard {
    /// Plain text on the system clipboard, or nil. On iOS a programmatic
    /// read shows the system "Allow Paste" prompt; prefer `PasteButton`
    /// where the layout allows it.
    @MainActor
    static func text() -> String? {
        #if os(iOS)
        return UIPasteboard.general.string
        #elseif os(macOS)
        return NSPasteboard.general.string(forType: .string)
        #else
        return nil
        #endif
    }
}

extension ScriptFile {
    /// A `ScriptFile` for a file the app just wrote, ready to open.
    static func newlyCreated(at url: URL) -> ScriptFile {
        let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey])
            .contentModificationDate) ?? .now
        return ScriptFile(id: url, name: url.lastPathComponent, mtime: mtime, downloadState: .current)
    }
}
