import Foundation
import Testing
@testable import OraloCore

struct SyncTransportTests {
    private let scope = "oralo/Production"

    private func withLibrary(_ body: (ScriptLibraryRepository, ScriptSyncLease, URL) async throws -> Void) async throws {
        let directory = URL.temporaryDirectory.appendingPathComponent("oralo-transport-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = ScriptLibraryRepository(directory: directory)
        let lease = try await repository.enableSync(accountID: "same-account")
        try await repository.saveSyncEngineState(Data("old cursor".utf8), lease: lease)
        try await body(repository, lease, directory)
    }

    @discardableResult
    private func acknowledge(_ document: ScriptDocument, in repository: ScriptLibraryRepository,
                             lease: ScriptSyncLease) async throws -> ScriptSyncRecord {
        let changes = try await repository.pendingSyncChanges(lease: lease)
        let record = ScriptSyncRecord(change: try #require(changes.first { $0.entry.scriptID == document.id }))
        try await repository.acknowledgeSyncChanges([ScriptSyncAcknowledgement(
            scriptID: document.id, changeID: record.changeID, expectedBaseChangeID: record.parentChangeID,
            serverRecord: Data("old tag \(record.changeID)".utf8)
        )], lease: lease)
        return record
    }

    private func remote(_ record: ScriptSyncRecord) -> ScriptRemoteChange {
        ScriptRemoteChange(record: record, serverRecord: Data("current tag \(record.changeID)".utf8))
    }

    @Test func missingRecordsKeepIdentitiesAndNeverRequeueConfirmedDeletions() async throws {
        try await withLibrary { repository, lease, directory in
            let clean = try await repository.save(ScriptDocument(text: "Last uploaded version."))
            var edited = try await repository.save(ScriptDocument(text: "Old text."))
            let deleted = try await repository.save(ScriptDocument(text: "Already deleted."))
            let deleting = try await repository.save(ScriptDocument(text: "Deletion in progress."))
            for document in [clean, edited, deleted, deleting] {
                try await acknowledge(document, in: repository, lease: lease)
            }
            try await repository.delete(id: deleted.id, revision: deleted.revision)
            try await acknowledge(deleted, in: repository, lease: lease)
            try await repository.delete(id: deleting.id, revision: deleting.revision)
            edited.replaceText("未上传的修改。日本語。한국어.")
            edited = try await repository.save(edited)
            let new = try await repository.save(ScriptDocument(text: "Never uploaded."))

            let reopened = ScriptLibraryRepository(directory: directory)
            let snapshot = try await reopened.syncMetadata()
            #expect(snapshot.transportScope == nil)
            #expect(snapshot.engineState != nil)
            let documents = try await reopened.load().documents
            let result = try await reopened.reconcileTransport(scope: scope, snapshot: snapshot, records: [],
                missing: [clean.id, edited.id, deleted.id, deleting.id], lease: lease)
            #expect(result.changedScriptIDs.isEmpty && result.deletedScriptIDs.isEmpty)
            let restored = ScriptLibraryRepository(directory: directory)
            let metadata = try await restored.syncMetadata()
            #expect(metadata.transportScope == scope)
            #expect(metadata.engineState == nil)
            #expect(try await restored.load().documents == documents)
            let pending = try await restored.pendingSyncChanges(lease: lease)
            #expect(Set(pending.map { $0.entry.scriptID }) == [clean.id, edited.id, deleting.id, new.id])
            for change in pending {
                let old = try #require(snapshot.entries.first { $0.scriptID == change.entry.scriptID })
                #expect(change.entry.changeID == old.changeID)
                #expect(change.entry.serverRecord == nil)
                #expect(ScriptSyncRecord(change: change).parentChangeID == nil)
                #expect(change.entry.isDeleted == (change.entry.scriptID == deleting.id))
                #expect(change.document == documents.first { $0.id == change.entry.scriptID })
            }
            #expect(metadata.entries.first { $0.scriptID == deleted.id }?.isDeleted == true)
        }
    }

    @Test func matchingRecordsRefreshTagsWithoutReuploadingOrOverwritingNewTyping() async throws {
        try await withLibrary { repository, lease, _ in
            let clean = try await repository.save(ScriptDocument(text: "No edit."))
            let deleted = try await repository.save(ScriptDocument(text: "Removed."))
            try await repository.delete(id: deleted.id, revision: deleted.revision)
            var editing = try await repository.save(ScriptDocument(text: "Before the lookup."))
            var records: [ScriptRemoteChange] = []
            for document in [clean, deleted, editing] {
                records.append(remote(try await acknowledge(document, in: repository, lease: lease)))
            }
            let snapshot = try await repository.syncMetadata()
            editing.replaceText("Typed while waiting for iCloud.")
            editing = try await repository.save(editing)
            let new = try await repository.save(ScriptDocument(text: "Created during lookup."))
            let current = try await repository.syncMetadata()
            let result = try await repository.reconcileTransport(scope: scope, snapshot: snapshot,
                records: records, missing: [], lease: lease)
            #expect(result.conflictCopyIDs.isEmpty)
            #expect(try await repository.load().documents == [clean, editing, new])
            let metadata = try await repository.syncMetadata()
            for record in records {
                let entry = try #require(metadata.entries.first { $0.scriptID == record.record.scriptID })
                #expect(entry.serverRecord == record.serverRecord)
                #expect(entry.baseChangeID == record.record.changeID)
                #expect(entry.changeID == current.entries.first { $0.scriptID == entry.scriptID }?.changeID)
            }
            let pending = try await repository.pendingSyncChanges(lease: lease)
            #expect(Set(pending.map { $0.entry.scriptID }) == [editing.id, new.id])
        }
    }

    @Test func directChildAdvancesCleanBaselineAndRecoveryCanRepeat() async throws {
        try await withLibrary { repository, lease, directory in
            var document = try await repository.save(ScriptDocument(text: "Uploaded."))
            let base = try await acknowledge(document, in: repository, lease: lease)
            let snapshot = try await repository.syncMetadata()
            document.replaceText("Later revision from the other device.")
            let child = remote(ScriptSyncRecord(scriptID: document.id, changeID: UUID(),
                parentChangeID: base.changeID, document: document))
            let result = try await repository.reconcileTransport(scope: scope, snapshot: snapshot,
                records: [child], missing: [], lease: lease)
            #expect(result.changedScriptIDs == [document.id])
            #expect(result.conflictCopyIDs.isEmpty)
            let saved = try await repository.load().documents
            #expect(saved.map(\.text) == [document.text])
            let metadata = try await repository.syncMetadata()
            #expect(metadata.entries.first?.baseChangeID == child.record.changeID)
            #expect(try await repository.pendingSyncChanges(lease: lease).isEmpty)
            let restored = ScriptLibraryRepository(directory: directory)
            _ = try await restored.reconcileTransport(scope: scope, snapshot: metadata,
                records: [child], missing: [], lease: lease)
            #expect(try await restored.syncMetadata() == metadata)
            #expect(try await restored.load().documents == saved)
        }
    }

    @Test func authoritativeParentReplacesForeignTagWithoutRollingBackLocalChild() async throws {
        try await withLibrary { repository, lease, _ in
            var document = try await repository.save(ScriptDocument(text: "Common parent."))
            let parent = remote(try await acknowledge(document, in: repository, lease: lease))
            document.replaceText("Newer version on this device.")
            document = try await repository.save(document)
            let child = try await acknowledge(document, in: repository, lease: lease)
            let snapshot = try await repository.syncMetadata()
            let result = try await repository.reconcileTransport(scope: scope, snapshot: snapshot,
                records: [parent], missing: [], lease: lease)
            #expect(result.conflictCopyIDs.isEmpty)
            #expect(try await repository.load().documents == [document])
            let pending = try await repository.pendingSyncChanges(lease: lease)
            #expect(pending.count == 1)
            #expect(pending.first?.entry.changeID == child.changeID)
            #expect(pending.first?.entry.baseChangeID == parent.record.changeID)
            #expect(pending.first?.entry.serverRecord == parent.serverRecord)
        }
    }

    @Test(arguments: [false, true])
    func verifiedLegacyRecordSeveralRevisionsAheadDoesNotFork(deleted: Bool) async throws {
        try await withLibrary { repository, lease, directory in
            var script = try await repository.save(ScriptDocument(text: "Confirmed on another device."))
            let baseline = try await acknowledge(script, in: repository, lease: lease)
            let snapshot = try await repository.syncMetadata()
            #expect(snapshot.transportScope == nil)
            script.replaceText("Latest cloud edit after multiple changes.")
            let head = remote(ScriptSyncRecord(scriptID: script.id, changeID: UUID(),
                parentChangeID: UUID(), document: deleted ? nil : script))
            #expect(head.record.parentChangeID != baseline.changeID)
            let result = try await repository.reconcileTransport(scope: scope, snapshot: snapshot,
                records: [head], missing: [], verifiedSuccessors: [script.id], lease: lease)
            #expect(result.conflictCopyIDs.isEmpty)
            let reopened = ScriptLibraryRepository(directory: directory)
            _ = try await reopened.applyRemoteChanges([head, head], lease: lease)
            #expect(try await reopened.pendingSyncChanges(lease: lease).isEmpty)
            let documents = try await reopened.load().documents
            #expect(documents.map(\.text) == (deleted ? [] : [script.text]))
            let current = try await reopened.syncMetadata()
            #expect(current.entries.count == 1)
            #expect(current.entries.first?.serverRecord == head.serverRecord)
        }
    }

    @Test(arguments: [false, true])
    func realChangeDuringLegacyLookupIsNotDiscarded(deleteLocally: Bool) async throws {
        try await withLibrary { repository, lease, _ in
            var local = try await repository.save(ScriptDocument(text: "Base"))
            try await acknowledge(local, in: repository, lease: lease)
            let snapshot = try await repository.syncMetadata()
            var other = local
            other.replaceText("Remote change")
            let head = remote(ScriptSyncRecord(scriptID: local.id, changeID: UUID(),
                parentChangeID: UUID(), document: other))
            if deleteLocally {
                try await repository.delete(id: local.id, revision: local.revision)
            } else {
                local.replaceText("New local typing")
                local = try await repository.save(local)
            }
            let result = try await repository.reconcileTransport(scope: scope, snapshot: snapshot,
                records: [head], missing: [], verifiedSuccessors: [local.id], lease: lease)
            #expect(result.conflictCopyIDs.count == 1)
            _ = try await repository.applyRemoteChanges([head], lease: lease)
            let docs = try await repository.load().documents
            #expect(docs.count == (deleteLocally ? 1 : 2))
            #expect(Set(docs.map(\.text)) == (deleteLocally ? [other.text] : [local.text, other.text]))
            let pending = try await repository.pendingSyncChanges(lease: lease)
            #expect(pending.contains { $0.entry.isDeleted } == deleteLocally)
            #expect(pending.filter { !$0.entry.isDeleted }.count == 1)
        }
    }

    @Test func explicitEnvironmentSwitchRequiresConflictProtection() async throws {
        try await withLibrary { repository, lease, _ in
            let initial = try await repository.syncMetadata()
            _ = try await repository.reconcileTransport(scope: "oralo/Development", snapshot: initial,
                records: [], missing: [], lease: lease)
            let local = try await repository.save(ScriptDocument(text: "Development branch"))
            try await acknowledge(local, in: repository, lease: lease)
            let snapshot = try await repository.syncMetadata()
            var other = local
            other.replaceText("Production branch")
            let head = remote(ScriptSyncRecord(scriptID: local.id, changeID: UUID(),
                parentChangeID: UUID(), document: other))
            let result = try await repository.reconcileTransport(scope: scope, snapshot: snapshot,
                records: [head], missing: [], verifiedSuccessors: [local.id], lease: lease)
            #expect(result.conflictCopyIDs.count == 1)
            #expect(try await repository.load().documents.count == 2)
        }
    }

    @Test func differentCloudHistoriesKeepBothTextsExactlyOnceAcrossRestarts() async throws {
        try await withLibrary { repository, lease, directory in
            let local = try await repository.save(ScriptDocument(text: "Local branch."))
            let base = try await acknowledge(local, in: repository, lease: lease)
            let snapshot = try await repository.syncMetadata()
            var other = local
            other.replaceText("Separate cloud branch.")
            let incoming = remote(ScriptSyncRecord(scriptID: other.id, changeID: UUID(), document: other))
            let result = try await repository.reconcileTransport(scope: scope, snapshot: snapshot,
                records: [incoming], missing: [], lease: lease)
            #expect(result.conflictCopyIDs == [base.changeID])
            let documents = try await repository.load().documents
            #expect(documents.count == 2)
            #expect(documents.first { $0.id == local.id }?.text == other.text)
            #expect(documents.first { $0.id == base.changeID }?.text == local.text)
            let metadata = try await repository.syncMetadata()
            let restored = ScriptLibraryRepository(directory: directory)
            _ = try await restored.reconcileTransport(scope: scope, snapshot: metadata,
                records: [incoming], missing: [], lease: lease)
            #expect(try await restored.load().documents == documents)
            let pending = try await restored.pendingSyncChanges(lease: lease)
            #expect(pending.map { $0.entry.scriptID } == [base.changeID])
        }
    }

    @Test func invalidLookupCannotPartiallyReplaceTagsTextOrCursor() async throws {
        try await withLibrary { repository, lease, directory in
            let first = try await repository.save(ScriptDocument(text: "Original first."))
            let second = try await repository.save(ScriptDocument(text: "Original second."))
            let base = try await acknowledge(first, in: repository, lease: lease)
            try await acknowledge(second, in: repository, lease: lease)
            let snapshot = try await repository.syncMetadata()
            var update = first
            update.replaceText("This must roll back.")
            let child = remote(ScriptSyncRecord(scriptID: first.id, changeID: UUID(),
                parentChangeID: base.changeID, document: update))
            let invalid = remote(ScriptSyncRecord(scriptID: second.id, changeID: UUID(), document: first))
            let replies: [([ScriptRemoteChange], Set<UUID>)] = [
                ([child], []),                             // Incomplete lookup.
                ([child, child], [second.id]),             // Duplicate result.
                ([child], [first.id, second.id]),          // Found and missing.
                ([child], [second.id, UUID()]),            // Unrequested record.
                ([child, invalid], []),                    // Second body belongs to another script.
                ([invalid], [first.id])                    // Clear a tag, then encounter a bad record.
            ]
            for (records, missing) in replies {
                await #expect(throws: ScriptLibraryError.corruptLibrary) {
                    try await repository.reconcileTransport(scope: scope, snapshot: snapshot,
                        records: records, missing: missing, lease: lease)
                }
                #expect(try await repository.syncMetadata() == snapshot)
                #expect(try await repository.load().documents == [first, second])
                let reopened = ScriptLibraryRepository(directory: directory)
                #expect(try await reopened.syncMetadata() == snapshot)
                #expect(try await reopened.load().documents == [first, second])
            }
        }
    }

    @Test func staleLeaseOrCursorCannotApplyAnEarlierLookup() async throws {
        try await withLibrary { repository, lease, _ in
            let document = try await repository.save(ScriptDocument(text: "Keep this script."))
            try await acknowledge(document, in: repository, lease: lease)
            let snapshot = try await repository.syncMetadata()
            try await repository.saveSyncEngineState(Data("new cursor".utf8), lease: lease)
            let updated = try await repository.syncMetadata()
            await #expect(throws: ScriptSyncError.inactiveSession) {
                try await repository.reconcileTransport(scope: scope, snapshot: snapshot, records: [],
                    missing: [document.id], lease: lease)
            }
            #expect(try await repository.syncMetadata() == updated)
            try await repository.disableSync(lease: lease)
            let newLease = try await repository.enableSync(accountID: lease.accountID)
            let current = try await repository.syncMetadata()
            for session in [lease, newLease] {
                await #expect(throws: ScriptSyncError.inactiveSession) {
                    try await repository.reconcileTransport(scope: scope, snapshot: updated, records: [],
                        missing: [document.id], lease: session)
                }
                #expect(try await repository.syncMetadata() == current)
            }
        }
    }

    @Test(arguments: [true, false]) func lateUploadAcknowledgementInvalidatesLookup(firstUpload: Bool) async throws {
        try await withLibrary { repository, lease, _ in
            var document = try await repository.save(ScriptDocument(text: "First revision."))
            if !firstUpload {
                try await acknowledge(document, in: repository, lease: lease)
                document.replaceText("Second revision.")
                document = try await repository.save(document)
            }
            let snapshot = try await repository.syncMetadata()
            let missing: Set<UUID> = firstUpload ? [] : [document.id]
            try await acknowledge(document, in: repository, lease: lease)
            let confirmed = try await repository.syncMetadata()
            await #expect(throws: ScriptSyncError.inactiveSession) {
                try await repository.reconcileTransport(scope: scope, snapshot: snapshot,
                    records: [], missing: missing, lease: lease)
            }
            #expect(try await repository.syncMetadata() == confirmed)
            #expect(try await repository.pendingSyncChanges(lease: lease).isEmpty)
        }
    }

    @Test func failedDiskWriteLeavesCursorAndOutboxRetryable() async throws {
        try await withLibrary { repository, lease, directory in
            let document = try await repository.save(ScriptDocument(text: "Keep on disk."))
            try await acknowledge(document, in: repository, lease: lease)
            let snapshot = try await repository.syncMetadata()
            let fullDisk = ScriptLibraryRepository(directory: directory) { data, url in
                if url.lastPathComponent == "library.json" { throw CocoaError(.fileWriteOutOfSpace) }
                try data.write(to: url, options: .atomic)
            }
            await #expect(throws: CocoaError.self) {
                try await fullDisk.reconcileTransport(scope: scope, snapshot: snapshot,
                    records: [], missing: [document.id], lease: lease)
            }
            #expect(try await fullDisk.syncMetadata() == snapshot)
            let restored = ScriptLibraryRepository(directory: directory)
            #expect(try await restored.syncMetadata() == snapshot)
            _ = try await restored.reconcileTransport(scope: scope, snapshot: snapshot,
                records: [], missing: [document.id], lease: lease)
            let changes = try await restored.pendingSyncChanges(lease: lease)
            #expect(changes.compactMap(\.document) == [document])
        }
    }

    @Test func interruptedCreationForcesNewInventoryWithoutLosingOutbox() async throws {
        try await withLibrary { repository, lease, directory in
            let clean = try await repository.save(ScriptDocument(text: "Still acknowledged"))
            try await acknowledge(clean, in: repository, lease: lease)
            let pending = try await repository.save(ScriptDocument(text: "Offline edit"))
            let old = try await repository.syncMetadata()
            try await repository.invalidateSyncCursor(lease: lease)
            let reopened = ScriptLibraryRepository(directory: directory)
            let updated = try await reopened.syncMetadata()
            #expect(updated.engineState == nil && updated.entries == old.entries)
            #expect(try await reopened.pendingSyncChanges(lease: lease).first?.document == pending)
            _ = try await reopened.enableSync(accountID: lease.accountID)
            await #expect(throws: ScriptSyncError.inactiveSession) { try await reopened.invalidateSyncCursor(lease: lease) }
        }
    }
}
