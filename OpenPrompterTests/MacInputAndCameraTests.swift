//
//  MacInputAndCameraTests.swift
//  OpenPrompterTests
//
//  The Mac rules that are plain functions, checked from the iOS test suite:
//  click versus drag, wheel scrolling, key mapping, camera choice, frame
//  rate limits and the framing of upright camera frames.
//

import CoreMedia
import GameController
import XCTest
@testable import OpenPrompter

final class MacInputAndCameraTests: XCTestCase {

    // MARK: Click, drag, wheel

    func testAnUnsteadyPressIsStillAClick() {
        XCTAssertFalse(PrompterPointer.isDrag(.zero))
        XCTAssertFalse(PrompterPointer.isDrag(CGSize(width: 2, height: -3)))
        XCTAssertTrue(PrompterPointer.isDrag(CGSize(width: 0, height: 4)))
        XCTAssertTrue(PrompterPointer.isDrag(CGSize(width: 0, height: -40)))
    }

    func testTrackpadScrollsByPointsAndWheelByLines() {
        XCTAssertEqual(PrompterPointer.offset(from: 500, scrollDeltaY: -100, precise: true, lineHeight: 80), 600)
        XCTAssertEqual(PrompterPointer.offset(from: 500, scrollDeltaY: 2, precise: false, lineHeight: 80), 340)
    }

    func testMacKeysMatchTheRemoteKeyCodes() {
        let pairs: [(UInt16, GCKeyCode)] = [
            (49, .spacebar), (36, .returnOrEnter), (53, .escape), (51, .deleteOrBackspace), (48, .tab),
            (126, .upArrow), (125, .downArrow), (123, .leftArrow), (124, .rightArrow),
            (116, .pageUp), (121, .pageDown), (115, .home), (119, .end),
            (0, .keyA), (46, .keyM), (6, .keyZ), (18, .one), (29, .zero), (122, .F1), (111, .F12)
        ]
        for (mac, key) in pairs {
            XCTAssertEqual(PrompterPointer.hidUsage(macKeyCode: mac), key.rawValue, "Mac key \(mac)")
        }
        XCTAssertNil(PrompterPointer.hidUsage(macKeyCode: 55), "Command is a modifier, not a key")
    }

    // MARK: Camera choice

    func testCameraChoicePrefersThePickThenTheSystemThenAny() {
        let ids = ["builtIn", "usb", "iphone"]
        XCTAssertEqual(CameraStore.pickMacCamera(ids: ids, pinned: "usb", systemDefault: "iphone"), "usb")
        XCTAssertEqual(CameraStore.pickMacCamera(ids: ids, pinned: "", systemDefault: "iphone"), "iphone")
        XCTAssertEqual(CameraStore.pickMacCamera(ids: ids, pinned: "unplugged", systemDefault: nil), "builtIn")
        XCTAssertEqual(CameraStore.pickMacCamera(ids: ["usb"], pinned: "", systemDefault: "gone"), "usb")
        XCTAssertNil(CameraStore.pickMacCamera(ids: [], pinned: "usb", systemDefault: "usb"))
    }

    func testFrameDurationStaysInsideWhatTheCameraReports() {
        // A webcam that reports 30.00003 fps: asking for exactly 1/30 throws.
        let min = CMTime(value: 1_000_000, timescale: 30_000_030)
        let max = CMTime(value: 1, timescale: 5)
        func clamp(_ t: CMTime) -> CMTime { CameraStore.clampedFrameDuration(t, min: min, max: max) }
        XCTAssertEqual(clamp(CMTime(value: 1, timescale: 60)), min)
        XCTAssertEqual(clamp(CMTime(value: 1, timescale: 1)), max)
        XCTAssertEqual(clamp(CMTime(value: 1, timescale: 24)), CMTime(value: 1, timescale: 24))
    }

    // MARK: Scroll cost

    func testRoundingNoiseIsNotALayoutChange() {
        let a = [0: BlockFrame(minY: 100, height: 40), 1: BlockFrame(minY: 160, height: 80)]
        XCTAssertTrue(BlockFrame.sameLayout(a, [0: BlockFrame(minY: 101, height: 40), 1: BlockFrame(minY: 159, height: 80)]))
        XCTAssertFalse(BlockFrame.sameLayout(a, [0: BlockFrame(minY: 100, height: 44), 1: BlockFrame(minY: 164, height: 80)]))
        XCTAssertFalse(BlockFrame.sameLayout(a, [0: BlockFrame(minY: 100, height: 40)]))
        XCTAssertFalse(BlockFrame.sameLayout([:], a))
    }

    func testScrollStepsAreAWholeNumberOfRefreshes() {
        for rate in [60, 75, 120, 144, 165] { XCTAssertNil(PrompterPointer.scrollInterval(refreshRate: rate)) }
        XCTAssertEqual(PrompterPointer.scrollInterval(refreshRate: 240), 1.0 / 120)
        XCTAssertEqual(PrompterPointer.scrollInterval(refreshRate: 360), 1.0 / 120)
    }

    // MARK: Upright frames

    func testUprightFramesAreNeverTurned() {
        let expected: [(RecordingAspect, String)] = [
            (.wide, "1920x1080"), (.openGate, "1920x1080"), (.classic, "1440x1080"),
            (.square, "1080x1080"), (.vertical, "606x1080")
        ]
        for (shape, size) in expected {
            // The hold must not matter: a Mac camera has none.
            for delta: CGFloat in [0, 90, -90] {
                for mirrored in [false, true] {
                    let plan = RecordingFramePlan.make(
                        shape: shape, captureDeltaDegrees: delta, bufferWidth: 1920, bufferHeight: 1080,
                        mirrored: mirrored, resolution: .full, framesAreUpright: true
                    )
                    XCTAssertEqual("\(plan.playbackWidth)x\(plan.playbackHeight)", size, "\(shape)")
                    XCTAssertEqual(plan.transform, mirrored ? OrientationPolicy.horizontalFlip : .identity)
                }
            }
        }
    }
}
