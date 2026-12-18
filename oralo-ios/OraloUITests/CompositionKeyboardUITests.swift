import XCTest

final class CompositionKeyboardUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    func testPinyinCandidateSurvivesAutosaveAndRelaunch() async throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-library=\(UUID())", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        defer { app.terminate() }

        // Check conversion in a native text field first. The globe's label can
        // describe the next keyboard instead of the one currently in use.
        openNewScriptAction("paste-script", in: app)
        let control = app.textFields["paste-title"]
        XCTAssertTrue(control.wait(for: \.isHittable, toEqual: true, timeout: 5))
        control.tap()
        let keyboard = app.keyboards.firstMatch
        guard keyboard.waitForExistence(timeout: 5),
              keyboard.keys["n"].wait(for: \.isHittable, toEqual: true, timeout: 4) || keyboard.keys["N"].isHittable else {
            throw XCTSkip("Requires the full Pinyin software keyboard.")
        }
        typePinyin(on: keyboard)
        let candidate = app.staticTexts["你好"].firstMatch
        guard candidate.waitForExistence(timeout: 3) else {
            throw XCTSkip("Select Simplified Chinese Pinyin on the test device.")
        }
        app.buttons["取消"].firstMatch.tap()
        XCTAssertTrue(control.waitForNonExistence(timeout: 5))
        XCTAssertTrue(candidate.waitForNonExistence(timeout: 5))

        openNewScriptAction("new-script", in: app)
        let editor = app.textViews["saved-script-editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.45)).tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        typePinyin(on: keyboard)
        // Cross the 550 ms autosave delay both while composing and after commit.
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertTrue(candidate.waitForExistence(timeout: 3))
        candidate.tap()
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertEqual(editor.value as? String, "你好")

        app.terminate()
        app.launch()
        let card = app.buttons["script-未命名讲稿"]
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        XCTAssertEqual(editor.value as? String, "你好")
    }

    @MainActor private func openNewScriptAction(_ action: String, in app: XCUIApplication) {
        let menu = app.buttons["new-script-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 15))
        XCTAssertTrue(menu.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons[action].waitForExistence(timeout: 5))
        app.buttons[action].tap()
    }

    @MainActor private func typePinyin(on keyboard: XCUIElement) {
        // typeText bypasses the system keyboard's candidate conversion.
        for letter in "nihao" {
            let key = keyboard.keys[String(letter)]
            let letterKey = key.exists ? key : keyboard.keys[letter.uppercased()]
            XCTAssertTrue(letterKey.wait(for: \.isHittable, toEqual: true, timeout: 5))
            letterKey.tap()
        }
    }
}
