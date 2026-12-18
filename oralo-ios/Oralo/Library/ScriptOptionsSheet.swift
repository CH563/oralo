import OraloCore
import SwiftUI

struct ScriptOptionsSheet: View {
    enum Action {
        case listen, rehearse, floating, manual, history
        case sentences, rebuild, pronunciations, original, undo, save
    }

    let editor: ScriptEditorModel
    let showingSentences: Bool
    let choose: (Action) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    private var detents: Set<PresentationDetent> {
        if typeSize > .large { return [.large] }
        return [.height(editor.document.hasCustomLayout ? 616 : 564), .large]
    }

    var body: some View {
        NavigationStack {
            List {
                quickActions
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                Section {
                    language
                    row(.manual, AppCopy.bilingual("手动开讲", "Start manually"), "hand.point.up.left", "start-manual")
                    row(.history, AppCopy.bilingual("讲稿记录", "Script records"), "clock.arrow.circlepath", "rehearsal-history")
                }
                Section {
                    row(.pronunciations, AppCopy.bilingual("读音标注", "Pronunciations"), "character.phonetic", "manage-pronunciations")
                    row(.sentences, showingSentences ? AppCopy.bilingual("返回正文", "Back to text") : AppCopy.bilingual("分句排版", "Sentence layout"),
                        showingSentences ? "doc.text" : "text.alignleft", "toggle-sentences")
                    if editor.document.hasCustomLayout {
                        row(.rebuild, AppCopy.bilingual("重新自动分句", "Rebuild sentence layout"), "arrow.triangle.2.circlepath", "rebuild-sentences")
                    }
                    row(.original, AppCopy.bilingual("查看原稿", "View original"), "doc", "view-original")
                    ShareLink(item: editor.document.text) {
                        optionLabel(AppCopy.bilingual("导出正文", "Export text"), symbol: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("export-script")
                }
            }
            .listSectionSpacing(16)
            .scrollContentBackground(.hidden)
            .background(OraloStyle.canvas)
            .navigationTitle(AppCopy.bilingual("讲稿选项", "Script options"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("close-script-options")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button(AppCopy.bilingual("撤销修改", "Undo"), systemImage: "arrow.uturn.backward") { choose(.undo) }
                        .disabled(editor.history.isEmpty)
                        .accessibilityIdentifier("undo-edit")
                    Button(AppCopy.bilingual("保存", "Save")) { choose(.save) }
                        .accessibilityIdentifier("save-script")
                }
            }
        }
        .presentationDetents(detents)
        .presentationDragIndicator(.visible)
    }

    private var language: some View {
        Picker(selection: Binding(get: { editor.document.localeID }, set: { locale in
            editor.change { $0.localeID = locale }
        })) {
            Text("Mandarin").tag("zh-CN")
            Text("English (US)").tag("en-US")
            Text("日本語").tag("ja-JP")
            Text("한국어").tag("ko-KR")
        } label: {
            Label(AppCopy.bilingual("识别语言", "Speech language"), systemImage: "globe")
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("editor-speech-language")
    }

    private func row(_ action: Action, _ title: String, _ symbol: String, _ identifier: String) -> some View {
        Button { choose(action) } label: {
            optionLabel(title, symbol: symbol)
        }
        .accessibilityIdentifier(identifier)
    }

    private func optionLabel(_ title: String, symbol: String) -> some View {
        Label { Text(title).foregroundStyle(Color.primary) } icon: { Image(systemName: symbol) }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
    }

    private var quickActions: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 6))
        return layout {
            quickAction(.listen, AppCopy.bilingual("试听", "Read aloud"), "headphones", "open-read-aloud")
                .disabled(editor.document.segments.isEmpty)
            quickAction(.rehearse, AppCopy.bilingual("排练", "Rehearse"), "mic", "rehearse-script")
            quickAction(.floating, AppCopy.bilingual("小窗提词", "Floating prompt"), "pip", "open-floating-prompt")
        }
        .buttonStyle(.plain)
    }

    private func quickAction(_ action: Action, _ title: String, _ symbol: String, _ identifier: String) -> some View {
        Button { choose(action) } label: {
            if typeSize.isAccessibilitySize {
                Label(title, systemImage: symbol)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
            } else {
                VStack(spacing: 7) {
                    Image(systemName: symbol).font(.title2.weight(.medium))
                        .frame(width: 48, height: 48)
                        .foregroundStyle(OraloStyle.readingAccent)
                        .background(OraloStyle.readingAccent.opacity(0.10), in: .circle)
                    Text(title).font(.footnote.weight(.medium))
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                .contentShape(.rect)
            }
        }
        .accessibilityIdentifier(identifier)
    }
}
