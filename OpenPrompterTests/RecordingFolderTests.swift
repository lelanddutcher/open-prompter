//
//  RecordingFolderTests.swift
//  OpenPrompterTests
//
//  Saving takes to a folder the user chose: where a take goes, what the copy
//  looks like on disk, and what the user is told when a place fails.
//

import XCTest
@testable import OpenPrompter

final class RecordingFolderTests: XCTestCase {
    private var root: URL!
    private var take: URL!
    private var folder: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        folder = root.appendingPathComponent("Takes")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        take = root.appendingPathComponent("take.mov")
        try Data("video".utf8).write(to: take)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    private func names(_ url: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
    }

    // MARK: Destinations

    func testPhotosCanOnlyBeOffWithAFolder() {
        let choice = RecordingFolder.Choice(bookmark: Data([1]), name: "Takes")
        XCTAssertTrue(RecordingFolder.destinations(saveToPhotos: false, scriptFolder: false, folder: nil).photos)
        XCTAssertFalse(RecordingFolder.destinations(saveToPhotos: false, scriptFolder: false, folder: choice).photos)
        let both = RecordingFolder.destinations(saveToPhotos: true, scriptFolder: true, folder: choice)
        XCTAssertEqual(both, SaveDestinations(photos: true, scriptFolder: true, folder: choice))
    }

    // MARK: Copy

    func testCopyIsNamedAfterTheScriptAndLeavesNoPartialFile() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let script = URL(fileURLWithPath: "/scripts/Cold open.md")
        let first = try RecordingFolder.copy(recording: take, into: folder, script: script, now: now)
        let second = try RecordingFolder.copy(recording: take, into: folder, script: script, now: now)
        XCTAssertTrue(first.lastPathComponent.hasPrefix("Cold open__"))
        XCTAssertNotEqual(first, second, "a second take in the same second must not replace the first")
        XCTAssertEqual(try names(folder).count, 2)
        XCTAssertTrue(try names(folder).allSatisfy { $0.hasSuffix(".mov") && !$0.hasPrefix(".") })
        XCTAssertEqual(try Data(contentsOf: second), Data("video".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: take.path))
    }

    func testMissingOrTrashedFolderIsRefused() throws {
        let trashed = root.appendingPathComponent(".Trash/Takes")
        try FileManager.default.createDirectory(at: trashed, withIntermediateDirectories: true)
        for place in [root.appendingPathComponent("gone"), trashed] {
            XCTAssertThrowsError(try RecordingFolder.copy(recording: take, into: place, script: nil)) {
                XCTAssertEqual($0 as? RecordingFolder.FolderError, .missing)
            }
        }
        XCTAssertEqual(try names(trashed), [])
    }

    func testFailedCopyLeavesNothingBehind() throws {
        XCTAssertThrowsError(try RecordingFolder.copy(recording: root.appendingPathComponent("none.mov"), into: folder, script: nil))
        XCTAssertEqual(try names(folder), [])
    }

    func testSaveThroughABookmark() async throws {
        let choice = RecordingFolder.Choice(bookmark: try BookmarkStore.bookmark(for: folder), name: "Takes")
        let saved = await RecordingFolder.save(recording: take, to: choice, script: nil)
        XCTAssertEqual(saved, .saved)
        XCTAssertEqual(try names(folder).count, 1)

        try FileManager.default.removeItem(at: folder)
        guard case .failed = await RecordingFolder.save(recording: take, to: choice, script: nil) else {
            return XCTFail("a deleted folder must be reported")
        }
    }

    // MARK: What the user is told

    @MainActor
    func testToastNamesEveryPlace() {
        func toast(_ report: SaveReport) -> String? {
            let state = RecordingState()
            state.finishSaving(report)
            XCTAssertNil(state.consumeSaveProblem())
            XCTAssertEqual(state.phase, .idle)
            return state.consumeSavedToast()?.displayText
        }
        XCTAssertEqual(toast(SaveReport(photos: .saved)), "Saved to Photos")
        XCTAssertEqual(toast(SaveReport(photos: .saved, scriptFolder: .saved)), "Saved to Photos and script folder")
        XCTAssertEqual(toast(SaveReport(folder: .saved, folderName: "Takes")), "Saved to Takes")
        XCTAssertEqual(toast(SaveReport(photos: .saved, folder: .saved, folderName: "Takes")), "Saved to Photos and Takes")
    }

    @MainActor
    func testFolderFailureSaysThePhotosCopyExists() {
        let state = RecordingState()
        state.finishSaving(SaveReport(photos: .saved, folder: .failed("gone."), folderName: "Takes"))
        XCTAssertNil(state.consumeSavedToast())
        let problem = state.consumeSaveProblem()
        XCTAssertEqual(problem?.headline, "saved to photos")
        XCTAssertEqual(problem?.detail, "couldn't save to Takes: gone.")
    }

    /// Photos denied used to show a green "Saved".
    @MainActor
    func testNothingSavedNeverSaysSaved() {
        let state = RecordingState()
        state.finishSaving(SaveReport(photos: .failed("Photos access is off.")))
        XCTAssertNil(state.consumeSavedToast())
        XCTAssertEqual(state.consumeSaveProblem()?.headline, "not saved yet")
        XCTAssertEqual(state.phase, .idle)
    }
}
