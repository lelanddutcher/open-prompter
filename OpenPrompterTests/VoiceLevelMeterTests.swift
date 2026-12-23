//
//  VoiceLevelMeterTests.swift
//  OpenPrompterTests
//
//  The meter next to the voice button once stayed dark for months, because
//  nothing passed the microphone's level on. These pin both halves: speech
//  gives a visible level, and every buffer's level reaches the callback.
//

import AVFoundation
import XCTest
@testable import OpenPrompter

final class VoiceLevelMeterTests: XCTestCase {

    /// A tone with the given RMS, as a fraction of full scale.
    private func tone(rms: Float, format: AVAudioCommonFormat = .pcmFormatFloat32) throws -> AVAudioPCMBuffer {
        let audio = try XCTUnwrap(AVAudioFormat(commonFormat: format, sampleRate: 48_000, channels: 1, interleaved: false))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio, frameCapacity: 4_800))
        buffer.frameLength = 4_800
        let peak = Float(2).squareRoot()
        for i in 0..<4_800 {
            let phase = Float(i) * (2 * Float.pi * 200 / 48_000)
            let s: Float = rms * peak * sin(phase)
            buffer.floatChannelData?[0][i] = s
            buffer.int16ChannelData?[0][i] = Int16(s * 32_767)
        }
        return buffer
    }

    /// Segments lit out of 8, as the overlay counts them.
    private func segments(_ rms: Float) throws -> Int { Int(VoiceLevelMeter.level(of: try tone(rms: rms)) * 8) }

    func testSpeechLightsTheMeterAndSilenceDoesNot() throws {
        XCTAssertEqual(try segments(0), 0)
        XCTAssertEqual(try segments(0.002), 0, "a quiet room")
        XCTAssertGreaterThanOrEqual(try segments(0.01), 2, "soft speech at arm's length")
        XCTAssertGreaterThan(try segments(0.05), try segments(0.01))
        XCTAssertEqual(try segments(0.5), 8)
    }

    func testBothSampleFormatsReadTheSame() throws {
        let float = VoiceLevelMeter.level(of: try tone(rms: 0.05))
        XCTAssertEqual(VoiceLevelMeter.level(of: try tone(rms: 0.05, format: .pcmFormatInt16)), float, accuracy: 0.01)
    }

    @MainActor
    func testLevelsReachTheCallbackAtMostTwentyTimesASecond() async throws {
        let done = expectation(description: "levels")
        done.expectedFulfillmentCount = 3
        done.assertForOverFulfill = true
        let meter = VoiceLevelMeter { level in
            XCTAssertGreaterThan(level, 0)
            done.fulfill()
        }
        let buffer = try tone(rms: 0.05)
        for t in stride(from: 10.0, to: 10.149, by: 0.01) { meter.process(buffer, now: t) }
        await fulfillment(of: [done], timeout: 2)
        try await Task.sleep(for: .milliseconds(50))
    }
}
