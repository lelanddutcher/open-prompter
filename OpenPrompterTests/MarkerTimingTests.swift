//
//  MarkerTimingTests.swift
//  OpenPrompterTests
//
//  Regression cover for "recording stops with an error after a minute or
//  two" (GitHub #17, App Store reviews of 3.1.2). Two markers anchored to the
//  same video frame produced two timed-metadata samples with the same time,
//  and AVAssetWriter fails the whole file on that (-11800 / -16364).
//

import XCTest
import AVFoundation
import CoreVideo
@testable import OpenPrompter

@MainActor
final class MarkerTimingTests: XCTestCase {

    private func t(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }

    // MARK: Pure helper

    func testFirstMarkerKeepsItsTime() {
        XCTAssertEqual(strictlyIncreasingMarkerTime(t(5), after: nil), t(5))
    }

    func testLaterMarkerKeepsItsTime() {
        XCTAssertEqual(strictlyIncreasingMarkerTime(t(6), after: t(5)), t(6))
    }

    func testEqualMarkerIsNudgedPastPrevious() {
        let next = strictlyIncreasingMarkerTime(t(5), after: t(5))
        XCTAssertEqual(CMTimeCompare(next, t(5)), 1)
        XCTAssertLessThan(next.seconds - 5, 1.0 / 30, "nudge stays below one frame")
    }

    func testEarlierMarkerIsNudgedPastPrevious() {
        let next = strictlyIncreasingMarkerTime(t(4), after: t(5))
        XCTAssertEqual(CMTimeCompare(next, t(5)), 1)
    }

    // MARK: Finalize-time metadata ranges

    func testMetadataRangesAreShortPointsThatNeverOverlap() {
        let markers = [
            RecordingMarker(time: t(1), title: "Intro"),
            RecordingMarker(time: CMTimeAdd(t(1), CMTime(value: 1, timescale: 600)), title: "Part one"),
            RecordingMarker(time: t(9), title: nil)
        ]
        let ranges = metadataMarkerRanges(markers)
        XCTAssertEqual(ranges.count, 3)
        for (a, b) in zip(ranges, ranges.dropFirst()) {
            XCTAssertLessThanOrEqual(CMTimeCompare(a.range.end, b.range.start), 0, "samples must not overlap")
        }
        XCTAssertEqual(ranges[2].range.duration, CMTime(value: 1, timescale: 30))
    }

    func testMetadataRangesSkipOutOfOrderAndInvalid() {
        let markers = [
            RecordingMarker(time: t(5), title: "A"),
            RecordingMarker(time: t(5), title: "dup"),
            RecordingMarker(time: .invalid, title: "bad"),
            RecordingMarker(time: t(4), title: "back")
        ]
        XCTAssertEqual(metadataMarkerRanges(markers).map(\.title), ["A"])
    }

    /// The shipping flow since 2026-12-09: no live marker appends; every
    /// marker is written to a NON-real-time metadata input at finalize.
    func testWriterFinishesWithMarkersWrittenAtFinalize() throws {
        XCTAssertEqual(try writeTake(nudge: true, markersAtFinalize: true), .completed)
    }

    // MARK: Session drain

    func testTwoMarkersOnOneFrameCommitStrictlyIncreasingTimes() async {
        let session = RecordingSession(state: RecordingState(), cameraStore: nil, suppressDeviceWork: true)
        Prefs.recordingCountdown = "off"
        await session.tapREC()
        session._testSeedWriterClock(sessionStart: t(0), lastVideoPTS: t(10))

        // A section jump past two headings: both queue on the same frame.
        session.appendChapter(title: "Intro", at: .zero)
        session.appendChapter(title: "Part one", at: .zero)
        session._testDrainPendingMarkers()
        // A third on the same frame, in a later drain.
        session.tapMark()
        session._testDrainPendingMarkers()

        let offsets = session._testCommittedMarkers.map(\.offset)
        XCTAssertEqual(offsets.count, 3)
        for (a, b) in zip(offsets, offsets.dropFirst()) {
            XCTAssertLessThan(a, b, "marker sample times must strictly increase: \(offsets)")
        }
    }

    // MARK: Real AVAssetWriter

    /// Writes 2 s of video plus two markers on the same frame, timed through
    /// `strictlyIncreasingMarkerTime`, and requires the file to finish. The
    /// unfixed path (identical times) fails the writer within a few frames.
    func testWriterSurvivesTwoMarkersOnOneFrame() throws {
        XCTAssertEqual(try writeTake(nudge: true), .completed)
    }

    func testIdenticalMarkerTimesFailTheWriter() throws {
        // Documents the platform behaviour the fix exists for. If a future OS
        // starts accepting duplicate times this can be deleted, not "fixed".
        XCTAssertEqual(try writeTake(nudge: false), .failed)
    }

    private func writeTake(nudge: Bool, markersAtFinalize: Bool = false) throws -> AVAssetWriter.Status {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("marker-timing-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240
        ])
        video.expectsMediaDataInRealTime = true
        writer.add(video)
        let pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 240
        ])

        let spec: [String: Any] = [
            kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String:
                AVMetadataIdentifier.quickTimeUserDataFullName.rawValue,
            kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String:
                kCMMetadataBaseDataType_UTF8 as String
        ]
        var format: CMFormatDescription?
        CMMetadataFormatDescriptionCreateWithMetadataSpecifications(
            allocator: nil, metadataType: kCMMetadataFormatType_Boxed,
            metadataSpecifications: [spec] as CFArray, formatDescriptionOut: &format)
        let meta = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: format)
        meta.expectsMediaDataInRealTime = !markersAtFinalize
        writer.add(meta)
        let metaAdaptor = AVAssetWriterInputMetadataAdaptor(assetWriterInput: meta)

        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var lastMarker: CMTime?
        for i in 0..<60 {
            guard writer.status == .writing, let pool = pixels.pixelBufferPool else { break }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            let pts = CMTime(value: CMTimeValue(i), timescale: 30)
            while !video.isReadyForMoreMediaData && writer.status == .writing { usleep(1000) }
            if let buffer { pixels.append(buffer, withPresentationTime: pts) }
            if i == 20 && !markersAtFinalize {
                for title in ["Intro", "Part one"] {
                    let time = nudge ? strictlyIncreasingMarkerTime(pts, after: lastMarker) : pts
                    lastMarker = time
                    let item = AVMutableMetadataItem()
                    item.identifier = .quickTimeUserDataFullName
                    item.dataType = kCMMetadataBaseDataType_UTF8 as String
                    item.value = title as NSString
                    metaAdaptor.append(AVTimedMetadataGroup(items: [item], timeRange: CMTimeRange(start: time, duration: .zero)))
                }
            }
            usleep(5000)
        }
        guard writer.status == .writing else { return writer.status }
        if markersAtFinalize {
            let markers = [
                RecordingMarker(time: CMTime(value: 20, timescale: 30), title: "Intro"),
                RecordingMarker(time: strictlyIncreasingMarkerTime(CMTime(value: 20, timescale: 30),
                                                                   after: CMTime(value: 20, timescale: 30)), title: "Part one"),
                RecordingMarker(time: CMTime(value: 50, timescale: 30), title: nil)
            ]
            for entry in metadataMarkerRanges(markers) {
                while !meta.isReadyForMoreMediaData && writer.status == .writing { usleep(1000) }
                let item = AVMutableMetadataItem()
                item.identifier = .quickTimeUserDataFullName
                item.dataType = kCMMetadataBaseDataType_UTF8 as String
                item.value = markerMetadataLabel(title: entry.title) as NSString
                XCTAssertTrue(metaAdaptor.append(AVTimedMetadataGroup(items: [item], timeRange: entry.range)))
            }
        }
        video.markAsFinished()
        meta.markAsFinished()
        let done = expectation(description: "finish")
        writer.finishWriting { done.fulfill() }
        wait(for: [done], timeout: 20)
        return writer.status
    }
}
