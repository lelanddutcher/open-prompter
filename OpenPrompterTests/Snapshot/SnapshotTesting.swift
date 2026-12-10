//
//  SnapshotTesting.swift
//  OpenPrompterTests
//
//  A tiny snapshot-test helper with no third-party dependency.
//
//  `assertSnapshot` renders a SwiftUI view with `ImageRenderer` at a fixed
//  width, scale, and color scheme, then compares it with a reference PNG in
//  `__Snapshots__/<TestClass>/<name>.png` next to this file.
//
//  The comparison is tolerant on purpose. Font rasterization and
//  antialiasing drift a little between Xcode and simulator versions, so a
//  pixel only counts as different when a channel moves more than
//  `pixelTolerance`, and the test only fails when more than
//  `maxDifferingFraction` of the pixels differ, or when the size changes.
//
//  Recording: when the reference is missing, or the environment variable
//  `SNAPSHOT_RECORD=1` is set, the helper writes the reference into the
//  source tree (located through `#filePath`) and fails with a "recorded"
//  message. Run the tests again to prove the new reference passes.
//  In Xcode, set the variable in the scheme's Test action. From the command
//  line, export `TEST_RUNNER_SNAPSHOT_RECORD=1`; xcodebuild strips the
//  `TEST_RUNNER_` prefix and passes the rest to the test process.
//

import SwiftUI
import XCTest
import UIKit

struct SnapshotConfig {
    /// Rendered width in points. Height comes from the view's ideal height.
    var width: CGFloat = 390
    /// Fixed scale, independent of the simulator's screen scale.
    var scale: CGFloat = 2
    var colorScheme: ColorScheme = .dark
    /// A channel difference (0...255) above this marks a pixel as different.
    var pixelTolerance: UInt8 = 24
    /// The fraction of pixels allowed to differ before the test fails.
    var maxDifferingFraction: Double = 0.01
}

@MainActor
func assertSnapshot<V: View>(
    of view: V,
    named name: String,
    config: SnapshotConfig = SnapshotConfig(),
    filePath: StaticString = #filePath,
    testName: String = #function,
    line: UInt = #line
) {
    let file = filePath
    guard let actual = SnapshotRenderer.render(view, config: config) else {
        XCTFail("ImageRenderer produced no image for \(name)", file: file, line: line)
        return
    }

    let referenceURL = SnapshotRenderer.referenceURL(filePath: "\(filePath)", name: name)
    let record = ProcessInfo.processInfo.environment["SNAPSHOT_RECORD"] == "1"
    let fm = FileManager.default

    if record || !fm.fileExists(atPath: referenceURL.path) {
        do {
            try fm.createDirectory(at: referenceURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard let png = actual.pngData() else {
                XCTFail("Could not encode PNG for \(name)", file: file, line: line)
                return
            }
            try png.write(to: referenceURL)
            XCTFail("Recorded snapshot \(name) at \(referenceURL.path). Run the tests again to verify it.",
                    file: file, line: line)
        } catch {
            XCTFail("Could not write snapshot \(name): \(error)", file: file, line: line)
        }
        return
    }

    guard let reference = UIImage(contentsOfFile: referenceURL.path) else {
        XCTFail("Could not read reference \(referenceURL.path)", file: file, line: line)
        return
    }

    let result = SnapshotComparator.compare(actual, reference, pixelTolerance: config.pixelTolerance)
    let failed: String?
    switch result {
    case .sizeMismatch(let a, let r):
        failed = "size \(Int(a.width))x\(Int(a.height)) px differs from reference \(Int(r.width))x\(Int(r.height)) px"
    case .unreadable:
        failed = "image data could not be read"
    case .compared(let fraction):
        failed = fraction > config.maxDifferingFraction
            ? String(format: "%.2f%% of pixels differ (limit %.2f%%)", fraction * 100, config.maxDifferingFraction * 100)
            : nil
    }

    guard let failed else { return }
    let actualAttachment = XCTAttachment(image: actual)
    actualAttachment.name = "\(name) actual"
    actualAttachment.lifetime = .keepAlways
    let referenceAttachment = XCTAttachment(image: reference)
    referenceAttachment.name = "\(name) reference"
    referenceAttachment.lifetime = .keepAlways
    XCTContext.runActivity(named: "Snapshot mismatch: \(name)") { activity in
        activity.add(actualAttachment)
        activity.add(referenceAttachment)
    }
    XCTFail("Snapshot \(name) does not match: \(failed). Set SNAPSHOT_RECORD=1 to re-record if the change is intended.",
            file: file, line: line)
}

enum SnapshotRenderer {
    /// `<dir of the calling test file>/__Snapshots__/<test file name>/<name>.png`
    static func referenceURL(filePath: String, name: String) -> URL {
        let testFile = URL(fileURLWithPath: filePath)
        let suite = testFile.deletingPathExtension().lastPathComponent
        return testFile.deletingLastPathComponent()
            .appendingPathComponent("__Snapshots__")
            .appendingPathComponent(suite)
            .appendingPathComponent("\(name).png")
    }

    @MainActor
    static func render<V: View>(_ view: V, config: SnapshotConfig) -> UIImage? {
        let content = view
            .frame(width: config.width)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.colorScheme, config.colorScheme)
            .environment(\.layoutDirection, .leftToRight)
            .environment(\.dynamicTypeSize, .large)
        let renderer = ImageRenderer(content: content)
        renderer.scale = config.scale
        renderer.isOpaque = true
        return renderer.uiImage
    }
}

enum SnapshotComparator {
    enum Result {
        case compared(differingFraction: Double)
        case sizeMismatch(actual: CGSize, reference: CGSize)
        case unreadable
    }

    static func compare(_ a: UIImage, _ b: UIImage, pixelTolerance: UInt8) -> Result {
        guard let ca = a.cgImage, let cb = b.cgImage else { return .unreadable }
        let sa = CGSize(width: ca.width, height: ca.height)
        let sb = CGSize(width: cb.width, height: cb.height)
        guard sa == sb else { return .sizeMismatch(actual: sa, reference: sb) }
        guard let pa = rgba(ca), let pb = rgba(cb) else { return .unreadable }

        let pixelCount = ca.width * ca.height
        guard pixelCount > 0 else { return .compared(differingFraction: 0) }
        var differing = 0
        for i in 0..<pixelCount {
            let o = i * 4
            for c in 0..<4 {
                let d = pa[o + c] > pb[o + c] ? pa[o + c] - pb[o + c] : pb[o + c] - pa[o + c]
                if d > pixelTolerance {
                    differing += 1
                    break
                }
            }
        }
        return .compared(differingFraction: Double(differing) / Double(pixelCount))
    }

    /// Redraw into a known sRGB RGBA8 buffer so the encoded PNG and the
    /// freshly rendered image compare byte-for-byte in the same layout.
    private static func rgba(_ image: CGImage) -> [UInt8]? {
        let w = image.width, h = image.height
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let ok = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(
                data: raw.baseAddress, width: w, height: h,
                bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? buffer : nil
    }
}
