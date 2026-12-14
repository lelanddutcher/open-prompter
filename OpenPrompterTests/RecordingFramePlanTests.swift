//
//  RecordingFramePlanTests.swift
//  OpenPrompterTests
//
//  The shape is the delivered file (3.5.1): every shape × hold × camera
//  frame lands on the picked shape, cut the right way from the sensor.
//

import CoreGraphics
import XCTest
@testable import OpenPrompter

final class RecordingFramePlanTests: XCTestCase {

    private func plan(
        _ shape: RecordingAspect, delta: CGFloat, buffer: (Int, Int),
        resolution: RecordingResolution = .full, mirrored: Bool = false
    ) -> RecordingFramePlan {
        RecordingFramePlan.make(
            shape: shape, captureDeltaDegrees: delta,
            bufferWidth: buffer.0, bufferHeight: buffer.1,
            mirrored: mirrored, resolution: resolution
        )
    }

    private func playback(_ p: RecordingFramePlan) -> String { "\(p.playbackWidth)x\(p.playbackHeight)" }

    // iPhone 17 square sensor at 30 fps: 3840×3840.
    private let square = (3840, 3840)
    // iPhone 17 Pro Max at 60 fps: native 3840×2160, sensor-natural pixels.
    private let wide60 = (3840, 2160)
    // Older 4:3 front sensor.
    private let fourByThree = (4032, 3024)

    func testWideIsWideUprightAndSidewaysOnTheSquareSensor() {
        XCTAssertEqual(playback(plan(.wide, delta: 0, buffer: square)), "3840x2160")
        XCTAssertEqual(playback(plan(.wide, delta: 90, buffer: square)), "3840x2160")
        XCTAssertEqual(playback(plan(.wide, delta: -90, buffer: square)), "3840x2160")
    }

    func testVerticalIsTallUprightAndSideways() {
        XCTAssertEqual(playback(plan(.vertical, delta: 0, buffer: square)), "2160x3840")
        XCTAssertEqual(playback(plan(.vertical, delta: 90, buffer: square)), "2160x3840")
    }

    func testClassicAndSquareKeepTheirShape() {
        XCTAssertEqual(playback(plan(.classic, delta: 0, buffer: square)), "3840x2880")
        XCTAssertEqual(playback(plan(.classic, delta: 90, buffer: square)), "3840x2880")
        XCTAssertEqual(playback(plan(.square, delta: 0, buffer: square)), "3840x3840")
        XCTAssertFalse(plan(.square, delta: 0, buffer: square).needsScaling)
    }

    func testOpenGateFollowsTheHoldAndNeverCrops() {
        let upright = plan(.openGate, delta: 0, buffer: wide60)
        XCTAssertEqual(playback(upright), "2160x3840")
        XCTAssertFalse(upright.crops)
        XCTAssertFalse(upright.needsScaling)
        XCTAssertEqual(playback(plan(.openGate, delta: 90, buffer: wide60)), "3840x2160")
        XCTAssertEqual(playback(plan(.openGate, delta: 0, buffer: square)), "3840x3840")
    }

    /// 60 fps on iPhone 17 Pro Max: the camera frame is a 16:9 strip. Upright
    /// it stands tall, so a wide file is a narrower crop; sideways it is the
    /// whole strip.
    func testWideAt60FpsUsesTheWholeFrameSidewaysAndCropsUpright() {
        let sideways = plan(.wide, delta: 90, buffer: wide60)
        XCTAssertEqual(playback(sideways), "3840x2160")
        XCTAssertFalse(sideways.crops)
        XCTAssertEqual(playback(plan(.wide, delta: 0, buffer: wide60)), "2160x1214")
        XCTAssertEqual(playback(plan(.vertical, delta: 0, buffer: wide60)), "2160x3840")
    }

    func testOlderFourByThreeSensor() {
        XCTAssertEqual(playback(plan(.wide, delta: 0, buffer: fourByThree)), "3024x1700")
        XCTAssertEqual(playback(plan(.wide, delta: 90, buffer: fourByThree)), "4032x2268")
        XCTAssertEqual(playback(plan(.vertical, delta: 0, buffer: fourByThree)), "2268x4032")
    }

    func testResolutionCapAppliesAfterTheCrop() {
        XCTAssertEqual(playback(plan(.wide, delta: 0, buffer: square, resolution: .hd1080)), "1920x1080")
        XCTAssertEqual(playback(plan(.vertical, delta: 0, buffer: square, resolution: .uhd4K)), "2160x3840")
        XCTAssertEqual(playback(plan(.openGate, delta: 0, buffer: square, resolution: .uhd4K)), "2160x2160")
    }

    /// The encoder size is in BUFFER space: a quarter-turn take swaps it.
    func testEncodedSizeIsInBufferSpace() {
        let p = plan(.wide, delta: 0, buffer: square)
        XCTAssertTrue(p.quarterTurn)
        XCTAssertEqual(p.encodedWidth, 2160)
        XCTAssertEqual(p.encodedHeight, 3840)
        XCTAssertTrue(p.needsScaling)
        XCTAssertTrue(p.crops)
    }

    func testMirrorDoesNotChangeTheShape() {
        XCTAssertEqual(playback(plan(.wide, delta: 0, buffer: square, mirrored: true)), "3840x2160")
        XCTAssertEqual(playback(plan(.vertical, delta: 90, buffer: square, mirrored: true)), "2160x3840")
    }

    /// Every encoded side is even (HEVC 4:2:0).
    func testEverySideIsEven() {
        for shape in RecordingAspect.surfacedCases {
            for delta: CGFloat in [0, 90, -90, 180] {
                for buffer in [square, wide60, fourByThree, (1920, 1080), (1440, 1920)] {
                    for res in RecordingResolution.allCases {
                        let p = plan(shape, delta: delta, buffer: buffer, resolution: res)
                        XCTAssertEqual(p.encodedWidth % 2, 0, "\(shape) \(delta) \(buffer) \(res)")
                        XCTAssertEqual(p.encodedHeight % 2, 0, "\(shape) \(delta) \(buffer) \(res)")
                        if let a = shape.deliveredAspect {
                            let ratio = Double(p.playbackWidth) / Double(p.playbackHeight)
                            XCTAssertEqual(ratio, Double(a.width) / Double(a.height), accuracy: 0.01,
                                           "\(shape) \(delta) \(buffer) \(res)")
                        }
                    }
                }
            }
        }
    }
}

/// Capture choice comes from the camera's format list and the frame plan,
/// not from a device table.
final class CaptureChoiceTests: XCTestCase {
    private typealias D = CameraStore.FormatDescriptor
    private let dyn = ["AVCaptureAspectRatio1x1", "AVCaptureAspectRatio16x9", "AVCaptureAspectRatio9x16",
                       "AVCaptureAspectRatio4x3", "AVCaptureAspectRatio3x4"]

    /// iPhone 17 Pro Max's 4:2:0 front formats (dump, 2026-12-14), trimmed.
    private var iPhone17: [D] {
        [
            D(width: 1920, height: 1080, frameRateRanges: [(1, 120)]),
            D(width: 1080, height: 1920, frameRateRanges: [(1, 120)]),
            D(width: 1920, height: 1920, frameRateRanges: [(1, 30)], supportsDynamicAspectRatios: true, dynamicAspectRatios: dyn),
            D(width: 3840, height: 2160, frameRateRanges: [(1, 60)]),
            D(width: 2160, height: 3840, frameRateRanges: [(1, 60)]),
            D(width: 3840, height: 3840, frameRateRanges: [(1, 30)], supportsDynamicAspectRatios: true, dynamicAspectRatios: dyn),
            D(width: 4032, height: 4032, frameRateRanges: [(1, 30)], supportsDynamicAspectRatios: true,
              dynamicAspectRatios: ["AVCaptureAspectRatio4x3", "AVCaptureAspectRatio3x4"])
        ]
    }

    /// An older 4:3 front sensor.
    private let older: [D] = [
        D(width: 4032, height: 3024, frameRateRanges: [(1, 60)]),
        D(width: 3840, height: 2160, frameRateRanges: [(1, 60)]),
        D(width: 1920, height: 1080, frameRateRanges: [(1, 60)])
    ]

    private func choose(_ formats: [D], _ shape: RecordingAspect, fps: Double, sideways: Bool) -> String {
        guard let base = CameraStore.pickOpenGateFormat(descriptors: formats, preferredFPS: fps, userAspect: .openGate) else {
            return "none"
        }
        guard let c = CameraStore.captureChoiceIndex(
            descriptors: formats, fps: fps, shape: shape,
            captureDeltaDegrees: sideways ? 90 : 0, openGatePick: base
        ) else { return "open gate" }
        let d = formats[c.index]
        let tag = c.dynamicAspectRaw?.replacingOccurrences(of: "AVCaptureAspectRatio", with: "") ?? "native"
        return "\(d.width)x\(d.height) \(tag)"
    }

    func testSixtyFpsTakesTheStripThatMatchesTheHold() {
        XCTAssertEqual(choose(iPhone17, .wide, fps: 60, sideways: false), "2160x3840 native")
        XCTAssertEqual(choose(iPhone17, .wide, fps: 60, sideways: true), "3840x2160 native")
        XCTAssertEqual(choose(iPhone17, .vertical, fps: 60, sideways: false), "3840x2160 native")
        XCTAssertEqual(choose(iPhone17, .vertical, fps: 60, sideways: true), "2160x3840 native")
    }

    func testThirtyFpsKeepsTheSquareSensorForEveryHold() {
        for shape in [RecordingAspect.wide, .vertical, .classic, .square] {
            for sideways in [false, true] {
                XCTAssertEqual(choose(iPhone17, shape, fps: 30, sideways: sideways), "3840x3840 1x1", "\(shape) \(sideways)")
            }
        }
    }

    func testOpenGateIsNotRechosen() {
        XCTAssertEqual(choose(iPhone17, .openGate, fps: 30, sideways: false), "open gate")
    }

    func testOlderSensorKeepsItsFullReadout() {
        XCTAssertEqual(choose(older, .wide, fps: 30, sideways: false), "4032x3024 native")
        XCTAssertEqual(choose(older, .wide, fps: 30, sideways: true), "4032x3024 native")
        XCTAssertEqual(choose(older, .vertical, fps: 60, sideways: false), "4032x3024 native")
    }

    /// Each strip, turned by the hold, plays the picked shape at full size.
    func testEachStripPlaysFullSize() {
        func play(_ shape: RecordingAspect, _ delta: CGFloat, _ w: Int, _ h: Int) -> String {
            let p = RecordingFramePlan.make(shape: shape, captureDeltaDegrees: delta, bufferWidth: w, bufferHeight: h,
                                            mirrored: false, resolution: .full)
            return "\(p.playbackWidth)x\(p.playbackHeight)"
        }
        XCTAssertEqual(play(.wide, 0, 2160, 3840), "3840x2160")
        XCTAssertEqual(play(.wide, 90, 3840, 2160), "3840x2160")
        XCTAssertEqual(play(.vertical, 0, 3840, 2160), "2160x3840")
        XCTAssertEqual(play(.vertical, 90, 2160, 3840), "2160x3840")
        let reshaped = RecordingFramePlan.make(shape: .openGate, captureDeltaDegrees: 0, bufferWidth: 2160, bufferHeight: 3840,
                                               mirrored: false, resolution: .full, portraitPixelsAreUpright: true)
        XCTAssertEqual(reshaped.transform, .identity)
    }
}

final class RecordingCapabilitiesTests: XCTestCase {

    /// iPhone 17 Pro Max: square sensor at 24/30, a 16:9 format at 60.
    private let iPhone17 = RecordingCapabilities.from(choices: [
        .fps24: .init(shapeRatio: 1, supportsCinematic: true),
        .fps30: .init(shapeRatio: 1, supportsCinematic: true),
        .fps60: .init(shapeRatio: 16.0 / 9.0, supportsCinematic: false)
    ])

    func testOpenGateIsNotOfferedWhere60FpsLosesTheFullSensor() {
        XCTAssertFalse(iPhone17.allows(shape: .openGate, framerate: .fps60))
        XCTAssertTrue(iPhone17.allows(shape: .openGate, framerate: .fps30))
        for shape in [RecordingAspect.wide, .vertical, .classic, .square] {
            XCTAssertTrue(iPhone17.allows(shape: shape, framerate: .fps60), "\(shape)")
        }
        XCTAssertEqual(iPhone17.framerateNote(.fps60, shape: .openGate), "not with open gate")
        XCTAssertEqual(iPhone17.shapeNote(.openGate, framerate: .fps60), "30 fps max")
        XCTAssertNil(iPhone17.shapeNote(.wide, framerate: .fps60))
    }

    func testStoredImpossibleComboIsClampedNotRecorded() {
        XCTAssertEqual(iPhone17.effectiveFramerate(shape: .openGate, requested: .fps60), .fps30)
        XCTAssertEqual(iPhone17.effectiveFramerate(shape: .wide, requested: .fps60), .fps60)
        XCTAssertEqual(iPhone17.effectiveStabilization(.cinematic, framerate: .fps60), .standard)
        XCTAssertEqual(iPhone17.effectiveStabilization(.cinematic, framerate: .fps30), .cinematic)
    }

    func testFourByThreeSensorKeepsOpenGateAt60() {
        let older = RecordingCapabilities.from(choices: [
            .fps30: .init(shapeRatio: 4.0 / 3.0, supportsCinematic: true),
            .fps60: .init(shapeRatio: 4.0 / 3.0, supportsCinematic: true)
        ])
        XCTAssertTrue(older.allows(shape: .openGate, framerate: .fps60))
        XCTAssertFalse(older.allows(shape: .wide, framerate: .fps24), "24 fps has no format here")
        XCTAssertEqual(older.framerateNote(.fps24, shape: .wide), "not on this camera")
    }

    func testDynamicAspectDecidesTheShapeRatio() {
        XCTAssertEqual(RecordingCapabilities.shapeRatio(width: 4224, height: 3024, dynamicAspectRaw: "AVCaptureAspectRatio1x1"), 1)
        XCTAssertEqual(RecordingCapabilities.shapeRatio(width: 3840, height: 2160, dynamicAspectRaw: nil), 16.0 / 9.0, accuracy: 0.001)
    }

    func testEveryShapeIsOffered() {
        XCTAssertEqual(CameraStore.supportedRecordingAspects(), Set(RecordingAspect.surfacedCases))
    }
}
