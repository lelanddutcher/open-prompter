//
//  FakeCamera.swift
//  OpenPrompter
//
//  DEBUG-only stand-in for the front camera, so the whole framing and
//  recording chain can be checked in the simulator, which has no camera.
//  Launch with `-fakeCamera`.
//
//  What is real and what is faked:
//
//  - REAL: the capture-format choice (`CameraStore.pickOpenGateFormat` and
//    `captureChoiceIndex`, run on iPhone 17 Pro Max's measured format list),
//    the preview tile's shape (`CameraStore.deliveredPreviewAspect`), the
//    writer (`RecordingSession`, `RecordingFramePlan`, AVAssetWriter, HEVC),
//    and the saved file.
//  - FAKED: the frames, and the hold angle.
//
//  The frames carry a test pattern: four coloured quadrants of an upright
//  "world" (top-left red, top-right green, bottom-left blue, bottom-right
//  yellow). They are drawn the way the real sensor delivers pixels, which is
//  independent of the app's own orientation code: the sensor-natural frame
//  is the world turned so that a +90° turn displays it upright when the
//  phone is held upright, and a further turn by the hold angle when held
//  sideways. Both facts were measured on iPhone 17 Pro Max (2026-08-04 and
//  2026-12-14). So a saved file whose upright first frame shows red
//  top-left, green top-right, blue bottom-left and yellow bottom-right was
//  rotated correctly, and not mirrored.
//
//  The hold angle comes from the interface orientation, the way the
//  rotation coordinator reports it on that phone: landscapeRight +90°,
//  landscapeLeft -90°.
//
//  Mac only: `-fakeCamera -fakeCameraFile clip.mov` plays a movie from the
//  app's Documents folder instead of the pattern, on a loop, upright and at
//  the movie's own size. For filming the app without a person in the room.
//

#if DEBUG
import AVFoundation
import CoreMedia
import CoreVideo
import Foundation

final class FakeCamera: @unchecked Sendable {
    nonisolated static let isEnabled = ProcessInfo.processInfo.arguments.contains("-fakeCamera")
    nonisolated static let shared = FakeCamera()

    /// iPhone 17 Pro Max front camera, 4:2:0 formats only (dump 2026-12-14).
    nonisolated static let formats: [CameraStore.FormatDescriptor] = {
        typealias D = CameraStore.FormatDescriptor
        let all = ["AVCaptureAspectRatio1x1", "AVCaptureAspectRatio16x9", "AVCaptureAspectRatio9x16",
                   "AVCaptureAspectRatio4x3", "AVCaptureAspectRatio3x4"]
        return [
            D(width: 640, height: 480, frameRateRanges: [(1, 60)]),
            D(width: 1024, height: 768, frameRateRanges: [(1, 60)]),
            D(width: 1280, height: 720, frameRateRanges: [(1, 30)]),
            D(width: 1280, height: 1280, frameRateRanges: [(1, 30)], supportsDynamicAspectRatios: true, dynamicAspectRatios: all),
            D(width: 1920, height: 1080, frameRateRanges: [(1, 120)]),
            D(width: 1080, height: 1920, frameRateRanges: [(1, 120)]),
            D(width: 1920, height: 1440, frameRateRanges: [(1, 30)]),
            D(width: 1920, height: 1920, frameRateRanges: [(1, 30)], supportsDynamicAspectRatios: true, dynamicAspectRatios: all),
            D(width: 3840, height: 2160, frameRateRanges: [(1, 60)]),
            D(width: 2160, height: 3840, frameRateRanges: [(1, 60)]),
            D(width: 3840, height: 3840, frameRateRanges: [(1, 30)], supportsDynamicAspectRatios: true, dynamicAspectRatios: all),
            D(width: 4032, height: 4032, frameRateRanges: [(1, 30)], supportsDynamicAspectRatios: true,
              dynamicAspectRatios: ["AVCaptureAspectRatio4x3", "AVCaptureAspectRatio3x4"])
        ]
    }()

    /// The hold angle from the interface orientation.
    @MainActor static func captureDelta() -> CGFloat {
        switch OrientationPolicy.currentPhysicalHold() {
        case .landscapeRight: return 90
        case .landscapeLeft: return -90
        default: return 0
        }
    }

    /// The capture the app would choose on iPhone 17 Pro Max for the stored
    /// shape, this rate and this hold.
    nonisolated static func choice(fps: Int, delta: CGFloat) -> (width: Int, height: Int, raw: String?)? {
        guard let base = CameraStore.pickOpenGateFormat(
            descriptors: formats, preferredFPS: Double(fps), userAspect: .openGate
        ) else { return nil }
        let shape = (RecordingAspect(rawValue: Prefs.recordingAspect) ?? .default).canonicalShape
        let pick = CameraStore.captureChoiceIndex(
            descriptors: formats, fps: Double(fps), shape: shape,
            captureDeltaDegrees: delta, openGatePick: base
        ) ?? base
        let size = CameraStore.frameSize(of: formats[pick.index], dynamicAspectRaw: pick.dynamicAspectRaw)
        return (size.0, size.1, pick.dynamicAspectRaw)
    }

    // MARK: Frames

    private let queue = DispatchQueue(label: "app.openprompter.fakecamera")
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?
    private var buffer: CVPixelBuffer?
    private var format: CMVideoFormatDescription?
    private var fps: Int32 = 30
    private var movie: FakeCameraMovie?
    /// The frame the tile shows. Called on the camera queue.
    var onFrame: ((CVPixelBuffer) -> Void)? {
        get { lock.withLock { _onFrame } }
        set { lock.withLock { _onFrame = newValue } }
    }
    private var _onFrame: ((CVPixelBuffer) -> Void)?
    private var _sink: ((CMSampleBuffer) -> Void)?

    /// Set by `RecordingSession` for the length of a take.
    var sink: ((CMSampleBuffer) -> Void)? {
        get { lock.withLock { _sink } }
        set { lock.withLock { _sink = newValue } }
    }

    /// Draw the pattern for a frame size and hold, and start emitting frames.
    func start(width: Int, height: Int, fps: Int, delta: CGFloat) {
        let pixels = Self.makePattern(width: width, height: height, delta: delta)
        var desc: CMVideoFormatDescription?
        if let pixels {
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixels, formatDescriptionOut: &desc)
        }
        lock.withLock {
            buffer = pixels
            format = desc
            self.fps = Int32(fps)
        }
        startTimer(fps: fps)
    }

    private func startTimer(fps: Int) {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: .milliseconds(1000 / max(fps, 1)))
        t.setEventHandler { [weak self] in self?.emit() }
        t.resume()
        timer = t
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    /// `-fakeCameraFile`, when it names a movie in Documents.
    nonisolated static let movieURL: URL? = {
        #if os(macOS)
        let args = ProcessInfo.processInfo.arguments
        guard isEnabled, let i = args.firstIndex(of: "-fakeCameraFile"), i + 1 < args.count else { return nil }
        let url = URL.documentsDirectory.appending(path: args[i + 1])
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
        #else
        return nil
        #endif
    }()

    /// Play the movie as the camera. Returns its frame size, nil if it cannot be read.
    func startMovie(_ url: URL, fps: Int) async -> CGSize? {
        guard let movie = await FakeCameraMovie(url: url) else { return nil }
        lock.withLock {
            self.movie = movie
            self.fps = Int32(fps)
        }
        startTimer(fps: fps)
        return movie.size
    }

    private func emit() {
        if let movie = lock.withLock({ movie }) {
            guard let next = movie.nextFrame() else { return }
            var desc: CMVideoFormatDescription?
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: next, formatDescriptionOut: &desc)
            lock.withLock { buffer = next; format = desc }
            onFrame?(next)
        }
        let (pixels, desc, rate, sink) = lock.withLock { (buffer, format, fps, _sink) }
        guard let pixels, let desc, let sink else { return }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: rate),
            presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: pixels, formatDescription: desc,
            sampleTiming: &timing, sampleBufferOut: &sample
        )
        if let sample { sink(sample) }
    }

    /// Quadrant colours of the upright world, as BGRA.
    nonisolated static let worldColors: [String: (b: UInt8, g: UInt8, r: UInt8)] = [
        "TL": (0, 0, 255), "TR": (0, 255, 0), "BL": (255, 0, 0), "BR": (0, 255, 255)
    ]

    /// Which world quadrant a point of the SENSOR frame shows. The display
    /// is the sensor frame turned clockwise by 90° + hold (the measured
    /// sensor mounting), so each sensor quadrant lands on one display
    /// quadrant. Normalized coordinates, y down.
    nonisolated static func worldQuadrant(sensorU u: Double, v: Double, delta: CGFloat) -> String {
        let turns = ((Int((90 + delta) / 90) % 4) + 4) % 4
        let (du, dv): (Double, Double)
        switch turns {
        case 1: (du, dv) = (1 - v, u)      // 90° clockwise
        case 2: (du, dv) = (1 - u, 1 - v)  // 180°
        case 3: (du, dv) = (v, 1 - u)      // 270° clockwise
        default: (du, dv) = (u, v)
        }
        return (dv < 0.5 ? "T" : "B") + (du < 0.5 ? "L" : "R")
    }

    private static func makePattern(width: Int, height: Int, delta: CGFloat) -> CVPixelBuffer? {
        var out: CVPixelBuffer?
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attrs, &out) == kCVReturnSuccess,
              let pixels = out else { return nil }
        CVPixelBufferLockBaseAddress(pixels, [])
        defer { CVPixelBufferUnlockBaseAddress(pixels, []) }
        guard let base = CVPixelBufferGetBaseAddress(pixels) else { return nil }
        let rowBytes = CVPixelBufferGetBytesPerRow(pixels)
        // One row per sensor half: the colour only changes at the centre.
        for half in 0..<2 {
            let v = half == 0 ? 0.25 : 0.75
            let left = worldColors[worldQuadrant(sensorU: 0.25, v: v, delta: delta)]!
            let right = worldColors[worldQuadrant(sensorU: 0.75, v: v, delta: delta)]!
            var row = [UInt8](repeating: 0, count: rowBytes)
            for x in 0..<width {
                let c = x < width / 2 ? left : right
                row[x * 4] = c.b; row[x * 4 + 1] = c.g; row[x * 4 + 2] = c.r; row[x * 4 + 3] = 255
            }
            let rows = half == 0 ? 0..<(height / 2) : (height / 2)..<height
            row.withUnsafeBytes { src in
                for y in rows {
                    (base + y * rowBytes).copyMemory(from: src.baseAddress!, byteCount: rowBytes)
                }
            }
        }
        return pixels
    }
}

/// Frames of a movie, one per call, from the start again at the end.
/// Used from the camera queue only.
private final class FakeCameraMovie: @unchecked Sendable {
    let size: CGSize
    private let asset: AVURLAsset
    private let track: AVAssetTrack
    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?

    init?(url: URL) async {
        asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let size = try? await track.load(.naturalSize) else { return nil }
        self.track = track
        self.size = size
    }

    func nextFrame() -> CVPixelBuffer? {
        for _ in 0..<2 {
            if let sample = output?.copyNextSampleBuffer(), let pixels = CMSampleBufferGetImageBuffer(sample) {
                return pixels
            }
            rewind()
        }
        return nil
    }

    private func rewind() {
        output = nil
        guard let reader = try? AVAssetReader(asset: asset) else { return }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return }
        reader.add(output)
        guard reader.startReading() else { return }
        self.reader = reader
        self.output = output
    }
}
#endif
