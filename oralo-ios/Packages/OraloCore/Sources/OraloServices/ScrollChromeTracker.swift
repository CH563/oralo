import Foundation

/// Uses finger travel, not content offsets changed by keyboards, caret scrolling or layout.
public struct ScrollChromeTracker {
    public enum Intent: Sendable { case collapse, expand }
    private var previousTranslation = 0.0
    private var travel = 0.0
    private var lastIntent: Intent?

    public init() {}

    public mutating func begin() {
        previousTranslation = 0
        travel = 0
        lastIntent = nil
    }

    public mutating func update(translation: Double, offset: Double, limit: Double) -> Intent? {
        let delta = previousTranslation - translation
        previousTranslation = translation
        guard delta.isFinite, offset.isFinite, limit.isFinite, abs(delta) > 0.1 else { return nil }
        // Overscroll must not toggle the controls. A deliberate pull at the top reveals them.
        if offset <= 1, delta < 0 { return emit(.expand) }
        guard limit > 1, offset >= 0, offset <= limit + 1 else { return nil }
        if travel * delta < 0 { travel = 0 }
        travel += delta
        if travel >= 28 { return emit(.collapse) }
        if travel <= -20 { return emit(.expand) }
        return nil
    }

    // A long swipe should queue only one controls update per direction.
    private mutating func emit(_ intent: Intent) -> Intent? {
        travel = 0
        guard lastIntent != intent else { return nil }
        lastIntent = intent
        return intent
    }
}
