// Mac adapter based on the verified iOS build 14 pipeline. Keep matching in OraloCore.
import Foundation
import OraloCore

nonisolated enum SpeechEvent: Sendable {
    case preparing(String)
    case started(id: UUID, engine: String)
    case transcript(id: UUID, text: String, isFinal: Bool, deliveryDelay: TimeInterval?)
    case level(Float, duration: TimeInterval = 0)
    case finalized(id: UUID, spans: [FinalSpeechSpan])
    case restarting(String)
}

nonisolated enum SpeechFailure: Error, LocalizedError {
    case permission(String)
    case unavailable(String)
    case modelRequired
    case ended

    var errorDescription: String? {
        switch self {
        case .permission(let message), .unavailable(let message): message
        case .modelRequired: "A speech model is needed for this language. Download it before starting."
        case .ended: "Speech recognition ended unexpectedly. Your position is saved; tap Resume to retry."
        }
    }
}

@MainActor
protocol SpeechSource: AnyObject {
    func run(locale: Locale, downloadModels: Bool,
             event: @escaping @MainActor @Sendable (SpeechEvent) -> Void) async throws
    func stop()
}

/// Installation belongs to the app, not a preparation sheet or one speech run.
/// Closing a sheet stops its meter/UI but lets a required model finish installing.
@MainActor
final class SpeechModelPreparation {
    static let shared = SpeechModelPreparation()
    private var tasks: [String: Task<Void, Error>] = [:]
    private var progresses: [String: Progress] = [:]

    func progress(for key: String) -> Progress? { progresses[key] }

    func prepare(key: String,
                 install: @escaping @MainActor (@escaping @MainActor (Progress) -> Void) async throws -> Void) async throws {
        try Task.checkCancellation()
        let preparation: Task<Void, Error>
        if let existing = tasks[key] {
            preparation = existing
        } else {
            preparation = Task {
                defer { tasks[key] = nil; progresses[key] = nil }
                try await install { progress in self.progresses[key] = progress }
            }
            tasks[key] = preparation
        }
        // A cancelled waiter must not cancel a download used by another sheet.
        try await preparation.value
        try Task.checkCancellation()
    }
}
