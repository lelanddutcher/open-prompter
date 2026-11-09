//
//  WatchTheme.swift
//  OpenPrompterWatch
//
//  Brand tokens for the watch. Same values as the app's Theme.swift, copied
//  rather than shared so this target compiles with no app-target sources.
//

import SwiftUI
import WatchKit

enum WatchTheme {
    /// Open Green #3FEE7A
    static let green = Color(red: 0x3F / 255, green: 0xEE / 255, blue: 0x7A / 255)
    /// Mirror Red #FF3B4A
    static let red = Color(red: 0xFF / 255, green: 0x3B / 255, blue: 0x4A / 255)
    /// Amber #FFB84C
    static let amber = Color(red: 0xFF / 255, green: 0xB8 / 255, blue: 0x4C / 255)
    /// Prompter Black #0A0A0B
    static let black = Color(red: 0x0A / 255, green: 0x0A / 255, blue: 0x0B / 255)

    /// Monospace label, uppercase in use, for chrome text.
    static func label(_ size: CGFloat = 11, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

extension TimeInterval {
    /// `m:ss`, or `h:mm:ss` past an hour.
    var clock: String {
        let total = Int(self.rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

/// A monospace, uppercase caption.
struct MonoLabel: View {
    let text: String
    var color: Color = .secondary
    var size: CGFloat = 11

    init(_ text: String, color: Color = .secondary, size: CGFloat = 11) {
        self.text = text
        self.color = color
        self.size = size
    }

    var body: some View {
        Text(text.uppercased())
            .font(WatchTheme.label(size))
            .foregroundStyle(color)
            .lineLimit(1)
    }
}

// MARK: - Haptics

/// Named haptic patterns. Each is a short sequence of system haptics.
enum WatchHaptics {
    enum Pattern: CaseIterable {
        case lineDetent
        case countdownBeat
        case takeStart
        case takeStop
        case marker
        case paceSlow
        case paceFast
        case sectionCue
        case timeLeft
        case targetReached
    }

    /// (haptic, delay before it) pairs.
    private static func steps(_ pattern: Pattern) -> [(WKHapticType, Double)] {
        switch pattern {
        case .lineDetent:    return [(.click, 0)]
        case .countdownBeat: return [(.click, 0)]
        case .takeStart:     return [(.start, 0)]
        case .takeStop:      return [(.stop, 0)]
        case .marker:        return [(.success, 0)]
        // Behind: two slow taps. Ahead: three quick taps.
        case .paceSlow:      return [(.directionUp, 0), (.directionUp, 0.5)]
        case .paceFast:      return [(.directionDown, 0), (.directionDown, 0.2), (.directionDown, 0.2)]
        case .sectionCue:    return [(.notification, 0)]
        case .timeLeft:      return [(.retry, 0), (.retry, 0.4)]
        case .targetReached: return [(.failure, 0)]
        }
    }

    static func play(_ pattern: Pattern) {
        let sequence = steps(pattern)
        Task { @MainActor in
            for (haptic, delay) in sequence {
                if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                WKInterfaceDevice.current().play(haptic)
            }
        }
    }

    /// A countdown of `beats` clicks, one per second, ending in a start tap.
    static func playCountdown(beats: Int) {
        Task { @MainActor in
            for _ in 0..<beats {
                WKInterfaceDevice.current().play(.click)
                try? await Task.sleep(for: .seconds(1))
            }
            WKInterfaceDevice.current().play(.start)
        }
    }
}
