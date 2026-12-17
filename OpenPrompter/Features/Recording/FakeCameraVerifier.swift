//
//  FakeCameraVerifier.swift
//  OpenPrompter
//
//  DEBUG-only. After a `-fakeCamera` soak take, open the saved file and
//  check it against expectations that do NOT come from the app's own
//  orientation code:
//
//    - shape: the picked shape's ratio (open gate: the camera frame as the
//      sensor mounting turns it for this hold);
//    - orientation: the upright first frame shows the fake camera's world
//      quadrants in place (red top-left, green top-right, blue bottom-left,
//      yellow bottom-right; left and right swap when "mirror recorded
//      video" is on);
//    - preview: the tile's shape (from `CameraStore.deliveredPreviewAspect`)
//      equals the file's shape.
//
//  Writes `Documents/FakeCameraVerify.json` and publishes a one-line
//  summary that UI tests read from the `fake.verify` accessibility element.
//

#if DEBUG
import AVFoundation
import CoreGraphics
import Foundation
import Observation

@MainActor
@Observable
final class FakeCameraVerifier {
    static let shared = FakeCameraVerifier()

    /// "PASS file=3840x2160 tile=1.778 …" or "FAIL <reasons> …"; empty
    /// until a take has been checked.
    private(set) var summary = ""

    /// The preview as laid out on screen (global points), from `PipTile`.
    var tileFrame: CGRect = .zero

    struct Expectation {
        let shape: RecordingAspect
        let delta: CGFloat
        let captureWidth: Int
        let captureHeight: Int
        let mirrored: Bool
        let previewAspect: CGFloat?
    }

    func verify(fileAt url: URL, expect: Expectation) async {
        var failures: [String] = []
        var report: [String: Any] = [
            "shape": expect.shape.rawValue, "delta": Double(expect.delta),
            "capture": "\(expect.captureWidth)x\(expect.captureHeight)",
            "mirrored": expect.mirrored
        ]
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let natural = try? await track.load(.naturalSize),
              let transform = try? await track.load(.preferredTransform) else {
            publish(["FAIL no video track"], report: report)
            return
        }
        let shown = natural.applying(transform)
        let fileW = Int(abs(shown.width).rounded()), fileH = Int(abs(shown.height).rounded())
        report["file"] = "\(fileW)x\(fileH)"
        let fileAspect = Double(fileW) / Double(max(fileH, 1))

        let expected = Self.expectedAspect(expect)
        report["expectedAspect"] = expected
        if abs(fileAspect - expected) > 0.02 { failures.append("aspect \(r(fileAspect)) != \(r(expected))") }

        if let p = expect.previewAspect {
            report["previewAspect"] = Double(p)
            if abs(Double(p) - fileAspect) > 0.02 { failures.append("preview \(r(Double(p))) != file \(r(fileAspect))") }
        } else {
            failures.append("no preview aspect")
        }

        // Orientation from pixels.
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .positiveInfinity
        generator.requestedTimeToleranceAfter = .positiveInfinity
        if let image = try? await generator.image(at: CMTime(value: 1, timescale: 2)).image {
            let seen = quadrants(of: image)
            report["quadrants"] = seen
            var want = ["TL": "red", "TR": "green", "BL": "blue", "BR": "yellow"]
            if expect.mirrored {
                want = ["TL": "green", "TR": "red", "BL": "yellow", "BR": "blue"]
            }
            if seen != want { failures.append("orientation \(seen)") }
        } else {
            failures.append("no frame")
        }

        publish(failures, report: report)
    }

    private func publish(_ failures: [String], report: [String: Any]) {
        var report = report
        report["failures"] = failures
        report["pass"] = failures.isEmpty
        let detail = ["file", "expectedAspect", "previewAspect"].compactMap { k in report[k].map { "\(k)=\($0)" } }
        summary = (failures.isEmpty ? "PASS " : "FAIL \(failures.joined(separator: "; ")) ") + detail.joined(separator: " ")
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FakeCameraVerify.json")
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private func r(_ x: Double) -> String { String(format: "%.3f", x) }

    /// The file shape a take must have, independent of RecordingFramePlan:
    /// the picked shape's ratio, or for open gate the camera frame as the
    /// sensor mounting turns it for this hold.
    nonisolated static func expectedAspect(_ expect: Expectation) -> Double {
        if let a = expect.shape.deliveredAspect {
            return Double(a.width) / Double(a.height)
        }
        let quarter = (((Int((90 + expect.delta) / 90) % 2) + 2) % 2) == 1
        return quarter
            ? Double(expect.captureHeight) / Double(max(expect.captureWidth, 1))
            : Double(expect.captureWidth) / Double(max(expect.captureHeight, 1))
    }

    /// Colour name at the centre of each quadrant of an upright image.
    private func quadrants(of image: CGImage) -> [String: String] {
        let w = 8, h = 8
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(
            data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return [:] }
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        // Row 0 of the buffer is the TOP of the image.
        func name(_ x: Int, _ y: Int) -> String {
            let i = (y * w + x) * 4
            let (rr, gg, bb) = (Int(px[i]), Int(px[i + 1]), Int(px[i + 2]))
            switch (rr > 128, gg > 128, bb > 128) {
            case (true, false, false): return "red"
            case (false, true, false): return "green"
            case (false, false, true): return "blue"
            case (true, true, false): return "yellow"
            default: return "?(\(rr),\(gg),\(bb))"
            }
        }
        return ["TL": name(2, 2), "TR": name(5, 2), "BL": name(2, 5), "BR": name(5, 5)]
    }
}
#endif
