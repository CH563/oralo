import XCTest

final class PronunciationUITests: XCTestCase {
    @MainActor private func launch(seeded: Bool = false, dark: Bool = false, large: Bool = false, chinese: Bool = false,
                                   fixture: String = "--ui-pronunciation-fixture") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-library=\(UUID().uuidString)", fixture,
            "-AppleLanguages", chinese ? "(zh-Hans)" : "(en)", "-AppleLocale", chinese ? "zh_CN" : "en_US",
            dark ? "--ui-appearance=dark" : "--ui-appearance=light"]
        if seeded { app.launchArguments.append("--ui-pronunciation-seeded") }
        if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
        openScript(app)
        return app
    }

    @MainActor private func openScript(_ app: XCUIApplication) {
        let card = app.buttons["script-Reading rehearsal"]
        XCTAssertTrue(card.waitForExistence(timeout: 15)); card.tap()
        XCTAssertTrue(app.textViews["saved-script-editor"].waitForExistence(timeout: 8))
    }

    @MainActor private func assertPreview(_ app: XCUIApplication, term: String, reading: String, shown: Bool = true) {
        let preview = app.staticTexts["pronunciation-preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["pronunciation-save"].wait(for: \.isEnabled, toEqual: true, timeout: 6))
        XCTAssertEqual(preview.label, term)
        XCTAssertEqual(preview.value as? String, reading)
        XCTAssertFalse(app.textFields["pronunciation-input"].exists)
        XCTAssertFalse(app.textViews["pronunciation-input"].exists)
        XCTAssertFalse(app.buttons["pronunciation-restore"].exists)
        XCTAssertTrue(app.buttons["pronunciation-listen"].isEnabled)
        XCTAssertEqual(app.switches["pronunciation-show"].value as? String, shown ? "1" : "0")
    }

    @MainActor private func reopenReading(_ app: XCUIApplication, term: String, reading: String) {
        app.terminate()
        app.launch()
        openScript(app)
        openReading(app, term)
        assertPreview(app, term: term, reading: reading)
        app.buttons["pronunciation-cancel"].tap()
    }

    @MainActor func testJapaneseSelectionSavesAndReopensKana() throws {
        let kana = "とうきょう"
        let roman = try XCTUnwrap(kana.applyingTransform(StringTransform("Hiragana-Latin"), reverse: false))
        checkReading(fixture: "--ui-ja-reading", term: "東京", expected: kana, alternate: roman)
    }

    @MainActor func testKoreanSelectionSavesAndReopensRomanization() {
        checkReading(fixture: "--ui-ko-reading", term: "서울", expected: "seoul")
    }

    @MainActor func testSwitchingToMissingReadingDisablesSaveAndRestoresSavedPinyin() {
        continueAfterFailure = false
        let app = launch(seeded: true, chinese: true)
        defer { app.terminate() }
        openReading(app, "夯实")
        assertPreview(app, term: "夯实", reading: "hāng shí")
        capture(app, "pinyin-zh-Hans")
        let language = app.buttons["pronunciation-kind"]
        language.tap()
        app.descendants(matching: .any)["美式音标"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["pronunciation-no-match"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["pronunciation-preview"].exists)
        XCTAssertFalse(app.buttons["pronunciation-save"].isEnabled)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        capture(app, "no-match-zh-Hans")
        language.tap()
        app.descendants(matching: .any)["中文拼音"].firstMatch.tap()
        assertPreview(app, term: "夯实", reading: "hāng shí")
        app.buttons["pronunciation-cancel"].tap()
    }

    @MainActor private func checkReading(fixture: String, term: String, expected: String, alternate: String? = nil) {
        continueAfterFailure = false
        let app = launch(fixture: fixture)
        defer { app.terminate() }
        app.expandedScriptTextPoint(x: 39, y: 27).doubleTap()
        let action = app.menuItems["Pronunciation"]
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        action.tap()
        assertPreview(app, term: term, reading: expected)
        if let alternate {
            for reading in [alternate, expected] {
                app.buttons["pronunciation-candidates"].tap()
                let option = app.descendants(matching: .any)[reading].firstMatch
                XCTAssertTrue(option.waitForExistence(timeout: 4))
                option.tap()
                assertPreview(app, term: term, reading: reading)
            }
        }
        capture(app, "reading-\(term)")
        app.buttons["pronunciation-listen"].tap()
        app.buttons["pronunciation-save"].tap()
        XCTAssertTrue(app.buttons["pronunciation-count"].waitForExistence(timeout: 5))
        capture(app, "editor-\(term)")
        reopenReading(app, term: term, reading: expected)
        options(app, "open-read-aloud")
        let firstCue = app.staticTexts["cue-0"]
        XCTAssertTrue(firstCue.waitForExistence(timeout: 6))
        XCTAssertEqual(firstCue.value as? String, "\(term): \(expected)")
        capture(app, "reader-\(term)")
        app.buttons["Done"].tap()
    }

    @MainActor func testSelectWordListenSaveReopenAndSpeak() {
        let app = launch()
        defer { app.terminate() }
        let text = app.textViews["saved-script-editor"]
        // Real text selection and UIKit edit menu, rather than a test-only sheet shortcut.
        app.expandedScriptTextPoint(x: 65, y: 27).doubleTap()
        let action = app.menuItems["Pronunciation"]
        XCTAssertTrue(action.waitForExistence(timeout: 5), app.debugDescription)
        action.tap()
        let reading = "/ˈɹoʊdˌmæp/"
        assertPreview(app, term: "roadmap", reading: reading)
        capture(app, "01-english-pronunciation")
        app.buttons["pronunciation-listen"].tap()
        app.buttons["pronunciation-save"].tap()
        XCTAssertTrue(app.buttons["pronunciation-count"].waitForExistence(timeout: 5))
        reopenReading(app, term: "roadmap", reading: reading)
        capture(app, "02-saved-preparation")
        options(app, "start-manual")
        XCTAssertTrue(app.buttons["readiness-start-manual"].waitForExistence(timeout: 5)); app.buttons["readiness-start-manual"].tap()
        XCTAssertTrue(app.buttons["show-controls-waveform"].waitForExistence(timeout: 5))
        assertAnchor(app)
        capture(app, "03-annotated-presentation")
        XCTAssertFalse(app.buttons["pronunciation-listen"].exists)
        app.buttons["show-controls-waveform"].tap()
        app.buttons["next-cue"].tap()
        assertAnchor(app)
        app.buttons["exit-presentation"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["finish-session"].waitForExistence(timeout: 5)); app.buttons["finish-session"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["review-back-script"].waitForExistence(timeout: 8)); app.buttons["review-back-script"].tap()
        XCTAssertTrue(text.waitForExistence(timeout: 5))
    }

    @MainActor func testSavedReadingsAreReadOnlyAndSupportHideDeleteAndUndo() {
        let app = launch(seeded: true, dark: true)
        defer { app.terminate() }
        openReading(app, "夯实")
        assertPreview(app, term: "夯实", reading: "hāng shí")
        capture(app, "04-chinese-dark")
        app.buttons["pronunciation-cancel"].tap()
        openReading(app, "roadmap")
        let reading = "/ˈɹoʊdˌmæp/"
        assertPreview(app, term: "roadmap", reading: reading)
        capture(app, "05-english-preview-dark")
        app.switches["pronunciation-show"].tap()
        app.buttons["pronunciation-save"].tap()
        openReading(app, "roadmap")
        assertPreview(app, term: "roadmap", reading: reading, shown: false)
        app.buttons["pronunciation-remove"].tap()
        let undo = app.buttons["undo-pronunciation-removal"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5)); undo.tap()
        XCTAssertTrue(app.buttons["pronunciation-count"].label.contains("3"))
        options(app, "start-manual")
        XCTAssertTrue(app.buttons["readiness-start-manual"].waitForExistence(timeout: 5)); app.buttons["readiness-start-manual"].tap()
        XCTAssertTrue(app.buttons["show-controls-waveform"].waitForExistence(timeout: 5))
        app.buttons["show-controls-waveform"].tap(); app.buttons["next-cue"].tap()
        assertAnchor(app)
        app.buttons["hide-controls"].tap()
        capture(app, "06-pinyin-speaking-dark")
    }

    @MainActor func testAnnotatedReadingAtAccessibilitySize() {
        let app = launch(seeded: true, large: true)
        defer { app.terminate() }
        options(app, "start-manual")
        XCTAssertTrue(app.buttons["readiness-start-manual"].waitForExistence(timeout: 5)); app.buttons["readiness-start-manual"].tap()
        XCTAssertTrue(app.buttons["show-controls-waveform"].waitForExistence(timeout: 5))
        assertAnchor(app)
        capture(app, "07-accessibility-reading")
        app.buttons["show-controls-waveform"].tap(); app.buttons["next-cue"].tap()
        assertAnchor(app)
    }

    @MainActor func testAddChinesePinyinFromSelectedText() {
        let app = launch()
        defer { app.terminate() }
        let text = app.textViews["saved-script-editor"]
        app.expandedScriptTextPoint(x: 42, y: 84).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        text.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 42, dy: 84)).doubleTap()
        XCTAssertTrue(app.menuItems["Pronunciation"].waitForExistence(timeout: 5))
        app.menuItems["Pronunciation"].tap()
        let reading = "hāng shí"
        assertPreview(app, term: "夯实", reading: reading)
        capture(app, "08-add-pinyin-light")
        app.buttons["pronunciation-listen"].tap()
        app.buttons["pronunciation-save"].tap()
        XCTAssertTrue(app.buttons["pronunciation-count"].waitForExistence(timeout: 5))
        reopenReading(app, term: "夯实", reading: reading)
    }

    @MainActor func testEditingAnnotatedWordRequiresReviewAndUndoRestoresIt() {
        let app = launch(seeded: true)
        defer { app.terminate() }
        let text = app.textViews["saved-script-editor"]
        // Enter text editing beside the first word; tapping its annotation opens the sheet.
        app.expandedScriptTextPoint(x: 250, y: 45).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        text.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 65, dy: 45)).doubleTap()
        XCTAssertTrue(app.menuItems["Cut"].waitForExistence(timeout: 5))
        app.menuItems["Cut"].tap()
        app.buttons["expand-editor-controls"].tap()
        XCTAssertTrue(app.staticTexts["reading-needs-review"].waitForExistence(timeout: 5))
        options(app, "undo-edit")
        XCTAssertTrue(app.staticTexts["reading-needs-review"].waitForNonExistence(timeout: 5))
        XCTAssertTrue((text.value as? String ?? "").hasPrefix("roadmap"))
        XCTAssertTrue(app.buttons["pronunciation-count"].label.contains("3"))
    }

    @MainActor private func openReading(_ app: XCUIApplication, _ term: String) {
        XCTAssertTrue(app.buttons["pronunciation-count"].waitForExistence(timeout: 5))
        app.buttons["pronunciation-count"].tap()
        XCTAssertTrue(app.buttons["reading-item-\(term)"].waitForExistence(timeout: 5))
        app.buttons["reading-item-\(term)"].tap()
        XCTAssertTrue(app.buttons["pronunciation-save"].waitForExistence(timeout: 5))
    }
    @MainActor private func options(_ app: XCUIApplication, _ action: String) {
        app.buttons["script-options"].tap()
        XCTAssertTrue(app.buttons[action].waitForExistence(timeout: 5)); app.buttons[action].tap()
    }
    @MainActor private func assertAnchor(_ app: XCUIApplication) {
        let line = app.staticTexts["reading-line"], viewport = app.descendants(matching: .any)["script-scroll"].firstMatch
        expectation(for: NSPredicate { _, _ in
            abs(line.frame.midY - (viewport.frame.minY + viewport.frame.height * 0.34)) < 6
        }, evaluatedWith: line)
        waitForExpectations(timeout: 4)
    }
    @MainActor private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
