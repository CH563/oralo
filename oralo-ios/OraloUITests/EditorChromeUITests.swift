import XCTest

extension XCUIApplication {
    /// Text now scrolls behind the header. Anchor word-selection gestures to
    /// the last header row while it is visible, including any layout warning.
    @MainActor func expandedScriptTextPoint(x: CGFloat, y: CGFloat) -> XCUICoordinate {
        let text = textViews["saved-script-editor"]
        let check = buttons["check-sentence-layout"]
        let headerEnd = check.exists ? check : buttons["edit-speaking-estimate"]
        XCTAssertTrue(headerEnd.waitForExistence(timeout: 5))
        let top = headerEnd.frame.maxY + 12 - text.frame.minY
        return text.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: top + y))
    }
}

final class EditorChromeUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-library=\(UUID())", "--ui-rehearsal-fixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let script = app.buttons["script-Quarterly report"]
        XCTAssertTrue(script.waitForExistence(timeout: 15))
        script.tap()
        XCTAssertTrue(app.textViews["saved-script-editor"].waitForExistence(timeout: 8))
        return app
    }

    @MainActor private func capture(_ app: XCUIApplication, _ name: String) {
        let screenshot = app.screenshot()
        let image = XCTAttachment(screenshot: screenshot)
        image.name = name; image.lifetime = .keepAlways; add(image)
        // Keep isolated fixture screenshots available if Xcode stalls finalizing xcresult.
        let file = URL.temporaryDirectory.appendingPathComponent("oralo-\(name).png")
        if (try? screenshot.pngRepresentation.write(to: file, options: .atomic)) != nil {
            print("EDITOR_SCREENSHOT_PATH=\(file.path)")
        }
    }

    @MainActor private func assertViewport(_ view: XCUIElement, matches expected: CGRect,
                                           file: StaticString = #filePath, line: UInt = #line) {
        let frame = view.frame
        XCTAssertEqual(frame.minX, expected.minX, accuracy: 1, file: file, line: line)
        XCTAssertEqual(frame.minY, expected.minY, accuracy: 1, file: file, line: line)
        XCTAssertEqual(frame.width, expected.width, accuracy: 1, file: file, line: line)
        XCTAssertEqual(frame.height, expected.height, accuracy: 1, file: file, line: line)
    }

    @MainActor private func drag(_ view: XCUIElement, by distance: CGFloat) {
        let start = view.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance)),
                    withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    @MainActor func testReadingScrollCollapsesAndRevealsControls() {
        let app = launch()
        defer { app.terminate() }
        let body = app.textViews["saved-script-editor"]
        let title = app.textFields["script-title"]
        let estimate = app.buttons["edit-speaking-estimate"]
        let hint = app.staticTexts["Select a word, then choose Pronunciation to add a reading."]
        XCTAssertTrue(title.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(estimate.waitForExistence(timeout: 5))
        // Exercise the overlapping SwiftUI / UIKit hit regions with a real tap.
        estimate.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let pace = app.sliders["estimate-english-pace"]
        XCTAssertTrue(pace.waitForExistence(timeout: 5))
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(pace.waitForNonExistence(timeout: 5))
        XCTAssertTrue(hint.exists)
        let viewport = body.frame
        let initialReadingHeight = hint.frame.minY - estimate.frame.maxY
        XCTAssertGreaterThan(initialReadingHeight, 0)
        let initialText = body.value as? String
        let play = app.buttons["start-voice"]
        let expanded = play.frame
        XCTAssertEqual(play.label, "Start speaking")
        XCTAssertEqual(expanded.midX, body.frame.midX, accuracy: 1)
        capture(app, "editor-controls-expanded")
        // Stop partway down, with text passing both edges of the viewport.
        drag(body, by: -min(200, viewport.height * 0.4))
        let expand = app.buttons["expand-editor-controls"]
        XCTAssertTrue(expand.waitForExistence(timeout: 5))
        capture(app, "editor-controls-collapsed")
        // UIKit can keep an offscreen text field in the accessibility tree.
        // Its frame must be entirely above the manuscript and it must not intercept taps.
        for control in [title, estimate] where control.exists {
            XCTAssertFalse(control.isHittable)
            XCTAssertLessThanOrEqual(control.frame.maxY, viewport.minY + 1)
        }
        XCTAssertFalse(hint.exists)
        // More text is visible because the overlays recede, with no viewport resize.
        assertViewport(body, matches: viewport)
        XCTAssertGreaterThan(play.frame.minY - viewport.minY, initialReadingHeight + 70)
        XCTAssertLessThan(play.frame.width, expanded.width * 0.75)
        XCTAssertGreaterThanOrEqual(min(play.frame.width, play.frame.height), 44)
        XCTAssertEqual(play.frame.midX, expanded.midX, accuracy: 1)
        XCTAssertEqual(play.frame.midY, expanded.midY, accuracy: 1)
        XCTAssertEqual(body.value as? String, initialText)
        // Reverse before reaching the start. Pull-to-top alone must not be needed.
        drag(body, by: 40)
        XCTAssertTrue(title.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        XCTAssertTrue(hint.exists)
        assertViewport(body, matches: viewport)
        assertViewport(play, matches: expanded)
        body.swipeUp()
        XCTAssertTrue(expand.waitForExistence(timeout: 5))
        assertViewport(body, matches: viewport)
        body.swipeDown()
        XCTAssertTrue(title.wait(for: \.isHittable, toEqual: true, timeout: 5))
        assertViewport(body, matches: viewport)
        XCTAssertEqual(play.frame.midX, body.frame.midX, accuracy: 1)
        body.swipeUp()
        XCTAssertTrue(expand.waitForExistence(timeout: 5))
        capture(app, "editor-end-of-script")
        expand.tap()
        XCTAssertTrue(title.wait(for: \.isHittable, toEqual: true, timeout: 5))
        assertViewport(body, matches: viewport)
        assertViewport(play, matches: expanded)
        capture(app, "editor-end-of-script-expanded")
        app.buttons["script-options"].tap()
        app.buttons["toggle-sentences"].tap()
        let sentence = app.scrollViews["sentence-scroll"]
        XCTAssertTrue(sentence.waitForExistence(timeout: 5))
        let sentenceFrame = sentence.frame
        let pause = app.buttons["pause-mark-0"]
        XCTAssertTrue(pause.isHittable)
        let firstY = pause.frame.midY
        drag(sentence, by: -72)
        XCTAssertTrue(expand.waitForExistence(timeout: 5))
        assertViewport(sentence, matches: sentenceFrame)
        let scrolledY = pause.frame.midY
        XCTAssertGreaterThan(firstY - scrolledY, 28)
        XCTAssertLessThanOrEqual(firstY - scrolledY, 80, "Header changes must not add to finger travel")
        expand.tap()
        XCTAssertTrue(title.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(pause.frame.midY, scrolledY, accuracy: 1)
        sentence.swipeUp()
        XCTAssertTrue(expand.waitForExistence(timeout: 5))
        assertViewport(sentence, matches: sentenceFrame)
        XCTAssertEqual(play.frame.midX, sentence.frame.midX, accuracy: 1)
        XCTAssertEqual(play.frame.midY, expanded.midY, accuracy: 1)
        capture(app, "editor-sentences-collapsed")
        expand.tap()
        XCTAssertTrue(title.wait(for: \.isHittable, toEqual: true, timeout: 5))
        assertViewport(sentence, matches: sentenceFrame)
    }

    @MainActor func testOptionsSheetKeepsDraftOnSwipeAndOpensOriginal() {
        let app = launch()
        defer { app.terminate() }
        let body = app.textViews["saved-script-editor"]
        body.tap()
        body.typeText(" Edited draft.")
        let edited = body.value as? String ?? ""
        XCTAssertTrue(edited.contains("Edited draft."))

        let options = app.buttons["script-options"]
        let close = app.buttons["close-script-options"]
        options.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["open-read-aloud"].isHittable)
        capture(app, "editor-script-options")

        // Drag the sheet header, avoiding the scrollable rows below it.
        let header = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: app.frame.width / 2, dy: close.frame.midY - app.frame.minY))
        header.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.96)),
                     withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertEqual(body.value as? String, edited)

        options.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        let original = app.buttons["view-original"]
        if !original.exists || !original.isHittable { app.swipeUp() }
        XCTAssertTrue(original.waitForExistence(timeout: 5))
        XCTAssertTrue(original.isHittable)
        original.tap()
        let originalBar = app.navigationBars["Original"]
        XCTAssertTrue(originalBar.waitForExistence(timeout: 5))
        originalBar.buttons["Done"].tap()
        XCTAssertTrue(originalBar.waitForNonExistence(timeout: 5))
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        XCTAssertEqual(body.value as? String, edited)
        XCTAssertTrue(options.isHittable)
    }

    @MainActor func testDarkOptionsKeepLanguageAndOpenPreview() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-library=\(UUID())", "--ui-appearance=dark", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        defer { app.terminate() }
        let sample = app.buttons["sample-script"]
        XCTAssertTrue(sample.waitForExistence(timeout: 12))
        sample.tap()
        let options = app.buttons["script-options"]
        XCTAssertTrue(options.waitForExistence(timeout: 8))
        options.tap()
        let listen = app.buttons["open-read-aloud"]
        XCTAssertTrue(listen.waitForExistence(timeout: 5))
        XCTAssertEqual(listen.label, "试听")
        for id in ["rehearse-script", "open-floating-prompt", "toggle-sentences", "start-manual", "rehearsal-history"] {
            XCTAssertTrue(app.buttons[id].isHittable, id)
        }
        capture(app, "editor-options-zh-dark")
        let language = app.buttons["editor-speech-language"]
        XCTAssertTrue(language.isHittable)
        language.tap()
        app.buttons["日本語"].tap()
        XCTAssertTrue(listen.isHittable)
        app.buttons["close-script-options"].tap()
        options.tap()
        XCTAssertTrue(language.waitForExistence(timeout: 5))
        XCTAssertTrue([language.label, language.value as? String ?? ""].joined().contains("日本語"))
        listen.tap()
        XCTAssertTrue(app.buttons["read-aloud-whole"].waitForExistence(timeout: 6))
    }

    @MainActor func testTypingKeepsFocusAndPersistsWithCompactControls() {
        let app = launch()
        defer { app.terminate() }
        let title = app.textFields["script-title"]
        title.tap(); title.typeText(" revised")
        let renamedTitle = title.value as? String ?? ""
        XCTAssertTrue(renamedTitle.contains("revised"))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(title.exists, "Renaming must keep the focused title field mounted")
        XCTAssertFalse(app.buttons["start-voice"].exists)
        XCTAssertFalse(app.buttons["edit-speaking-estimate"].exists)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["start-voice"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        let body = app.textViews["saved-script-editor"]
        let original = body.value as? String ?? ""
        let viewport = body.frame
        drag(body, by: -72)
        XCTAssertTrue(app.buttons["expand-editor-controls"].waitForExistence(timeout: 5))
        assertViewport(body, matches: viewport)
        // The center of the seeded paragraph can be a pronunciation link.
        body.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        body.typeText(" Added words.")
        XCTAssertTrue(app.buttons["expand-editor-controls"].waitForExistence(timeout: 5))
        XCTAssertFalse(title.exists)
        XCTAssertFalse(app.buttons["start-voice"].exists)
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        XCTAssertTrue((body.value as? String ?? "").contains("Added words."))
        XCTAssertGreaterThan((body.value as? String ?? "").count, original.count)
        body.typeText(" More text.")
        XCTAssertTrue((body.value as? String ?? "").contains("Added words. More text."))
        capture(app, "editor-keyboard-compact")
        app.buttons["expand-editor-controls"].tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["start-voice"].waitForExistence(timeout: 5))
        assertViewport(body, matches: viewport)
        let edited = body.value as? String
        app.buttons["back-to-library"].tap()
        let script = app.buttons["script-\(renamedTitle)"]
        XCTAssertTrue(script.waitForExistence(timeout: 8)); script.tap()
        XCTAssertEqual(body.value as? String, edited)
        XCTAssertEqual(title.value as? String, renamedTitle)
    }
}
