import XCTest

final class LanguageReadAloudUITests: XCTestCase {
    @MainActor func testLandscapePreviewKeepsAnnotationsAndVoiceOptions() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-library=\(UUID())", "--ui-pronunciation-fixture", "--ui-pronunciation-seeded",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { XCUIDevice.shared.orientation = .portrait; app.terminate() }
        let script = app.buttons["script-Reading rehearsal"]
        XCTAssertTrue(script.waitForExistence(timeout: 12))
        script.tap()
        XCTAssertTrue(app.buttons["script-options"].waitForExistence(timeout: 8))
        app.buttons["script-options"].tap()
        app.buttons["open-read-aloud"].tap()
        let play = app.buttons["read-aloud-whole"]
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        XCUIDevice.shared.orientation = .landscapeLeft
        let settings = app.buttons["Voice"]
        XCTAssertTrue(settings.waitForExistence(timeout: 6))
        XCTAssertTrue(play.isHittable)
        XCTAssertTrue((app.staticTexts["cue-0"].value as? String ?? "").contains("roadmap"))
        XCTAssertLessThan(app.staticTexts["reading-line"].frame.maxY, play.frame.minY)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Landscape annotated preview"; screenshot.lifetime = .keepAlways; add(screenshot)
        settings.tap()
        XCTAssertTrue(app.sliders["Reading speed"].waitForExistence(timeout: 5))
    }

    @MainActor func testPlaybackFollowsTheReadingLineWithoutEnablingCueSelection() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-library=\(UUID())", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["sample-script"].waitForExistence(timeout: 12))
        app.buttons["sample-script"].tap()
        XCTAssertTrue(app.buttons["script-options"].waitForExistence(timeout: 8))
        app.buttons["script-options"].tap()
        app.buttons["open-read-aloud"].tap()

        let line = app.staticTexts["reading-line"]
        let viewport = app.descendants(matching: .any)["script-scroll"].firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 5))
        let initialAnchor = line.frame.midY
        XCTAssertEqual(line.value as? String, "Sentence 1, 0 characters read")
        XCTAssertTrue(app.staticTexts["cue-0"].exists)
        XCTAssertFalse(app.buttons["cue-0"].exists)
        XCTAssertFalse(app.buttons["show-controls-waveform"].exists)
        let play = app.buttons["read-aloud-whole"]
        XCTAssertEqual(play.label, "Read entire script")
        XCTAssertGreaterThanOrEqual(min(play.frame.width, play.frame.height), 44)
        play.tap()
        let pause = app.buttons["read-aloud-pause"]
        XCTAssertTrue(pause.waitForExistence(timeout: 5))
        XCTAssertEqual(pause.label, "Pause")
        XCTAssertEqual(app.buttons["read-aloud-stop"].label, "Stop")
        XCTAssertGreaterThanOrEqual(min(pause.frame.width, pause.frame.height), 44)
        expectation(for: NSPredicate(format: "value BEGINSWITH 'Sentence 2,'"), evaluatedWith: line)
        waitForExpectations(timeout: 18)
        pause.tap()
        expectation(for: NSPredicate(format: "label == 'Continue'"), evaluatedWith: pause)
        waitForExpectations(timeout: 5)
        let paused = try XCTUnwrap(line.value as? String)
        XCTAssertEqual(line.frame.midY, initialAnchor, accuracy: 6)
        XCTAssertEqual(line.frame.midY, viewport.frame.minY + viewport.frame.height * 0.34, accuracy: 6)
        XCTAssertEqual(pause.frame.height, app.buttons["read-aloud-stop"].frame.height, accuracy: 2)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Spoken line in the presentation reader"; screenshot.lifetime = .keepAlways; add(screenshot)
        viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.79)).tap()
        XCTAssertEqual(line.value as? String, paused)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        pause.tap()
        expectation(for: NSPredicate(format: "value != %@", paused), evaluatedWith: line)
        waitForExpectations(timeout: 8)
        app.buttons["read-aloud-stop"].tap()
        XCTAssertTrue(app.buttons["read-aloud-whole"].waitForExistence(timeout: 5))
        XCTAssertEqual(line.value as? String, "Sentence 1, 0 characters read")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["script-options"].waitForExistence(timeout: 5))
    }

    @MainActor func testReadOnlySelectionFinishesInPlaceAndReturnsToTheEditor() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-library=\(UUID())", "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "--ui-appearance=dark"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["sample-script"].waitForExistence(timeout: 12))
        app.buttons["sample-script"].tap()
        let text = app.textViews["saved-script-editor"]
        XCTAssertTrue(text.waitForExistence(timeout: 8))
        let original = try XCTUnwrap(text.value as? String)
        app.expandedScriptTextPoint(x: 53, y: 27).doubleTap()
        XCTAssertTrue(app.menuItems["Copy"].waitForExistence(timeout: 5))
        app.buttons["script-options"].tap()
        app.buttons["open-read-aloud"].tap()
        let selected = app.buttons["read-aloud-selection"]
        XCTAssertTrue(selected.waitForExistence(timeout: 5))
        selected.tap()
        let line = app.staticTexts["reading-line"]
        expectation(for: NSPredicate(format: "value == 'Sentence 1, 5 characters read'"), evaluatedWith: line)
        waitForExpectations(timeout: 8)
        XCTAssertTrue(selected.waitForExistence(timeout: 6))
        XCTAssertEqual(line.value as? String, "Sentence 1, 5 characters read")
        app.buttons["Done"].tap()
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        XCTAssertEqual(text.value as? String, original)
        app.buttons["script-options"].tap()
        app.buttons["open-read-aloud"].tap()
        XCTAssertTrue(selected.waitForExistence(timeout: 5))
    }

    @MainActor func testJapaneseAndKoreanPreparationAndReadAloudControls() {
        continueAfterFailure = false
        for (language, title, whole, done) in [
            ("ja", "チームの四半期報告", "原稿全体を読む", "完了"),
            ("ko", "팀 분기 보고", "원고 전체 읽기", "완료")
        ] {
            let app = XCUIApplication()
            app.launchArguments = ["--ui-library=\(UUID())", "-AppleLanguages", "(\(language))"]
            app.launch()
            defer { app.terminate() }
            XCTAssertTrue(app.buttons["settings"].waitForExistence(timeout: 15))
            app.buttons["settings"].tap()
            let interfaceLanguage = app.descendants(matching: .any)["interface-language"].firstMatch
            XCTAssertTrue(interfaceLanguage.waitForExistence(timeout: 6))
            let name = language == "ja" ? "日本語" : "한국어"
            XCTAssertTrue((interfaceLanguage.label + (interfaceLanguage.value as? String ?? "")).contains(name))
            let settings = XCTAttachment(screenshot: app.screenshot())
            settings.name = "settings-\(language)"; settings.lifetime = .keepAlways; add(settings)
            app.buttons["close-settings"].tap()
            XCTAssertTrue(app.buttons["sample-script"].waitForExistence(timeout: 12))
            app.buttons["sample-script"].tap()
            XCTAssertTrue(app.textFields["script-title"].waitForExistence(timeout: 8))
            XCTAssertEqual(app.textFields["script-title"].value as? String, title)
            let countPattern = language == "ja" ? "[0-9,]+ 文字.*" : "[0-9,]+자.*"
            let counts = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", countPattern)).firstMatch
            XCTAssertTrue(counts.waitForExistence(timeout: 5))
            XCTAssertTrue(counts.label.contains(language == "ja" ? "文字" : "자"))
            XCTAssertFalse(counts.label.contains("characters"))
            app.buttons["script-options"].tap()
            XCTAssertTrue(app.buttons["open-read-aloud"].waitForExistence(timeout: 5))
            app.buttons["open-read-aloud"].tap()
            let entire = app.buttons["read-aloud-whole"]
            XCTAssertTrue(entire.waitForExistence(timeout: 5))
            XCTAssertEqual(entire.label, whole)
            XCTAssertTrue(entire.isHittable)
            XCTAssertFalse(app.buttons["read-aloud-selection"].exists)
            XCTAssertFalse(app.buttons["read-aloud-stop"].exists)
            XCTAssertTrue(app.staticTexts["reading-line"].exists)
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "Read aloud \(language)"; screenshot.lifetime = .keepAlways; add(screenshot)
            app.buttons[done].tap()
            XCTAssertTrue(app.buttons["script-options"].waitForExistence(timeout: 5))
            XCTAssertFalse(app.alerts.firstMatch.exists)
        }
    }
}
