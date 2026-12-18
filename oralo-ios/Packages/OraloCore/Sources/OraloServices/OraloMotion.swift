import SwiftUI

/// Short, interruptible feedback for custom UI; system navigation keeps its native motion.
public enum OraloMotion {
    public static func transition(reduceMotion: Bool) -> Animation {
        .easeInOut(duration: reduceMotion ? 0.12 : 0.20)
    }

    public static func reflow(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .smooth(duration: 0.24, extraBounce: 0)
    }

    public static func feedback(reduceMotion: Bool) -> Animation {
        .easeOut(duration: reduceMotion ? 0.10 : 0.16)
    }
}

/// The library cards are custom buttons, so they need a visible pressed state.
public struct ScriptCardButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.82 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .animation(OraloMotion.feedback(reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}
