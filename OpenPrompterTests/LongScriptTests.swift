//
//  LongScriptTests.swift
//  OpenPrompterTests
//
//  Long-script cover: a 30-minute read must scroll to the end without
//  drift, "scroll while playing" must hold and resume cleanly, and voice
//  tracking must keep its place across thousands of words. The rendered
//  prompter is covered by the DEBUG `-longScriptProbe` run on a simulator.
//

import XCTest
@testable import OpenPrompter

@MainActor
final class LongScriptTests: XCTestCase {

    // MARK: Scroll while playing (AutoScroller hold)

    func testHoldStopsAutoScrollAndReleaseResumesWithoutJump() {
        let s = AutoScroller()
        let t = { Date(timeIntervalSinceReferenceDate: $0) }
        _ = s.advance(now: t(0), speed: 100)
        s.apply(delta: s.advance(now: t(0.5), speed: 100), maxOffset: 10_000)
        XCTAssertEqual(s.offset, 50, accuracy: 0.001)

        s.beginUserHold()
        s.seek(to: 40, maxOffset: 10_000)                 // finger drags back
        for i in 2...6 { s.apply(delta: s.advance(now: t(Double(i) * 0.5), speed: 100), maxOffset: 10_000) }
        XCTAssertEqual(s.offset, 40, accuracy: 0.001, "auto-scroll must not move while the finger holds")

        s.endUserHold()
        XCTAssertEqual(s.advance(now: t(10), speed: 100), 0, "first tick after release is a fresh baseline, not a catch-up jump")
        s.apply(delta: s.advance(now: t(10.5), speed: 100), maxOffset: 10_000)
        XCTAssertEqual(s.offset, 90, accuracy: 0.001, "resumes from the finger's position at the same speed")
    }

    func testResetClearsHold() {
        let s = AutoScroller()
        s.beginUserHold()
        s.reset()
        XCTAssertFalse(s.isHeldByUser)
    }

    func testScrollWhilePlayingDefaultsOff() {
        XCTAssertEqual(PrefKey.scrollWhilePlaying.defaultValue as? Bool, false,
                       "the script stays locked during play unless the user opts in")
    }

    // MARK: 30-minute auto-scroll

    func testThirtyMinuteScrollAccumulatesWithoutDrift() {
        let s = AutoScroller()
        let speed = 48.0, fps = 60.0, seconds = 30.0 * 60
        let maxOffset: CGFloat = 1_000_000
        for i in 0...Int(seconds * fps) {
            s.apply(delta: s.advance(now: Date(timeIntervalSinceReferenceDate: Double(i) / fps), speed: speed),
                    maxOffset: maxOffset)
        }
        XCTAssertEqual(Double(s.offset), speed * seconds, accuracy: speed * seconds * 0.0001)
        XCTAssertFalse(s.didReachEnd)
    }

    func testThirtyMinuteScrollStopsExactlyAtTheEnd() {
        let s = AutoScroller()
        let maxOffset: CGFloat = 80_000
        var i = 0
        while !s.didReachEnd && i < 200_000 {
            s.apply(delta: s.advance(now: Date(timeIntervalSinceReferenceDate: Double(i) / 60), speed: 48), maxOffset: maxOffset)
            i += 1
        }
        XCTAssertTrue(s.didReachEnd)
        XCTAssertEqual(s.offset, maxOffset)
    }

    // MARK: Voice: English variant and permission refresh

    func testRecognitionLocalePrefersTheUsersEnglishWithAnOnDeviceModel() {
        let gb = VoiceTracker.recognitionLocale(preferredLanguages: ["en-GB", "fr-FR"]) { $0.identifier == "en_GB" || $0.identifier == "en-GB" }
        XCTAssertEqual(gb.region?.identifier, "GB")
    }

    func testRecognitionLocaleFallsBackToUSEnglish() {
        let none = VoiceTracker.recognitionLocale(preferredLanguages: ["en-AU"]) { _ in false }
        XCTAssertEqual(none.identifier, "en-US")
        let french = VoiceTracker.recognitionLocale(preferredLanguages: ["fr-FR"]) { _ in true }
        XCTAssertEqual(french.region?.identifier, "US", "the aligner is English-only; never pick another language")
    }

    // MARK: Voice: exact on-screen window

    func testVisibleRangeFromBlocksCoversExactlyThoseBlocks() {
        let t = VoiceTracker(suppressDeviceWork: true)
        let words = { (p: String) in (0..<20).map { "\(p)\($0)" }.joined(separator: " ") }
        t.loadScript(blocks: [(0, words("a")), (1, words("b")), (2, words("c"))])
        t.updateVisibleTokenRange(visibleBlocks: 1...1, margin: 0)
        XCTAssertEqual(t.visibleTokenRange, 20..<40)
        t.updateVisibleTokenRange(visibleBlocks: 1...2, margin: 2)
        XCTAssertEqual(t.visibleTokenRange, 18..<60)
    }

    /// Reads a 30-minute script word by word through the aligner, with the
    /// on-screen window following the reader the way the prompter does.
    /// Every fifth word is dropped (recognizer misses) and filler words are
    /// mixed in. The cursor must stay with the reader the whole way.
    func testVoiceKeepsItsPlaceThroughAThirtyMinuteScript() {
        let markdown = LongScriptFixture.markdown(minutes: 30)
        let blockTexts = markdown.components(separatedBy: "\n\n").filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let blockTokens = blockTexts.map { ScriptAligner.tokenize($0).map(\.normalized) }
        let total = blockTokens.reduce(0) { $0 + $1.count }
        XCTAssertGreaterThan(total, 4_000, "fixture should be a 30-minute read")

        let t = VoiceTracker(suppressDeviceWork: true)
        t.prepareTestAuthorization(.authorized)
        t.loadScript(blocks: blockTexts.enumerated().map { ($0.offset, $0.element) })
        XCTAssertTrue(t.start())

        var spoken = 0
        var worstLag = 0
        var worstLead = 0
        var block = 0, within = 0
        let started = Date()
        while block < blockTokens.count {
            // The screen shows the reader's block and its neighbours.
            t.updateVisibleTokenRange(visibleBlocks: max(0, block - 1)...min(blockTokens.count - 1, block + 2))
            var chunk: [String] = []
            for _ in 0..<3 where block < blockTokens.count {
                if within >= blockTokens[block].count { block += 1; within = 0; continue }
                let word = blockTokens[block][within]
                within += 1; spoken += 1
                if spoken % 5 != 0 { chunk.append(word) }
                if spoken % 23 == 0 { chunk.append("um") }
            }
            guard !chunk.isEmpty else { continue }
            t.ingestRecognizedWords(chunk)
            if spoken > 30 {
                worstLag = max(worstLag, spoken - t.currentCursor)
                worstLead = max(worstLead, t.currentCursor - spoken)
            }
        }
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertLessThan(worstLag, 25, "voice fell \(worstLag) words behind the reader")
        XCTAssertLessThan(worstLead, 10, "voice ran \(worstLead) words ahead of the reader")
        XCTAssertGreaterThan(t.currentCursor, total - 25, "voice did not reach the end (\(t.currentCursor) of \(total))")
        XCTAssertLessThan(elapsed, 10, "alignment over a 30-minute script took \(elapsed) s")
    }
}
