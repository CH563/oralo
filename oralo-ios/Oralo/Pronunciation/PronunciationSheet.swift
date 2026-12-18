import OraloCore
import SwiftUI

struct PronunciationRequest: Identifiable {
    let id = UUID()
    let span: TextSpan
    let term: String
    let language: ScriptLanguage?
    let context: String
    var existing: Pronunciation?
}

struct PronunciationSheet: View {
    let request: PronunciationRequest
    let save: (Pronunciation) async -> String?
    let remove: (UUID) async -> String?
    @State private var draft: PronunciationDraft
    @State private var saving = false
    @State private var error: String?
    @State private var player = PronunciationPlayer()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize

    init(request: PronunciationRequest, save: @escaping (Pronunciation) async -> String?, remove: @escaping (UUID) async -> String?) {
        self.request = request; self.save = save; self.remove = remove
        _draft = State(initialValue: PronunciationDraft(term: request.term, language: request.language, existing: request.existing))
    }

    private func t(_ zh: String, _ en: String.LocalizationValue) -> String { PronunciationCopy.text(zh, en) }

    var body: some View {
        let value = draft.value(id: request.existing?.id ?? request.id, span: request.span, context: request.context)
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    preview(value)
                    if let message = error ?? player.error {
                        Text(message).font(.callout).foregroundStyle(.red)
                            .accessibilityIdentifier("pronunciation-error")
                    }
                    Divider()
                    HStack(spacing: 16) {
                        Toggle(t("演讲时显示", "Show while speaking"), isOn: $draft.showInPresentation)
                            .accessibilityIdentifier("pronunciation-show")
                        if let existing = request.existing {
                            Button(role: .destructive) {
                                commit { await remove(existing.id) }
                            } label: {
                                Label(t("删除这处读音", "Remove this reading"), systemImage: "trash")
                                    .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                            }
                            .accessibilityIdentifier("pronunciation-remove")
                        }
                    }
                    .frame(minHeight: 44)
                }
                .padding(.horizontal, 24).padding(.vertical, 12)
                .disabled(saving)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(OraloStyle.canvas)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("取消", "Cancel"), systemImage: "xmark") { player.stop(); dismiss() }
                        .accessibilityIdentifier("pronunciation-cancel").disabled(saving)
                }
                ToolbarItem(placement: .principal) { languageMenu.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? t("保存中…", "Saving…") : t("保存", "Save")) {
                        if let value { commit { await save(value) } }
                    }
                    .disabled(value == nil || saving)
                    .accessibilityIdentifier("pronunciation-save")
                }
            }
        }
        .tint(OraloStyle.readingAccent)
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(300), .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(saving)
        .task(id: draft.kind) {
            let result = await PronunciationLookup.shared.reference(for: request.term, kind: draft.kind)
            guard !Task.isCancelled else { return }
            draft.apply(result)
        }
        .onChange(of: scenePhase) { _, phase in if phase != .active { player.stop() } }
        .onDisappear { player.stop() }
    }

    private var languageMenu: some View {
        Menu {
            ForEach(Pronunciation.Kind.allCases, id: \.self) { option in
                Button {
                    guard option != draft.kind else { return }
                    player.stop()
                    error = nil
                    draft.changeKind(option)
                } label: {
                    if option == draft.kind { Label(PronunciationCopy.label(option), systemImage: "checkmark") }
                    else { Text(PronunciationCopy.label(option)) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(PronunciationCopy.label(draft.kind)).font(.headline).lineLimit(1).minimumScaleFactor(0.75)
                Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .frame(minHeight: 44)
        }
        .accessibilityIdentifier("pronunciation-kind")
    }

    private func preview(_ value: Pronunciation?) -> some View {
        let choices = draft.choices
        return VStack(spacing: 6) {
            HStack(spacing: 18) {
                if let value {
                    VStack(spacing: 2) {
                        Text(verbatim: value.reading).font(.callout.weight(.medium)).foregroundStyle(OraloStyle.readingAccent)
                        Text(verbatim: value.term).font(.largeTitle.bold())
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: value.term))
                    .accessibilityValue(Text(verbatim: value.reading))
                    .accessibilityAddTraits(.isStaticText)
                    .accessibilityIdentifier("pronunciation-preview")
                } else {
                    VStack(spacing: 4) {
                        if draft.reference == nil {
                            ProgressView().accessibilityLabel(t("查找中…", "Looking up…"))
                        } else {
                            Text(t("未找到读音", "No reading found")).font(.callout).foregroundStyle(.secondary)
                                .accessibilityIdentifier("pronunciation-no-match")
                        }
                        Text(verbatim: request.term).font(.largeTitle.bold())
                    }
                }
                listenButton
            }
            if choices.count > 1 {
                Menu {
                    ForEach(choices, id: \.self) { option in
                        Button {
                            player.stop()
                            draft.choose(option)
                        } label: {
                            if option == value?.reading { Label(option, systemImage: "checkmark") }
                            else { Text(verbatim: option) }
                        }
                    }
                } label: {
                    Text(t("选择其他读法", "Other pronunciations")).font(.subheadline).frame(minHeight: 44)
                }
                .accessibilityIdentifier("pronunciation-candidates")
            } else if draft.reference != nil && value == nil {
                Text(t("请切换语言或缩短选词范围。", "Try a different language or a shorter selection."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: 124)
    }

    private var listenButton: some View {
        Button {
            if player.playing { player.stop() }
            else { player.play(request.term, language: draft.kind.language.rawValue) }
        } label: {
            Image(systemName: player.playing ? "stop.fill" : "speaker.wave.2.fill")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(OraloStyle.readingAccent)
                .frame(width: 46, height: 46)
                .background(OraloStyle.readingAccent.opacity(0.13), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain).fixedSize()
        .accessibilityLabel(player.playing ? t("停止试听", "Stop listening") : t("试听原词", "Listen to word"))
        .accessibilityValue(AppCopy.text(player.playing ? "Playing" : "Stopped"))
        .accessibilityIdentifier("pronunciation-listen")
    }

    private func commit(_ action: @escaping () async -> String?) {
        player.stop(); saving = true; error = nil
        Task {
            error = await action(); saving = false
            if error == nil { dismiss() }
        }
    }
}
