import Foundation

/// A single audio owner prevents synthesized speech from advancing microphone following.
@MainActor public final class SpeechAudioCoordinator {
    public static let shared = SpeechAudioCoordinator()
    private var owner: ObjectIdentifier?
    private var stop: (() -> Void)?
    private init() {}
    public func claim(_ owner: AnyObject, stop: @escaping () -> Void) {
        let id = ObjectIdentifier(owner)
        guard self.owner != id else { return }
        let previous = self.stop
        self.owner = nil; self.stop = nil
        previous?()
        self.owner = id; self.stop = stop
    }
    public func release(_ owner: AnyObject) {
        guard self.owner == ObjectIdentifier(owner) else { return }
        self.owner = nil; stop = nil
    }
}
