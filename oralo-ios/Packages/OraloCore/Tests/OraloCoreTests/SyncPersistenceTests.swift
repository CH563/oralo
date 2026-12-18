import Foundation
import Synchronization
import Testing
@testable import OraloCore

struct SyncPersistenceTests {
    private func directory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("oralo-sync-\(UUID())")
    }

    private func oldArchive(_ document: ScriptDocument, version: Int = 2) throws -> Data {
        struct Legacy: Encodable { let schemaVersion: Int; let documents: [ScriptDocument] }
        return try JSONEncoder().encode(Legacy(schemaVersion: version, documents: [document]))
    }

    private func acknowledgement(_ change: ScriptSyncChange, fields: String = "server-record") -> ScriptSyncAcknowledgement {
        ScriptSyncAcknowledgement(scriptID: change.entry.scriptID, changeID: change.entry.changeID,
            expectedBaseChangeID: change.entry.baseChangeID, serverRecord: Data(fields.utf8))
    }

    @Test(arguments: [1, 2]) func migratesOldScriptsWithoutRebuildingIdentity(version: Int) async throws {
        let url = directory()
        defer { try? FileManager.default.removeItem(at: url) }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var document = ScriptDocument(title: "準備 👨‍👩‍👦", text: "roadmap を確認します。\n다음 단계입니다.", localeID: "ja-JP")
        document.revision = 9
        try document.split(document.segments[0].id, at: 7)
        document.togglePause(document.segments[0].id)
        try document.setPronunciation(Pronunciation(span: TextSpan(NSRange(location: 0, length: 7)), term: "roadmap",
            reading: "/ˈroʊdmæp/", kind: .ipa, referenceReading: "/ˈroʊdmæp/", source: "migration fixture"))
        let legacy = try oldArchive(document, version: version)
        try legacy.write(to: url.appendingPathComponent("library.json"))
        let repository = ScriptLibraryRepository(directory: url)
        #expect(try await repository.load().documents == [document])
        let metadata = try await repository.syncMetadata()
        #expect(metadata.entries.count == 1)
        #expect(metadata.entries[0].scriptID == document.id)
        #expect(metadata.entries[0].needsUpload)
        #expect(metadata.accountID == nil)
        #expect(!metadata.isEnabled)
        let reopened = ScriptLibraryRepository(directory: url)
        #expect(try await reopened.load().documents == [document])
        #expect(try await reopened.syncMetadata() == metadata)
        #expect(try Data(contentsOf: url.appendingPathComponent("library.backup.json")) == legacy)
        let archive = try JSONDecoder().decode(ScriptLibraryArchive.self, from: Data(contentsOf: url.appendingPathComponent("library.json")))
        #expect(archive.schemaVersion == 3)
    }

    @Test func interruptedMigrationKeepsReadablePrimaryAndCanRetry() async throws {
        let url = directory()
        defer { try? FileManager.default.removeItem(at: url) }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var document = ScriptDocument(text: "Keep every word.")
        document.revision = 4
        let legacy = try oldArchive(document)
        let primary = url.appendingPathComponent("library.json")
        try legacy.write(to: primary)
        let fail = Mutex(true)
        let repository = ScriptLibraryRepository(directory: url) { data, destination in
            if destination.lastPathComponent == "library.json", fail.withLock({ $0 }) { throw CocoaError(.fileWriteOutOfSpace) }
            try data.write(to: destination, options: .atomic)
        }
        await #expect(throws: CocoaError.self) { try await repository.load() }
        #expect(try Data(contentsOf: primary) == legacy)
        fail.withLock { $0 = false }
        #expect(try await repository.load().documents == [document])
        #expect(try await ScriptLibraryRepository(directory: url).load().documents == [document])
    }

    @Test func failedSaveCannotSeparateTextFromPendingChange() async throws {
        let url = directory()
        defer { try? FileManager.default.removeItem(at: url) }
        let fail = Mutex(false)
        let repository = ScriptLibraryRepository(directory: url) { data, destination in
            if destination.lastPathComponent == "library.json", fail.withLock({ $0 }) { throw CocoaError(.fileWriteOutOfSpace) }
            try data.write(to: destination, options: .atomic)
        }
        let saved = try await repository.save(ScriptDocument(text: "Initial text."))
        let metadata = try await repository.syncMetadata()
        var edited = saved
        edited.replaceText("Changed text.")
        fail.withLock { $0 = true }
        await #expect(throws: CocoaError.self) { try await repository.save(edited) }
        #expect(try await repository.syncMetadata() == metadata)
        let reopened = ScriptLibraryRepository(directory: url)
        #expect(try await reopened.load().documents == [saved])
        #expect(try await reopened.syncMetadata() == metadata)
        fail.withLock { $0 = false }
        let latest = try await repository.save(edited)
        let nextMetadata = try await repository.syncMetadata()
        #expect(nextMetadata.entries[0].changeID != metadata.entries[0].changeID)
        #expect(try await ScriptLibraryRepository(directory: url).load().documents == [latest])
    }

    @Test func oldUploadAcknowledgementDoesNotLoseNewEditsOrDeletion() async throws {
        let url = directory()
        defer { try? FileManager.default.removeItem(at: url) }
        let repository = ScriptLibraryRepository(directory: url)
        var document = try await repository.save(ScriptDocument(text: "First version."))
        let lease = try await repository.enableSync(accountID: "test-account")
        let first = try #require(try await repository.pendingSyncChanges(lease: lease).first)
        document.replaceText("New words while uploading.")
        document = try await repository.save(document)
        try await repository.acknowledgeSyncChanges([acknowledgement(first)], lease: lease)
        let second = try #require(try await repository.pendingSyncChanges(lease: lease).first)
        #expect(second.document?.text == document.text)
        #expect(second.entry.baseChangeID == first.entry.changeID)
        try await repository.delete(id: document.id, revision: document.revision)
        try await repository.acknowledgeSyncChanges([acknowledgement(second)], lease: lease)
        let deletion = try #require(try await repository.pendingSyncChanges(lease: lease).first)
        #expect(deletion.entry.isDeleted)
        #expect(deletion.document == nil)
        #expect(deletion.entry.baseChangeID == second.entry.changeID)
        try await repository.acknowledgeSyncChanges([acknowledgement(first, fields: "obsolete")], lease: lease)
        #expect(try await repository.syncMetadata().entries[0].baseChangeID == second.entry.changeID)
        try await repository.acknowledgeSyncChanges([acknowledgement(deletion)], lease: lease)
        #expect(try await repository.pendingSyncChanges(lease: lease).isEmpty)
        let reopened = ScriptLibraryRepository(directory: url)
        #expect(try await reopened.load().documents.isEmpty)
        #expect(try await reopened.syncMetadata().entries[0].isDeleted)
        await #expect(throws: ScriptLibraryError.conflict) {
            try await reopened.save(ScriptDocument(id: document.id, text: "Stale recreation."))
        }
    }

    @Test func failedDeletionReplaysItsTombstoneWithoutResurrectingContent() async throws {
        let url = directory()
        defer { try? FileManager.default.removeItem(at: url) }
        let fail = Mutex(false)
        let repository = ScriptLibraryRepository(directory: url) { data, destination in
            if destination.lastPathComponent == "library.json", fail.withLock({ $0 }) { throw CocoaError(.fileWriteOutOfSpace) }
            try data.write(to: destination, options: .atomic)
        }
        let document = try await repository.save(ScriptDocument(text: "Private text to remove."))
        fail.withLock { $0 = true }
        await #expect(throws: CocoaError.self) { try await repository.delete(id: document.id, revision: document.revision) }
        let reopened = ScriptLibraryRepository(directory: url)
        #expect(try await reopened.load().documents.isEmpty)
        #expect(try await reopened.syncMetadata().entries[0].isDeleted)
        for name in ["library.json", "library.backup.json"] {
            #expect(try !String(contentsOf: url.appendingPathComponent(name), encoding: .utf8).contains(document.text))
        }
    }

    @Test func accountChangesAndStaleCallbacksCannotAdoptPendingScripts() async throws {
        let url = directory()
        defer { try? FileManager.default.removeItem(at: url) }
        let repository = ScriptLibraryRepository(directory: url)
        let document = try await repository.save(ScriptDocument(text: "Only for account A."))
        let oldLease = try await repository.enableSync(accountID: "account-A")
        let change = try #require(try await repository.pendingSyncChanges(lease: oldLease).first)
        await #expect(throws: ScriptSyncError.accountChanged) { try await repository.enableSync(accountID: "account-B") }
        await #expect(throws: ScriptSyncError.localClearRequiresSyncDisabled) { try await repository.removeAll() }
        try await repository.disableSync()
        await #expect(throws: ScriptSyncError.inactiveSession) {
            try await repository.acknowledgeSyncChanges([acknowledgement(change)], lease: oldLease)
        }
        let lease = try await repository.enableSync(accountID: "account-A")
        #expect(lease != oldLease)
        await #expect(throws: ScriptSyncError.inactiveSession) { try await repository.saveSyncEngineState(Data(), lease: oldLease) }
        try await repository.saveSyncEngineState(Data("opaque-engine-state".utf8), lease: lease)
        let reopened = ScriptLibraryRepository(directory: url)
        #expect(try await reopened.load().documents == [document])
        #expect(try await reopened.syncMetadata().engineState == Data("opaque-engine-state".utf8))
        #expect(try await reopened.pendingSyncChanges(lease: lease).count == 1)
    }

    @Test func cachedWriterCannotOverwriteFutureArchive() async throws {
        let url = directory()
        defer { try? FileManager.default.removeItem(at: url) }
        let repository = ScriptLibraryRepository(directory: url)
        let document = try await repository.save(ScriptDocument(text: "Saved text."))
        let future = Data(#"{"schemaVersion":99,"sync":"an unknown future representation"}"#.utf8)
        let primary = url.appendingPathComponent("library.json")
        try future.write(to: primary)
        await #expect(throws: ScriptLibraryError.newerVersion) { try await repository.save(document) }
        await #expect(throws: ScriptLibraryError.newerVersion) { try await ScriptLibraryRepository(directory: url).load() }
        #expect(try Data(contentsOf: primary) == future)
    }

    @Test func unknownSyncSchemaDoesNotFallBackToBackup() async throws {
        let url = directory()
        defer { try? FileManager.default.removeItem(at: url) }
        let repository = ScriptLibraryRepository(directory: url)
        _ = try await repository.save(ScriptDocument(text: "Saved text."))
        let primary = url.appendingPathComponent("library.json")
        var archive = try JSONDecoder().decode(ScriptLibraryArchive.self, from: Data(contentsOf: primary))
        archive.sync.schemaVersion = 99
        let future = try JSONEncoder().encode(archive)
        try future.write(to: primary)
        await #expect(throws: ScriptLibraryError.newerVersion) { try await ScriptLibraryRepository(directory: url).load() }
        #expect(try Data(contentsOf: primary) == future)
    }
}

struct ScriptLanguageTests {
    @Test(arguments: ScriptLanguage.allCases) func preferencesRoundTrip(language: ScriptLanguage) throws {
        let preferences = ReadingPreferences(localeID: language.rawValue)
        let decoded = try JSONDecoder().decode(ReadingPreferences.self, from: JSONEncoder().encode(preferences))
        #expect(decoded.localeID == language.rawValue)
        #expect(ScriptDocument(localeID: language.rawValue).language == language)
    }

    @Test func manuscriptPreservesUnknownLocaleForFutureClients() throws {
        let original = ScriptDocument(text: "Future language.", localeID: "fr-FR")
        let decoded = try JSONDecoder().decode(ScriptDocument.self, from: JSONEncoder().encode(original))
        #expect(decoded.localeID == "fr-FR")
        #expect(decoded.language == nil)
        #expect(ReadingPreferences(localeID: "ja_JP").localeID == "ja-JP")
        #expect(ReadingPreferences(localeID: "ko").localeID == "ko-KR")
    }
}
