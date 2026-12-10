//
//  ChapterFinalizeTests.swift
//  OpenPrompterTests
//
//  Writes a real .mov the way `RecordingSession.finalizeWriter` does — live
//  video + audio-less, a non-real-time QuickTime chapter TEXT input that only
//  receives samples at finalize — and requires `finishWriting` to complete.
//  Device soak runs on 2026-12-09 lost every take with markers at finalize
//  (-11800 / -17771); these pin down which chapter layouts the writer accepts.
//

import XCTest
import AVFoundation
import CoreVideo
@testable import OpenPrompter

final class ChapterFinalizeTests: XCTestCase {

    private func t(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600) }

    func testWellSpacedChaptersFinish() throws {
        let markers = [1.0, 2.0, 2.5].map { RecordingMarker(time: t($0), title: "H\($0)") }
        XCTAssertEqual(try write(markers: markers), .completed)
    }

    func testTinyChapterSpansFinish() throws {
        // Two markers nudged 1/600 s apart, as `strictlyIncreasingMarkerTime` makes them.
        let a = t(1.0)
        let b = strictlyIncreasingMarkerTime(a, after: a)
        let markers = [RecordingMarker(time: a, title: "Intro"), RecordingMarker(time: b, title: "Part one"),
                       RecordingMarker(time: t(2.0), title: "Part two")]
        XCTAssertEqual(try write(markers: markers), .completed)
    }

    func testChaptersFromSessionStartFinish() throws {
        let markers = [RecordingMarker(time: .zero, title: "Start"), RecordingMarker(time: t(1.5), title: "Next")]
        XCTAssertEqual(try write(markers: markers), .completed)
    }

    /// Capture-clock times, as on device: host-time seconds in a 1e9 timescale.
    func testCaptureClockChaptersFinish() throws {
        let base = CMTime(value: 98_765_432_100_000, timescale: 1_000_000_000)
        func at(_ s: Double) -> CMTime { CMTimeAdd(base, CMTime(seconds: s, preferredTimescale: 1_000_000_000)) }
        let a = at(1.0)
        let markers = [RecordingMarker(time: a, title: "Intro"),
                       RecordingMarker(time: strictlyIncreasingMarkerTime(a, after: a), title: "Part one"),
                       RecordingMarker(time: at(2.0), title: "Part two")]
        XCTAssertEqual(try write(markers: markers, base: base), .completed)
    }

    func testCaptureClockMetadataPointsFinish() throws {
        let base = CMTime(value: 98_765_432_100_000, timescale: 1_000_000_000)
        func at(_ s: Double) -> CMTime { CMTimeAdd(base, CMTime(seconds: s, preferredTimescale: 1_000_000_000)) }
        let markers = [RecordingMarker(time: at(1.0), title: "Intro"), RecordingMarker(time: at(2.0), title: "Next")]
        XCTAssertEqual(try write(markers: markers, base: base, metadata: true), .completed)
    }

    private func write(markers: [RecordingMarker], frames: Int = 90,
                       base: CMTime = .zero, metadata: Bool = false) throws -> AVAssetWriter.Status {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("chapters-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        writer.shouldOptimizeForNetworkUse = false
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240
        ])
        video.expectsMediaDataInRealTime = true
        writer.add(video)
        let pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 240
        ])
        let format = try XCTUnwrap(ChapterTextTrack.makeTextFormatDescription())
        let chapter = AVAssetWriterInput(mediaType: .text, outputSettings: nil, sourceFormatHint: format)
        chapter.expectsMediaDataInRealTime = false
        XCTAssertTrue(writer.canAdd(chapter))
        writer.add(chapter)
        if video.canAddTrackAssociation(withTrackOf: chapter, type: AVAssetTrack.AssociationType.chapterList.rawValue) {
            video.addTrackAssociation(withTrackOf: chapter, type: AVAssetTrack.AssociationType.chapterList.rawValue)
        }
        var metaInput: AVAssetWriterInput?
        var metaAdaptor: AVAssetWriterInputMetadataAdaptor?
        if metadata {
            let spec: [String: Any] = [
                kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String:
                    AVMetadataIdentifier.quickTimeUserDataFullName.rawValue,
                kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String:
                    kCMMetadataBaseDataType_UTF8 as String]
            var fd: CMFormatDescription?
            CMMetadataFormatDescriptionCreateWithMetadataSpecifications(
                allocator: nil, metadataType: kCMMetadataFormatType_Boxed,
                metadataSpecifications: [spec] as CFArray, formatDescriptionOut: &fd)
            let m = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: fd)
            m.expectsMediaDataInRealTime = false
            writer.add(m)
            metaInput = m
            metaAdaptor = AVAssetWriterInputMetadataAdaptor(assetWriterInput: m)
        }
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: base)
        var last = base
        for i in 0..<frames {
            guard writer.status == .writing, let pool = pixels.pixelBufferPool else { return writer.status }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            last = CMTimeAdd(base, CMTime(value: CMTimeValue(i), timescale: 30))
            while !video.isReadyForMoreMediaData && writer.status == .writing { usleep(1000) }
            if let buffer { pixels.append(buffer, withPresentationTime: last) }
            usleep(3000)
        }
        if let metaInput, let metaAdaptor {
            for entry in metadataMarkerRanges(markers) {
                while !metaInput.isReadyForMoreMediaData && writer.status == .writing { usleep(500) }
                let item = AVMutableMetadataItem()
                item.identifier = .quickTimeUserDataFullName
                item.dataType = kCMMetadataBaseDataType_UTF8 as String
                item.value = markerMetadataLabel(title: entry.title) as NSString
                XCTAssertTrue(metaAdaptor.append(AVTimedMetadataGroup(items: [item], timeRange: entry.range)))
            }
            metaInput.markAsFinished()
        }
        for segment in buildChapterSegments(from: markers, sessionStart: base, lastPTS: last) {
            guard CMTimeCompare(segment.end, segment.start) > 0 else { continue }
            while !chapter.isReadyForMoreMediaData && writer.status == .writing { usleep(500) }
            let sample = try XCTUnwrap(ChapterTextTrack.makeTextSampleBuffer(
                title: segment.title, format: format,
                timeRange: CMTimeRange(start: segment.start, end: segment.end)))
            XCTAssertTrue(chapter.append(sample), "append failed: \(String(describing: writer.error))")
        }
        video.markAsFinished()
        chapter.markAsFinished()
        let done = expectation(description: "finish")
        writer.finishWriting { done.fulfill() }
        wait(for: [done], timeout: 20)
        if writer.status != .completed { print("FINALIZE ERROR", writer.error.map { "\($0)" } ?? "-") }
        return writer.status
    }
}
