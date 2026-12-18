import SwiftUI
import OraloServices
import OraloCore

struct EditorPane: View {
    @Bindable var editor: ScriptEditorModel
    let model: MacAppModel
    @State private var headerMode = ManuscriptHeaderMode.expanded
    @State private var expandedHeight: CGFloat = 136
    private let compactHeight: CGFloat = 48
    private var compact: Bool { headerMode.isCompact }
    private var editorInsets: AnimatablePair<CGFloat, CGFloat> {
        let margin = expandedHeight - compactHeight
        return AnimatablePair(headerMode == .editing ? 0 : margin,
                              headerMode == .manuallyExpanded ? margin + ManuscriptTextView.edgeInset : 0)
    }
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selection: ReadingSelection?
    private var canvas: Color { MacStyle.canvas(model.preferences.colorScheme ?? scheme) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.passageNotice != nil || editor.reattachingReading != nil || model.reviewContext != nil {
                EditorReviewBanner(model: model, editor: editor).padding(.horizontal, 28).padding(.top, 12)
            }
            // During a gesture only the overlay moves. The first line's leading
            // space scrolls away with the document, leaving the scroll track fixed.
            EditorTransition(amount: editorInsets) { insets in
                ManuscriptEditor(editor: editor, alignment: model.preferences.textAlignment, headerMode: $headerMode,
                                 topInset: insets.first, selectionClearance: insets.second) {
                    selection = ReadingSelection(range: $0, replacing: editor.reattachingReading)
                }
            }
            .animation(OraloMotion.reflow(reduceMotion: reduceMotion), value: headerMode)
            .overlay(alignment: .bottom) {
                edgeFade(from: .bottom, to: .top, height: 12)
                VStack(spacing: 0) {
                    edgeFade(from: .bottom, to: .top, height: ManuscriptTextView.edgeInset - 24)
                    Text(MacCopy.text("选中词语，右键添加注音。", "Select a word, then right-click to add a reading."))
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).frame(height: 24)
                        .background(canvas).padding(.horizontal, 24)
                }
                .opacity(compact ? 0 : 1)
                .allowsHitTesting(false).accessibilityHidden(compact)
                .animation(OraloMotion.transition(reduceMotion: reduceMotion), value: compact)
            }
            .padding(.horizontal, 4)
            .padding(.top, compactHeight)
            .overlay(alignment: .top) { header }
            if let error = editor.error ?? editor.actionError {
                Text(error).font(.callout).foregroundStyle(.red).textSelection(.enabled).padding(.horizontal, 28)
            }
        }
        .background(canvas)
        .oraloActionStyle()
    }

    private var header: some View {
        EditorTransition(amount: CGFloat(compact ? 1 : 0)) { progress in
            header(progress: progress)
        }
        .animation(OraloMotion.reflow(reduceMotion: reduceMotion), value: compact)
    }

    private func header(progress: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                TextField(MacCopy.text("讲稿标题", "Script title"), text: Binding(get: { editor.document.title }, set: { value in editor.change { $0.title = value } }))
                    .font(.system(size: 28, weight: .bold)).textFieldStyle(.plain).accessibilityIdentifier("script-title")
                EditorStatus(editor: editor, preferences: model.preferences)
            }
            ViewThatFits(in: .horizontal) {
                editorControls(narrow: false)
                editorControls(narrow: true)
            }
        }
        .padding(.top, 24).padding(.bottom, 12)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { expandedHeight = $0 }
        .disabled(compact).allowsHitTesting(!compact).accessibilityHidden(compact)
        .opacity(max(0, 1 - 2 * progress))
        .offset(y: -16 * progress)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: expandedHeight - (expandedHeight - compactHeight) * progress, alignment: .top)
        .clipped()
        .overlay(alignment: .top) {
            editorControls(narrow: true, collapsed: true)
                .frame(height: compactHeight)
                .opacity(max(0, 2 * progress - 1))
                .disabled(!compact).allowsHitTesting(compact).accessibilityHidden(!compact)
        }
        .padding(.horizontal, 6)
        .background(canvas)
        .padding(.horizontal, 22)
        .overlay(alignment: .bottom) {
            edgeFade(from: .top, to: .bottom, height: 24).offset(y: 22)
        }
    }

    @ViewBuilder private func edgeFade(from start: UnitPoint, to end: UnitPoint, height: CGFloat) -> some View {
        if !reduceTransparency {
            // Stop inside the text inset, leaving the first/last lines and scroller clear.
            LinearGradient(colors: [canvas, canvas.opacity(0)], startPoint: start, endPoint: end)
                .frame(height: height).padding(.horizontal, 18)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private func editorControls(narrow: Bool, collapsed: Bool = false) -> some View {
        HStack(spacing: 8) {
            if collapsed {
                Button { headerMode = .manuallyExpanded } label: {
                    HStack(spacing: 6) {
                        Text(editor.document.libraryTitle).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(MacCopy.text("展开讲稿工具", "Show controls"))
                .accessibilityHint(MacCopy.text("展开讲稿工具", "Show controls"))
                .accessibilityIdentifier("expand-editor-controls")
                Spacer(minLength: 8)
            } else {
                Picker(MacCopy.text("演讲语言", "Speech language"), selection: Binding(get: { editor.document.localeID }, set: { value in
                    editor.change { $0.localeID = value }
                })) {
                    Text("普通话").tag("zh-CN")
                    Text("English (US)").tag("en-US")
                    Text("日本語").tag("ja-JP")
                    Text("한국어").tag("ko-KR")
                }.labelsHidden().frame(width: narrow ? 108 : 132, alignment: .leading)
                    .accessibilityIdentifier("speech-language")
                    .help(MacCopy.text("演讲语言", "Speech language"))
            }
            Button(action: model.readAloud) {
                HStack(spacing: 4) {
                    Image(systemName: "headphones").foregroundStyle(scheme == .dark ? Color.primary : MacStyle.accent)
                    if !collapsed { Text(MacCopy.text("试听", "Read aloud")) }
                }
            }
            .fixedSize()
            .disabled(!model.canReadAloud)
            .accessibilityLabel(MacCopy.text("试听", "Read aloud"))
            .help(MacCopy.text("试听讲稿", "Read aloud"))
            .accessibilityIdentifier("open-read-aloud")
            if !collapsed { Spacer(minLength: 12) }
            ManuscriptAlignmentPicker(preferences: model.preferences)
            Button {
                let range = editor.selectedRange
                if (try? editor.document.pronunciationSelection(range)) != nil { selection = ReadingSelection(range: range, replacing: editor.reattachingReading) }
            } label: {
                if narrow { Image(systemName: "character.phonetic") }
                else { Label(MacCopy.text("读音", "Pronunciation"), systemImage: "character.phonetic") }
            }.fixedSize().foregroundStyle(Color(nsColor: .labelColor))
                .accessibilityLabel(MacCopy.text("读音", "Pronunciation"))
                .help(MacCopy.text("先选中正文中的词语，也可右键添加读音。", "Select a word in the script, or right-click to add its reading."))
                .disabled((try? editor.document.pronunciationSelection(editor.selectedRange)) == nil)
                .accessibilityIdentifier("open-pronunciation")
            Button { editor.undo() } label: { Image(systemName: "arrow.uturn.backward").foregroundStyle(Color(nsColor: .labelColor)) }
                .disabled(editor.history.isEmpty)
                .help(MacCopy.text("撤销", "Undo")).accessibilityLabel(MacCopy.text("撤销", "Undo"))
            Button { Task { _ = await editor.flush() } } label: {
                if collapsed {
                    Image(systemName: editor.dirty ? "square.and.arrow.down" : "checkmark.circle")
                        .foregroundStyle(editor.dirty ? MacStyle.accent : Color(nsColor: .labelColor))
                } else {
                    Text(MacCopy.text("保存", "Save"))
                }
            }
            .fixedSize().accessibilityIdentifier("save-script")
            .accessibilityLabel(MacCopy.text("保存", "Save")).help(MacCopy.text("保存", "Save"))
        }
    }

}

/// Interpolate in SwiftUI so the hosted AppKit editor receives each intermediate
/// inset and the two title sizes never draw on top of each other.
private struct EditorTransition<Value: VectorArithmetic, Content: View>: View, Animatable {
    var amount: Value
    let content: (Value) -> Content
    var animatableData: Value {
        get { amount }
        set { amount = newValue }
    }
    var body: some View { content(amount) }
}

private struct EditorStatus: View {
    let editor: ScriptEditorModel
    let preferences: MacPreferences
    @State private var counts: ScriptMetrics?
    private struct Manuscript: Equatable, Sendable {
        let text: String
        let localeID: String
    }

    var body: some View {
        let manuscript = Manuscript(text: editor.document.text, localeID: editor.document.localeID)
        let status = Label(editor.saving ? MacCopy.text("正在保存…", "Saving…") : editor.dirty ? MacCopy.text("等待保存", "Unsaved changes") : MacCopy.text("已保存在本机", "Saved on this Mac"),
                           systemImage: editor.dirty ? "circle.dotted" : "checkmark.circle")
            .accessibilityIdentifier("save-status")
        let metrics = Text(counts.map { MacCopy.metrics($0, preferences: preferences) } ?? "")
            .accessibilityIdentifier("script-metrics")
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { status; metrics }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 4) { status; metrics }
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout).foregroundStyle(.secondary)
        .task(id: manuscript) {
            if counts != nil {
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            }
            let updated = await Task.detached(priority: .utility) {
                ScriptMetrics(text: manuscript.text, localeID: manuscript.localeID)
            }.value
            guard !Task.isCancelled else { return }
            counts = updated
        }
    }
}
