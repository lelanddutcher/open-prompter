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
import AVFoundation
import Darwin
import QuartzCore
import os

@MainActor
enum RecordingSoak {
    private static let log = Logger(subsystem: "app.openprompter", category: "soak")
    /// Seconds requested by `-soakRecordSeconds N`, or nil when not soaking.
    /// `-soakDoubleJumpEvery N`: every N seconds jump two sections in one
    /// tick, so two headings cross the reading line on the same video frame
    /// (the trigger for the mid-take writer failure, #17).
    static var doubleJumpEvery: Int? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-soakDoubleJumpEvery"), i + 1 < args.count else { return nil }
        return Int(args[i + 1])
    }

    /// `-soakDisableMarkerNudge`: reproduce the pre-fix behaviour on device.
    nonisolated static var markerNudgeDisabled: Bool {
        ProcessInfo.processInfo.arguments.contains("-soakDisableMarkerNudge")
    }

    /// First recorded frame's buffer size, pixel format, encoder output size
    /// and the camera format, written by the writer setup.
    nonisolated(unsafe) static var firstFrameInfo: String?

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

    /// `-soakVoiceSeconds N`: tap the real Voice button (same handler as the
    /// UI) and log whether voice tracking stays active, with the backend's
    /// lifecycle events, for N seconds. No recording.
    static var voiceSeconds: Int? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-soakVoiceSeconds"), i + 1 < args.count,
              let n = Int(args[i + 1]), n > 0 else { return nil }
        return n
    }

    static func runVoice(appState: AppState) async {
        guard let seconds = voiceSeconds else { return }
        try? await Task.sleep(for: .seconds(5))
        VoiceTracker.debugEvents = []
        NotificationCenter.default.post(name: .soakToggleVoice, object: nil)
        var samples: [[String: Any]] = []
        for t in 0...seconds {
            let tracker = appState.voiceTracker
            samples.append([
                "t": t, "active": tracker.isActive,
                "reason": tracker.lastFailureReason ?? NSNull(),
                "userFacingError": appState.userFacingError ?? NSNull(),
                "audioLevel": Double(tracker.audioLevel),
                "heard": tracker.lastTranscription,
                "cursor": tracker.currentCursor,
                "tapBuffers": SFSpeechBackend.debugTapBuffers,
                "tapPeak": Double(SFSpeechBackend.debugTapPeak),
                "tapFormat": SFSpeechBackend.debugTapFormat
            ])
            SFSpeechBackend.debugTapPeak = 0
            let report: [String: Any] = ["os": ProcessInfo.processInfo.operatingSystemVersionString,
                                         "events": VoiceTracker.debugEvents, "samples": samples]
            let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("VoiceSoak.json")
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: url, options: .atomic)
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// `-dumpCameraFormats`: write every front-camera format (size, pixel
    /// format, frame-rate range, dynamic aspects) to Documents/Formats.json.
    static func dumpFormatsIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("-dumpCameraFormats"),
              let device = CameraStore.selectFrontCameraDevice() else { return }
        func fourCC(_ c: FourCharCode) -> String {
            String(bytes: [24, 16, 8, 0].map { UInt8((c >> $0) & 0xFF) }, encoding: .ascii) ?? "\(c)"
        }
        var rows: [[String: Any]] = []
        for f in device.formats {
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            var dyn: [String] = []
            #if os(iOS)
            if #available(iOS 26.0, *) { dyn = f.supportedDynamicAspectRatios.map(\.rawValue) }
            #endif
            rows.append(["w": Int(d.width), "h": Int(d.height),
                         "pix": fourCC(CMFormatDescriptionGetMediaSubType(f.formatDescription)),
                         "maxFps": f.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0,
                         "dynamic": dyn])
        }
        let report: [String: Any] = ["device": device.localizedName, "type": device.deviceType.rawValue, "formats": rows]
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Formats.json")
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url, options: .atomic)
        }
    }

    static func run(appState: AppState, vm: PrompterViewModel) async {
        dumpFormatsIfRequested()
        if voiceSeconds != nil { await runVoice(appState: appState); return }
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
                "markersWritten": health.counters.markersWritten,
                "markersCommitted": health.counters.markersCommitted,
                "finalizeStatus": health.counters.finalizeStatus,
                "finalizeError": health.counters.finalizeError ?? NSNull(),
                "cameraStyle": "\(appState.cameraStore.style)",
                "storeRunning": appState.cameraStore.isSessionRunning,
                "avRunning": appState.cameraStore.session.isRunning,
                "avInterrupted": Self.sessionInterrupted(appState.cameraStore.session),
                "footprintMB": Self.footprintMB(),
                "thermal": ProcessInfo.processInfo.thermalState.rawValue,
                "ticksLastSecond": recent.count,
                "maxTickGapMs": Int(maxGap * 1000),
                "scrollOffset": Double(lastOffset).rounded(toPlaces: 1),
                "lastError": appState.recordingState.lastError ?? NSNull(),
                "isPlaying": vm.isPlaying,
                "speed": vm.speed
            ])
            tickTimes.removeAll { now - $0 > 2.0 }
            writeReport(samples: samples, seconds: seconds, finalPhase: "running")
            if let last = samples.last,
               let d = try? JSONSerialization.data(withJSONObject: last, options: [.sortedKeys]) {
                log.notice("SOAK \(String(decoding: d, as: UTF8.self), privacy: .public)")
            }
        }

        sample("before-rec")
        let takeStarted = Date()
        await appState.recordingSession.tapREC()
        // What the preview tile shows during the take, for the fake-camera check.
        let previewAspect = appState.cameraStore.deliveredPreviewAspect
        #if os(iOS)
        if DeviceFramingVerifier.isEnabled { DeviceFramingVerifier.shared.armPreviewProbe(after: 1.0) }
        #endif
        if !vm.isPlaying { vm.togglePlay() }
        for second in 0..<seconds {
            try? await Task.sleep(for: .seconds(1))
            if let every = doubleJumpEvery, every > 0, second > 0, second % every == 0 {
                vm.nextSection()
                vm.nextSection()
                log.notice("SOAK double-jump at \(second, privacy: .public)s")
            }
            // Loop the script so scroll keeps running for the whole take.
            // Only after the script ENDS, never on a pause: a person holding
            // the phone during a soak must be able to pause, scroll and use
            // voice tracking without the driver fighting them.
            if !vm.isPlaying, vm.scroller.didReachEnd, !appState.voiceTracker.isActive {
                vm.scroller.reset(); vm.togglePlay()
            }
            sample("recording")
            if case .error = appState.recordingState.phase { break }
        }
        if case .recording = appState.recordingState.phase {
            await appState.recordingSession.tapStop()
        }
        sample("after-stop")
        if vm.isPlaying { vm.togglePlay() }

        let url = writeReport(samples: samples, seconds: seconds,
                              finalPhase: "\(appState.recordingState.phase)")
        log.notice("SOAK DONE \(url.path, privacy: .public)")
        #if os(iOS)
        let verifies = FakeCamera.isEnabled || DeviceFramingVerifier.isEnabled
        #else
        let verifies = FakeCamera.isEnabled
        #endif
        if verifies { await verifyFakeTake(since: takeStarted, previewAspect: previewAspect) }
    }

    /// Wait for the saved take, then check it (see `FakeCameraVerifier`).
    private static func verifyFakeTake(since start: Date, previewAspect: CGFloat?) async {
        let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SelfTestLastRecording.mov")
        for _ in 0..<60 {
            let modified = (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate]) as? Date
            if let modified, modified >= start { break }
            try? await Task.sleep(for: .milliseconds(500))
        }
        let dims = RecordingSelfTestStash.bufferDims() ?? (0, 0)
        let rotation = RecordingSelfTestStash.recordTimeRotation()
        let expect = FakeCameraVerifier.Expectation(
            shape: OrientationPolicy.current,
            delta: CGFloat(rotation?.captureDelta ?? 0),
            captureWidth: dims.width, captureHeight: dims.height,
            mirrored: Prefs.recordingMirrorVideo,
            previewAspect: previewAspect
        )
        #if os(iOS)
        if DeviceFramingVerifier.isEnabled {
            await DeviceFramingVerifier.shared.verify(fileAt: file, expect: expect, delta: rotation?.captureDelta ?? 0)
            return
        }
        #endif
        await FakeCameraVerifier.shared.verify(fileAt: file, expect: expect)
        log.notice("FAKECAM \(FakeCameraVerifier.shared.summary, privacy: .public)")
    }

    @discardableResult
    private static func writeReport(samples: [[String: Any]], seconds: Int, finalPhase: String) -> URL {
        let report: [String: Any] = [
            "requestedSeconds": seconds,
            "device": Self.machine(),
            "os": ProcessInfo.processInfo.operatingSystemVersionString,
            "quality": Prefs.recordingQuality,
            "fps": Prefs.recordingFramerate,
            "markerNudgeDisabled": markerNudgeDisabled,
            "doubleJumpEvery": doubleJumpEvery ?? 0,
            "firstFrame": firstFrameInfo ?? NSNull(),
            "metadataTrackPref": Prefs.recordingMarkerMetadataTrack,
            "finalPhase": finalPhase,
            "samples": samples
        ]
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SoakReport.json")
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url, options: .atomic)
        }
        return url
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

    static func sessionInterrupted(_ session: AVCaptureSession) -> Bool {
        #if os(iOS)
        return session.isInterrupted
        #else
        return false
        #endif
    }

    static func machine() -> String {
        var u = utsname()
        uname(&u)
        return withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}

extension Notification.Name {
    static let soakToggleVoice = Notification.Name("app.openprompter.soakToggleVoice")
}

private extension Double {
    func rounded(toPlaces p: Int) -> Double {
        let m = pow(10, Double(p)); return (self * m).rounded() / m
    }
}
#endif
