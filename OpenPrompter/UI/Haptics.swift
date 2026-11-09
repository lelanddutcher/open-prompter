//
//  Haptics.swift
//  OpenPrompter
//
//  Thin wrapper around UIImpactFeedbackGenerator for consistent taps.
//

#if canImport(UIKit)
import UIKit

enum Haptics {
    @MainActor
    static func tap(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        let generator = UIImpactFeedbackGenerator(style: style)
        generator.prepare()
        generator.impactOccurred()
    }

    @MainActor
    static func alert() {
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(.warning)
    }

    @MainActor
    static func success() {
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(.success)
    }
}
#else
/// Macs have no taptic engine on the body of the device; trackpad haptics
/// only fire under a finger mid-gesture, which a button tap is not. So the
/// Mac build keeps the same call sites and does nothing.
enum Haptics {
    enum FeedbackStyle { case light, medium, heavy, soft, rigid }

    static func tap(_ style: FeedbackStyle = .light) {}
    static func alert() {}
    static func success() {}
}
#endif
