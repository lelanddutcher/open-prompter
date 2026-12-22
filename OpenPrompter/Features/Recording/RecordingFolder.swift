//
//  RecordingFolder.swift
//  OpenPrompter
//
//  Mac: finished takes can go to a folder the user chose, with Photos or
//  instead of it. The folder is kept as a security-scoped bookmark, the only
//  way a sandboxed app may write there again after a relaunch. It belongs to
//  this Mac, so it is not synced.
//

import Foundation

enum RecordingFolder {

    /// The chosen folder, as locked in when a take starts.
    struct Choice: Equatable, Sendable {
        var bookmark: Data
        var name: String
    }

    static let nameKey = "pref.recording.folderName"
    static let bookmarkKey = "pref.recording.folderBookmark"

    static var choice: Choice? {
        #if os(macOS)
        let defaults = UserDefaults.standard
        guard let data = defaults.data(forKey: bookmarkKey),
              let name = defaults.string(forKey: nameKey), !name.isEmpty else { return nil }
        return Choice(bookmark: data, name: name)
        #else
        return nil
        #endif
    }

    /// Remember `url`, straight from the open panel.
    static func choose(_ url: URL) throws {
        let data = try BookmarkStore.bookmark(for: url)
        UserDefaults.standard.set(data, forKey: bookmarkKey)
        UserDefaults.standard.set(FileManager.default.displayName(atPath: url.path), forKey: nameKey)
    }

    /// Without a folder, Photos is the only place left, so it goes back on.
    static func clear() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        UserDefaults.standard.removeObject(forKey: nameKey)
        Prefs.recordingSaveToPhotos = true
    }

    /// Where a take that starts now will go. Never nowhere: Photos can only
    /// be off while a folder is chosen.
    static func destinations(saveToPhotos: Bool, scriptFolder: Bool, folder: Choice?) -> SaveDestinations {
        SaveDestinations(photos: saveToPhotos || folder == nil, scriptFolder: scriptFolder, folder: folder)
    }

    /// Copies the take into the folder, off the main actor.
    static func save(recording: URL, to choice: Choice, script: URL?) async -> SaveOutcome {
        await Task.detached(priority: .userInitiated) {
            do {
                var stale = false
                let folder = try BookmarkStore.url(from: choice.bookmark, isStale: &stale)
                let scoped = folder.startAccessingSecurityScopedResource()
                defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
                if stale, let fresh = try? BookmarkStore.bookmark(for: folder),
                   UserDefaults.standard.data(forKey: bookmarkKey) == choice.bookmark {
                    UserDefaults.standard.set(fresh, forKey: bookmarkKey)
                }
                _ = try copy(recording: recording, into: folder, script: script)
                return .saved
            } catch let error as FolderError {
                return .failed(error.message)
            } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
                return .failed(FolderError.missing.message)
            } catch {
                return .failed(error.localizedDescription)
            }
        }.value
    }

    enum FolderError: Error, Equatable {
        case missing

        var message: String { "the folder is missing or its drive isn't connected." }
    }

    /// `<script>__<time>.mov`, the same name as the copy next to the script.
    /// Written under a hidden name first, so a copy that is cut short never
    /// looks like a finished take.
    static func copy(recording: URL, into folder: URL, script: URL?, now: Date = .now) throws -> URL {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        // A bookmark follows its folder into the Trash; a take must not.
        guard fm.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue,
              !folder.pathComponents.contains(".Trash"), !folder.pathComponents.contains(".Trashes")
        else { throw FolderError.missing }

        let stamp = ISO8601DateFormatter.fileSafe.string(from: now).replacingOccurrences(of: ":", with: "")
        let base = "\(script?.deletingPathExtension().lastPathComponent ?? "recording")__\(stamp)"
        var destination = folder.appendingPathComponent("\(base).mov")
        var n = 2
        while fm.fileExists(atPath: destination.path) {
            destination = folder.appendingPathComponent("\(base) \(n).mov")
            n += 1
        }
        let partial = folder.appendingPathComponent(".\(UUID().uuidString).partial")
        do {
            try fm.copyItem(at: recording, to: partial)
            try fm.moveItem(at: partial, to: destination)
        } catch {
            try? fm.removeItem(at: partial)
            throw error
        }
        return destination
    }
}

/// How one save destination went.
enum SaveOutcome: Equatable, Sendable {
    case notAsked
    case saved
    case failed(String)

    var isSaved: Bool { self == .saved }
}

/// What happened to a finished take, and what to tell the user about it.
struct SaveReport: Equatable, Sendable {
    var photos: SaveOutcome = .notAsked
    var scriptFolder: SaveOutcome = .notAsked
    var folder: SaveOutcome = .notAsked
    var folderName: String = ""

    /// Banner shown when a destination failed.
    struct Problem: Equatable, Sendable {
        var headline: String
        var detail: String
    }

    var problem: Problem? {
        let places: [(SaveOutcome, String)] = [
            (photos, "photos"), (folder, folderName), (scriptFolder, "the script's folder")
        ]
        let failures = places.compactMap { outcome, name -> String? in
            guard case .failed(let reason) = outcome else { return nil }
            return "couldn't save to \(name): \(reason)"
        }
        guard !failures.isEmpty else { return nil }
        let saved = places.filter { $0.0.isSaved }.map(\.1)
        guard !saved.isEmpty else {
            return Problem(headline: "not saved yet",
                           detail: failures.joined(separator: " ") + " the take is kept in the app and offered again the next time you open it.")
        }
        return Problem(headline: "saved to \(saved.joined(separator: " and "))",
                       detail: failures.joined(separator: " "))
    }
}
