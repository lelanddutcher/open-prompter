//
//  RecordingResolution.swift
//  OpenPrompter
//
//  Output resolution cap (GitHub #6: "more camera resolution choices").
//
//  Applied at the ENCODER, not the capture: the camera keeps delivering the
//  verified format and buffer shape, and `AVAssetWriterInput` scales each
//  frame down to the capped size. Aspect ratio is preserved, so the buffer
//  shape (and therefore every `OrientationPolicy` decision) is unchanged.
//

import Foundation

enum RecordingResolution: String, CaseIterable, Codable, Hashable, Sendable {
    /// Whatever the camera delivers (up to ~3840×3840 on iPhone 17). Default.
    case full
    /// Short side capped at 2160 px (4K-class).
    case uhd4K
    /// Short side capped at 1080 px (1080p-class). Smallest files.
    case hd1080

    static var `default`: RecordingResolution { .full }

    var displayName: String {
        switch self {
        case .full:   return "full sensor"
        case .uhd4K:  return "4k"
        case .hd1080: return "1080p"
        }
    }

    /// Cap on the frame's SHORT side, in pixels. Nil means no cap.
    var shortSideCap: Int? {
        switch self {
        case .full:   return nil
        case .uhd4K:  return 2160
        case .hd1080: return 1080
        }
    }

    /// Encoder output size for a source frame. Never upscales. Keeps the
    /// aspect ratio and rounds both sides to even numbers (HEVC needs even
    /// dimensions for 4:2:0 chroma).
    func outputDimensions(width: Int, height: Int) -> (width: Int, height: Int) {
        guard let cap = shortSideCap, width > 0, height > 0 else { return (width, height) }
        let short = min(width, height)
        guard short > cap else { return (width, height) }
        let scale = Double(cap) / Double(short)
        func even(_ value: Double) -> Int { max(2, Int((value / 2).rounded()) * 2) }
        return (even(Double(width) * scale), even(Double(height) * scale))
    }
}
