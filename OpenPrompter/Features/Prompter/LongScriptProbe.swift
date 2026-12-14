//
//  LongScriptProbe.swift
//  OpenPrompter
//
//  DEBUG-only checks for very long scripts (a 30-minute read). Launch with
//
//      -longScriptMinutes 30 -longScriptProbe
//
//  and the app writes a generated script, opens it in the prompter, plays
//  it at high speed to the end, and writes `Documents/LongScriptReport.json`
//  (also logged under subsystem app.openprompter, category longscript).
//  Each sample records scroll smoothness, the block under the reading line,
//  and how far the old estimate of "which words are on screen" sits from
//  the measured truth. A hold / resume step checks "scroll while playing".
//
//  Why it exists: "scrolling gets lost on long scripts" only shows up with a
//  real layout over thousands of words. Unit tests cover the math; this
//  covers the rendered prompter.
//

#if DEBUG
import Foundation
import QuartzCore
import os

/// Deterministic long markdown script, shaped like a real read: `##`
/// sections, paragraphs, bold words, lists, long numbers and phrases that
/// repeat across sections (the hard case for voice tracking).
enum LongScriptFixture {
    nonisolated static func markdown(minutes: Int, wordsPerMinute: Int = 150) -> String {
        let targetWords = minutes * wordsPerMinute
        let openers = ["So here is the thing.", "First, a quick bit of context.", "Second, the part most people skip.",
                       "Third, what we actually changed.", "Look up. Say it like you mean it.", "Now the numbers."]
        let vocab = ["camera", "script", "markdown", "teleprompter", "record", "take", "voice", "scroll", "speed",
                     "editor", "folder", "phone", "studio", "light", "audience", "story", "update", "release",
                     "feature", "question", "answer", "minute", "section", "people", "plan", "today", "week",
                     "change", "simple", "clear", "honest", "quick", "careful", "steady", "bright", "quiet"]
        let glue = ["the", "a", "and", "to", "of", "in", "for", "with", "on", "that", "this", "we", "you", "it", "is"]
        var rng = SplitMix(seed: 42)
        var out = "# Long read\n\n"
        var words = 0
        var section = 1
        while words < targetWords {
            out += "## Part \(section): \(vocab[rng.next(vocab.count)].capitalized)\n\n"
            for p in 0..<4 where words < targetWords {
                var sentence = openers[rng.next(openers.count)] + " "
                let length = 35 + rng.next(30)
                for w in 0..<length {
                    var word = w % 3 == 1 ? glue[rng.next(glue.count)] : vocab[rng.next(vocab.count)]
                    if w % 17 == 5 { word = "**\(word)**" }
                    if w % 29 == 11 { word = "\(1 + rng.next(9)),\(100 + rng.next(900)),\(100 + rng.next(900))" }
                    sentence += word + (w % 11 == 10 ? ". " : " ")
                }
                out += sentence.trimmingCharacters(in: .whitespaces) + ".\n\n"
                words += length + 6
                if p == 2 {
                    out += "- \(vocab[rng.next(vocab.count)]) first\n- then \(vocab[rng.next(vocab.count)])\n- last, \(vocab[rng.next(vocab.count)])\n\n"
                    words += 7
                }
            }
            section += 1
        }
        return out
    }

    struct SplitMix {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next(_ bound: Int) -> Int {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            z ^= z >> 31
            return Int(z % UInt64(bound))
        }
    }
}

@MainActor
enum LongScriptProbe {
    private static let log = Logger(subsystem: "app.openprompter", category: "longscript")

    static var requestedMinutes: Int? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-longScriptMinutes"), i + 1 < args.count,
              let n = Int(args[i + 1]), n > 0 else { return nil }
        return n
    }

    /// True while the probe holds the script the way a finger would.
    static var simulatingDrag = false

    static var probeRequested: Bool { ProcessInfo.processInfo.arguments.contains("-longScriptProbe") }

    /// Called from AppState at launch: write the script and open it.
    static func openIfRequested(appState: AppState) {
        guard let minutes = requestedMinutes else { return }
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("long-\(minutes)min.md")
        try? LongScriptFixture.markdown(minutes: minutes).write(to: url, atomically: true, encoding: .utf8)
        appState.open(ScriptFile(id: url, name: url.lastPathComponent, mtime: .now, downloadState: .current))
    }

    private static var tickTimes: [CFTimeInterval] = []
    static func recordTick() {
        guard probeRequested else { return }
        tickTimes.append(CACurrentMediaTime())
    }

    static func run(appState: AppState, vm: PrompterViewModel) async {
        guard probeRequested, requestedMinutes != nil else { return }
        // Wait for layout: every block measured.
        for _ in 0..<60 {
            if !vm.parsed.blocks.isEmpty, vm.blockFrames.count == vm.parsed.blocks.count, vm.contentHeight > 0 { break }
            try? await Task.sleep(for: .milliseconds(500))
        }
        let tracker = appState.voiceTracker
        tracker.loadScript(blocks: vm.parsed.blocks.enumerated().map { ($0.offset, $0.element.text) })

        var samples: [[String: Any]] = []
        var failures: [String] = []
        let start = CACurrentMediaTime()
        var lastBlock = -1
        var lastOffset: CGFloat = -1

        func sample(_ label: String) {
            let now = CACurrentMediaTime()
            let recent = tickTimes.filter { now - $0 <= 1.0 }
            var maxGap: Double = 0
            for (a, b) in zip(recent, recent.dropFirst()) { maxGap = max(maxGap, b - a) }
            tickTimes.removeAll { now - $0 > 2.0 }

            // Old estimate vs measured truth for the on-screen word window.
            let topPad = vm.viewportHeight * 0.5
            let bottomPad = vm.viewportHeight * 0.8
            tracker.updateVisibleTokenRange(scrollOffset: vm.scroller.offset, viewportHeight: vm.viewportHeight,
                                            contentHeight: vm.contentHeight, bodyTopPad: topPad,
                                            bodyHeight: max(0, vm.contentHeight - topPad - bottomPad))
            let estimated = tracker.visibleTokenRange
            var exact: Range<Int>?
            if let blocks = vm.visibleBlockRange {
                tracker.updateVisibleTokenRange(visibleBlocks: blocks)
                exact = tracker.visibleTokenRange
            }
            let overlap: Int
            if let e = estimated, let x = exact { overlap = max(0, min(e.upperBound, x.upperBound) - max(e.lowerBound, x.lowerBound)) } else { overlap = -1 }
            let drift: Int
            if let e = estimated, let x = exact { drift = (e.lowerBound + e.upperBound) / 2 - (x.lowerBound + x.upperBound) / 2 } else { drift = 0 }

            let block = vm.currentBlockIndex
            if vm.isPlaying, vm.scroller.offset + 0.5 < lastOffset { failures.append("offset went backwards at \(label)") }
            if block < lastBlock, label == "play" { failures.append("reading block went backwards \(lastBlock)→\(block)") }
            lastBlock = block; lastOffset = vm.scroller.offset

            samples.append([
                "t": ((now - start) * 10).rounded() / 10, "label": label,
                "offset": Int(vm.scroller.offset), "maxOffset": Int(vm.maxScrollOffset),
                "contentHeight": Int(vm.contentHeight), "block": block, "blocks": vm.parsed.blocks.count,
                "framesMeasured": vm.blockFrames.count, "ticksLastSecond": recent.count,
                "maxTickGapMs": Int(maxGap * 1000), "isPlaying": vm.isPlaying, "held": vm.scroller.isHeldByUser,
                "estimatedTokens": estimated.map { "\($0.lowerBound)..<\($0.upperBound)" } ?? "nil",
                "exactTokens": exact.map { "\($0.lowerBound)..<\($0.upperBound)" } ?? "nil",
                "estimateOverlap": overlap, "estimateDriftTokens": drift,
                "footprintMB": RecordingSoak.footprintMB()
            ])
            write(samples: samples, failures: failures, vm: vm, final: false)
        }

        sample("loaded")
        vm.scroller.seek(to: 0, maxOffset: vm.maxScrollOffset)
        // Whole script in ~70 s, but never past 4000 pt/s (20× the user
        // maximum of 200). On a loaded host (load average 50+) this task's
        // samples can stall until playback ends; rerun before trusting a
        // run with only 3 samples.
        var speed = min(4000, max(600, Double(vm.maxScrollOffset) / 70))
        // `-longScriptSpeed 200`: play at a reading speed instead, to check
        // the main actor keeps serving other work during real playback.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-longScriptSpeed"), i + 1 < args.count, let v = Double(args[i + 1]) {
            speed = v
        }
        vm.speed = speed
        if !vm.isPlaying { vm.togglePlay() }

        var heldChecked = false
        let ticks = min(Int(Double(vm.maxScrollOffset) / speed * 2) + 60, args.contains("-longScriptSpeed") ? 40 : .max)
        for _ in 0..<ticks {
            try? await Task.sleep(for: .milliseconds(500))
            sample("play")
            // Scroll-while-playing model check, once, mid-script.
            if !heldChecked, vm.scroller.offset > vm.maxScrollOffset * 0.4, vm.isPlaying {
                heldChecked = true
                simulatingDrag = true
                vm.scroller.beginUserHold()
                let back = max(0, vm.scroller.offset - vm.viewportHeight * 3)
                vm.scroller.seek(to: back, maxOffset: vm.maxScrollOffset)
                lastOffset = back
                try? await Task.sleep(for: .seconds(1))
                sample("held")
                if abs(vm.scroller.offset - back) > 0.5 { failures.append("auto-scroll moved while held") }
                vm.scroller.endUserHold()
                simulatingDrag = false
                lastBlock = vm.currentBlockIndex
                try? await Task.sleep(for: .seconds(1))
                sample("resumed")
                let advanced = vm.scroller.offset - back
                if advanced < CGFloat(speed) * 0.5 { failures.append("did not resume after hold (advanced \(Int(advanced)))") }
                if advanced > CGFloat(speed) * 1.6 { failures.append("jumped after hold (advanced \(Int(advanced)))") }
                lastOffset = vm.scroller.offset
            }
            if !vm.isPlaying { break }
        }
        sample("end")
        if !vm.scroller.didReachEnd { failures.append("never reached the end") }
        if vm.currentBlockIndex < vm.parsed.blocks.count - 3 { failures.append("ended on block \(vm.currentBlockIndex) of \(vm.parsed.blocks.count)") }
        if vm.isPlaying { vm.togglePlay() }
        let url = write(samples: samples, failures: failures, vm: vm, final: true)
        log.notice("LONGSCRIPT DONE failures=\(failures.count, privacy: .public) \(url.path, privacy: .public)")
    }

    @discardableResult
    private static func write(samples: [[String: Any]], failures: [String], vm: PrompterViewModel, final: Bool) -> URL {
        let drifts = samples.compactMap { $0["estimateDriftTokens"] as? Int }.map(abs)
        let gaps = samples.compactMap { $0["maxTickGapMs"] as? Int }
        let report: [String: Any] = [
            "minutes": requestedMinutes ?? 0, "final": final, "failures": failures,
            "words": vm.parsed.blocks.reduce(0) { $0 + $1.text.split(separator: " ").count },
            "blocks": vm.parsed.blocks.count, "contentHeight": Int(vm.contentHeight),
            "maxEstimateDriftTokens": drifts.max() ?? 0,
            "samplesWhereEstimateMissedScreen": samples.filter { ($0["estimateOverlap"] as? Int) == 0 }.count,
            "worstTickGapMs": gaps.max() ?? 0,
            "samples": samples
        ]
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LongScriptReport.json")
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url, options: .atomic)
        }
        return url
    }
}
#endif
