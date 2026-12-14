//
//  RecordingResolutionTests.swift
//  OpenPrompterTests
//
//  GitHub #6: resolution choices, and true 9:16 on front cameras that
//  cannot crop to it dynamically.
//

import XCTest
import CoreVideo
@testable import OpenPrompter

final class RecordingResolutionTests: XCTestCase {

    // MARK: - Encoder output size

    func testFullNeverChangesTheFrame() {
        let out = RecordingResolution.full.outputDimensions(width: 3840, height: 3840)
        XCTAssertEqual(out.width, 3840)
        XCTAssertEqual(out.height, 3840)
    }

    func testCapAppliesToTheShortSideAndKeepsAspect() {
        // iPhone 17 portrait 16:9 buffer.
        let out = RecordingResolution.hd1080.outputDimensions(width: 2160, height: 3840)
        XCTAssertEqual(out.width, 1080)
        XCTAssertEqual(out.height, 1920)
    }

    func testSquareSensorFrameCapsBothSides() {
        let out = RecordingResolution.uhd4K.outputDimensions(width: 3840, height: 3840)
        XCTAssertEqual(out.width, 2160)
        XCTAssertEqual(out.height, 2160)
    }

    func testNeverUpscales() {
        let out = RecordingResolution.uhd4K.outputDimensions(width: 1920, height: 1080)
        XCTAssertEqual(out.width, 1920)
        XCTAssertEqual(out.height, 1080)
    }

    func testOutputSidesAreEven() {
        // 4:3 legacy readout at 1080p: 1440×1080 exactly; and an odd-ratio
        // source must still round to even sides for HEVC 4:2:0.
        let out = RecordingResolution.hd1080.outputDimensions(width: 4032, height: 3024)
        XCTAssertEqual(out.width, 1440)
        XCTAssertEqual(out.height, 1080)
        let odd = RecordingResolution.hd1080.outputDimensions(width: 3001, height: 1333)
        XCTAssertEqual(odd.width % 2, 0)
        XCTAssertEqual(odd.height % 2, 0)
    }

    /// The 60 fps open-gate format on iPhone 17 Pro Max delivers packed
    /// 'btp2' frames the writer cannot encode (-12905). Only 8-bit 4:2:0 YUV
    /// formats may be selected.
    func testOnlyYUV420FormatsAreRecordable() {
        XCTAssertTrue(CameraStore.isRecordablePixelFormat(subtype: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange))
        XCTAssertTrue(CameraStore.isRecordablePixelFormat(subtype: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange))
        let btp2: FourCharCode = 0x62747032   // 'btp2'
        XCTAssertFalse(CameraStore.isRecordablePixelFormat(subtype: btp2))
    }

    func testCapPreservesBufferShape() {
        // Orientation decisions key off buffer shape; the cap must not flip it.
        for resolution in RecordingResolution.allCases {
            let out = resolution.outputDimensions(width: 2160, height: 3840)
            XCTAssertLessThan(out.width, out.height, "\(resolution) flipped a portrait frame")
        }
    }

    // MARK: - Native 16:9 fallback (older front cameras)

    /// A 4:3 front sensor with no dynamic-aspect support (pre-iOS-26, or an
    /// older iPhone). Picking the 16:9 shape used to fall to the largest 4:3
    /// readout (≈3:4 when held upright). It must now pick the largest
    /// native 16:9 format, like the stock Camera app.
    func testWideOnLegacySensorPicksLargestNativeSixteenByNine() {
        let descriptors: [CameraStore.FormatDescriptor] = [
            CameraStore.FormatDescriptor(width: 1280, height: 720, frameRateRanges: [(1, 60)]),
            CameraStore.FormatDescriptor(width: 1920, height: 1080, frameRateRanges: [(1, 60)]),
            CameraStore.FormatDescriptor(width: 4032, height: 3024, frameRateRanges: [(1, 30)]),
        ]
        let pick = CameraStore.pickOpenGateFormat(
            descriptors: descriptors, preferredFPS: 30, userAspect: .wide
        )
        XCTAssertEqual(pick?.index, 1)
        XCTAssertNil(pick?.dynamicAspectRaw)
    }

    func testWideFallbackRespectsFramerate() {
        // The only 16:9 format here cannot do 60 fps, so 60 fps falls back to
        // the largest format that can.
        let descriptors: [CameraStore.FormatDescriptor] = [
            CameraStore.FormatDescriptor(width: 1920, height: 1080, frameRateRanges: [(1, 30)]),
            CameraStore.FormatDescriptor(width: 1920, height: 1440, frameRateRanges: [(1, 60)]),
        ]
        let pick = CameraStore.pickOpenGateFormat(
            descriptors: descriptors, preferredFPS: 60, userAspect: .wide
        )
        XCTAssertEqual(pick?.index, 1)
    }

    func testDynamicAspectStillWinsWhenDeclared() {
        // iPhone 17 path is untouched: a format declaring the swapped 9x16
        // request beats any native 16:9 format.
        let descriptors: [CameraStore.FormatDescriptor] = [
            CameraStore.FormatDescriptor(width: 1920, height: 1080, frameRateRanges: [(1, 60)]),
            CameraStore.FormatDescriptor(
                width: 3840, height: 3840, frameRateRanges: [(1, 60)],
                supportsDynamicAspectRatios: true,
                dynamicAspectRatios: ["AVCaptureAspectRatio1x1", "AVCaptureAspectRatio9x16"]
            ),
        ]
        let pick = CameraStore.pickOpenGateFormat(
            descriptors: descriptors, preferredFPS: 30, userAspect: .wide
        )
        XCTAssertEqual(pick?.index, 1)
        XCTAssertEqual(pick?.dynamicAspectRaw, "AVCaptureAspectRatio9x16")
    }

    func testClassicOnLegacySensorStillPicksLargest() {
        let descriptors: [CameraStore.FormatDescriptor] = [
            CameraStore.FormatDescriptor(width: 1920, height: 1080, frameRateRanges: [(1, 60)]),
            CameraStore.FormatDescriptor(width: 4032, height: 3024, frameRateRanges: [(1, 30)]),
        ]
        let pick = CameraStore.pickOpenGateFormat(
            descriptors: descriptors, preferredFPS: 30, userAspect: .classic
        )
        XCTAssertEqual(pick?.index, 1)
    }
}
