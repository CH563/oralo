import AppKit
import Testing
import OraloCore
@testable import OraloMac

@MainActor struct FloatingAppearanceTests {
    @Test func appearancePersistsAndInvalidValuesFallBack() throws {
        let name = "OraloAppearanceTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = MacPreferences(defaults: defaults)
        #expect(preferences.floatingLineSpacing == 5)
        #expect(preferences.lineSpacing == 12)
        preferences.lineSpacing = 20
        preferences.theme = .dark
        preferences.libraryLayout = .list
        preferences.showWelcome = false
        preferences.fontSize = 52
        preferences.floatingFontSize = 24
        preferences.transparency = 0.6
        preferences.mirror = true
        preferences.compatibility = true
        preferences.colorPanelMode = 1
        #expect(preferences.floatingHighlight == .indigo)
        preferences.floatingLineSpacing = 17
        preferences.floatingHighlight = .custom
        preferences.floatingCustomHighlight = try #require(HighlightColor(hex: "  #d45a87  "))
        let reopened = MacPreferences(defaults: defaults)
        #expect(reopened.floatingLineSpacing == 17)
        #expect(reopened.lineSpacing == 20)
        #expect(reopened.theme == .dark)
        #expect(reopened.libraryLayout == .list)
        #expect(!reopened.showWelcome)
        #expect(reopened.fontSize == 52)
        #expect(reopened.floatingFontSize == 24)
        #expect(reopened.transparency == 0.6)
        #expect(reopened.mirror)
        #expect(reopened.compatibility)
        #expect(reopened.colorPanelMode == 1)
        #expect(reopened.floatingHighlight == .custom)
        #expect(reopened.floatingCustomHighlight.hex == "#D45A87")
        #expect(HighlightColor(hex: "#11223300") == nil)
        #expect(HighlightColor(hex: "#GGHHII") == nil)
        #expect(HighlightColor(hex: "#12") == nil)
        defaults.set(-10, forKey: "mac.floatingLineSpacing")
        defaults.set("invalid", forKey: "mac.floatingHighlight")
        defaults.set("#00000000", forKey: "mac.floatingCustomHighlight")
        let recovered = MacPreferences(defaults: defaults)
        #expect(recovered.floatingLineSpacing == 0)
        #expect(recovered.floatingHighlight == .indigo)
        #expect(recovered.floatingCustomHighlight.hex == "#5056F5")
    }
    @Test func reflowAndRecolorKeepCursorAndPronunciationAnchors() throws {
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
        let scroll = ReadingScrollView(frame: CGRect(x: 0, y: 0, width: 520, height: 170))
        let view = ReadingTextView(); scroll.documentView = view
        view.update(.init(session: session), fontSize: 28, floating: true, dark: false)
        view.fit(viewport: scroll.contentSize)
        let original = view.string, oldHeight = view.frame.height
        let ruby = try #require(view.layoutManager as? PronunciationLayoutManager)
        let readings = ruby.readings
        #expect(readings.count == 1)
        let color = HighlightColor(rgb: 0x16794F).nsColor
        view.update(.init(session: session), fontSize: 28, floating: true, dark: false, lineSpacing: 18, highlightColor: color)
        view.fit(viewport: scroll.contentSize)
        #expect(view.frame.height > oldHeight)
        #expect(view.string == original)
        #expect(session.currentIndex == 2)
        #expect(session.readingPosition == position)
        #expect(session.recording)
        #expect(ruby.readings == readings)
        #expect(ruby.readings.allSatisfy { $0.isAnchored(in: view.string) })
        let storage = try #require(view.textStorage)
        #expect((storage.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.lineSpacing == 18)
        let cueStart = (view.string as NSString).range(of: session.snapshot.cues[2].text).location
        #expect(storage.attribute(.foregroundColor, at: cueStart, effectiveRange: nil) as? NSColor == color)
        let nextColor = HighlightColor(rgb: 0xC03970).nsColor
        let height = view.frame.height
        view.update(.init(session: session), fontSize: 28, floating: true, dark: false, lineSpacing: 18, highlightColor: nextColor)
        view.fit(viewport: scroll.contentSize)
        #expect(storage.attribute(.foregroundColor, at: cueStart, effectiveRange: nil) as? NSColor == nextColor)
        #expect(view.frame.height == height)
        #expect(session.readingPosition == position)
        // Normal presentation keeps its independent spacing and palette.
        view.update(.init(session: session), fontSize: 40, floating: false, dark: false)
        view.fit(viewport: scroll.contentSize)
        #expect((storage.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.lineSpacing == 12)
        #expect(session.readingPosition == position)
    }
    @Test func readAloudScrollsAndPaintsTheSpokenCueWithoutRecognition() throws {
        var document = ScriptDocument(text: "开场第一段。\n第二段会换行并且占用两行以上的空间。\n第三段继续。\n最后介绍 roadmap。")
        try document.setPronunciation(Pronunciation(span: TextSpan((document.text as NSString).range(of: "roadmap")),
            term: "roadmap", reading: "/ˈroʊdˌmæp/", kind: .ipa))
        let snapshot = try document.snapshot()
        let scroll = ReadingScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        let view = ReadingTextView(); scroll.documentView = view
        let accent = HighlightColor(rgb: 0x16794F).nsColor
        func show(_ position: ReadingCursor.Position) {
            let content = MacReaderContent(snapshot: snapshot, position: position)
            #expect(content.select == nil)
            view.update(content, fontSize: 30, floating: false, dark: false, highlightColor: accent)
            view.fit(viewport: scroll.contentSize)
        }
        show(.init(cueIndex: 0, characterCount: 2))
        let storage = try #require(view.textStorage)
        let firstOffset = scroll.contentView.bounds.minY
        #expect(storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == accent)
        show(.init(cueIndex: snapshot.cues.count - 1, characterCount: 4))
        let lastStart = (view.string as NSString).range(of: "最后介绍").location
        try #require(lastStart != NSNotFound)
        #expect(scroll.contentView.bounds.minY > firstOffset + scroll.contentSize.height)
        #expect(storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor != accent)
        #expect(storage.attribute(.foregroundColor, at: lastStart, effectiveRange: nil) as? NSColor == accent)
        #expect(storage.attribute(.underlineStyle, at: lastStart, effectiveRange: nil) == nil)
        let ruby = try #require(view.layoutManager as? PronunciationLayoutManager)
        #expect(ruby.readings.count == 1)
        #expect(ruby.readings.first?.isAnchored(in: view.string) == true)
        show(.init(cueIndex: 0, characterCount: 0))
        #expect(abs(scroll.contentView.bounds.minY - firstOffset) < 1)
    }
    @Test func tallerSettingsStayOnScreenWithoutCoveringPrompt() {
        let screen = CGRect(x: 0, y: 40, width: 1440, height: 800)
        let prompt = FloatingGeometry.nearCamera(size: FloatingGeometry.standard, visible: screen)
        let settings = FloatingGeometry.settingsFrame(beside: prompt, visible: screen)
        #expect(screen.contains(settings))
        #expect(!settings.intersects(prompt))
        let smallScreen = CGRect(x: -1200, y: 0, width: 1024, height: 540)
        let smallPrompt = FloatingGeometry.nearCamera(size: FloatingGeometry.minimum, visible: smallScreen)
        let smallSettings = FloatingGeometry.settingsFrame(beside: smallPrompt, visible: smallScreen, contentSize: CGSize(width: 340, height: 600))
        #expect(smallScreen.contains(smallSettings))
        #expect(smallSettings.height == 524)
    }
    @Test func nativePaletteColorsAreOpaqueAndCornersRespectVisibleScreen() throws {
        let color = try #require(HighlightColor(nsColor: NSColor(srgbRed: 0.8, green: 0.2, blue: 0.4, alpha: 0.2)))
        #expect(color.hex == "#CC3366")
        #expect(color.nsColor.alphaComponent == 1)
        let visible = CGRect(x: -1400, y: 42, width: 1400, height: 850)
        for corner in FloatingCorner.allCases {
            let frame = FloatingGeometry.corner(corner, size: FloatingGeometry.standard, visible: visible)
            #expect(visible.contains(frame))
            #expect(corner.isLeft ? frame.minX == visible.minX + 8 : frame.maxX == visible.maxX - 8)
            #expect(corner.isTop ? frame.maxY == visible.maxY - 8 : frame.minY == visible.minY + 8)
            #expect(frame.size == FloatingGeometry.standard)
            let settings = FloatingGeometry.settingsFrame(beside: frame, visible: visible)
            #expect(visible.contains(settings))
            #expect(!settings.intersects(frame))
        }
    }

}


@MainActor struct HighlightColorIsolationTests {
    @Test(arguments: [false, true])
    func paletteDoesNotRecolorManuscriptOrTyping(dark: Bool) throws {
        var document = ScriptDocument(text: "接下来完善 roadmap。\n继续夯实基础。")
        let term = (document.text as NSString).range(of: "roadmap")
        try document.setPronunciation(Pronunciation(span: TextSpan(term), term: "roadmap",
            reading: "/ˈroʊdˌmæp/", kind: .ipa))
        let view = ManuscriptTextView()
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        view.refresh(document, alignment: .center)
        let storage = try #require(view.textStorage)
        let ruby = try #require(view.layoutManager as? PronunciationLayoutManager)
        let original = NSAttributedString(attributedString: storage)
        let palette = NSColorPanel(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        palette.isReleasedWhenClosed = false
        defer { palette.close() }
        for selection in [term, NSRange(location: 0, length: 0)] {
            view.setSelectedRange(selection)
            let typingColor = view.typingAttributes[.foregroundColor] as? NSColor
            palette.color = .systemGreen
            // NSColorPanel dispatches this to the text responder as well as its target.
            view.changeColor(palette)
            #expect(storage.isEqual(to: original))
            #expect(view.typingAttributes[.foregroundColor] as? NSColor == typingColor)
            #expect(view.selectedRange() == selection)
            #expect(ruby.readings == document.pronunciations)
        }
        let reopened = ManuscriptTextView()
        reopened.appearance = view.appearance
        reopened.refresh(document, alignment: .center)
        #expect(reopened.attributedString().isEqual(to: original))
    }
}
