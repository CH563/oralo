import AppKit
import OraloServices
import AVFoundation
import SwiftUI
import OraloCore

struct ReadingSelection: Identifiable {
    let id = UUID()
    let range: NSRange
    var replacing: Pronunciation? = nil
}

@MainActor @Observable final class MacPronunciationPlayer {
    private let synthesizer = AVSpeechSynthesizer()
    var error: String?
    func play(term: String, kind: Pronunciation.Kind) {
        stop(); error = nil
        SpeechAudioCoordinator.shared.claim(self) { [weak self] in self?.stop() }
        guard let voice = AVSpeechSynthesisVoice(language: kind.language.rawValue) else {
            error = MacCopy.text("此语言的系统语音不可用，仍可保存注音。", "The system voice is unavailable. You can still save the reading."); return
        }
        let utterance = AVSpeechUtterance(string: term)
        utterance.voice = voice; utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.85
        synthesizer.speak(utterance)
    }
    func stop() { synthesizer.stopSpeaking(at: .immediate) }
}

struct ReadingSheet: View {
    let editor: ScriptEditorModel
    let willPlay: () -> Void
    let didSave: (Pronunciation) -> Void
    private let existing: Pronunciation?
    private let range: NSRange
    private let selectionID: UUID
    private let term: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var kind: Pronunciation.Kind
    @State private var reference: PronunciationReference?
    @State private var selectedReading: String?
    @State private var showInPresentation: Bool
    @State private var player = MacPronunciationPlayer()
    @State private var error: String?
    @State private var saving = false

    init(editor: ScriptEditorModel, selection: ReadingSelection, willPlay: @escaping () -> Void = {},
         didSave: @escaping (Pronunciation) -> Void = { _ in }) {
        self.editor = editor
        self.willPlay = willPlay
        self.didSave = didSave
        let saved = selection.replacing ?? editor.document.pronunciation(at: selection.range)
        existing = saved
        selectionID = selection.id
        let target = selection.replacing != nil ? selection.range : (saved?.span?.nsRange ?? selection.range)
        range = target
        term = (try? editor.document.pronunciationSelection(target)) ?? ""
        _kind = State(initialValue: saved?.kind ?? .suggested(for: term, language: editor.document.language))
        _showInPresentation = State(initialValue: saved?.showInPresentation ?? true)
    }

    // Read directly from the saved occurrence and dictionary. No field or focus
    // changes can replace an arriving suggestion with an empty editing buffer.
    private var choices: [String] {
        var options: [String] = []
        if let existing, existing.kind == kind {
            options.append(existing.reading)
            if let original = existing.referenceReading { options.append(original) }
        }
        if let reference, reference.kind == kind { options += reference.candidates }
        return options.reduce(into: []) { result, value in
            let hint = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !hint.isEmpty, hint.count <= 80, !hint.contains(where: { $0.isNewline }), !result.contains(hint) {
                result.append(hint)
            }
        }
    }

    private var preview: Pronunciation? {
        guard !term.isEmpty, let reading = selectedReading ?? choices.first else { return nil }
        let saved = existing.flatMap { $0.kind == kind && $0.reading == reading ? $0 : nil }
        return Pronunciation(id: existing?.id ?? selectionID, span: TextSpan(range), term: term,
                             reading: reading, kind: kind,
                             referenceReading: saved == nil ? reading : saved?.referenceReading,
                             source: saved?.source ?? reference?.source ?? "manual",
                             showInPresentation: showInPresentation, context: contextText)
    }

    var body: some View {
        let value = preview
        VStack(spacing: 18) {
            HStack {
                Text(MacCopy.text("读音辅助", "Pronunciation")).font(.title2.bold())
                Spacer()
                Picker(MacCopy.text("读音", "Pronunciation"), selection: Binding(get: { kind }, set: { next in
                    guard next != kind else { return }
                    player.stop()
                    player.error = nil
                    selectedReading = nil
                    reference = nil
                    kind = next
                })) {
                    ForEach(Pronunciation.Kind.allCases, id: \.self) { option in
                        Text(PronunciationCopy.label(option)).tag(option)
                    }
                }
                .labelsHidden().fixedSize().accessibilityIdentifier("pronunciation-kind")
            }
            VStack(spacing: 10) {
                HStack(spacing: 16) {
                    if let value {
                        PronunciationPreview(value: value)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text(verbatim: term))
                            .accessibilityValue(Text(verbatim: value.reading))
                            .accessibilityIdentifier("pronunciation-preview")
                    } else {
                        VStack(spacing: 6) {
                            if reference == nil {
                                ProgressView().controlSize(.small)
                                    .accessibilityLabel(MacCopy.text("查找中…", "Looking up…"))
                            } else {
                                Text(MacCopy.text("未找到读音", "No reading found")).foregroundStyle(.secondary)
                                    .accessibilityIdentifier("pronunciation-no-match")
                            }
                            Text(term).font(.title.bold()).multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    listenButton
                }
                if choices.count > 1 {
                    Menu(MacCopy.text("选择其他读法", "Other pronunciations")) {
                        ForEach(choices, id: \.self) { option in
                            Button { selectedReading = option } label: {
                                if option == value?.reading { Label(option, systemImage: "checkmark") }
                                else { Text(verbatim: option) }
                            }
                        }
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                    .accessibilityIdentifier("pronunciation-candidates")
                } else if reference != nil && value == nil {
                    Text(MacCopy.text("请切换语言或缩短选词范围。", "Try a different language or a shorter selection."))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 108)
            if let message = error ?? player.error { Text(message).foregroundStyle(.red).font(.callout) }
            HStack {
                Toggle(MacCopy.text("演讲时显示注音", "Show reading while speaking"), isOn: $showInPresentation)
                    .accessibilityIdentifier("pronunciation-show")
                Spacer()
                if let existing {
                    Button(role: .destructive) {
                        editor.change { $0.removePronunciation(existing.id) }
                        saveAndClose()
                    } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .help(MacCopy.text("移除注音", "Remove reading"))
                    .accessibilityLabel(MacCopy.text("移除注音", "Remove reading"))
                    .accessibilityIdentifier("pronunciation-remove")
                }
                Button(MacCopy.text("取消", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(MacCopy.text("保存", "Save")) {
                    guard let value else { return }
                    saving = true
                    Task {
                        if await editor.savePronunciation(value) { editor.reattachingReading = nil; didSave(value); dismiss() }
                        else { error = editor.actionError ?? editor.error }
                        saving = false
                    }
                }.buttonStyle(.borderedProminent).tint(MacStyle.accent).disabled(value == nil)
                    .keyboardShortcut(.defaultAction).accessibilityIdentifier("pronunciation-save")
            }
        }
        .padding(24).frame(width: 500)
        .disabled(saving)
        .task(id: kind) {
            let result = await PronunciationLookup.shared.reference(for: term, kind: kind)
            guard !Task.isCancelled, result.kind == kind else { return }
            reference = result
        }
        .onDisappear { player.stop() }
    }

    private var listenButton: some View {
        let color = scheme == .dark ? Color(red: 0.74, green: 0.72, blue: 1) : MacStyle.accent
        return Button {
            willPlay()
            player.play(term: term, kind: kind)
        } label: {
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(color)
                .frame(width: 38, height: 38)
                .background(color.opacity(scheme == .dark ? 0.18 : 0.10), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain).fixedSize()
        .accessibilityLabel(MacCopy.text("试听原词", "Listen to word"))
        .help(MacCopy.text("试听原词", "Listen to word"))
        .accessibilityIdentifier("pronunciation-listen")
    }
    private var contextText: String {
        let text = editor.document.text
        guard let selected = Range(range, in: text) else { return "" }
        let start = text.index(selected.lowerBound, offsetBy: -20, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(selected.upperBound, offsetBy: 20, limitedBy: text.endIndex) ?? text.endIndex
        return String(text[start..<end])
    }
    private func saveAndClose() {
        saving = true
        Task {
            if await editor.flush() { dismiss() } else { error = editor.error }
            saving = false
        }
    }
}

/// Use the manuscript's own ruby layout, including spacing for wide IPA and
/// wrapping at large selections. Only the selected word is in the text storage.
private struct PronunciationPreview: NSViewRepresentable {
    let value: Pronunciation
    private let maxWidth: CGFloat = 380

    func makeNSView(context: Context) -> NSTextView {
        let storage = NSTextStorage()
        let ruby = PronunciationLayoutManager()
        storage.addLayoutManager(ruby)
        let container = NSTextContainer(containerSize: NSSize(width: maxWidth, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        ruby.addTextContainer(container)
        let view = NSTextView(frame: .zero, textContainer: container)
        view.isEditable = false
        view.isSelectable = false
        view.drawsBackground = false
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        return view
    }

    func updateNSView(_ view: NSTextView, context: Context) {
        guard let ruby = view.layoutManager as? PronunciationLayoutManager else { return }
        var local = value
        local.span = TextSpan(NSRange(location: 0, length: value.term.utf16.count))
        let font = NSFont.systemFont(ofSize: 34, weight: .semibold)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byCharWrapping
        let word = NSMutableAttributedString(string: value.term, attributes: [
            .font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph
        ])
        ruby.configure([local], in: word, font: font, width: maxWidth)
        view.textStorage?.setAttributedString(word)
        view.textContainer?.containerSize.width = min(maxWidth, ceil(word.size().width) + 8)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextView, context: Context) -> CGSize? {
        guard let container = nsView.textContainer, let manager = nsView.layoutManager else { return nil }
        manager.ensureLayout(for: container)
        return CGSize(width: container.containerSize.width, height: ceil(manager.usedRect(for: container).height) + 2)
    }
}
