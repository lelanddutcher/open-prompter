//
//  RecordingFramePlan.swift
//  OpenPrompter
//
//  Decides, once per take, how the writer turns the camera frame into the
//  delivered file: the rotation flag, and the center crop that gives the
//  picked shape.
//
//  The camera always captures the full-sensor frame
//  (`OrientationPolicy.captureShape`). The picked shape names the file the
//  user gets: 16:9 is always wide, 9:16 always tall, 4:3 always wide, 1:1
//  square. Open gate keeps the whole frame. The hold (upright or sideways)
//  is latched at REC and decides only which way the crop is cut from the
//  sensor, never the shape of the file. On the iPhone 17 square sensor a
//  16:9 take is therefore 3840×2160 whether the phone is upright or
//  sideways.
//
//  The writer crops with `AVVideoScalingModeResizeAspectFill`: it scales the
//  source to cover the output size and trims the overflow equally from both
//  sides. With the output set to the crop size the scale is 1, so it is a
//  pure center crop. The output size is in BUFFER space (before the
//  rotation flag), so a quarter-turn transform swaps the crop's sides.
//
//  PURE — no AVFoundation objects, so every shape × hold × buffer cell is a
//  unit test.
//

import CoreGraphics
import Foundation

struct RecordingFramePlan: Equatable {
    /// The writer input's `transform` (rotation, then optional mirror).
    let transform: CGAffineTransform
    /// `AVVideoWidthKey` / `AVVideoHeightKey` — buffer space.
    let encodedWidth: Int
    let encodedHeight: Int
    /// True when the output differs from the buffer and the writer needs a
    /// scaling mode.
    let needsScaling: Bool
    /// True when the output cuts part of the frame (not only downscales).
    let crops: Bool

    /// What a player shows after the transform.
    var playbackWidth: Int { quarterTurn ? encodedHeight : encodedWidth }
    var playbackHeight: Int { quarterTurn ? encodedWidth : encodedHeight }

    var quarterTurn: Bool { Self.isQuarterTurn(transform) }

    static func isQuarterTurn(_ t: CGAffineTransform) -> Bool {
        abs(t.b) > 0.5 || abs(t.c) > 0.5
    }

    static func make(
        shape: RecordingAspect,
        captureDeltaDegrees: CGFloat,
        bufferWidth: Int,
        bufferHeight: Int,
        mirrored: Bool,
        resolution: RecordingResolution,
        portraitPixelsAreUpright: Bool = false,
        framesAreUpright: Bool = OrientationPolicy.cameraFramesAreUpright
    ) -> RecordingFramePlan {
        var bufferShape = OrientationPolicy.BufferShape.from(width: bufferWidth, height: bufferHeight) ?? .landscape
        // A portrait buffer from a dynamic 9:16 / 3:4 reshape carries
        // device-upright pixels (identity). A NATIVE portrait format (the
        // iPhone 17 2160×3840 strip at 60 fps) carries sensor-natural pixels
        // like every landscape buffer and needs the same +90°.
        if bufferShape == .portrait && !portraitPixelsAreUpright { bufferShape = .landscape }
        let transform = framesAreUpright
            ? (mirrored ? OrientationPolicy.horizontalFlip : .identity)
            : OrientationPolicy.writerTransform(
            for: OrientationPolicy.captureShape,
            captureDeltaDegrees: captureDeltaDegrees,
            bufferShape: bufferShape,
            mirrored: mirrored
        )
        let quarter = isQuarterTurn(transform)

        // Work in display space (what the viewer sees), then map back.
        let displayW = quarter ? bufferHeight : bufferWidth
        let displayH = quarter ? bufferWidth : bufferHeight
        var cropW = displayW
        var cropH = displayH
        if let aspect = shape.deliveredAspect, displayW > 0, displayH > 0 {
            if displayW * aspect.height > displayH * aspect.width {
                cropW = evenFloor(Double(displayH) * Double(aspect.width) / Double(aspect.height))
            } else {
                cropH = evenFloor(Double(displayW) * Double(aspect.height) / Double(aspect.width))
            }
        }
        let crops = cropW != displayW || cropH != displayH
        let out = resolution.outputDimensions(width: cropW, height: cropH)
        let encodedW = quarter ? out.height : out.width
        let encodedH = quarter ? out.width : out.height
        return RecordingFramePlan(
            transform: transform,
            encodedWidth: encodedW,
            encodedHeight: encodedH,
            needsScaling: encodedW != bufferWidth || encodedH != bufferHeight,
            crops: crops
        )
    }

    /// HEVC 4:2:0 needs even sides. Never rounds up past the source.
    private static func evenFloor(_ value: Double) -> Int {
        max(2, Int(value.rounded(.down)) / 2 * 2)
    }

    static func == (lhs: RecordingFramePlan, rhs: RecordingFramePlan) -> Bool {
        lhs.transform == rhs.transform
            && lhs.encodedWidth == rhs.encodedWidth
            && lhs.encodedHeight == rhs.encodedHeight
            && lhs.needsScaling == rhs.needsScaling
            && lhs.crops == rhs.crops
    }
}
