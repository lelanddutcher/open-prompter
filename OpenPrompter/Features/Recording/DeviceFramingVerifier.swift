//
//  DeviceFramingVerifier.swift
//  OpenPrompter
//
//  DEBUG-only. The real-camera twin of `FakeCameraVerifier`. Launch with
//
//      -autoDemo -soakRecordSeconds 3 -verifyFraming
//
//  and sit in front of the front camera. The soak driver records a take;
//  this checks it with a face as the known scene:
//
//    - file shape: the picked shape's ratio (independent of the plan);
//    - file upright: in a decoded frame of the saved file, the eyes sit
//      above the mouth (Vision landmarks);
//    - preview upright: a live camera buffer's eye and mouth points, mapped
//      through the REAL preview layer (`layerPointConverted`, which applies
//      the connection's rotation, mirroring and gravity crop) into window
//      coordinates, have the eyes above the mouth on screen;
//    - preview crop: the face sits at the same place in the tile as in the
//      file (x flipped when only one of them is mirrored);
//    - tile shape: the laid-out preview view has the file's shape.
//
//  Writes `Documents/FramingVerify.json`. No Photos save for these takes.
//

#if DEBUG && os(iOS)
import AVFoundation
import UIKit
import Vision
import os

@MainActor
final class DeviceFramingVerifier {
    static let shared = DeviceFramingVerifier()
    private static let log = Logger(subsystem: "app.openprompter", category: "framing")

    nonisolated static var isEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("-verifyFraming")
    }

    /// The preview view on screen, registered by `PreviewView`.
    weak var previewView: PreviewView?

    // MARK: Live-buffer probe (armed on main, filled on the recording queue)

    private nonisolated static let probeLock = OSAllocatedUnfairLock<(@Sendable (CMSampleBuffer, AVCaptureOutput) -> Void)?>(initialState: nil)

    /// Called by the writer for every video buffer. Hands one buffer to the
    /// armed probe, then disarms.
    nonisolated static func offer(_ sample: CMSampleBuffer, from output: AVCaptureOutput) {
        guard let take = probeLock.withLock({ handler -> (@Sendable (CMSampleBuffer, AVCaptureOutput) -> Void)? in
            defer { handler = nil }
            return handler
        }) else { return }
        take(sample, output)
    }

    private var preview: [String: Any] = ["status": "not run"]
    private var previewFailures: [String] = []

    /// Arm the probe `delay` seconds after REC: the next video buffer is
    /// analysed and its face mapped through the preview layer.
    func armPreviewProbe(after delay: Double) {
        preview = ["status": "armed"]
        previewFailures = []
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            Self.probeLock.withLock { handler in
                handler = { sample, output in
                    guard let pixels = CMSampleBufferGetImageBuffer(sample) else { return }
                    let w = CVPixelBufferGetWidth(pixels), h = CVPixelBufferGetHeight(pixels)
                    // Vision on the raw buffer, synchronously on the recording
                    // queue: one frame, then the probe is disarmed.
                    let face = Self.landmarks(in: pixels)
                    nonisolated(unsafe) let out = output
                    Task { @MainActor in
                        DeviceFramingVerifier.shared.mapThroughPreview(face: face, bufferSize: CGSize(width: w, height: h), output: out)
                    }
                }
            }
        }
    }

    /// Eye-midpoint and mouth-centre in Vision's normalized image space
    /// (origin bottom-left), for the largest face.
    nonisolated private static func landmarks(in pixels: CVPixelBuffer) -> (eyes: CGPoint, mouth: CGPoint)? {
        let request = VNDetectFaceLandmarksRequest()
        try? VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up).perform([request])
        return points(from: request.results ?? [])
    }

    nonisolated private static func landmarks(in image: CGImage) -> (eyes: CGPoint, mouth: CGPoint)? {
        let request = VNDetectFaceLandmarksRequest()
        try? VNImageRequestHandler(cgImage: image, orientation: .up).perform([request])
        return points(from: request.results ?? [])
    }

    nonisolated private static func points(from faces: [VNFaceObservation]) -> (eyes: CGPoint, mouth: CGPoint)? {
        guard let face = faces.max(by: { $0.boundingBox.width < $1.boundingBox.width }),
              let lm = face.landmarks,
              let le = lm.leftEye, let re = lm.rightEye,
              let mouth = lm.outerLips ?? lm.innerLips else { return nil }
        func centre(_ r: VNFaceLandmarkRegion2D) -> CGPoint {
            let p = r.normalizedPoints
            let n = CGFloat(max(p.count, 1))
            let local = CGPoint(x: p.reduce(0) { $0 + $1.x } / n, y: p.reduce(0) { $0 + $1.y } / n)
            let b = face.boundingBox
            return CGPoint(x: b.minX + local.x * b.width, y: b.minY + local.y * b.height)
        }
        let l = centre(le), r = centre(re)
        return (CGPoint(x: (l.x + r.x) / 2, y: (l.y + r.y) / 2), centre(mouth))
    }

    /// Map buffer points through the capture output and the preview layer
    /// into window coordinates (y down), then judge them.
    private func mapThroughPreview(face: (eyes: CGPoint, mouth: CGPoint)?, bufferSize: CGSize, output: AVCaptureOutput) {
        preview = ["status": "measured", "buffer": "\(Int(bufferSize.width))x\(Int(bufferSize.height))"]
        guard let view = previewView, let window = view.window else {
            preview["status"] = "no preview view"; previewFailures = ["preview: no view"]; return
        }
        let frame = view.convert(view.bounds, to: window)
        preview["tile"] = [Double(frame.minX), Double(frame.minY), Double(frame.width), Double(frame.height)]
        preview["window"] = [Double(window.bounds.width), Double(window.bounds.height)]
        let layer = view.previewLayer
        preview["mirrored"] = layer.connection?.isVideoMirrored ?? false
        preview["rotation"] = Double(layer.connection?.videoRotationAngle ?? -1)
        guard let face else { preview["status"] = "no face in live buffer"; previewFailures = ["preview: no face"]; return }
        func toWindow(_ v: CGPoint) -> CGPoint {
            // Vision normalized (origin bottom-left) -> output pixel rect.
            let px = CGRect(x: v.x * bufferSize.width - 0.5, y: (1 - v.y) * bufferSize.height - 0.5, width: 1, height: 1)
            let meta = output.metadataOutputRectConverted(fromOutputRect: px)
            let p = layer.layerPointConverted(fromCaptureDevicePoint: CGPoint(x: meta.midX, y: meta.midY))
            return layer.convert(p, to: window.layer)
        }
        func meta(_ v: CGPoint) -> [Double] {
            let px = CGRect(x: v.x * bufferSize.width - 0.5, y: (1 - v.y) * bufferSize.height - 0.5, width: 1, height: 1)
            let m = output.metadataOutputRectConverted(fromOutputRect: px)
            return [Double(m.midX), Double(m.midY)]
        }
        preview["visionEyes"] = [Double(face.eyes.x), Double(face.eyes.y)]
        preview["visionMouth"] = [Double(face.mouth.x), Double(face.mouth.y)]
        preview["metaEyes"] = meta(face.eyes)
        preview["metaMouth"] = meta(face.mouth)
        let eyes = toWindow(face.eyes), mouth = toWindow(face.mouth)
        preview["winEyes"] = [Double(eyes.x), Double(eyes.y)]
        preview["winMouth"] = [Double(mouth.x), Double(mouth.y)]
        let up = Self.upAngle(from: mouth, to: eyes, yDown: true)
        let centre = CGPoint(x: ((eyes.x + mouth.x) / 2 - frame.minX) / max(frame.width, 1),
                             y: ((eyes.y + mouth.y) / 2 - frame.minY) / max(frame.height, 1))
        preview["upDegrees"] = up
        preview["faceInTile"] = [Double(centre.x), Double(centre.y)]
        if abs(up) > 35 { previewFailures.append("preview not upright (face up at \(Int(up))°)") }
    }

    /// Angle of the mouth→eyes vector from straight up, in degrees
    /// (0 = upright, ±90 = sideways, 180 = upside down).
    nonisolated private static func upAngle(from mouth: CGPoint, to eyes: CGPoint, yDown: Bool) -> Double {
        let dx = Double(eyes.x - mouth.x)
        let dy = Double(yDown ? mouth.y - eyes.y : eyes.y - mouth.y)
        return atan2(dx, dy) * 180 / .pi
    }

    // MARK: File check

    func verify(fileAt url: URL, expect: FakeCameraVerifier.Expectation, delta: Double) async {
        var failures = previewFailures
        var report: [String: Any] = [
            "shape": expect.shape.rawValue, "fps": Prefs.recordingFramerate,
            "captureDelta": delta, "capture": "\(expect.captureWidth)x\(expect.captureHeight)",
            "preview": preview, "interface": Self.interfaceName()
        ]
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let natural = try? await track.load(.naturalSize),
              let transform = try? await track.load(.preferredTransform) else {
            write(failures + ["no video track"], report)
            return
        }
        let shown = natural.applying(transform)
        let fileW = Int(abs(shown.width).rounded()), fileH = Int(abs(shown.height).rounded())
        let fileAspect = Double(fileW) / Double(max(fileH, 1))
        report["file"] = "\(fileW)x\(fileH)"
        let expected = FakeCameraVerifier.expectedAspect(expect)
        report["expectedAspect"] = expected
        if abs(fileAspect - expected) > 0.02 { failures.append("file aspect \(fileAspect) != \(expected)") }

        if let tile = preview["tile"] as? [Double], tile[2] > 0, tile[3] > 0 {
            let tileAspect = tile[2] / tile[3]
            report["tileAspect"] = tileAspect
            if abs(tileAspect - fileAspect) > fileAspect * 0.03 { failures.append("tile aspect \(tileAspect) != file \(fileAspect)") }
        }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .positiveInfinity
        generator.requestedTimeToleranceAfter = .positiveInfinity
        if let image = try? await generator.image(at: CMTime(value: 1, timescale: 1)).image,
           let face = Self.landmarks(in: image) {
            let up = Self.upAngle(from: face.mouth, to: face.eyes, yDown: false)
            let centre = CGPoint(x: (face.eyes.x + face.mouth.x) / 2, y: 1 - (face.eyes.y + face.mouth.y) / 2)
            report["fileUpDegrees"] = up
            report["faceInFile"] = [Double(centre.x), Double(centre.y)]
            if abs(up) > 35 { failures.append("file not upright (face up at \(Int(up))°)") }
            if let inTile = preview["faceInTile"] as? [Double] {
                let flip = (preview["mirrored"] as? Bool ?? false) != expect.mirrored
                let tx = flip ? 1 - inTile[0] : inTile[0]
                let off = max(abs(tx - Double(centre.x)), abs(inTile[1] - Double(centre.y)))
                report["cropOffset"] = off
                if off > 0.15 { failures.append("preview crop differs from file (face offset \(String(format: "%.2f", off)))") }
            }
        } else {
            failures.append("no face in file frame")
        }
        write(failures, report)
    }

    private func write(_ failures: [String], _ report: [String: Any]) {
        var report = report
        report["failures"] = failures
        report["pass"] = failures.isEmpty
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-framingNonce"), i + 1 < args.count { report["nonce"] = args[i + 1] }
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FramingVerify.json")
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url, options: .atomic)
        }
        Self.log.notice("FRAMING \(failures.isEmpty ? "PASS" : "FAIL \(failures)", privacy: .public)")
    }

    private static func interfaceName() -> String {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        switch scene?.effectiveGeometry.interfaceOrientation {
        case .portrait: return "portrait"
        case .landscapeLeft: return "landscapeLeft"
        case .landscapeRight: return "landscapeRight"
        case .portraitUpsideDown: return "portraitUpsideDown"
        default: return "unknown"
        }
    }
}
#endif
