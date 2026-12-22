//
//  GlassSurface.swift
//  OpenPrompter
//
//  One place for the Liquid Glass availability gate. iOS 26+ gets Apple's
//  Liquid Glass material; iOS 17–25 falls back to the classic Rig-Gray fill
//  + hairline border so the look degrades gracefully. Reserve for chrome /
//  control surfaces (bars, chips, control cards) — not content.
//

import SwiftUI

extension View {
    /// Liquid Glass surface in `shape` on iOS 26+, else a solid fill +
    /// hairline. Pass `tint` for active/prominent states (tinted glass on
    /// 26+, solid fill below); `interactive: true` for tappable surfaces so
    /// the glass reacts to touch.
    ///
    /// Mac: tinted glass loses its tint when another window has focus, which
    /// is the normal case for a floating prompter, and left dark text on dark
    /// glass. Active states use the solid fill there.
    @ViewBuilder
    func glassSurface<S: Shape>(in shape: S, tint: Color? = nil, interactive: Bool = true) -> some View {
        if Self.solidActiveSurfaces, let tint {
            self.background(tint, in: shape)
        } else if #available(iOS 26.0, macOS 26.0, *) {
            self.glassEffect(opLiquidGlass(tint: tint, interactive: interactive), in: shape)
        } else {
            self
                .background(tint ?? Theme.surface, in: shape)
                .overlay(shape.stroke(tint == nil ? Theme.border : Color.clear, lineWidth: 1))
        }
    }
}

@available(iOS 26.0, macOS 26.0, *)
private func opLiquidGlass(tint: Color?, interactive: Bool) -> Glass {
    var glass: Glass = .regular
    if let tint { glass = glass.tint(tint) }
    if interactive { glass = glass.interactive() }
    return glass
}

private extension View {
    static var solidActiveSurfaces: Bool {
        #if os(macOS)
        return true
        #else
        return false
        #endif
    }
}
