import AppKit
import SwiftUI
import Testing
import OraloCore
@testable import OraloMac

@MainActor struct ManuscriptAlignmentTests {
    @Test func readAloudUsesThePresentationWindowWithoutStartingASession() throws {
        let model = MacAppModel()
        let windows = model.windows
        defer { windows.end(completed: false, review: false) }
        model.route = .editor
        model.library.editor = ScriptEditorModel(document: ScriptDocument(text: ""), library: model.library)
        #expect(!model.canReadAloud)
        model.readAloud()
        #expect(windows.readerWindow == nil)

        let sample = QuickScript.sample(localization: "zh-Hans")
        let document = ScriptDocument(title: "团队季度汇报", text: sample.text)
        let editor = ScriptEditorModel(document: document, library: model.library)
        model.library.editor = editor
        let selected = (document.text as NSString).range(of: "roadmap")
        editor.selectedRange = selected
        var reviewed = false
        windows.onFinished = { _ in reviewed = true }
        #expect(model.canReadAloud)
        model.readAloud()
        let window = try #require(windows.readerWindow)
        let preview = try #require(windows.preview)
        #expect(window.identifier?.rawValue == "presentation-window")
        #expect(window.contentView is NSHostingView<PresentationView>)
        #expect(window.sheetParent == nil)
        #expect(window.styleMask.contains(.resizable))
        #expect(preview.selection == selected)
        #expect(preview.layout.snapshot.cues.map(\.text) == document.segments.map(\.text))
        #expect(windows.session == nil)
        #expect(!windows.floatingVisible)
        #expect(model.rehearsals.activeSessions.isEmpty)
        model.readAloud()
        #expect(windows.preview === preview)
        #expect(windows.readerWindow === window)
        editor.selectedRange = NSRange(location: 0, length: 0)
        model.readAloud()
        #expect(windows.preview !== preview)
        #expect(windows.readerWindow === window)
        #expect(windows.preview?.selection == editor.selectedRange)
        let frame = window.frame
        var changed = document
        changed.replaceText("这是修改后的讲稿。")
        windows.readAloud(changed, selection: editor.selectedRange)
        #expect(windows.readerWindow === window)
        #expect(window.frame == frame)
        #expect(windows.preview?.layout.snapshot.cues.map(\.text) == changed.segments.map(\.text))
        window.performClose(nil)
        #expect(windows.mode == nil)
        #expect(windows.readerWindow == nil)
        #expect(windows.closingTask == nil)
        #expect(windows.lastRecorder == nil)
        #expect(!reviewed)
        #expect(!editor.dirty)
        #expect(model.canReadAloud)
    }

    @Test func liveAndPreviewModesAreExclusiveAndShareTheReader() throws {
        let windows = PresentationWindows(preferences: MacPreferences())
        let document = ScriptDocument(text: "One sentence. Another sentence.", localeID: "en-US")
        let session = try MacSpeechSession(snapshot: document.snapshot(), document: document, mode: .manual)
        defer {
            windows.end(completed: false, review: false)
            session.end()
        }
        windows.begin(session, floating: false)
        let live = try #require(windows.readerWindow)
        #expect(live.contentView is NSHostingView<PresentationView>)
        let size = live.frame.size
        windows.readAloud(document, selection: .init(location: 0, length: 0))
        #expect(windows.session === session)
        #expect(windows.preview == nil)
        windows.finish()
        windows.readAloud(document, selection: .init(location: 0, length: 0))
        let reader = try #require(windows.readerWindow)
        #expect(reader.identifier == live.identifier)
        #expect(reader.frame.size == size)
        #expect(reader.minSize == live.minSize)
        #expect(reader.styleMask == live.styleMask)
        windows.begin(session, floating: true)
        #expect(windows.session == nil)
        #expect(!windows.floatingVisible)
        windows.finish()
        #expect(windows.mode == nil)
        #expect(windows.readerWindow == nil)
    }

    @Test func userScrollCompactsManuscriptWithoutChangingSelection() {
        let document = ScriptDocument(text: String(repeating: "One more line.\n", count: 48))
        let library = MacLibrary(directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
        let editor = ScriptEditorModel(document: document, library: library)
        let delegate = ManuscriptEditor.Coordinator(editor: editor)
        var mode = ManuscriptHeaderMode.expanded
        delegate.headerMode = Binding(get: { mode }, set: { mode = $0 })
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 520, height: 300))
        let view = ManuscriptTextView()
        scroll.documentView = view
        view.refresh(document)
        view.sizeToFit()
        let selection = NSRange(location: 24, length: 3)
        view.setSelectedRange(selection)
        let start = Notification(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        let move = Notification(name: NSScrollView.didLiveScrollNotification, object: scroll)
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 100))
        delegate.beginScroll(start)
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 104))
        delegate.didScroll(move)
        #expect(mode == .expanded)
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 152))
        delegate.didScroll(move)
        #expect(mode == .scrolling)
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 118))
        delegate.didScroll(move)
        #expect(mode == .expanded)
        #expect(view.selectedRange() == selection)
        #expect(view.string == document.text)
    }

    private func hostedEditor(text: String, library: MacLibrary? = nil) throws -> (NSWindow, NSView, ManuscriptTextView, NSScrollView, ManuscriptEditor.Coordinator) {
        let model = MacAppModel()
        let editor = ScriptEditorModel(document: ScriptDocument(title: "团队季度汇报", text: text), library: library ?? model.library)
        model.library.editor = editor
        model.route = .editor
        let host = NSHostingView(rootView: EditorPane(editor: editor, model: model, selection: .constant(nil)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 580, height: 600),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        func manuscript(in view: NSView) -> ManuscriptTextView? {
            if let editor = view as? ManuscriptTextView { return editor }
            for child in view.subviews {
                if let editor = manuscript(in: child) { return editor }
            }
            return nil
        }
        do {
            let view = try #require(manuscript(in: host))
            let scroll = try #require(view.enclosingScrollView)
            let delegate = try #require(view.delegate as? ManuscriptEditor.Coordinator)
            return (window, host, view, scroll, delegate)
        } catch {
            window.close()
            throw error
        }
    }

    @Test(arguments: [NSScroller.Style.legacy, .overlay])
    func editorChromeKeepsViewportScrollerAndTextGeometryFixed(style: NSScroller.Style) async throws {
        let text = String(repeating: QuickScript.sample(localization: "zh-Hans").text + "\n", count: 12)
        let (window, host, view, scroll, delegate) = try hostedEditor(text: text)
        defer { window.close() }
        scroll.scrollerStyle = style
        try await Task.sleep(for: .milliseconds(150))
        host.layoutSubtreeIfNeeded()
        view.layoutManager?.ensureLayout(for: try #require(view.textContainer))
        view.sizeToFit()
        let scroller = try #require(scroll.verticalScroller)
        let viewport = scroll.convert(scroll.bounds, to: host)
        let track = scroller.convert(scroller.bounds, to: host)
        let knob = scroller.knobProportion
        let margin = scroll.contentView.contentInsets.top
        #expect(viewport.minY == 48)
        #expect(margin > 70)
        #expect(scroll.contentView.bounds.minY == -margin)
        let length = view.bounds.height - scroll.contentSize.height
        try #require(length > 300)
        let selection = NSRange(location: 88, length: 2)
        view.setSelectedRange(selection)

        delegate.beginScroll(Notification(name: NSScrollView.willStartLiveScrollNotification, object: scroll))
        for (y, compact) in [(173.0, true), (110.0, false)] {
            scroll.contentView.scroll(to: CGPoint(x: 0, y: y))
            let offset = scroll.documentVisibleRect.origin
            delegate.didScroll(Notification(name: NSScrollView.didLiveScrollNotification, object: scroll))
            #expect(delegate.headerMode.wrappedValue == (compact ? .scrolling : .expanded))
            try await Task.sleep(for: .milliseconds(320))
            host.layoutSubtreeIfNeeded()
            let point = scroll.convert(NSPoint(x: 84, y: 42), to: host.superview)
            #expect((host.hitTest(point) === view) == compact)
            #expect(view.headerIsCompact == compact)
            #expect(scroll.contentView.contentInsets.top == margin)
            #expect(scroller.knobProportion == knob)
            #expect(scroll.convert(scroll.bounds, to: host) == viewport)
            #expect(scroller.convert(scroller.bounds, to: host) == track)
            #expect(view.bounds.height - scroll.contentSize.height == length)
            #expect(scroll.documentVisibleRect.origin == offset)
            #expect(view.selectedRange() == selection)
        }
        let caret = NSRect(x: 32, y: scroll.documentVisibleRect.maxY - 24, width: 1, height: 20)
        _ = view.scrollToVisible(caret)
        #expect(scroll.documentVisibleRect.maxY >= caret.maxY + ManuscriptTextView.edgeInset - 1)
        #expect(delegate.headerMode.wrappedValue == .expanded)

        // Place a selection in the usable strip and explicitly open the tools.
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 173))
        delegate.didScroll(Notification(name: NSScrollView.didLiveScrollNotification, object: scroll))
        try await Task.sleep(for: .milliseconds(320))
        try #require(view.headerIsCompact)
        let index = view.characterIndexForInsertion(at: NSPoint(x: 34, y: 213))
        let selected = NSRange(location: index, length: 1)
        view.setSelectedRange(selected)
        let rect = view.firstRect(forCharacterRange: selected, actualRange: nil)
        let top = view.convert(window.convertFromScreen(rect), from: nil).minY
        try #require((0..<margin).contains(top - scroll.contentView.bounds.minY))
        delegate.headerMode.wrappedValue = .manuallyExpanded
        try await Task.sleep(for: .milliseconds(320))
        #expect(top - scroll.contentView.bounds.minY >= margin)
        #expect(view.selectedRange() == selected)
    }

    @Test func editingShortScriptMovesFirstLineWithHeaderAndRestoresIt() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = MacLibrary(directory: directory)
        await library.load(selectFirstDocument: false)
        let shortText = "大家好，今天汇报本季度的团队进展。\n本季度收入增长18%，交付周期缩短到12天。\n接下来，我们继续夯实基础，完善 roadmap。"
        let (window, host, view, scroll, delegate) = try hostedEditor(text: shortText, library: library)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(150))
        host.layoutSubtreeIfNeeded()
        let viewport = scroll.convert(scroll.bounds, to: host)
        let margin = scroll.contentView.contentInsets.top
        let firstLine = view.convert(view.textContainerOrigin, to: host)
        // A borderless, offscreen test window doesn't receive a regular display
        // pass. Drive it until the native clip reaches the requested inset.
        func waitForInset(_ expected: CGFloat) async throws {
            let deadline = ContinuousClock.now + .seconds(1)
            repeat {
                try await Task.sleep(for: .milliseconds(16))
                host.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            } while scroll.contentView.contentInsets.top != expected && ContinuousClock.now < deadline
            let actual = scroll.contentView.contentInsets.top
            try #require(actual == expected)
        }
        try #require(window.makeFirstResponder(view))
        view.insertText("下一步，优先改善交付。", replacementRange: NSRange(location: shortText.utf16.count, length: 0))
        let selected = view.selectedRange()
        try await waitForInset(0)
        #expect(delegate.headerMode.wrappedValue == .editing)
        #expect(window.firstResponder === view)
        #expect(view.selectedRange() == selected)
        #expect(firstLine.y - view.convert(view.textContainerOrigin, to: host).y == margin)
        #expect(scroll.convert(scroll.bounds, to: host) == viewport)
        delegate.headerMode.wrappedValue = .manuallyExpanded
        try await waitForInset(margin)
        #expect(await delegate.editor.flush())
        #expect(view.convert(view.textContainerOrigin, to: host) == firstLine)
        #expect(scroll.convert(scroll.bounds, to: host) == viewport)
        #expect(view.selectedRange() == selected)
        #expect(!view.headerIsCompact)
    }

    @Test func alignmentRestoresAndUnknownValuesDefaultLeft() throws {
        let name = "OraloAlignmentTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = MacPreferences(defaults: defaults)
        #expect(preferences.textAlignment == .left)
        for alignment in ManuscriptAlignment.allCases {
            preferences.textAlignment = alignment
            #expect(MacPreferences(defaults: defaults).textAlignment == alignment)
        }
        defaults.set("unsupported", forKey: "mac.textAlignment")
        #expect(MacPreferences(defaults: defaults).textAlignment == .left)
    }

    @Test func editorAlignmentMovesGlyphsWithoutChangingTextSelectionOrReadings() throws {
        var document = ScriptDocument(text: "完善 roadmap。\n继续夯实基础。")
        try document.setPronunciation(Pronunciation(span: TextSpan((document.text as NSString).range(of: "roadmap")),
            term: "roadmap", reading: "/ˈroʊdˌmæp/", kind: .ipa))
        let view = ManuscriptTextView()
        view.refresh(document)
        let selection = (document.text as NSString).range(of: "roadmap")
        view.setSelectedRange(selection)
        let ruby = try #require(view.layoutManager as? PronunciationLayoutManager)
        let container = try #require(view.textContainer)
        let range = NSRange(location: 0, length: 1)
        var positions: [CGFloat] = []
        for alignment in ManuscriptAlignment.allCases {
            view.refresh(document, alignment: alignment.native)
            ruby.ensureLayout(for: container)
            positions.append(ruby.boundingRect(forGlyphRange: range, in: container).minX)
            #expect(view.string == document.text)
            #expect(view.selectedRange() == selection)
            #expect(ruby.readings == document.pronunciations)
            #expect((view.typingAttributes[.paragraphStyle] as? NSParagraphStyle)?.alignment == alignment.native)
        }
        #expect(positions[0] < positions[1] && positions[1] < positions[2])
        view.setFrameSize(CGSize(width: 480, height: 500))
        view.viewDidChangeEffectiveAppearance()
        #expect((view.textStorage?.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.alignment == .right)
        #expect(view.string == document.text)
        // A pending presentation change must leave a Chinese composition untouched.
        view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0))
        view.setMarkedText("pin", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        let composing = view.string
        view.refresh(document, alignment: .center)
        #expect(view.hasMarkedText())
        #expect(view.string == composing)
        view.insertText("拼音", replacementRange: view.markedRange())
        try document.applyTextEdit(NSRange(location: document.text.utf16.count, length: 0), replacement: "拼音")
        view.refresh(document)
        #expect(view.string == document.text)
        #expect((view.typingAttributes[.paragraphStyle] as? NSParagraphStyle)?.alignment == .center)
        #expect(ruby.readings.allSatisfy { $0.isAnchored(in: view.string) })
    }

    @Test func bothReadersKeepProgressHighlightAndRubyWhenAligned() throws {
        let sample = QuickScript.sample(localization: "zh-Hans")
        var document = ScriptDocument(text: sample.text)
        try document.setPronunciation(Pronunciation(span: TextSpan((sample.text as NSString).range(of: "roadmap")),
            term: "roadmap", reading: "/ˈroʊdˌmæp/", kind: .ipa))
        let session = try MacSpeechSession(snapshot: document.snapshot())
        defer { session.pause() }
        session.select(index: 2)
        let request = UUID()
        session.receive(.started(id: request, engine: "test"))
        session.receive(.transcript(id: request, text: session.snapshot.cues[2].text, isFinal: true, deliveryDelay: 0.2))
        let position = session.readingPosition
        #expect(session.follower.reading.confirmedCharacterCount > 1)
        for floating in [false, true] {
            let scroll = ReadingScrollView(frame: CGRect(x: 0, y: 0, width: 760, height: 400))
            let view = ReadingTextView(); scroll.documentView = view
            let color = HighlightColor(rgb: 0x16794F).nsColor
            var positions: [CGFloat] = [], focusOffsets: [CGFloat] = []
            for alignment in ManuscriptAlignment.allCases {
                view.update(.init(session: session), fontSize: 28, floating: floating, dark: false, highlightColor: color, alignment: alignment.native)
                view.fit(viewport: scroll.contentSize)
                let ruby = try #require(view.layoutManager as? PronunciationLayoutManager)
                let container = try #require(view.textContainer)
                let cueRange = (view.string as NSString).range(of: session.snapshot.cues[2].text)
                let glyph = ruby.glyphIndexForCharacter(at: cueRange.location)
                positions.append(ruby.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).minX)
                focusOffsets.append(scroll.contentView.bounds.minY)
                #expect(session.readingPosition == position)
                #expect(session.recording)
                #expect(ruby.readings.count == 1)
                #expect(ruby.readings.allSatisfy { $0.isAnchored(in: view.string) })
                #expect(!view.string.contains("/ˈroʊdˌmæp/"))
                #expect(view.textStorage?.attribute(.foregroundColor, at: cueRange.location, effectiveRange: nil) as? NSColor == color)
            }
            #expect(positions[0] < positions[1] && positions[1] < positions[2])
            #expect(focusOffsets.max()! - focusOffsets.min()! < 1)
        }
    }
}
