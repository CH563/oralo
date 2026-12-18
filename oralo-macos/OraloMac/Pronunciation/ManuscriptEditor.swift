import AppKit
import SwiftUI
import OraloCore
import OraloServices

enum ManuscriptHeaderMode {
    case expanded, manuallyExpanded, scrolling, editing
    var isCompact: Bool { self == .scrolling || self == .editing }
}

private final class ManuscriptScrollView: NSScrollView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let target = super.hitTest(point)
        // AppKit reserves the content inset for the title. Once folded, the
        // newly exposed lines must accept clicks and drag selection too.
        guard target === self, let text = documentView as? ManuscriptTextView,
              text.headerIsCompact else { return target }
        let location = contentView.convert(point, from: superview)
        guard contentView.bounds.contains(location),
              location.y < contentView.bounds.minY + contentView.contentInsets.top else { return target }
        return text.hitTest(location) ?? target
    }
}

struct ManuscriptEditor: NSViewRepresentable {
    let editor: ScriptEditorModel
    var alignment: ManuscriptAlignment = .left
    @Binding var headerMode: ManuscriptHeaderMode
    let topInset: CGFloat
    let selectionClearance: CGFloat
    let reading: (NSRange) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(editor: editor) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = ManuscriptScrollView()
        scroll.hasVerticalScroller = true; scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentView.automaticallyAdjustsContentInsets = false
        let view = ManuscriptTextView()
        view.delegate = context.coordinator
        view.onReading = reading
        view.autoresizingMask = [.width]
        scroll.documentView = view
        let notifications = NotificationCenter.default
        notifications.addObserver(context.coordinator, selector: #selector(Coordinator.beginScroll(_:)),
                                  name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        notifications.addObserver(context.coordinator, selector: #selector(Coordinator.didScroll(_:)),
                                  name: NSScrollView.didLiveScrollNotification, object: scroll)
        return scroll
    }
    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator, name: nil, object: scroll)
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.editor = editor
        context.coordinator.headerMode = $headerMode
        guard let view = scroll.documentView as? ManuscriptTextView else { return }
        view.headerIsCompact = headerMode.isCompact
        let clip = scroll.contentView
        // Inset the clip, not the scroller. Only editing removes this space so
        // even the first line of a short script follows the collapsing title.
        let inset = max(0, topInset.rounded())
        if clip.contentInsets.top != inset {
            let origin = clip.bounds.origin
            let atStart = origin.y <= -clip.contentInsets.top + 1
            clip.contentInsets = NSEdgeInsets(top: inset, left: 0, bottom: 0, right: 0)
            clip.scroll(to: CGPoint(x: origin.x, y: atStart ? -inset : max(-inset, origin.y)))
            scroll.reflectScrolledClipView(clip)
        }
        view.onReading = reading
        view.refresh(editor.document, alignment: alignment.native)
        if headerMode == .manuallyExpanded, selectionClearance > context.coordinator.previousClearance {
            view.keepSelectionVisible(under: selectionClearance)
        }
        context.coordinator.previousClearance = selectionClearance
        if let request = editor.reveal, context.coordinator.revealed != request.id,
           NSMaxRange(request.range) <= (view.string as NSString).length {
            context.coordinator.revealed = request.id
            Task { @MainActor [weak view] in
                await Task.yield()
                guard let view, editor.reveal?.id == request.id, !view.hasMarkedText(),
                      NSMaxRange(request.range) <= (view.string as NSString).length else { return }
                view.layoutSubtreeIfNeeded()
                view.setSelectedRange(request.range); view.scrollRangeToVisible(request.range)
                view.window?.makeFirstResponder(view)
            }
        }
    }
    final class Coordinator: NSObject, NSTextViewDelegate {
        var revealed: UUID?
        var editor: ScriptEditorModel
        var headerMode = Binding.constant(ManuscriptHeaderMode.expanded)
        var previousClearance: CGFloat = 0
        private var scrollTracker = ScrollChromeTracker()
        private var scrollStart: CGFloat = 0
        private var pending: (String, NSRange, String)?
        init(editor: ScriptEditorModel) { self.editor = editor }

        // Only live gestures, wheels and scrollbar drags should move the controls.
        // Caret tracking, review jumps and window resizing also change clip bounds.
        @objc func beginScroll(_ notification: Notification) {
            guard let scroll = notification.object as? NSScrollView else { return }
            scrollStart = scroll.contentView.bounds.minY
            scrollTracker.begin()
        }
        @objc func didScroll(_ notification: Notification) {
            guard let scroll = notification.object as? NSScrollView, let view = scroll.documentView else { return }
            let clip = scroll.contentView
            let offset = clip.bounds.minY + clip.contentInsets.top
            let limit = max(0, view.bounds.height + clip.contentInsets.top - clip.bounds.height)
            // A restored inset after editing must not count as a direction change.
            let translation = scrollStart - clip.bounds.minY
            guard let intent = scrollTracker.update(translation: translation, offset: offset, limit: limit) else { return }
            if intent == .expand, headerMode.wrappedValue.isCompact {
                headerMode.wrappedValue = .expanded
            } else if intent == .collapse, !headerMode.wrappedValue.isCompact {
                headerMode.wrappedValue = .scrolling
            }
        }
        func textDidEndEditing(_ notification: Notification) {
            if headerMode.wrappedValue == .editing { headerMode.wrappedValue = .expanded }
        }
        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view = notification.object as? NSTextView, !view.hasMarkedText() else { return }
            let range = view.selectedRange()
            guard range != editor.selectedRange else { return }
            Task { @MainActor [weak self] in
                guard let self, view.selectedRange() == range else { return }
                self.editor.selectedRange = range
            }
        }
        func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
            pending = (textView.string, affectedCharRange, replacementString ?? "")
            return true
        }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView, !view.hasMarkedText() else { return }
            if !headerMode.wrappedValue.isCompact { headerMode.wrappedValue = .editing }
            if let (old, range, replacement) = pending, old == editor.document.text,
               let r = Range(range, in: old), old.replacingCharacters(in: r, with: replacement) == view.string {
                editor.editText(range, replacement: replacement)
            } else {
                // IME commits can span several delegate edits. Preserve unaffected anchors.
                let old = Array(editor.document.text), new = Array(view.string)
                let prefix = zip(old, new).prefix { $0 == $1 }.count
                let suffix = zip(old.dropFirst(prefix).reversed(), new.dropFirst(prefix).reversed()).prefix { $0 == $1 }.count
                let range = NSRange(location: String(old.prefix(prefix)).utf16.count,
                    length: String(old.dropFirst(prefix).dropLast(suffix)).utf16.count)
                editor.editText(range, replacement: String(new.dropFirst(prefix).dropLast(suffix)))
            }
            pending = nil
        }
    }
}

final class ManuscriptTextView: NSTextView {
    static let edgeInset: CGFloat = 36
    var headerIsCompact = false
    var onReading: ((NSRange) -> Void)?
    private var document: ScriptDocument?
    private var requestedAlignment: NSTextAlignment = .left
    private var renderedAlignment: NSTextAlignment?
    private var lastWidth: CGFloat = 0
    private let ruby = PronunciationLayoutManager()
    override var undoManager: UndoManager? { nil } // Document undo also restores pronunciation anchors.
    init() {
        let storage = NSTextStorage()
        storage.addLayoutManager(ruby)
        let container = NSTextContainer(containerSize: CGSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true; container.lineFragmentPadding = 0
        ruby.addTextContainer(container)
        super.init(frame: CGRect(x: 0, y: 0, width: 600, height: 500), textContainer: container)
        isRichText = false; isEditable = true; isSelectable = true; drawsBackground = false
        isVerticallyResizable = true; isHorizontallyResizable = false
        minSize = .zero
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textContainerInset = CGSize(width: 24, height: Self.edgeInset)
        setAccessibilityIdentifier("script-editor")
        setAccessibilityLabel(MacCopy.text("讲稿正文", "Script text"))
        isAutomaticQuoteSubstitutionEnabled = false
    }
    required init?(coder: NSCoder) { fatalError("Use init()") }
    // A title click can cover a line the user just selected in the exposed strip.
    // Only move a visible selection, never pull a live scroll back to the caret.
    func keepSelectionVisible(under height: CGFloat) {
        guard let window, let clip = enclosingScrollView?.contentView, !hasMarkedText(),
              clip.bounds.minY > -clip.contentInsets.top + 1 else { return }
        let caret = firstRect(forCharacterRange: selectedRange(), actualRange: nil)
        let line = convert(window.convertFromScreen(caret), from: nil)
        let distance = line.minY - clip.bounds.minY
        guard distance >= 0, distance < height else { return }
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: max(-clip.contentInsets.top, line.minY - height.rounded())))
    }

    override func scrollToVisible(_ rect: NSRect) -> Bool {
        // Keep caret movement and explicit review jumps clear of the fixed edge overlays.
        guard let scroll = enclosingScrollView, rect.height + 2 * Self.edgeInset < scroll.contentSize.height else {
            return super.scrollToVisible(rect)
        }
        let padded = rect.insetBy(dx: 0, dy: -Self.edgeInset)
        // AppKit treats the clip inset as obscured even when the title is folded.
        if headerIsCompact, scroll.documentVisibleRect.contains(padded) { return false }
        return super.scrollToVisible(padded)
    }
    // NSColorPanel also broadcasts changeColor: to the text responder, even
    // when its explicit target only changes the prompt highlight. Manuscripts
    // use theme-owned colors, so an unrelated palette must not format the text
    // or its typing attributes. Consuming the action preserves selection/IME.
    override func changeColor(_ sender: Any?) {}
    func refresh(_ next: ScriptDocument, alignment: NSTextAlignment? = nil, force: Bool = false) {
        if let alignment { requestedAlignment = alignment }
        let changed = document?.text != next.text || document?.pronunciations != next.pronunciations
        document = next
        guard !hasMarkedText(), force || changed || bounds.width != lastWidth || renderedAlignment != requestedAlignment else { return }
        lastWidth = bounds.width
        renderedAlignment = requestedAlignment
        let selection = selectedRange()
        let font = NSFont.systemFont(ofSize: 24)
        let paragraph = NSMutableParagraphStyle(); paragraph.lineSpacing = 10; paragraph.paragraphSpacing = 16; paragraph.alignment = requestedAlignment
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph]
        let string = NSMutableAttributedString(string: next.text, attributes: attrs)
        ruby.configure(next.pronunciations, in: string, font: font, width: max(80, bounds.width - 48))
        textStorage?.setAttributedString(string)
        typingAttributes = attrs
        let start = min(selection.location, string.length)
        setSelectedRange(NSRange(location: start, length: min(selection.length, string.length - start)))
    }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if let document, newSize.width != lastWidth { refresh(document) }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if let document { refresh(document, force: true) }
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        if let document, (try? document.pronunciationSelection(selectedRange())) != nil {
            let action = NSMenuItem(title: MacCopy.text("添加 / 编辑读音", "Add / edit pronunciation"), action: #selector(openReading), keyEquivalent: "")
            action.target = self
            menu.insertItem(.separator(), at: 0); menu.insertItem(action, at: 0)
        }
        return menu
    }
    @objc func openReading() { onReading?(selectedRange()) }
}
