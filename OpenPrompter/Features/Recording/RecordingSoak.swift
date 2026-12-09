//
//  RecordingSoak.swift
//  OpenPrompter
//
//  DEBUG-only closed-loop soak test for long takes. Launch the app with
//
//      -autoDemo -soakRecordSeconds 150
//
//  and it opens the demo script, starts auto-scroll, records for the given
//  number of seconds, stops, and writes `Documents/SoakReport.json`:
//  one sample per second of writer health (frames appended vs refused),
//  memory footprint, thermal state and scroll smoothness. Pull it with
//  `xcrun devicectl device copy from ... --source Documents/SoakReport.json`.
//
//  Why it exists: the "recording stops with an error after a minute or two"
//  and "prompter crawls while recording" reports only reproduce on real
//  hardware over minutes. This answers both in one unattended run.
//

#if DEBUG
import Foundation
import Darwin
import QuartzCore
import os

@MainActor
enum RecordingSoak {
    private static let log = Logger(subsystem: "app.openprompter", category: "soak")
    /// Seconds requested by `-soakRecordSeconds N`, or nil when not soaking.
    static var requestedSeconds: Int? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-soakRecordSeconds"), i + 1 < args.count,
              let n = Int(args[i + 1]), n > 0 else { return nil }
        return n
    }

    // MARK: Scroll probe (fed by TeleprompterView.handleScrollTick)

    private static var tickTimes: [CFTimeInterval] = []
    private static var lastOffset: CGFloat = 0

    static func recordTick(offset: CGFloat) {
        guard requestedSeconds != nil else { return }
        tickTimes.append(CACurrentMediaTime())
        lastOffset = offset
    }

    // MARK: Driver

    static func run(appState: AppState, vm: PrompterViewModel) async {
        guard let seconds = requestedSeconds else { return }
        Prefs.recordingCountdown = "off"
        // Let the camera session and layout settle.
        try? await Task.sleep(for: .seconds(4))

        var samples: [[String: Any]] = []
        let start = CACurrentMediaTime()
        func sample(_ label: String) {
            let now = CACurrentMediaTime()
            let recent = tickTimes.filter { now - $0 <= 1.0 }
            var maxGap: Double = 0
            for (a, b) in zip(recent, recent.dropFirst()) { maxGap = max(maxGap, b - a) }
            let health = appState.recordingSession.healthSnapshot()
            samples.append([
                "t": (now - start).rounded(toPlaces: 1),
                "label": label,
                "phase": "\(appState.recordingState.phase)",
                "writerStatus": health.writerStatus,
                "writerError": health.writerError ?? NSNull(),
                "videoAppended": health.counters.videoAppended,
                "videoNotReady": health.counters.videoNotReady,
                "audioAppended": health.counters.audioAppended,
                "audioNotReady": health.counters.audioNotReady,
                "captureDropped": health.counters.captureDropped,
                "footprintMB": Self.footprintMB(),
                "thermal": ProcessInfo.processInfo.thermalState.rawValue,
                "ticksLastSecond": recent.count,
                "maxTickGapMs": Int(maxGap * 1000),
                "scrollOffset": Double(lastOffset).rounded(toPlaces: 1),
                "isPlaying": vm.isPlaying,
                "speed": vm.speed
            ])
            tickTimes.removeAll { now - $0 > 2.0 }
            if let last = samples.last,
               let d = try? JSONSerialization.data(withJSONObject: last, options: [.sortedKeys]) {
                log.notice("SOAK \(String(decoding: d, as: UTF8.self), privacy: .public)")
            }
        }

        sample("before-rec")
        await appState.recordingSession.tapREC()
        if !vm.isPlaying { vm.togglePlay() }
        for _ in 0..<seconds {
            try? await Task.sleep(for: .seconds(1))
            // Loop the script so scroll keeps running for the whole take.
            if !vm.isPlaying { vm.scroller.reset(); vm.togglePlay() }
            sample("recording")
            if case .error = appState.recordingState.phase { break }
        }
        if case .recording = appState.recordingState.phase {
            await appState.recordingSession.tapStop()
        }
        sample("after-stop")
        if vm.isPlaying { vm.togglePlay() }

        let report: [String: Any] = [
            "requestedSeconds": seconds,
            "device": Self.machine(),
            "os": ProcessInfo.processInfo.operatingSystemVersionString,
            "quality": Prefs.recordingQuality,
            "fps": Prefs.recordingFramerate,
            "finalPhase": "\(appState.recordingState.phase)",
            "samples": samples
        ]
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SoakReport.json")
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url)
        }
        log.notice("SOAK DONE \(url.path, privacy: .public)")
    }

    // MARK: Helpers

    static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : -1
    }

    static func machine() -> String {
        var u = utsname()
        uname(&u)
        return withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}

private extension Double {
    func rounded(toPlaces p: Int) -> Double {
        let m = pow(10, Double(p)); return (self * m).rounded() / m
    }
}
#endif
