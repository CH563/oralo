import OraloCore
import SwiftUI
import OraloServices

struct ScriptEditorHost: View {
    @State private var editor: ScriptEditorModel
    init(document: ScriptDocument, library: ScriptLibraryStore) {
        _editor = State(initialValue: ScriptEditorModel(document: document, library: library))
    }
    var body: some View { ScriptEditorView(editor: editor) }
}

struct ScriptEditorView: View {
    @Bindable var editor: ScriptEditorModel
    var embedded = false
    @State private var section = Section.text
    @State private var originalVisible = false
    @State private var resetLayout = false
    @State private var estimateVisible = false
    @State private var splitSegment: ScriptSegment?
    @State private var presentation: SessionPresentation?
    @State private var readiness: ReadinessRequest?
    @State private var pendingPresentation: SessionPresentation?
    @State private var historyVisible = false
    @State private var rehearseAfterDismiss = false
    @State private var reviewFocus: ScriptTextFocus?
    @State private var reviewNotice: String?
    @State private var preparing = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editingText = false
    @FocusState private var editingTitle: Bool
    @State private var scrolledCompact = false
    @State private var headerTravel = EditorHeaderTravel()
    @State private var headerHeight: CGFloat = 0
    @State private var hintHeight: CGFloat = 0
    @State private var sentenceTracker = ScrollChromeTracker()
    @State private var draggingSentences = false
    @State private var sentenceDragStart = CGFloat.zero
    private var typing: Bool { editingText || editingTitle }
    private var controlsCollapsed: Bool { scrolledCompact || typing }
    private var topReserve: CGFloat { editingText ? 0 : headerHeight }
    private var bottomReserve: CGFloat { typing ? 0 : hintHeight }
    @State private var optionsVisible = false
    @State private var pendingOption: ScriptOptionsSheet.Action?
    @State private var readAloud = false
    @State private var selectedTextRange = NSRange(location: 0, length: 0)
    @State private var readingPanel: ReadingPanel?
    @State private var reattaching: UUID?
    @State private var removedReading = false
    @State private var pronunciationReview: PronunciationReviewRequest?
    @State private var pendingPronunciationReview: PronunciationReviewRequest?

    private enum ReadingPanel: Identifiable {
        case list, edit(PronunciationRequest)
        var id: String { switch self { case .list: "list"; case .edit(let request): request.id.uuidString } }
    }
    private func t(_ zh: String, _ en: String.LocalizationValue) -> String { PronunciationCopy.text(zh, en) }
    private enum Section: String, CaseIterable { case text = "Text", sentences = "Sentences" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            editorNotices
            ZStack(alignment: .top) {
                ZStack {
                    if section == .text { textEditor.transition(.opacity).zIndex(1) }
                    else { sentenceScrollView.transition(.opacity) }
                }
                .clipped()
                .animation(OraloMotion.transition(reduceMotion: reduceMotion), value: section)
                // Keep the viewport and scroll indicator fixed throughout a drag.
                // Keep header buttons above the native text view for hit testing.
                topControls.zIndex(2)
            }
            .overlay(alignment: .bottom) { bottomControls }
            .clipped()
            .onChange(of: section) {
                headerTravel.track(0, height: headerHeight)
                scrolledCompact = false
            }
        }
        .frame(maxWidth: 820)
        .frame(maxWidth: .infinity)
        .disabled(preparing)
        .background { OraloStyle.canvas.ignoresSafeArea() }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(t("备稿", "Prepare")).navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .principal) {
                if controlsCollapsed && !editingTitle {
                    Button(action: revealControls) {
                        HStack(spacing: 5) {
                            Text(editor.document.localizedTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(t("展开讲稿工具", "Show script controls"))
                    .accessibilityValue(editor.document.localizedTitle)
                    .accessibilityIdentifier("expand-editor-controls")
                } else {
                    Text(t("备稿", "Prepare")).font(.headline)
                }
            }
            if !embedded {
            ToolbarItem(placement: .topBarLeading) {
                Button("Scripts", systemImage: "chevron.left") {
                    editingText = false; preparing = true
                    Task {
                        defer { preparing = false }
                        if await editor.flush(finalizeOriginal: true) { dismiss() }
                    }
                }.accessibilityIdentifier("back-to-library").disabled(preparing)
            }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(t("讲稿选项", "Script options"), systemImage: "ellipsis") {
                    editingText = false
                    editingTitle = false
                    optionsVisible = true
                }
                .labelStyle(.iconOnly)
                .accessibilityIdentifier("script-options")
                .disabled(preparing)
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { editingText = false; editingTitle = false }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !typing { startActions.frame(maxWidth: 820).frame(maxWidth: .infinity).transition(.opacity) }
        }
        .sheet(isPresented: $optionsVisible, onDismiss: {
            guard let action = pendingOption else { return }
            pendingOption = nil
            perform(action)
        }) {
            ScriptOptionsSheet(editor: editor, showingSentences: section == .sentences) { action in
                // Change the page under the outgoing sheet, ready for the next tap.
                switch action {
                case .sentences, .undo, .save: perform(action)
                default: pendingOption = action
                }
                optionsVisible = false
            }
        }
        .sheet(item: $readingPanel) { panel in
            switch panel {
            case .list: pronunciationList
            case .edit(let request):
                PronunciationSheet(request: request, save: { value in
                    let success = await editor.savePronunciation(value)
                    if success { reattaching = nil; removedReading = false }
                    return success ? nil : editor.error ?? editor.actionError ?? t("保存失败，请重试。", "Could not save. Try again.")
                }, remove: { id in
                    editor.change { $0.removePronunciation(id) }
                    let success = await editor.flush()
                    if success { removedReading = true }
                    return success ? nil : editor.error
                })
            }
        }
        .fullScreenCover(isPresented: $readAloud) {
            ScriptReadAloudView(document: editor.document, selection: selectedTextRange,
                                canvas: OraloStyle.canvas, beforePlaying: { editor.library.floating.end() }) { snapshot, position in
                PresentationScript(cues: snapshot.cues, confirmed: position, position: position,
                                   pauseAfter: snapshot.pauseAfter, pronunciations: snapshot.pronunciations)
            }
            .preferredColorScheme(editor.library.preferences.value.appearance.colorScheme)
        }
        .sheet(isPresented: $originalVisible) { originalSheet }
        .sheet(item: $splitSegment) { segment in
            SplitSentenceView(segment: segment) { offset in editor.split(segment.id, at: offset) }
        }
        .confirmationDialog("Rebuild sentence layout?", isPresented: $resetLayout, titleVisibility: .visible) {
            Button("Rebuild and edit text") { editor.change { $0.rebuildSentences() }; section = .text }
            Button("Cancel", role: .cancel) { }
        } message: { Text("This resets your manual splits and pause marks. Your words and original stay intact, and you can undo the change.") }
        .alert("Check your script", isPresented: Binding(get: { editor.actionError != nil }, set: { if !$0 { editor.actionError = nil } })) {
            Button("OK", role: .cancel) { editor.actionError = nil }
        } message: { Text(editor.actionError ?? "") }
        .sheet(item: $readiness, onDismiss: {
            if let pendingPresentation { presentation = pendingPresentation; self.pendingPresentation = nil }
        }) { request in
            ReadinessView(request: request) { mode, backend in
                do {
                    pendingPresentation = try SessionPresentation(document: request.document, kind: request.kind, mode: mode,
                                                                  backend: backend, store: editor.library.rehearsals)
                    readiness = nil
                } catch { editor.actionError = AppCopy.error(error) }
            }
        }
        .sheet(isPresented: historyBinding(pad: false), onDismiss: resumeRehearsalRequest) { history }
        .fullScreenCover(isPresented: historyBinding(pad: true), onDismiss: resumeRehearsalRequest) { history }
        .fullScreenCover(item: $presentation, onDismiss: resumeRehearsalRequest) { request in
            RehearsalFlowView(request: request, current: editor.document, edit: editReviewedPassage, checkPronunciation: beginPronunciationReview) {
                rehearseAfterDismiss = true; presentation = nil
            }
        }
        .sheet(item: $pronunciationReview, onDismiss: resumeRehearsalRequest) { request in
            PronunciationReviewView(editor: editor, request: request) {
                rehearseAfterDismiss = true; pronunciationReview = nil
            }
        }
        .sheet(isPresented: $estimateVisible) {
            NavigationStack { SpeakingEstimateSettings().toolbar { ToolbarItem(placement: .confirmationAction) {
                Button(t("完成", "Done")) { estimateVisible = false }
            } } }
        }
        .onDisappear { Task { _ = await editor.flush(finalizeOriginal: true) } }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { Task { _ = await editor.flush() } }
        }
    }

    private var topControls: some View {
        ZStack(alignment: .top) {
            if !editingText {
                editorHeader
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(OraloStyle.canvas.padding(.trailing, 6).allowsHitTesting(false))
                    .overlay(alignment: .bottom) { EditorFade(top: true, height: 16).offset(y: 16) }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
                    .modifier(SlidingEditorHeader(travel: headerTravel, height: headerHeight,
                                                   progress: headerTravel.pinned || editingTitle ? 0 : 1))
                    .animation(OraloMotion.reflow(reduceMotion: reduceMotion), value: headerTravel.pinned)
                    .accessibilityHidden(scrolledCompact && !editingTitle)
                    .transition(.opacity)
            }
            EditorFade(top: true, height: typing ? 18 : 28)
                .opacity(controlsCollapsed && !editingTitle ? 1 : 0)
                .animation(OraloMotion.feedback(reduceMotion: reduceMotion), value: controlsCollapsed)
        }
        .animation(OraloMotion.transition(reduceMotion: reduceMotion), value: editingText)
    }

    private var editorHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField(t("讲稿标题", "Script title"), text: Binding(get: { editor.document.title }, set: { value in editor.change { $0.title = value } }))
                .font(editingTitle ? .title3.bold() : .largeTitle.bold())
                .focused($editingTitle)
                .accessibilityIdentifier("script-title")
                .accessibilityHidden(scrolledCompact && !editingTitle)
            if !editingTitle {
                saveStatus
                Button { editingText = false; estimateVisible = true } label: {
                    ScriptMetricsView(text: editor.document.text, localeID: editor.document.localeID)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityHint(t("调整预计时长的语速", "Adjust the pace used for this estimate"))
                .accessibilityIdentifier("edit-speaking-estimate")
                .accessibilityHidden(scrolledCompact)
                if editor.document.layoutNeedsReview {
                    HStack(alignment: .top) {
                        Label(t("分句和停顿需要检查", "Check sentence breaks and pauses"), systemImage: "text.badge.checkmark")
                        Spacer(minLength: 4)
                        Button(section == .text ? t("查看", "Review") : t("已检查", "Checked")) {
                            if section == .text { editingText = false; section = .sentences }
                            else { editor.change { $0.confirmLayout() } }
                        }.fixedSize().accessibilityIdentifier("check-sentence-layout")
                    }.font(.footnote).foregroundStyle(OraloStyle.readingAccent)
                }
            }
        }
        .padding(.horizontal, 24).padding(.top, editingTitle ? 4 : 16)
    }

    @ViewBuilder private var editorNotices: some View {
        if reviewNotice != nil || reattaching != nil || editor.error != nil {
            VStack(alignment: .leading, spacing: 8) {
                if let reviewNotice {
                    Label(reviewNotice, systemImage: reviewFocus == nil ? "clock.arrow.circlepath" : "scope")
                        .font(.footnote).foregroundStyle(OraloStyle.readingAccent).accessibilityIdentifier("review-edit-location")
                }
                if reattaching != nil {
                    HStack {
                        Text(t("选择新的字词，再点「读音」重新定位。", "Select the new word, then choose Pronunciation."))
                        Button(t("取消", "Cancel")) { reattaching = nil }
                    }.font(.footnote).foregroundStyle(.secondary)
                }
                if let error = editor.error {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(error).font(.footnote)
                        Button(t("重试保存", "Retry save")) { Task { _ = await editor.flush() } }
                        ShareLink(item: editor.document.text) { Label(t("导出正文", "Export text"), systemImage: "square.and.arrow.up") }
                    }.foregroundStyle(.orange).accessibilityIdentifier("save-error")
                }
            }.padding(.horizontal, 24)
        }
    }

    private func perform(_ action: ScriptOptionsSheet.Action) {
        switch action {
        case .listen: readAloud = true
        case .rehearse: start(editor.library.preferences.value.followsVoice ? .voice : .manual, kind: .rehearsal)
        case .manual: start(.manual)
        case .floating: startFloating()
        case .history: historyVisible = true
        case .pronunciations: readingPanel = .list
        case .rebuild: resetLayout = true
        case .original: originalVisible = true
        case .sentences: section = section == .text ? .sentences : .text
        case .undo: editor.undo(); removedReading = false
        case .save: Task { _ = await editor.flush(finalizeOriginal: true) }
        }
    }

    private func revealControls() {
        headerTravel.pinned = headerTravel.distance > 0
        editingText = false; editingTitle = false; scrolledCompact = false
    }

    private func handleScroll(_ intent: ScrollChromeTracker.Intent) {
        guard !typing else { return }
        let compact = intent == .collapse
        headerTravel.pinned = !compact && headerTravel.distance > 0
        if scrolledCompact != compact { scrolledCompact = compact }
    }

    private var sentenceScrollView: some View {
        ScrollView {
            sentenceLayout.padding(24).padding(.top, topReserve).padding(.bottom, 16)
        }
            .accessibilityIdentifier("sentence-scroll")
            .onScrollGeometryChange(for: EditorScrollPosition.self) { geometry in
                EditorScrollPosition(offset: geometry.contentOffset.y + geometry.contentInsets.top,
                    limit: max(0, geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom - geometry.containerSize.height),
                    height: geometry.containerSize.height)
            } action: { previous, position in
                headerTravel.track(position.offset, height: headerHeight)
                guard draggingSentences else { return }
                // Header/keyboard reflow is not a change in the user's scroll direction.
                guard abs(previous.height - position.height) < 0.5 else {
                    sentenceTracker.begin(); sentenceDragStart = position.offset; return
                }
                if let intent = sentenceTracker.update(translation: sentenceDragStart - position.offset,
                    offset: position.offset, limit: position.limit) {
                    handleScroll(intent)
                }
            }
            .onScrollPhaseChange { _, phase, context in
                draggingSentences = phase == .interacting
                if draggingSentences {
                    sentenceTracker.begin()
                    sentenceDragStart = context.geometry.contentOffset.y + context.geometry.contentInsets.top
                }
            }
    }

    private var saveStatus: some View {
        HStack(spacing: 6) {
            Image(systemName: editor.error != nil ? "exclamationmark.circle" : editor.saving ? "arrow.triangle.2.circlepath" : editor.dirty ? "circle.dotted" : "checkmark.circle")
            Text(editor.error != nil ? t("未保存", "Not saved") : editor.saving ? t("保存中…", "Saving…") : editor.dirty ? t("等待保存…", "Waiting to save…") : t("已保存", "Saved on this device"))
                .accessibilityIdentifier("save-status")
            if !editor.document.pronunciations.isEmpty {
                Button(t("· \(editor.document.pronunciations.count) 处读音", "· \(editor.document.pronunciations.count) readings")) {
                    editingText = false; readingPanel = .list
                }.accessibilityIdentifier("pronunciation-count")
            }
            if editor.document.pronunciations.contains(where: \.needsReview) {
                Text(t("待核对", "Needs review")).foregroundStyle(.orange).accessibilityIdentifier("reading-needs-review")
            }
            Spacer(minLength: 0)
            if removedReading {
                Button(t("撤销删除", "Undo removal")) { editor.undo(); removedReading = false }
                    .accessibilityIdentifier("undo-pronunciation-removal")
            }
        }.font(.caption).foregroundStyle(editor.error == nil ? Color.secondary : .orange)
    }

    private func historyBinding(pad: Bool) -> Binding<Bool> {
        Binding(get: { historyVisible && (UIDevice.current.userInterfaceIdiom == .pad) == pad },
                set: { historyVisible = $0 })
    }
    private var history: some View {
        RehearsalHistoryView(store: editor.library.rehearsals, current: editor.document, edit: editReviewedPassage, checkPronunciation: beginPronunciationReview) {
            rehearseAfterDismiss = true; historyVisible = false
        }
    }

    private var textEditor: some View {
        PronunciationTextEditor(document: editor.document, editing: $editingText,
                                change: editor.changeText, edit: editor.editText, selectReading: selectReading,
                                focus: reviewFocus, selectionChanged: { selectedTextRange = $0 },
                                compositionChanged: editor.compositionChanged,
                                scrollIntent: handleScroll, topReserve: topReserve, bottomReserve: bottomReserve,
                                headerPinned: headerTravel.pinned || editingTitle,
                                scrollPosition: { headerTravel.track($0, height: headerHeight) })
    }

    private var bottomControls: some View {
        ZStack(alignment: .bottom) {
            EditorFade(top: false, height: typing ? 24 : 32)
            if section == .text && !typing && !scrolledCompact {
                Text(t("选中词语，轻点「读音」添加注音。", "Select a word and tap Pronunciation to add a reading."))
                    .font(.footnote).foregroundStyle(.secondary)
                    .padding(.horizontal, 24).padding(.vertical, 4).padding(.bottom, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(OraloStyle.canvas.padding(.trailing, 6))
                    .overlay(alignment: .top) { EditorFade(top: false, height: 24).offset(y: -24) }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { hintHeight = $0 }
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom))
            } else if section == .sentences && !typing {
                EditorFade(top: false, height: 32).padding(.bottom, 16)
                    .background(alignment: .bottom) { OraloStyle.canvas.frame(height: 16) }
                    .opacity(scrolledCompact ? 0 : 1)
            }
        }
        .allowsHitTesting(false)
        .animation(OraloMotion.reflow(reduceMotion: reduceMotion), value: scrolledCompact)
    }

    private func selectReading(_ range: NSRange) {
        do {
            let existing = reattaching.flatMap { id in editor.document.pronunciations.first { $0.id == id } }
                ?? editor.document.pronunciation(at: range)
            let chosen = reattaching == nil ? existing?.span?.nsRange ?? range : range
            let term = try editor.document.pronunciationSelection(chosen)
            let source = editor.document.text as NSString
            let contextRange = NSRange(location: max(0, chosen.location - 16),
                                       length: min(source.length, NSMaxRange(chosen) + 20) - max(0, chosen.location - 16))
            let context = source.substring(with: source.rangeOfComposedCharacterSequences(for: contextRange))
                .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
            editingText = false
            readingPanel = .edit(PronunciationRequest(span: TextSpan(chosen), term: term, language: editor.document.language, context: context, existing: existing))
        } catch { editor.actionError = AppCopy.error(error) }
    }

    private var pronunciationList: some View {
        NavigationStack {
            List {
                if editor.document.pronunciations.isEmpty {
                    Text(t("选中正文中的字词，再点菜单里的「读音」。", "Select a word in your script and choose Pronunciation from the text menu."))
                        .foregroundStyle(.secondary)
                }
                ForEach(editor.document.pronunciations) { reading in
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            if let span = reading.span { selectReading(span.nsRange) }
                            else { reattaching = reading.id; readingPanel = nil }
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(reading.term).font(.headline).foregroundStyle(.primary)
                                Text(reading.reading).foregroundStyle(Color.accentColor)
                                if reading.needsReview {
                                    Text(t("原文已修改 · 点按重新选词", "Text changed · Tap to select a new word")).foregroundStyle(.orange)
                                } else if !reading.showInPresentation {
                                    Text(t("演讲时隐藏", "Hidden while speaking")).foregroundStyle(.secondary)
                                }
                            }
                        }.accessibilityIdentifier("reading-item-\(reading.term)")
                        if reading.needsReview {
                            Button(t("删除", "Remove"), role: .destructive) {
                                editor.change { $0.removePronunciation(reading.id) }; removedReading = true
                            }
                        }
                    }.padding(.vertical, 6)
                }
                SwiftUI.Section(t("读音来源", "Sources")) {
                    Text(t("参考读音来自本机转写和内置的 ipa-dict 词典。有多种读法时，可从中选择。试听时，系统语音朗读原词。", "Oralo suggests readings using on-device transliteration and the built-in ipa-dict dictionary. If several readings are available, choose one. The system voice reads the original word."))
                        .font(.footnote).foregroundStyle(.secondary)
                    NavigationLink(t("开源许可", "Open-source licenses")) {
                        ScrollView { Text(licenseText).font(.footnote).textSelection(.enabled).padding(24) }
                            .navigationTitle(t("开源许可", "Licenses"))
                    }
                }
            }.navigationTitle(t("读音标注", "Pronunciations")).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(t("完成", "Done")) { readingPanel = nil } } }
        }
    }

    private var licenseText: String {
        ["Pronunciation-Credits", "IPA-Dict-LICENSE", "CMUDict-IPA-LICENSE", "CMUDict-LICENSE"].compactMap {
            guard let url = Bundle.main.url(forResource: $0, withExtension: "txt") else { return nil }
            return try? String(contentsOf: url, encoding: .utf8)
        }.joined(separator: "\n\n")
    }

    private var sentenceLayout: some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            Text("\(editor.document.segments.count) sentences").font(.caption).foregroundStyle(.secondary)
                .accessibilityIdentifier("sentence-count")
            Text("Pause marks are reminders. Oralo still follows your voice, without timed scrolling.")
                .font(.footnote).foregroundStyle(.secondary)
            if editor.document.segments.isEmpty { Text("Add text to create sentences.").foregroundStyle(.secondary) }
            ForEach(Array(editor.document.segments.enumerated()), id: \.element.id) { index, segment in
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("\(index + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Spacer()
                        if segment.pauseAfter { Label("Pause", systemImage: "pause").font(.caption).foregroundStyle(Color.accentColor) }
                    }
                    Text(segment.text).font(.title3).textSelection(.enabled)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 16) { sentenceActions(segment, at: index) }
                        VStack(alignment: .leading, spacing: 4) { sentenceActions(segment, at: index) }
                    }.font(.callout).buttonStyle(.borderless)
                }.padding(18).background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 18))
            }
        }
    }

    @ViewBuilder private func sentenceActions(_ segment: ScriptSegment, at index: Int) -> some View {
        // Measure complete labels before choosing a row. Larger text and longer
        // translations move the actions into a column instead of squeezing words.
        sentenceAction("Split", symbol: "scissors") { splitSegment = segment }
            .disabled(segment.text.count < 2).accessibilityIdentifier("split-\(index)")
        sentenceAction("Merge", symbol: "arrow.down.to.line") { editor.change { $0.mergeWithNext(segment.id) } }
            .disabled(index + 1 == editor.document.segments.count).accessibilityIdentifier("merge-\(index)")
        sentenceAction(segment.pauseAfter ? "Unmark" : "Pause", symbol: "pause") {
            editor.change { $0.togglePause(segment.id) }
        }
        .accessibilityIdentifier("pause-mark-\(index)")
    }

    private func sentenceAction(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .fixedSize(horizontal: true, vertical: true)
                .frame(minWidth: 44, minHeight: 44).contentShape(.rect)
        }
    }

    private var startActions: some View {
        Button { start(editor.library.preferences.value.followsVoice ? .voice : .manual) } label: {
            Group {
                if preparing { ProgressView().tint(.white) }
                else { Image(systemName: "play.fill").font(.title2) }
            }
            .frame(width: 52, height: 52)
        }
        .modifier(PreparePrimaryButton())
        .accessibilityLabel(preparing ? t("保存中…", "Saving…") : t("开讲", "Start speaking"))
        .accessibilityIdentifier("start-voice")
        .scaleEffect(controlsCollapsed ? 0.70 : 1)
        .animation(OraloMotion.reflow(reduceMotion: reduceMotion), value: controlsCollapsed)
        .frame(maxWidth: .infinity, minHeight: 84, maxHeight: 84)
        .padding(.top, -16)
        .disabled(preparing)
    }

    private func startFloating() {
        editingText = false; preparing = true
        Task {
            defer { preparing = false }
            guard await editor.flush(finalizeOriginal: true),
                  let saved = editor.library.documents.first(where: { $0.id == editor.document.id }),
                  !saved.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            editor.library.openFloating(saved)
        }
    }

    private func start(_ mode: SpeechPrototypeView.StartMode, kind: RehearsalRecord.Kind = .presentation) {
        editor.library.floating.end()
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        editingText = false; preparing = true
        Task {
            defer { preparing = false }
            guard await editor.flush(finalizeOriginal: true) else { return }
            do {
                guard let saved = editor.library.documents.first(where: { $0.id == editor.document.id }) else {
                    throw ScriptLibraryError.conflict
                }
                _ = try saved.snapshot()
                readiness = ReadinessRequest(document: saved, kind: kind, manual: mode == .manual)
            } catch { editor.actionError = AppCopy.error(error) }
        }
    }

    private func beginPronunciationReview(_ cueID: UUID, snapshot: RehearsalSnapshot, recordID: UUID) {
        editingText = false
        pendingPronunciationReview = PronunciationReviewRequest(cueID: cueID, snapshot: snapshot, recordID: recordID)
        presentation = nil; historyVisible = false
    }

    private func resumeRehearsalRequest() {
        if let pendingPronunciationReview {
            pronunciationReview = pendingPronunciationReview; self.pendingPronunciationReview = nil
            return
        }
        guard rehearseAfterDismiss else { return }
        rehearseAfterDismiss = false
        start(editor.library.preferences.value.followsVoice ? .voice : .manual, kind: .rehearsal)
    }

    private func editReviewedPassage(_ cueID: UUID?, snapshot: RehearsalSnapshot) {
        section = .text; editingText = false
        if let cueID, let span = snapshot.editRange(cueID: cueID, in: editor.document) {
            reviewFocus = ScriptTextFocus(range: span.nsRange, beginEditing: true)
            reviewNotice = t("已定位到回看的原句，点按即可编辑。", "At the passage you reviewed. Tap to edit.")
        } else {
            reviewFocus = nil
            reviewNotice = t("讲稿已更新，请选择要修改的位置。", "This script has changed. Choose where to edit.")
        }
        presentation = nil; historyVisible = false
    }

    private var originalSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(AppCopy.text(editor.document.originalText == nil ? "The original will be kept when you save or leave this draft." : "Kept separately from your speaking version."))
                        .font(.footnote).foregroundStyle(.secondary)
                    Text(editor.document.originalText ?? editor.document.text).font(.body).textSelection(.enabled)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(24)
            }.navigationTitle("Original").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { originalVisible = false } } }
        }
    }
}

// Only the header observes the first few lines of travel. Long scrolling and
// momentum past that point don't cause SwiftUI to update the text editor.
@Observable private final class EditorHeaderTravel {
    var distance: CGFloat = 0
    var pinned = false
    func track(_ offset: CGFloat, height: CGFloat) {
        let next = min(max(0, offset), height)
        if distance != next { distance = next }
        if next == 0 && pinned { pinned = false }
    }
}

private struct SlidingEditorHeader: ViewModifier, Animatable {
    let travel: EditorHeaderTravel
    let height: CGFloat
    var progress: CGFloat
    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        // Track the first line from the very first pixel. A deliberate reversal
        // slides the header back over the text without moving the underlying view.
        let lift = min(travel.distance, progress * height)
        content.offset(y: -lift)
            .allowsHitTesting(height == 0 || lift < height)
    }
}

private struct EditorFade: View {
    let top: Bool
    let height: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let canvas = OraloStyle.canvas
        LinearGradient(colors: [canvas, canvas.opacity(0.78), canvas.opacity(0.2), canvas.opacity(0)],
                       startPoint: top ? .top : .bottom, endPoint: top ? .bottom : .top)
            .frame(height: height).padding(.trailing, 6)
            .opacity(reduceTransparency ? 0 : 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct EditorScrollPosition: Equatable {
    let offset: CGFloat
    let limit: CGFloat
    let height: CGFloat
}

private struct SplitSentenceView: View {
    let segment: ScriptSegment
    let split: (Int) -> Void
    @State private var offset = 1
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                SwiftUI.Section("Before the break") { Text(String(segment.text.prefix(offset))).font(.title3) }
                SwiftUI.Section("After the break") { Text(String(segment.text.dropFirst(offset))).font(.title3) }
                SwiftUI.Section {
                    Slider(value: Binding(get: { Double(offset) }, set: { offset = Int($0) }), in: 1...Double(max(2, segment.text.count - 1)), step: 1)
                        .disabled(segment.text.count < 3).accessibilityLabel("Split position")
                    Stepper("After character \(offset)", value: $offset, in: 1...max(1, segment.text.count - 1))
                } footer: { Text("The words stay exactly as written. Only the reading break changes.") }
            }.navigationTitle("Split sentence").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Split") { split(offset); dismiss() }.accessibilityIdentifier("confirm-split")
                    }
                }
                .onAppear { offset = max(1, segment.text.count / 2) }
        }.presentationDetents([.medium, .large])
    }
}

private struct PreparePrimaryButton: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26, *) { content.buttonStyle(.glassProminent).buttonBorderShape(.circle) }
        else { content.buttonStyle(.borderedProminent).buttonBorderShape(.circle) }
    }
}
