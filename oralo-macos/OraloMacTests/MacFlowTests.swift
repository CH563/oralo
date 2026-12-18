import Foundation
import AppKit
import Testing
import Speech
import SwiftUI
import OraloCore
@testable import OraloMac

@MainActor struct MacFlowTests {
    @Test(arguments: ["ja", "ko", "zh-Hant"])
    func appLanguagesIncludeTheInterfaceAndRuntimeMessages(_ language: String) throws {
        // Check the shipped resources directly, without changing the user's app language.
        func strings(_ table: String) throws -> [String: String] {
            let url = try #require(Bundle.main.url(forResource: table, withExtension: "strings",
                                                   subdirectory: nil, localization: language))
            #expect(url.deletingLastPathComponent().lastPathComponent == "\(language).lproj")
            let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
            return try #require(plist as? [String: String])
        }
        let labels = try strings("Localizable")
        let expected = ["ja": "新規原稿", "ko": "새 원고", "zh-Hant": "新增講稿"]
        #expect(labels["New script"] == expected[language])
        if language == "zh-Hant" {
            #expect(labels["Interface language"] == "介面語言")
            #expect(labels["Save"] == "儲存")
            let format = try #require(labels["Relink “%@”: select its word in the script, then choose Pronunciation."])
            let term = "讲话与麦克风"
            #expect(String(format: format, term).contains(term))
        }
        let dynamicLabels = ["Manual cue", "Long pause", "Reread", "Recognition interrupted",
                             "Switched to manual", "Reading added", "Checked, no addition needed", "Skipped for now"]
        for key in dynamicLabels + Array(MacErrorCopy.translations.keys) {
            #expect(labels[key]?.isEmpty == false, "Missing \(language) translation for \(key)")
        }
        let permissions = try strings("InfoPlist")
        #expect(permissions["NSMicrophoneUsageDescription"]?.isEmpty == false)
        #expect(permissions["NSSpeechRecognitionUsageDescription"]?.isEmpty == false)
    }

    @Test(arguments: ["zh-TW", "zh-HK"])
    func regionalChinesePreferencesResolveToTraditionalChinese(_ region: String) {
        let languages = Bundle.preferredLocalizations(from: Bundle.main.localizations, forPreferences: [region])
        #expect(languages.first == "zh-Hant")
    }

    @Test func blankTitlesUseTheInterfaceLanguageWithoutChangingUserText() {
        let blank = ScriptDocument(title: "  \n")
        #expect(blank.libraryTitle == MacCopy.text("未命名讲稿", "Untitled script"))
        #expect(ScriptDocument(title: "Untitled script").libraryTitle == "Untitled script")
    }

    @Test(arguments: ScriptLanguage.allCases, [false, true])
    func wordLookupAndReadingSheetUseTheManuscriptLanguage(language: ScriptLanguage, dark: Bool) async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = MacLibrary(directory: directory)
        await library.load()
        let (term, expected) = switch language {
        case .chinese: ("演讲", "yǎn jiǎng")
        case .english: ("roadmap", "/ˈɹoʊdˌmæp/")
        case .japanese: ("東京", "とうきょう")
        case .korean: ("한국어", "hangugeo")
        }
        await library.create(text: term, localeID: language.rawValue)
        let editor = try #require(library.editor)
        let range = NSRange(location: 0, length: term.utf16.count)
        let host = NSHostingView(rootView: ReadingSheet(editor: editor, selection: ReadingSelection(range: range))
            .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 250),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        func preview(in view: NSView) -> NSTextView? {
            if let text = view as? NSTextView, text.layoutManager is PronunciationLayoutManager { return text }
            for child in view.subviews {
                if let text = preview(in: child) { return text }
            }
            return nil
        }
        func hasField(_ view: NSView) -> Bool {
            if let field = view as? NSTextField, field.isEditable { return true }
            return view.subviews.contains { hasField($0) }
        }
        let deadline = ContinuousClock.now + .seconds(3)
        repeat {
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        } while preview(in: host) == nil && ContinuousClock.now < deadline
        host.layoutSubtreeIfNeeded()
        let label = try #require(preview(in: host))
        let ruby = try #require(label.layoutManager as? PronunciationLayoutManager)
        #expect(!hasField(host))
        #expect(!label.isEditable && !label.isSelectable)
        #expect(label.string == term)
        let value = try #require(ruby.readings.first)
        #expect(value.reading == expected)
        #expect(value.isAnchored(in: label.string))
        #expect(label.bounds.height > 48)
        let font = try #require(label.font)
        #expect(ruby.bodyLineRect(at: 0, font: font).minY > 10)
        try #require(await editor.savePronunciation(value))
        let reopened = MacLibrary(directory: directory)
        await reopened.load()
        let document = try #require(reopened.editor?.document)
        #expect(document.pronunciations == [value])
        #expect(document.text == term)
        let text = ManuscriptTextView()
        text.refresh(document)
        #expect((text.layoutManager as? PronunciationLayoutManager)?.readings.first?.reading == expected)
    }

    @Test func deletingCurrentScriptLeavesNoReplacementEditor() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = MacLibrary(directory: directory)
        await library.load()
        await library.create(text: "Keep this manuscript.", title: "Kept")
        let kept = try #require(library.editor?.document)
        await library.create(text: "Remove this manuscript.", title: "Removed")
        let editor = try #require(library.editor)
        editor.changeText("Pending edits before deletion.")
        var leftEditor = false
        let removed = await library.remove(.script(editor.document.id)) {
            // Navigation changes while the outgoing editor is still intact.
            #expect(library.editor === editor)
            #expect(!editor.dirty)
            leftEditor = true
        }
        #expect(removed && leftEditor)
        #expect(library.editor == nil)
        #expect(library.documents == [kept])
        #expect(!(await editor.flush()))
        // Returning to a surviving document remains an explicit user action.
        await library.select(kept)
        #expect(library.editor?.document.id == kept.id)
    }

    @Test func batchRemovalKeepsUnselectedScriptAndFailedSaveKeepsEditor() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = MacLibrary(directory: directory)
        await library.load()
        await library.create(text: "Keep", title: "Kept")
        let kept = try #require(library.editor?.document)
        await library.create(text: "First", title: "First")
        let first = try #require(library.editor?.document)
        await library.create(text: "Second", title: "Second")
        let editor = try #require(library.editor)
        let ids: Set<UUID> = [first.id, editor.document.id]
        editor.error = "Simulated save failure"
        var leftEditor = false
        #expect(!(await library.remove(.scripts(ids)) { leftEditor = true }))
        #expect(!leftEditor && library.editor === editor)
        #expect(library.documents.count == 3)
        editor.error = nil
        #expect(await library.remove(.scripts(ids)))
        #expect(library.editor == nil)
        #expect(library.documents == [kept])
        #expect(try await library.repository.load().documents == [kept])
    }

    @Test func nativeTextInputAndImportPersist() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: "Quarterly report.txt")
        try "接下来完善 roadmap。".write(to: file, atomically: true, encoding: .utf16)
        let library = MacLibrary(directory: directory.appending(path: "Library"))
        await library.load()
        await library.importFile(file)
        let editor = try #require(library.editor)
        #expect(editor.document.title == "Quarterly report")
        let view = ManuscriptTextView()
        let delegate = ManuscriptEditor.Coordinator(editor: editor)
        view.delegate = delegate
        view.refresh(editor.document)
        view.setSelectedRange(NSRange(location: 0, length: 0))
        view.insertText("今天，", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(view.string == "今天，接下来完善 roadmap。")
        #expect(editor.document.text == view.string)
        let committed = editor.document.text
        view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0))
        view.setMarkedText("pin", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.document.text == committed)
        view.insertText("拼音", replacementRange: view.markedRange())
        #expect(editor.document.text == committed + "拼音")
        #expect(await editor.flush())
        let reopened = MacLibrary(directory: directory.appending(path: "Library"))
        await reopened.load()
        #expect(reopened.editor?.document.text == view.string)
        // TextKit must be allowed to grow past the viewport for long manuscripts.
        let long = ScriptDocument(text: String(repeating: "这是下一句演讲稿。\n", count: 80))
        view.refresh(long)
        view.sizeToFit()
        #expect(view.frame.height > 500)
    }
    @Test func cameraPlacementSurvivesExternalDisplayRemoval() {
        let display = CGRect(x: 0, y: 70, width: 1440, height: 830)
        let camera = FloatingGeometry.nearCamera(size: FloatingGeometry.standard, visible: display)
        #expect(camera.midX == display.midX)
        #expect(camera.maxY == display.maxY - 8)
        let orphan = CGRect(x: -2600, y: 2200, width: 680, height: 280)
        #expect(display.contains(FloatingGeometry.clamp(orphan, to: display)))
        let resized = FloatingGeometry.resize(camera, size: FloatingGeometry.wide, visible: display)
        #expect(resized.maxY == camera.maxY)
        #expect(resized.midX == camera.midX)
        let leftDock = CGRect(x: 80, y: 30, width: 1360, height: 840)
        #expect(FloatingGeometry.nearCamera(size: FloatingGeometry.standard, visible: leftDock, displayCenterX: 720).midX == 720)
    }
    @Test func savedReadingsSurviveEditSaveReopenAndDeletion() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = MacLibrary(directory: directory)
        await library.load()
        await library.create(text: "接下来继续夯实基础，完善 roadmap。", title: "Test")
        let editor = try #require(library.editor)
        let range = (editor.document.text as NSString).range(of: "roadmap")
        let hint = Pronunciation(span: TextSpan(range), term: "roadmap", reading: "/ˈroʊdˌmæp/", kind: .ipa)
        #expect(await editor.savePronunciation(hint))
        editor.editText(NSRange(location: 0, length: 0), replacement: "今天，")
        #expect(await editor.flush())
        let reopened = MacLibrary(directory: directory)
        await reopened.load()
        let document = try #require(reopened.editor?.document)
        #expect(document.pronunciations.first?.isAnchored(in: document.text) == true)
        #expect(try document.snapshot().pronunciations.values.flatMap { $0 }.count == 1)
        await reopened.deleteCurrent()
        let backup = directory.appending(path: "library.backup.json")
        #expect(String(decoding: try Data(contentsOf: backup), as: UTF8.self).contains("roadmap") == false)
        let primary = directory.appending(path: "library.json")
        try Data("broken".utf8).write(to: primary)
        let afterCorruption = ScriptLibraryRepository(directory: directory)
        #expect(try await afterCorruption.load().documents.isEmpty)
    }
    @Test func build14RecoveryAndStaleCallbackProtection() throws {
        let sample = QuickScript.sample(localization: "zh-Hans")
        let snapshot = try ScriptDocument(text: sample.text).snapshot()
        let session = try MacSpeechSession(snapshot: snapshot)
        defer { session.pause() }
        let request = UUID()
        session.receive(.started(id: request, engine: "test"))
        session.receive(.transcript(id: request, text: snapshot.cues[0].text, isFinal: true, deliveryDelay: 0.2))
        #expect(session.follower.reading.confirmedCharacterCount > 0)
        session.receive(.transcript(id: request, text: "紫色火星山谷中的宇宙旅行者正在漫步", isFinal: true, deliveryDelay: nil))
        #expect(session.currentIndex == 0)
        session.receive(.transcript(id: request, text: snapshot.cues[8].text, isFinal: true, deliveryDelay: 0.2))
        #expect(session.currentIndex == 8)
        session.pause()
        session.receive(.transcript(id: request, text: snapshot.cues[1].text, isFinal: true, deliveryDelay: nil))
        #expect(session.currentIndex == 8)
        #expect(!session.recording)
    }
}

@MainActor struct SpeechAuthorizationTests {
    @Test(arguments: [
        SFSpeechRecognizerAuthorizationStatus.authorized,
        .denied,
        .restricted,
        .notDetermined
    ])
    func backgroundReplyReturnsToMainActor(status: SFSpeechRecognizerAuthorizationStatus) async {
        let result = await MacReadiness.speechAuthorization { reply in
            DispatchQueue.global(qos: .default).async {
                dispatchPrecondition(condition: .notOnQueue(.main))
                reply(status)
            }
        }
        MainActor.assertIsolated()
        #expect(result == status)
    }

    @Test func immediateReplyDoesNotSuspendIndefinitely() async {
        let result = await MacReadiness.speechAuthorization { reply in
            reply(.authorized)
        }
        MainActor.assertIsolated()
        #expect(result == .authorized)
    }
}


@MainActor struct SpeechModelPreparationTests {
    @Test(.timeLimit(.minutes(1)))
    func closingPreparationDoesNotCancelSharedDownload() async throws {
        let preparation = SpeechModelPreparation()
        let started = AsyncStream<Void>.makeStream()
        let finish = AsyncStream<Void>.makeStream()
        let joined = AsyncStream<Void>.makeStream()
        var installations = 0
        let progress = Progress(totalUnitCount: 100)
        let first = Task {
            try await preparation.prepare(key: "zh-CN") { report in
                installations += 1
                report(progress)
                started.continuation.yield(())
                for await _ in finish.stream { break }
                try Task.checkCancellation()
            }
        }
        var startIterator = started.stream.makeAsyncIterator()
        _ = await startIterator.next()
        first.cancel()
        let reopened = Task {
            joined.continuation.yield(())
            try await preparation.prepare(key: "zh-CN") { _ in installations += 1 }
        }
        var joinIterator = joined.stream.makeAsyncIterator()
        _ = await joinIterator.next()
        #expect(preparation.progress(for: "zh-CN") === progress)
        finish.continuation.yield(())
        try await reopened.value
        do {
            try await first.value
            Issue.record("A closed preparation sheet must not continue to microphone capture")
        } catch is CancellationError {}
        #expect(installations == 1)
        #expect(preparation.progress(for: "zh-CN") == nil)
    }

    @Test func failedInstallationCanRetryAndRechecksSystemState() async throws {
        let preparation = SpeechModelPreparation()
        var checks = 0
        do {
            try await preparation.prepare(key: "en-US") { report in
                checks += 1
                report(Progress(totalUnitCount: 100))
                throw SpeechFailure.unavailable("Installation failed")
            }
            Issue.record("Installation failure must reach the preparation UI")
        } catch is SpeechFailure {}
        #expect(preparation.progress(for: "en-US") == nil)
        try await preparation.prepare(key: "en-US") { _ in checks += 1 }
        try await preparation.prepare(key: "en-US") { _ in checks += 1 }
        #expect(checks == 3)
    }

    @Test func cancelledPreparationDoesNotStartDownload() async throws {
        let preparation = SpeechModelPreparation()
        var installations = 0
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await preparation.prepare(key: "zh-CN") { _ in installations += 1 }
        }
        do {
            try await task.value
            Issue.record("A cancelled preparation must stop")
        } catch is CancellationError {}
        #expect(installations == 0)
    }
}
