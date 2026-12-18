import Foundation
import Synchronization
import Testing
@testable import OraloCore

struct SyncMergeTests {
    private func directory() -> URL { .temporaryDirectory.appendingPathComponent("oralo-merge-\(UUID())") }
    private func remote(_ change: ScriptSyncChange) -> ScriptRemoteChange {
        ScriptRemoteChange(record: ScriptSyncRecord(change: change), serverRecord: Data(change.entry.changeID.uuidString.utf8))
    }
    private func acknowledge(_ change: ScriptSyncChange, repository: ScriptLibraryRepository, lease: ScriptSyncLease) async throws {
        try await repository.acknowledgeSyncChanges([ScriptSyncAcknowledgement(scriptID: change.entry.scriptID,
            changeID: change.entry.changeID, expectedBaseChangeID: change.entry.baseChangeID,
            serverRecord: remote(change).serverRecord)], lease: lease)
    }
    private func firstChange(_ repository: ScriptLibraryRepository, lease: ScriptSyncLease) async throws -> ScriptSyncChange {
        try #require(try await repository.pendingSyncChanges(lease: lease).first)
    }

    @Test func twoDevicesExchangeWholeAnnotatedScriptsAndProtectOpenEditors() async throws {
        let a = directory(), b = directory()
        defer { try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: b) }
        let first = ScriptLibraryRepository(directory: a), second = ScriptLibraryRepository(directory: b)
        let leaseA = try await first.enableSync(accountID: "same-account")
        let leaseB = try await second.enableSync(accountID: "same-account")
        var document = ScriptDocument(text: "roadmap を確認します。\n다음 단계입니다.", localeID: "ja-JP")
        document.togglePause(document.segments[0].id)
        try document.setPronunciation(Pronunciation(span: TextSpan(NSRange(location: 0, length: 7)), term: "roadmap",
            reading: "test reading", kind: .ipa, referenceReading: "test reading", source: "fixture"))
        document = try await first.save(document)
        let initial = try await firstChange(first, lease: leaseA)
        _ = try await second.applyRemoteChanges([remote(initial)], lease: leaseB)
        try await acknowledge(initial, repository: first, lease: leaseA)
        var onB = try #require(try await second.load().documents.first)
        #expect(onB.segments == document.segments)
        #expect(onB.pronunciations == document.pronunciations)
        #expect(onB.localeID == "ja-JP")
        onB.localeID = "ko-KR"
        onB.title = "편집한 원고"
        _ = try await second.save(onB)
        let update = try await firstChange(second, lease: leaseB)
        _ = try await first.applyRemoteChanges([remote(update)], lease: leaseA)
        let latest = try #require(try await first.load().documents.first)
        #expect(latest.title == onB.title)
        #expect(latest.localeID == "ko-KR")
        #expect(latest.revision > document.revision)
        await #expect(throws: ScriptLibraryError.conflict) { try await first.save(document) }
        #expect(try await first.pendingSyncChanges(lease: leaseA).isEmpty)
    }

    @Test func concurrentEditsPreserveLocalCopyAndRepeatedFetchIsIdempotent() async throws {
        let url = directory()
        defer { try? FileManager.default.removeItem(at: url) }
        let repository = ScriptLibraryRepository(directory: url)
        let lease = try await repository.enableSync(accountID: "same-account")
        var document = try await repository.save(ScriptDocument(text: "Original.\nSecond sentence."))
        let base = try await firstChange(repository, lease: lease)
        try await acknowledge(base, repository: repository, lease: lease)
        var other = document
        other.title = "Remote branch"
        document.title = "Local branch"
        document.togglePause(document.segments[0].id)
        document = try await repository.save(document)
        let local = try await firstChange(repository, lease: lease)
        let incoming = ScriptRemoteChange(record: ScriptSyncRecord(scriptID: document.id, changeID: UUID(),
            parentChangeID: base.entry.changeID, document: other), serverRecord: Data("remote".utf8))
        let result = try await repository.applyRemoteChanges([incoming], lease: lease)
        #expect(result.conflictCopyIDs == [local.entry.changeID])
        let documents = try await repository.load().documents
        #expect(documents.count == 2)
        #expect(documents.first { $0.id == document.id }?.title == "Remote branch")
        let copy = try #require(documents.first { $0.id == local.entry.changeID })
        #expect(copy.title == "Local branch")
        #expect(copy.originalText == document.originalText)
        #expect(copy.segments == document.segments)
        #expect(copy.conflict?.sourceID == document.id)
        #expect(copy.conflict?.reason == .concurrentEdit)
        let reopened = ScriptLibraryRepository(directory: url)
        _ = try await reopened.applyRemoteChanges([incoming], lease: lease)
        let generation = await reopened.generation()
        let retried = try await reopened.savePreservingEdits(document, generation: generation)
        #expect(retried == copy)
        #expect(try await reopened.load().documents == documents)
        #expect(try await reopened.pendingSyncChanges(lease: lease).map(\.entry.scriptID) == [copy.id])
    }

    @Test func sameEditsOnTwoDevicesKeepLocalEditorAndClearOutbox() async throws {
        let a = directory(), b = directory()
        defer { try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: b) }
        let first = ScriptLibraryRepository(directory: a), second = ScriptLibraryRepository(directory: b)
        let leaseA = try await first.enableSync(accountID: "same-account")
        let leaseB = try await second.enableSync(accountID: "same-account")
        var onA = try await first.save(ScriptDocument(text: "Initial draft."))
        let base = try await firstChange(first, lease: leaseA)
        _ = try await second.applyRemoteChanges([remote(base)], lease: leaseB)
        try await acknowledge(base, repository: first, lease: leaseA)
        var onB = try #require(try await second.load().documents.first)

        func edit(_ document: inout ScriptDocument, positions: [Int]) throws {
            document.replaceText("Read this.\nRead that.")
            document.togglePause(document.segments[0].id)
            for position in positions {
                try document.setPronunciation(Pronunciation(span: TextSpan(NSRange(location: position, length: 4)),
                    term: "Read", reading: "riːd", kind: .ipa))
            }
        }
        try edit(&onA, positions: [0, 11])
        try edit(&onB, positions: [11, 0])
        onA = try await first.save(onA)
        onB = try await second.save(onB)
        onB = try await second.save(onB)
        #expect(onA.revision != onB.revision)
        #expect(onA.segments.first?.id != onB.segments.first?.id)
        let incoming = try await firstChange(first, lease: leaseA)
        let result = try await second.applyRemoteChanges([remote(incoming), remote(incoming)], lease: leaseB)
        #expect(result.conflictCopyIDs.isEmpty)
        #expect(result.changedScriptIDs.isEmpty)
        let reopened = ScriptLibraryRepository(directory: b)
        #expect(try await reopened.load().documents == [onB])
        #expect(try await reopened.pendingSyncChanges(lease: leaseB).isEmpty)
        onB.title = "Continue editing"
        _ = try await reopened.save(onB)
        let next = try await firstChange(reopened, lease: leaseB)
        #expect(next.entry.baseChangeID == incoming.entry.changeID)
        #expect(next.entry.serverRecord == remote(incoming).serverRecord)
    }

    @Test func identicalTextWithDifferentHintsOrPausesStillPreservesBothVersions() throws {
        var local = ScriptDocument(text: "Read this.\nRead that.")
        local.revision = 1
        try local.setPronunciation(Pronunciation(span: TextSpan(NSRange(location: 0, length: 4)),
            term: "Read", reading: "riːd", kind: .ipa))
        var paused = local, changedReading = local, hidden = local, differentLanguage = local
        paused.togglePause(paused.segments[0].id)
        changedReading.pronunciations[0].reading = "rɛd"
        hidden.pronunciations[0].showInPresentation = false
        differentLanguage.localeID = "ja-JP"
        for incoming in [paused, changedReading, hidden, differentLanguage] {
            var archive = ScriptLibraryArchive(documents: [local])
            let result = try archive.merge(ScriptRemoteChange(record: ScriptSyncRecord(
                scriptID: local.id, changeID: UUID(), document: incoming), serverRecord: Data()))
            #expect(result.conflictCopyIDs.count == 1)
            #expect(archive.documents.count == 2)
            #expect(archive.documents.first { $0.id == local.id }?.hasSameSyncContent(as: incoming) == true)
            #expect(archive.documents.first { $0.conflict != nil }?.pronunciations == local.pronunciations)
        }
    }

    @Test func matchingTitlesAndTextAcrossScriptIDsRemainIndependent() throws {
        var first = ScriptDocument(text: "Same draft."), second = ScriptDocument(text: "Same draft.")
        first.revision = 1
        second.revision = 1
        var archive = ScriptLibraryArchive(documents: [first])
        let result = try archive.merge(ScriptRemoteChange(record: ScriptSyncRecord(
            scriptID: second.id, changeID: UUID(), document: second), serverRecord: Data()))
        #expect(Set(archive.documents.map(\.id)) == [first.id, second.id])
        #expect(result.changedScriptIDs == [second.id])
        #expect(archive.sync.entries.filter(\.needsUpload).map(\.scriptID) == [first.id])
    }

    @Test func remoteChildOfUnacknowledgedUploadDoesNotProduceConflictCopy() async throws {
        let url = directory()
        defer { try? FileManager.default.removeItem(at: url) }
        let repository = ScriptLibraryRepository(directory: url)
        let lease = try await repository.enableSync(accountID: "same-account")
        var document = try await repository.save(ScriptDocument(text: "Sent without acknowledgement."))
        let upload = try await firstChange(repository, lease: lease)
        document.replaceText("Edited after receiving the upload.")
        let child = ScriptRemoteChange(record: ScriptSyncRecord(scriptID: document.id, changeID: UUID(),
            parentChangeID: upload.entry.changeID, document: document), serverRecord: Data("child".utf8))
        let result = try await repository.applyRemoteChanges([child], lease: lease)
        #expect(result.conflictCopyIDs.isEmpty)
        #expect(result.changedScriptIDs == [document.id])
        let reopened = ScriptLibraryRepository(directory: url)
        try await acknowledge(upload, repository: reopened, lease: lease)
        let replay = try await reopened.applyRemoteChanges([remote(upload)], lease: lease)
        #expect(replay.changedScriptIDs.isEmpty)
        #expect(try await reopened.load().documents.map(\.text) == [document.text])
        #expect(try await reopened.pendingSyncChanges(lease: lease).isEmpty)
        #expect(try await reopened.syncMetadata().entries.first?.baseChangeID == child.record.changeID)
        #expect(try await reopened.syncMetadata().entries.first?.serverRecord == child.serverRecord)
    }

    @Test(arguments: [false, true])
    func delayedUploadAfterAnotherSaveOrDeletionOnlyAdvancesBaseline(delete: Bool) async throws {
        let url = directory()
        defer { try? FileManager.default.removeItem(at: url) }
        let repository = ScriptLibraryRepository(directory: url)
        let lease = try await repository.enableSync(accountID: "same-account")
        var document = try await repository.save(ScriptDocument(text: "Sent without acknowledgement."))
        let upload = try await firstChange(repository, lease: lease)
        if delete {
            try await repository.delete(id: document.id, revision: document.revision)
        } else {
            document.replaceText("A newer draft.")
            document = try await repository.save(document)
        }
        let latest = try await firstChange(repository, lease: lease)
        let reopened = ScriptLibraryRepository(directory: url)
        let echo = try await reopened.applyRemoteChanges([remote(upload), remote(upload)], lease: lease)
        #expect(echo.changedScriptIDs.isEmpty)
        #expect(echo.conflictCopyIDs.isEmpty)
        let pending = try await reopened.pendingSyncChanges(lease: lease)
        #expect(pending.count == 1)
        let next = try #require(pending.first)
        #expect(next.entry.changeID == latest.entry.changeID)
        #expect(next.entry.isDeleted == delete)
        #expect(next.entry.baseChangeID == upload.entry.changeID)
        #expect(next.entry.serverRecord == remote(upload).serverRecord)
        try await acknowledge(next, repository: reopened, lease: lease)
        let final = ScriptLibraryRepository(directory: url)
        let replay = try await final.applyRemoteChanges([remote(upload)], lease: lease)
        #expect(replay.changedScriptIDs.isEmpty)
        #expect(replay.conflictCopyIDs.isEmpty)
        #expect(try await final.load().documents == (delete ? [] : [document]))
        #expect(try await final.pendingSyncChanges(lease: lease).isEmpty)
        #expect(try await final.syncMetadata().entries.first?.serverRecord == remote(next).serverRecord)
    }

    @Test func independentlyDeletedScriptConvergesWithoutRepeatedDeletion() async throws {
        let url = directory()
        defer { try? FileManager.default.removeItem(at: url) }
        let repository = ScriptLibraryRepository(directory: url)
        let lease = try await repository.enableSync(accountID: "same-account")
        let original = try await repository.save(ScriptDocument(text: "Deleted on both devices."))
        let base = try await firstChange(repository, lease: lease)
        try await acknowledge(base, repository: repository, lease: lease)
        try await repository.delete(id: original.id, revision: original.revision)
        let localDelete = try await firstChange(repository, lease: lease)
        let incoming = ScriptRemoteChange(record: ScriptSyncRecord(scriptID: original.id, changeID: UUID(),
            parentChangeID: base.entry.changeID, document: nil), serverRecord: Data("other deletion".utf8))
        let result = try await repository.applyRemoteChanges([incoming, remote(base), incoming], lease: lease)
        try await acknowledge(localDelete, repository: repository, lease: lease)
        #expect(result.changedScriptIDs.isEmpty)
        #expect(result.deletedScriptIDs.isEmpty)
        #expect(result.conflictCopyIDs.isEmpty)
        #expect(try await repository.load().documents.isEmpty)
        #expect(try await repository.pendingSyncChanges(lease: lease).isEmpty)
        #expect(try await repository.syncMetadata().entries.first?.serverRecord == incoming.serverRecord)
    }

    @Test func staleEditorSavingSameChangeAsCloudDoesNotCreateAnotherScript() async throws {
        let url = directory()
        defer { try? FileManager.default.removeItem(at: url) }
        let repository = ScriptLibraryRepository(directory: url)
        let lease = try await repository.enableSync(accountID: "same-account")
        let generation = await repository.generation()
        var open = try await repository.save(ScriptDocument(text: "Before."))
        let base = try await firstChange(repository, lease: lease)
        try await acknowledge(base, repository: repository, lease: lease)
        var incoming = open
        open.replaceText("After.")
        incoming.replaceText("After.")
        _ = try await repository.applyRemoteChanges([ScriptRemoteChange(record: ScriptSyncRecord(scriptID: open.id,
            changeID: UUID(), parentChangeID: base.entry.changeID, document: incoming), serverRecord: Data())], lease: lease)
        let current = try #require(try await repository.load().documents.first)
        let saved = try await repository.savePreservingEdits(open, generation: generation)
        #expect(saved == current)
        #expect(try await repository.load().documents == [current])
        #expect(try await repository.pendingSyncChanges(lease: lease).isEmpty)
        open.replaceText("A different late edit.")
        let copy = try await repository.savePreservingEdits(open, generation: generation)
        #expect(copy.id != current.id)
        #expect(copy.text == open.text)
        let pending = try await firstChange(repository, lease: lease)
        let retry = try await repository.savePreservingEdits(open, generation: generation)
        #expect(retry == copy)
        #expect(try await repository.pendingSyncChanges(lease: lease).map(\.entry) == [pending.entry])
        #expect(try await repository.load().documents.count == 2)

        // A distinct edit with identical text must still be recoverable.
        open.togglePause(open.segments[0].id)
        let withPause = try await repository.savePreservingEdits(open, generation: generation)
        #expect(withPause.id != copy.id)
        #expect(withPause.segments == open.segments)
        #expect(try await repository.load().documents.count == 3)
    }

    @Test func remoteDeletionKeepsUnsyncedEditsAsRecoverableCopy() async throws {
        let url = directory()
        defer { try? FileManager.default.removeItem(at: url) }
        let repository = ScriptLibraryRepository(directory: url)
        let lease = try await repository.enableSync(accountID: "same-account")
        var document = try await repository.save(ScriptDocument(text: "Original text."))
        let base = try await firstChange(repository, lease: lease)
        try await acknowledge(base, repository: repository, lease: lease)
        document.replaceText("An offline revision that must survive.")
        document = try await repository.save(document)
        let local = try await firstChange(repository, lease: lease)
        let deletion = ScriptRemoteChange(record: ScriptSyncRecord(scriptID: document.id, changeID: UUID(),
            parentChangeID: base.entry.changeID, document: nil), serverRecord: Data("deleted".utf8))
        _ = try await repository.applyRemoteChanges([deletion], lease: lease)
        let documents = try await repository.load().documents
        #expect(documents.count == 1)
        #expect(documents[0].id == local.entry.changeID)
        #expect(documents[0].text == document.text)
        #expect(documents[0].conflict?.reason == .deletionAndEdit)
        #expect(try await repository.syncMetadata().entries.first { $0.scriptID == document.id }?.isDeleted == true)
        _ = try await repository.applyRemoteChanges([deletion], lease: lease)
        #expect(try await repository.load().documents == documents)
    }

    @Test func localDeletionDoesNotSilentlyResurrectWhenOtherDeviceEdited() async throws {
        let url = directory()
        defer { try? FileManager.default.removeItem(at: url) }
        let repository = ScriptLibraryRepository(directory: url)
        let lease = try await repository.enableSync(accountID: "same-account")
        let original = try await repository.save(ScriptDocument(text: "Original text."))
        let base = try await firstChange(repository, lease: lease)
        try await acknowledge(base, repository: repository, lease: lease)
        try await repository.delete(id: original.id, revision: original.revision)
        var remoteDocument = original
        remoteDocument.replaceText("Other device's unsynced edit.")
        let remoteID = UUID()
        let incoming = ScriptRemoteChange(record: ScriptSyncRecord(scriptID: original.id, changeID: remoteID,
            parentChangeID: base.entry.changeID, document: remoteDocument), serverRecord: Data("remote".utf8))
        _ = try await repository.applyRemoteChanges([incoming], lease: lease)
        let documents = try await repository.load().documents
        #expect(documents.count == 1)
        #expect(documents[0].id == remoteID)
        #expect(documents[0].text == remoteDocument.text)
        let pending = try await repository.pendingSyncChanges(lease: lease)
        #expect(pending.count == 2)
        #expect(pending.first { $0.entry.scriptID == original.id }?.entry.isDeleted == true)
        #expect(pending.first { $0.entry.scriptID == original.id }?.entry.baseChangeID == remoteID)
        _ = try await repository.applyRemoteChanges([incoming], lease: lease)
        #expect(try await repository.load().documents == documents)
    }

    @Test(arguments: [false, true])
    func earlierConflictCopyOrItsDeletionIsRespectedWhenSourceArrivesLater(deleted: Bool) throws {
        var local = ScriptDocument(text: "Local version.")
        local.revision = 1
        var archive = ScriptLibraryArchive(documents: [local])
        let copyID = try #require(archive.sync.entries.first?.changeID)
        let copy = local.conflictCopy(id: copyID, sourceID: local.id, reason: .concurrentEdit)
        let earlier = ScriptRemoteChange(record: ScriptSyncRecord(scriptID: copyID, changeID: UUID(),
            document: deleted ? nil : copy), serverRecord: Data())
        _ = try archive.merge(earlier)
        var other = local
        other.replaceText("Other version.")
        let incoming = ScriptRemoteChange(record: ScriptSyncRecord(scriptID: local.id,
            changeID: UUID(), document: other), serverRecord: Data())
        let result = try archive.merge(incoming)
        let replay = try archive.merge(incoming)
        #expect(result.conflictCopyIDs.isEmpty)
        #expect(result.changedScriptIDs == [local.id])
        #expect(replay.changedScriptIDs.isEmpty)
        #expect(archive.documents.count == (deleted ? 1 : 2))
        #expect(archive.documents.contains { $0.id == copyID } == !deleted)
        #expect(archive.sync.entries.allSatisfy { !$0.needsUpload })
    }

    @Test func baselineEchoCannotReplacePendingLocalText() async throws {
        let url = directory()
        defer { try? FileManager.default.removeItem(at: url) }
        let repository = ScriptLibraryRepository(directory: url)
        let lease = try await repository.enableSync(accountID: "same-account")
        var original = try await repository.save(ScriptDocument(text: "First text."))
        let base = try await firstChange(repository, lease: lease)
        try await acknowledge(base, repository: repository, lease: lease)
        original.replaceText("Changed after upload.")
        original = try await repository.save(original)
        let edit = try await firstChange(repository, lease: lease)
        let refreshed = ScriptRemoteChange(record: ScriptSyncRecord(change: base), serverRecord: Data("new tag".utf8))
        _ = try await repository.applyRemoteChanges([refreshed], lease: lease)
        #expect(try await repository.load().documents == [original])
        let pending = try await ScriptLibraryRepository(directory: url).pendingSyncChanges(lease: lease)
        #expect(pending.count == 1)
        #expect(pending.first?.entry.changeID == edit.entry.changeID)
        #expect(pending.first?.entry.baseChangeID == base.entry.changeID)
        #expect(pending.first?.entry.serverRecord == refreshed.serverRecord)
    }

    @Test func invalidRecordRollsBackWholeFetchedBatch() async throws {
        let url = directory()
        defer { try? FileManager.default.removeItem(at: url) }
        let repository = ScriptLibraryRepository(directory: url)
        let lease = try await repository.enableSync(accountID: "same-account")
        var valid = ScriptDocument(text: "Valid incoming record.")
        valid.revision = 1
        let good = ScriptRemoteChange(record: ScriptSyncRecord(scriptID: valid.id, changeID: UUID(), document: valid), serverRecord: Data())
        let bad = ScriptRemoteChange(record: ScriptSyncRecord(scriptID: UUID(), changeID: UUID(), document: valid), serverRecord: Data())
        await #expect(throws: ScriptLibraryError.corruptLibrary) { try await repository.applyRemoteChanges([good, bad], lease: lease) }
        #expect(try await repository.load().documents.isEmpty)
        #expect(try await ScriptLibraryRepository(directory: url).load().documents.isEmpty)
    }

    @Test func futureTransferFormatFailsBeforeDecodingUnknownPayload() throws {
        let data = Data(#"{"schemaVersion":99,"document":"new format"}"#.utf8)
        #expect(throws: ScriptLibraryError.newerVersion) { try ScriptSyncRecord.decode(data) }
    }
    @Test func remoteDeletionPreservesUnsavedEditorAndDoesNotInvalidateOtherEditors() async throws {
        let url = directory()
        defer { try? FileManager.default.removeItem(at: url) }
        let repository = ScriptLibraryRepository(directory: url)
        let lease = try await repository.enableSync(accountID: "same-account")
        var open = try await repository.save(ScriptDocument(text: "Before edit."))
        var unrelated = try await repository.save(ScriptDocument(text: "Keep editing."))
        for change in try await repository.pendingSyncChanges(lease: lease) {
            try await acknowledge(change, repository: repository, lease: lease)
        }
        let generation = await repository.generation()
        open.replaceText("Unsaved editor text 🗣️ 日本語 한국어.")
        _ = try await repository.applyRemoteChanges([ScriptRemoteChange(record: ScriptSyncRecord(
            scriptID: open.id, changeID: UUID(), document: nil), serverRecord: Data("deleted".utf8))], lease: lease)
        unrelated.title = "Still writable"
        _ = try await repository.save(unrelated, generation: generation)
        let preserved = try await repository.savePreservingEdits(open, generation: generation)
        #expect(preserved.id != open.id)
        #expect(preserved.text == open.text)
        #expect(preserved.conflict?.reason == .deletionAndEdit)
        let retry = try await repository.savePreservingEdits(open, generation: generation)
        #expect(retry == preserved)
        open.replaceText("More typing during the save.")
        open.adoptSaveMetadata(from: preserved)
        #expect(open.id == preserved.id)
        #expect(open.text == "More typing during the save.")
        let final = try await repository.savePreservingEdits(open, generation: generation)
        #expect(final.id == preserved.id)
        #expect(try await repository.load().documents.count == 2)
    }

    @Test func cloudWideDeletionKeepsOutboxAcrossRestartAndErasesRecoveryBodies() async throws {
        let url = directory()
        defer { try? FileManager.default.removeItem(at: url) }
        let repository = ScriptLibraryRepository(directory: url)
        let lease = try await repository.enableSync(accountID: "same-account")
        let document = try await repository.save(ScriptDocument(text: "private cloud deletion fixture"))
        let deleted = try await repository.deleteSyncedScripts(lease: lease)
        #expect(deleted.deletedScriptIDs == [document.id])
        let reopened = ScriptLibraryRepository(directory: url)
        #expect(try await reopened.load().documents.isEmpty)
        let pending = try await reopened.pendingSyncChanges(lease: lease)
        #expect(pending.count == 1)
        #expect(pending.first?.entry.isDeleted == true)
        #expect(pending.first?.document == nil)
        for file in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
            #expect(!(try String(contentsOf: file, encoding: .utf8)).contains("private cloud deletion fixture"))
        }
    }

}
