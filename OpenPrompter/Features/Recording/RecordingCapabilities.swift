//
//  RecordingCapabilities.swift
//  OpenPrompter
//
//  Which recording settings this device's front camera can honor together.
//  Settings greys out the rest, and the capture and writer paths clamp any
//  stored combination that slipped through (an older build, iCloud sync
//  from another device) so a take never asks the camera for something it
//  cannot do.
//
//  The rules come from the camera's own format list, not from a device
//  table:
//    - A frame rate is offered when a recordable (8-bit 4:2:0) format covers it.
//    - Open gate needs the full-sensor shape. If the frame rate only exists
//      on a smaller, differently shaped format (iPhone 17 Pro Max at 60 fps:
//      a 16:9 3840×2160 format instead of the square sensor), open gate is
//      not offered at that rate.
//    - Cinematic stabilization is offered when the capture format at that
//      rate supports it.
//
//  Other shapes are crops of whatever the camera captures, so they work at
//  every frame rate.
//

import Foundation

struct RecordingCapabilities: Equatable, Sendable {
    var framerates: Set<RecordingFramerate>
    var openGateFramerates: Set<RecordingFramerate>
    var cinematicFramerates: Set<RecordingFramerate>

    /// No camera to ask (simulator, Mac without a camera, unit tests).
    static let unrestricted = RecordingCapabilities(
        framerates: Set(RecordingFramerate.allCases),
        openGateFramerates: Set(RecordingFramerate.allCases),
        cinematicFramerates: Set(RecordingFramerate.allCases)
    )

    func allows(shape: RecordingAspect, framerate: RecordingFramerate) -> Bool {
        guard framerates.contains(framerate) else { return false }
        return shape.canonicalShape != .openGate || openGateFramerates.contains(framerate)
    }

    func allows(stabilization: RecordingStabilization, framerate: RecordingFramerate) -> Bool {
        stabilization != .cinematic || cinematicFramerates.contains(framerate)
    }

    /// The rate a take actually uses: the requested one when allowed, else
    /// the highest allowed rate below it, else the highest allowed at all.
    func effectiveFramerate(shape: RecordingAspect, requested: RecordingFramerate) -> RecordingFramerate {
        if allows(shape: shape, framerate: requested) { return requested }
        let allowed = RecordingFramerate.allCases.filter { allows(shape: shape, framerate: $0) }
        return allowed.last(where: { $0.fps < requested.fps }) ?? allowed.last ?? .default
    }

    func effectiveStabilization(
        _ requested: RecordingStabilization,
        framerate: RecordingFramerate
    ) -> RecordingStabilization {
        allows(stabilization: requested, framerate: framerate) ? requested : .standard
    }

    /// Short reason for a greyed-out frame-rate row, or nil when allowed.
    func framerateNote(_ framerate: RecordingFramerate, shape: RecordingAspect) -> String? {
        guard !allows(shape: shape, framerate: framerate) else { return nil }
        if !framerates.contains(framerate) { return "not on this camera" }
        return "not with open gate"
    }

    /// Short reason for a greyed-out aspect row, or nil when allowed.
    func shapeNote(_ shape: RecordingAspect, framerate: RecordingFramerate) -> String? {
        guard !allows(shape: shape, framerate: framerate) else { return nil }
        let best = openGateFramerates.map(\.fps).max()
        return best.map { "\($0) fps max" } ?? "not at \(framerate.displayName)"
    }

    // MARK: - From the camera's formats

    /// One capture choice per frame rate, as the format selector made it.
    struct CaptureChoice: Equatable, Sendable {
        /// Long side ÷ short side of the frame the camera delivers.
        let shapeRatio: Double
        let supportsCinematic: Bool
    }

    /// - Parameter choices: the selector's open-gate pick at each rate; a
    ///   missing rate means no recordable format covers it.
    static func from(choices: [RecordingFramerate: CaptureChoice]) -> RecordingCapabilities {
        let rates = Set(choices.keys)
        // The full-sensor shape is what the camera gives at its standard
        // rates. 30 fps first: every shipping front camera has its largest
        // readout there.
        let reference = choices[.fps30] ?? choices[.fps24]
        var openGate: Set<RecordingFramerate> = []
        for (rate, choice) in choices {
            if let reference, abs(choice.shapeRatio - reference.shapeRatio) > 0.02 { continue }
            openGate.insert(rate)
        }
        let cinematic = Set(choices.filter { $0.value.supportsCinematic }.keys)
        return RecordingCapabilities(framerates: rates, openGateFramerates: openGate, cinematicFramerates: cinematic)
    }

    /// Long ÷ short of the frame a pick delivers. A dynamic aspect reshapes
    /// the frame, so it wins over the format's nominal size.
    static func shapeRatio(width: Int, height: Int, dynamicAspectRaw: String?) -> Double {
        switch dynamicAspectRaw {
        case "AVCaptureAspectRatio1x1": return 1
        case "AVCaptureAspectRatio4x3", "AVCaptureAspectRatio3x4": return 4.0 / 3.0
        case "AVCaptureAspectRatio9x16", "AVCaptureAspectRatio16x9": return 16.0 / 9.0
        default:
            let long = Double(max(width, height)), short = Double(min(width, height))
            return short > 0 ? long / short : 1
        }
    }
}
