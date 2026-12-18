import OraloCore
import SwiftUI

struct ScriptMetricsView: View {
    let text: String
    var localeID: String = "zh-CN"
    var preferences = ReadingPreferencesStore.shared
    @State private var metrics = ScriptMetrics(text: "")
    private var counts: String {
        let chars = metrics.characters.formatted(), words = metrics.words.formatted()
        if metrics.words == 0 { return AppCopy.bilingual("\(chars) 字", "\(chars) characters") }
        if metrics.characters == 0 { return AppCopy.bilingual("\(words) 英文词", "\(words) words") }
        return AppCopy.bilingual("\(chars) 字 · \(words) 英文词", "\(chars) characters · \(words) words")
    }
    private var estimate: String {
        switch metrics.duration(preferences: preferences.value) {
        case .empty: return AppCopy.bilingual("添加正文后估算", "Add text for an estimate")
        case .underOneMinute: return AppCopy.bilingual("约 1 分钟以内", "Est. under 1 min")
        case .minutes(let value): return AppCopy.bilingual("约 \(value) 分钟", "Est. \(value) min")
        case .range(let low, let high): return AppCopy.bilingual("约 \(low)–\(high) 分钟", "Est. \(low)–\(high) min")
        }
    }
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { Text(counts); Label(estimate, systemImage: "clock") }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 4) { Text(counts); Label(estimate, systemImage: "clock") }
        }.font(.caption).foregroundStyle(.secondary)
            .accessibilityElement(children: .combine).accessibilityIdentifier("script-metrics")
            .task(id: localeID + "\u{0}" + text) {
                let content = text, language = localeID
                let value = await Task.detached(priority: .userInitiated) { ScriptMetrics(text: content, localeID: language) }.value
                guard !Task.isCancelled else { return }
                metrics = value
            }
    }
}

struct SpeakingEstimateSettings: View {
    var preferences = ReadingPreferencesStore.shared
    private func t(_ zh: String, _ en: String.LocalizationValue) -> String { AppCopy.bilingual(zh, en) }
    var body: some View {
        Form {
            Section {
                LabeledContent(t("中文", "Chinese"), value: t("\(Int(preferences.value.chineseCharactersPerMinute)) 字 / 分钟", "\(Int(preferences.value.chineseCharactersPerMinute)) characters / min"))
                Slider(value: Binding(get: { preferences.value.chineseCharactersPerMinute }, set: { value in preferences.update { $0.chineseCharactersPerMinute = value } }), in: 160...320, step: 10) {
                    Text(t("中文估算语速", "Chinese estimate pace"))
                }.accessibilityIdentifier("estimate-chinese-pace")
                LabeledContent(t("英文", "English"), value: t("\(Int(preferences.value.englishWordsPerMinute)) 词 / 分钟", "\(Int(preferences.value.englishWordsPerMinute)) words / min"))
                Slider(value: Binding(get: { preferences.value.englishWordsPerMinute }, set: { value in preferences.update { $0.englishWordsPerMinute = value } }), in: 100...220, step: 10) {
                    Text(t("英文估算语速", "English estimate pace"))
                }.accessibilityIdentifier("estimate-english-pace")
                LabeledContent(t("日语", "Japanese"), value: t("\(Int(preferences.value.japaneseCharactersPerMinute)) 字 / 分钟", "\(Int(preferences.value.japaneseCharactersPerMinute)) characters / min"))
                Slider(value: Binding(get: { preferences.value.japaneseCharactersPerMinute }, set: { value in preferences.update { $0.japaneseCharactersPerMinute = value } }), in: 160...600, step: 10) { Text(t("日语估算语速", "Japanese estimate pace")) }
                LabeledContent(t("韩语", "Korean"), value: t("\(Int(preferences.value.koreanSyllablesPerMinute)) 音节 / 分钟", "\(Int(preferences.value.koreanSyllablesPerMinute)) syllables / min"))
                Slider(value: Binding(get: { preferences.value.koreanSyllablesPerMinute }, set: { value in preferences.update { $0.koreanSyllablesPerMinute = value } }), in: 140...500, step: 10) { Text(t("韩语估算语速", "Korean estimate pace")) }
            }
            Section {
                Button(t("恢复默认估算", "Reset estimate pace")) {
                    preferences.update { $0.chineseCharactersPerMinute = 240; $0.englishWordsPerMinute = 140; $0.japaneseCharactersPerMinute = 320; $0.koreanSyllablesPerMinute = 280 }
                }
            }
        }.navigationTitle(t("预计演讲时长", "Speaking estimate")).navigationBarTitleDisplayMode(.inline)
    }
}

struct PresentationOptionsView: View {
    var preferences = ReadingPreferencesStore.shared
    @Environment(\.dismiss) private var dismiss
    private func t(_ zh: String, _ en: String.LocalizationValue) -> String { AppCopy.bilingual(zh, en) }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(t("左右镜像", "Mirror text"), isOn: Binding(get: { preferences.value.mirrorsText }, set: { value in preferences.update { $0.mirrorsText = value } }))
                        .accessibilityIdentifier("mirror-text")
                    Text(t("接着讲，自在一点。", "Your words. Your pace."))
                        .font(.title2.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 20)
                        .scaleEffect(x: preferences.value.mirrorsText ? -1 : 1, y: 1)
                        .accessibilityLabel(t("镜像效果预览", "Mirror preview"))
                }
            }.navigationTitle(t("演讲选项", "Presentation options")).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(t("完成", "Done")) { dismiss() }.accessibilityIdentifier("close-presentation-options") } }
        }.tint(OraloStyle.readingAccent)
    }
}
