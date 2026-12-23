//
//  VoiceLevelMeter.swift
//  OpenPrompter
//
//  Turns microphone buffers into the level shown next to the voice button.
//  Each speech backend owns its own mic tap, so each one runs its buffers
//  through this: the meter shows the same audio the recognizer gets.
//

import AVFoundation

final class VoiceLevelMeter: @unchecked Sendable {
    private let onLevel: @MainActor (Float) -> Void
    /// Touched only by the tap, which delivers one buffer at a time.
    private var lastPost: TimeInterval = 0

    init(onLevel: @escaping @MainActor (Float) -> Void) {
        self.onLevel = onLevel
    }

    /// Publishes at most 20 times a second: plenty for a meter, light on the
    /// main actor.
    func process(_ buffer: AVAudioPCMBuffer, now: TimeInterval = CACurrentMediaTime()) {
        guard now - lastPost >= 0.05 else { return }
        lastPost = now
        let level = Self.level(of: buffer)
        let onLevel = onLevel
        Task { @MainActor in onLevel(level) }
    }

    /// Loudness of the first channel on a 0–1 scale. Decibels, because speech
    /// at arm's length is only 1–3 % of full scale and would never light a
    /// linear meter. -50 dB (a quiet room) is 0, -14 dB (loud, close) is 1.
    static func level(of buffer: AVAudioPCMBuffer) -> Float {
        let frames = Int(buffer.frameLength), stride = buffer.stride
        guard frames > 0 else { return 0 }
        var sum: Float = 0
        if let samples = buffer.floatChannelData?[0] {
            for i in 0..<frames { sum += samples[i * stride] * samples[i * stride] }
        } else if let samples = buffer.int16ChannelData?[0] {
            for i in 0..<frames {
                let s = Float(samples[i * stride]) / 32768
                sum += s * s
            }
        } else {
            return 0
        }
        let decibels = 10 * log10(max(sum / Float(frames), 1e-10))
        return min(1, max(0, (decibels + 50) / 36))
    }
}
