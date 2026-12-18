import OraloCore
import OraloServices
import SwiftUI
import UIKit

struct ScriptTextFocus {
    var id = UUID()
    let range: NSRange
    var beginEditing = false
}

struct PronunciationTextEditor: UIViewRepresentable {
    let document: ScriptDocument
    @Binding var editing: Bool
    let change: (String) -> Void
    let edit: (NSRange, String) -> Void
    let selectReading: (NSRange) -> Void
    var focus: ScriptTextFocus? = nil
    var allowsEditing = true
    var selectionChanged: (NSRange) -> Void = { _ in }
    var compositionChanged: (Bool) -> Void = { _ in }
    var scrollIntent: (ScrollChromeTracker.Intent) -> Void = { _ in }
    var topReserve: CGFloat = 0
    var bottomReserve: CGFloat = 0
    var headerPinned = false
    var scrollPosition: (CGFloat) -> Void = { _ in }

    func makeUIView(context: Context) -> ManuscriptTextView {
        let view = ManuscriptTextView()
        view.allowsEditing = allowsEditing
        view.delegate = context.coordinator
        view.onReading = { [weak view, weak coordinator = context.coordinator] range in
            if let view { coordinator?.open(range, in: view) }
        }
        return view
    }
    func updateUIView(_ view: ManuscriptTextView, context: Context) {
        context.coordinator.parent = self
        if !view.hasActiveInput { context.coordinator.synchronizeText(document.text) }
        view.allowsEditing = allowsEditing
        view.headerPinned = headerPinned
        view.reserveSpace(top: topReserve, bottom: bottomReserve)
        view.refresh(document)
        if let focus { view.focus(focus) }
        context.coordinator.resignIfNeeded(view)
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: PronunciationTextEditor
        private var pendingRange: NSRange?
        private(set) var composing = false
        private var resignationQueued = false
        private var submittedText: String
        private var scrollTracker = ScrollChromeTracker()
        func synchronizeText(_ text: String) { submittedText = text }

        // UIKit asks SwiftUI for its next responder. Resigning during updateUIView
        // recursively updates that same graph on iOS 27; leave this transaction first.
        func resignIfNeeded(_ view: UITextView) {
            guard !parent.editing, view.isFirstResponder, !resignationQueued else { return }
            resignationQueued = true
            Task { @MainActor [weak self, weak view] in
                guard let self else { return }
                defer { self.resignationQueued = false }
                if !self.parent.editing, let view, view.isFirstResponder { view.resignFirstResponder() }
            }
        }
        init(_ parent: PronunciationTextEditor) { self.parent = parent; submittedText = parent.document.text }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { scrollTracker.begin() }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard scrollView.isDragging || scrollView.isDecelerating else { return }
            let inset = scrollView.adjustedContentInset
            let offset = scrollView.contentOffset.y + inset.top
            parent.scrollPosition(offset)
            guard scrollView.isDragging else { return }
            let limit = max(0, scrollView.contentSize.height + inset.top + inset.bottom - scrollView.bounds.height)
            if let intent = scrollTracker.update(translation: scrollView.panGestureRecognizer.translation(in: scrollView).y,
                offset: offset, limit: limit) {
                // Leave UIKit's callback before changing the navigation controls.
                Task { @MainActor [weak self] in self?.parent.scrollIntent(intent) }
            }
        }

        func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
            Task { @MainActor [weak self] in
                self?.parent.scrollPosition(0)
                self?.parent.scrollIntent(.expand)
            }
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { finishScroll(scrollView) }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { finishScroll(scrollView) }

        private func finishScroll(_ scrollView: UIScrollView) {
            guard let view = scrollView as? ManuscriptTextView else { return }
            // An interactive keyboard dismissal may have changed the requested
            // insets while the scroll indicator was still moving.
            view.reserveSpace(top: parent.topReserve, bottom: parent.bottomReserve)
            if view.contentOffset.y + view.adjustedContentInset.top <= 1 {
                scrollViewDidScrollToTop(view)
            }
        }

        // A real text-selection gesture must mark editing immediately; otherwise a
        // keyboard layout update can resign the responder before the second tap.
        // Programmatic review focus already runs outside updateUIView/layoutSubviews.
        func textViewShouldBeginEditing(_ textView: UITextView) -> Bool {
            !textView.isDragging && !textView.isDecelerating
        }
        func textViewDidBeginEditing(_ textView: UITextView) { parent.editing = true }
        func textViewDidEndEditing(_ textView: UITextView) {
            if composing, textView.markedTextRange == nil { submit(textView) }
            syncEditing(textView)
        }
        private func syncEditing(_ textView: UITextView) {
            Task { @MainActor [weak self, weak textView] in
                guard let self, let textView else { return }
                if self.parent.editing != textView.isFirstResponder { self.parent.editing = textView.isFirstResponder }
            }
        }
        func textViewDidChangeSelection(_ textView: UITextView) {
            guard let view = textView as? ManuscriptTextView else { return }
            if view.markedTextRange != nil { beginComposition(view); return }
            let selection = view.selectedRange
            Task { @MainActor [weak self, weak view] in
                guard let self, let view, view.markedTextRange == nil, view.selectedRange == selection else { return }
                // UIKit can move the caret before delivering the confirmed text.
                // Never replace its text storage inside the selection callback.
                if self.composing { self.submit(view) }
                self.parent.selectionChanged(selection)
            }
        }
        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            if !composing, textView.text == submittedText { pendingRange = range }
            return true
        }
        func textViewDidChange(_ textView: UITextView) {
            if textView.markedTextRange != nil || (textView as? ManuscriptTextView)?.settingMark == true {
                beginComposition(textView)
                return
            }
            submit(textView)
        }

        func beginComposition(_ view: UITextView) {
            guard !composing else { return }
            composing = true
            if pendingRange == nil { pendingRange = view.selectedRange }
            parent.compositionChanged(true)
        }

        func unmarked(_ view: ManuscriptTextView) {
            // Some keyboards only unmark the last candidate, with no didChange.
            guard composing else { return }
            Task { @MainActor [weak self, weak view] in
                guard let self, self.composing, let view, view.markedTextRange == nil else { return }
                self.submit(view)
            }
        }

        private func submit(_ view: UITextView) {
            let text = view.text ?? ""
            let old = submittedText, originalRange = pendingRange
            submittedText = text
            pendingRange = nil
            if text != old {
                // Use the selection from before composition, even when the same
                // word occurs more than once and the candidate has a new length.
                if let range = originalRange, let replaced = Range(range, in: old),
                   let inserted = Range(NSRange(location: range.location,
                       length: max(0, text.utf16.count - old.utf16.count + range.length)), in: text),
                   old[..<replaced.lowerBound] == text[..<inserted.lowerBound],
                   old[replaced.upperBound...] == text[inserted.upperBound...] {
                    parent.edit(range, String(text[inserted]))
                } else { parent.change(text) }
            }
            if composing {
                composing = false
                parent.compositionChanged(false)
                (view as? ManuscriptTextView)?.finishComposition()
            }
        }

        func open(_ range: NSRange, in view: UITextView) {
            view.resignFirstResponder(); parent.editing = false
            parent.selectReading(range)
        }

        private func menu(_ textView: UITextView, range: NSRange, actions: [UIMenuElement]) -> UIMenu? {
            guard (try? parent.document.pronunciationSelection(range)) != nil else { return nil }
            let action = UIAction(title: PronunciationCopy.text("读音", "Pronunciation"), image: UIImage(systemName: "character.phonetic")) { [weak self, weak textView] _ in
                guard let self, let textView else { return }
                self.open(range, in: textView)
            }
            return UIMenu(children: [action] + actions)
        }
        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            menu(textView, range: range, actions: suggestedActions)
        }
        @available(iOS 26, *)
        func textView(_ textView: UITextView, editMenuForTextInRanges ranges: [NSValue], suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard ranges.count == 1, let range = ranges.first?.rangeValue else { return nil }
            return menu(textView, range: range, actions: suggestedActions)
        }
    }
}

final class ManuscriptTextView: UITextView, UIGestureRecognizerDelegate {
    var onReading: ((NSRange) -> Void)?
    var headerPinned = false
    var allowsEditing = true {
        didSet { if oldValue != allowsEditing { isEditable = allowsEditing } }
    }
    private var document: ScriptDocument?
    private var lastWidth: CGFloat = 0
    private var lastCategory: UIContentSizeCategory?
    private var deferredRefresh = false
    private var updating = false
    private var tappedSpan: NSRange?
    private var pendingFocus: ScriptTextFocus?
    private var lastFocusID: UUID?
    private var pendingCollapse: Task<Void, Never>?
    private let rubyLayout: PronunciationLayoutManager
    // Document undo (including annotations) is exposed by the editor, not a separate
    // text-only stack that could restore the words without their occurrence anchors.
    override var undoManager: UndoManager? { nil }

    private var coordinator: PronunciationTextEditor.Coordinator? {
        delegate as? PronunciationTextEditor.Coordinator
    }
    private(set) var settingMark = false
    var hasActiveInput: Bool { settingMark || markedTextRange != nil || coordinator?.composing == true }

    override func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        if markedText != nil { coordinator?.beginComposition(self) }
        settingMark = true
        super.setMarkedText(markedText, selectedRange: selectedRange)
        settingMark = false
        if markedTextRange == nil { coordinator?.unmarked(self) }
    }

    override func unmarkText() {
        super.unmarkText()
        coordinator?.unmarked(self)
    }

    init() {
        let storage = NSTextStorage(), layout = PronunciationLayoutManager()
        rubyLayout = layout
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true; container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        super.init(frame: .zero, textContainer: container)
        backgroundColor = .clear
        textContainerInset = UIEdgeInsets(top: 12, left: 24, bottom: 28, right: 24)
        adjustsFontForContentSizeCategory = true
        keyboardDismissMode = .interactive
        let toolbar = UIToolbar()
        // Keep the editor's fade continuous up to the keyboard in both appearances.
        let appearance = UIToolbarAppearance()
        appearance.configureWithTransparentBackground()
        toolbar.backgroundColor = UIColor(named: "Canvas")
        toolbar.standardAppearance = appearance
        toolbar.compactAppearance = appearance
        toolbar.scrollEdgeAppearance = appearance
        toolbar.compactScrollEdgeAppearance = appearance
        toolbar.items = [UIBarButtonItem(systemItem: .flexibleSpace),
                         UIBarButtonItem(title: PronunciationCopy.text("完成", "Done"), style: .done, target: self, action: #selector(endTyping))]
        toolbar.sizeToFit()
        inputAccessoryView = toolbar
        accessibilityLabel = PronunciationCopy.text("讲稿正文", "Script text")
        accessibilityIdentifier = "saved-script-editor"
        let tap = UITapGestureRecognizer(target: self, action: #selector(tappedReading(_:)))
        tap.delegate = self; tap.cancelsTouchesInView = false
        addGestureRecognizer(tap)
    }
    required init?(coder: NSCoder) { fatalError("Use init()") }
    @objc private func endTyping() { resignFirstResponder() }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        // The native text view extends under SwiftUI's header. Its selection
        // gestures must not intercept taps on the visible header controls.
        if contentInset.top > 0 && !isFirstResponder {
            let headerEnd = headerPinned ? bounds.minY + contentInset.top : 0
            if point.y < headerEnd && point.x < bounds.maxX - 8 { return false }
        }
        return super.point(inside: point, with: event)
    }

    func reserveSpace(top: CGFloat, bottom: CGFloat) {
        guard !isDragging, !isDecelerating else { return }
        if textContainerInset.bottom != 28 + bottom { textContainerInset.bottom = 28 + bottom }
        if top > 0 {
            pendingCollapse?.cancel()
            pendingCollapse = nil
        }
        guard contentInset.top != top else { return }
        if top == 0 && isFirstResponder && contentOffset.y < 0 {
            // Keep the word under the finger until UIKit resolves a double tap.
            // Never start a second scroll during a drag or its momentum.
            guard pendingCollapse == nil else { return }
            pendingCollapse = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                guard let self else { return }
                self.pendingCollapse = nil
                guard self.isFirstResponder, !self.isDragging, !self.isDecelerating else { return }
                self.updateTopReserve(0, animated: !UIAccessibility.isReduceMotionEnabled)
            }
        } else {
            updateTopReserve(top, animated: false)
        }
    }

    private func updateTopReserve(_ top: CGFloat, animated: Bool) {
        let wasAtStart = contentOffset.y <= -adjustedContentInset.top + 1
        let apply = {
            self.contentInset.top = top
            if wasAtStart || self.contentOffset.y < -self.adjustedContentInset.top {
                self.contentOffset.y = -self.adjustedContentInset.top
            }
        }
        if animated {
            UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut], animations: apply)
        } else { apply() }
    }

    func refresh(_ document: ScriptDocument) {
        let changed = self.document?.text != document.text || self.document?.pronunciations != document.pronunciations
        self.document = document
        if isEditable != allowsEditing { isEditable = allowsEditing }
        guard !updating else { return }
        guard !hasActiveInput else { deferredRefresh = true; return }
        let width = bounds.width
        guard changed || deferredRefresh || width != lastWidth || lastCategory != traitCollection.preferredContentSizeCategory else { return }
        updating = true; deferredRefresh = false
        defer { updating = false }
        lastWidth = width; lastCategory = traitCollection.preferredContentSizeCategory
        let selection = selectedRange, offset = contentOffset
        let font = UIFontMetrics(forTextStyle: .title3).scaledFont(for: .systemFont(ofSize: 24))
        let paragraph = NSMutableParagraphStyle(); paragraph.lineSpacing = 10; paragraph.paragraphSpacing = 18
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.label, .paragraphStyle: paragraph]
        let string = NSMutableAttributedString(string: document.text, attributes: attributes)
        rubyLayout.configure(document.pronunciations, in: string, font: font, width: max(80, width - 48))
        textStorage.setAttributedString(string)
        typingAttributes = attributes
        selectedRange = NSRange(location: min(selection.location, string.length), length: min(selection.length, max(0, string.length - selection.location)))
        setContentOffset(offset, animated: false)
    }

    func focus(_ request: ScriptTextFocus) {
        guard lastFocusID != request.id else { return }
        pendingFocus = request; setNeedsLayout()
    }

    override func layoutSubviews() {
        if let document, bounds.width != lastWidth { refresh(document) }
        super.layoutSubviews()
        if !hasActiveInput, let request = pendingFocus, bounds.height > 0, bounds.width > 0,
           request.range.location >= 0, NSMaxRange(request.range) <= textStorage.length {
            pendingFocus = nil; lastFocusID = request.id
            layoutManager.ensureLayout(for: textContainer)
            selectedRange = request.range
            scrollRangeToVisible(request.range)
            if request.beginEditing && isEditable {
                let expectedText = document?.text
                Task { @MainActor [weak self] in
                    guard let self, !self.hasActiveInput, self.lastFocusID == request.id, self.document?.text == expectedText else { return }
                    self.becomeFirstResponder()
                    self.selectedRange = request.range
                    self.scrollRangeToVisible(request.range)
                }
            }
        }
    }

    func finishComposition() {
        guard deferredRefresh, !updating, let document, document.text == text else { return }
        refresh(document)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        tappedSpan = nil
        guard !isFirstResponder, let document, textStorage.length > 0 else { return true }
        let point = touch.location(in: self)
        let local = CGPoint(x: point.x - textContainerInset.left, y: point.y - textContainerInset.top)
        let glyph = layoutManager.glyphIndex(for: local, in: textContainer)
        if glyph < layoutManager.numberOfGlyphs,
           layoutManager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil).contains(local) {
            let index = layoutManager.characterIndexForGlyph(at: glyph)
            tappedSpan = document.pronunciation(at: NSRange(location: index, length: 1))?.span?.nsRange
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }

    @objc private func tappedReading(_ gesture: UITapGestureRecognizer) {
        if let tappedSpan { onReading?(tappedSpan) }
    }
}
