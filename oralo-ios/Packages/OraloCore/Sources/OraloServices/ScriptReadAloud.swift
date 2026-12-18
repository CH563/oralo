import AVFoundation
import Foundation
import Observation
import OraloCore

@MainActor @Observable
public final class ScriptReadAloud: NSObject, AVSpeechSynthesizerDelegate {
    public enum State: Equatable { case stopped, playing, paused, finished }
    public private(set) var state: State = .stopped
    public private(set) var highlight: NSRange?
    public private(set) var error: String?
    public private(set) var actualVoiceName: String?
    public var rate: Double = 1
    public var voiceID = ""
    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private var plan: ScriptReadAloudPlan?
    @ObservationIgnored private var current: ObjectIdentifier?
    @ObservationIgnored private var chunkIndex = 0
    @ObservationIgnored private var localeID = "en-US"
    @ObservationIgnored private var activeVoice: AVSpeechSynthesisVoice?

    public override init() {
        super.init()
        synthesizer.delegate = self
        #if os(iOS)
        synthesizer.usesApplicationAudioSession = false
        NotificationCenter.default.addObserver(self, selector: #selector(interrupted), name: AVAudioSession.interruptionNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(interrupted), name: AVAudioSession.routeChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(resetAudio), name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
        #endif
    }

    public func voices(localeID: String) -> [AVSpeechSynthesisVoice] {
        let language = Locale(identifier: localeID).language.languageCode
        return AVSpeechSynthesisVoice.speechVoices().filter { Locale(identifier: $0.language).language.languageCode == language }
            .sorted { $0.quality.rawValue == $1.quality.rawValue ? $0.name < $1.name : $0.quality.rawValue > $1.quality.rawValue }
    }

    public func play(text: String, localeID: String, scope: ScriptReadAloudPlan.Scope) {
        stop(); error = nil
        do {
            let plan = try ScriptReadAloudPlan(text: text, scope: scope)
            guard plan.chunks.contains(where: { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return }
            let available = voices(localeID: localeID)
            guard let voice = available.first(where: { $0.identifier == voiceID }) ?? AVSpeechSynthesisVoice(language: localeID) ?? available.first else {
                error = String(localized: "No system voice is available for this language.", bundle: .module); return
            }
            self.plan = plan; self.localeID = localeID; activeVoice = voice; actualVoiceName = voice.name
            SpeechAudioCoordinator.shared.claim(self) { [weak self] in self?.stop() }
            chunkIndex = 0; state = .playing
            speakChunk()
        } catch {
            self.error = String(localized: "Select text or place the cursor in the manuscript, then try again.", bundle: .module)
        }
    }

    public func pause() {
        guard state == .playing else { return }
        if synthesizer.pauseSpeaking(at: .immediate) { state = .paused }
    }
    public func resume() {
        guard state == .paused else { return }
        SpeechAudioCoordinator.shared.claim(self) { [weak self] in self?.stop() }
        if current == nil { state = .playing; speakChunk() }
        else if synthesizer.continueSpeaking() { state = .playing }
    }
    public func stop() {
        current = nil; plan = nil; highlight = nil; state = .stopped
        synthesizer.stopSpeaking(at: .immediate)
        SpeechAudioCoordinator.shared.release(self)
    }
    private func speakChunk() {
        while let plan, plan.chunks.indices.contains(chunkIndex), plan.chunks[chunkIndex].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { chunkIndex += 1 }
        guard let plan, plan.chunks.indices.contains(chunkIndex) else {
            current = nil; state = .finished; highlight = nil
            SpeechAudioCoordinator.shared.release(self); return
        }
        let utterance = AVSpeechUtterance(string: plan.chunks[chunkIndex].text)
        utterance.voice = activeVoice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * Float(rate.isFinite ? min(1.5, max(0.5, rate)) : 1)
        current = ObjectIdentifier(utterance)
        synthesizer.speak(utterance)
    }
    #if os(iOS)
    @objc private func interrupted() { pause() }
    @objc private func resetAudio() { stop() }
    #endif

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange, utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            guard let self, state == .playing, current == id, let plan, plan.chunks.indices.contains(chunkIndex) else { return }
            let chunk = plan.chunks[chunkIndex]
            guard range.location >= 0, range.location < chunk.range.length, range.length > 0,
                  range.length <= chunk.range.length - range.location else { return }
            highlight = NSRange(location: chunk.range.location + range.location, length: range.length)
        }
    }
    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            guard let self, current == id else { return }
            chunkIndex += 1; current = nil
            if state != .paused { speakChunk() }
        }
    }
    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            guard let self, current == id else { return }
            stop()
        }
    }
}
