import CloudKit
import Foundation
import OraloCore
import Testing
@testable import OraloServices

struct CloudSyncCallbackTests {
    @TaskLocal private static var inDelegate = false

    @Test @MainActor func cancellationLeavesDelegateContextBeforeCleanup() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent("oralo-cancel-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let assets = root.appendingPathComponent("assets")
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let repo = ScriptLibraryRepository(directory: root)
        let lease = try await repo.enableSync(accountID: "fixture")
        let local = try await repo.save(ScriptDocument(text: "Pending edit"))
        let sync = ScriptCloudSync(repository: repo, containerIdentifier: nil, assetDirectory: assets)

        // A plain Task here would inherit the marker, just like CKSyncEngine's callback.
        let task = Self.$inDelegate.withValue(true) {
            sync.cancelOutsideDelegate {
                #expect(!Self.inDelegate)
                #expect(FileManager.default.fileExists(atPath: assets.path))
            }
        }
        #expect(sync.isBusy)
        await task.value
        #expect(!sync.isBusy)
        #expect(!FileManager.default.fileExists(atPath: assets.path))
        let pending = try await ScriptLibraryRepository(directory: root).pendingSyncChanges(lease: lease)
        #expect(pending.map(\.document) == [local])
    }

    @Test func emptyOrOutOfScopeBatchEndsTheSendLoop() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent("oralo-batch-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = ScriptLibraryRepository(directory: root)
        let lease = try await repo.enableSync(accountID: "fixture")
        let codec = CloudRecordCodec(assetDirectory: root)
        #expect(try codec.batch([], scope: .all) == nil)
        let local = try await repo.save(ScriptDocument(text: "Pending edit"))
        let pending = try await repo.pendingSyncChanges(lease: lease)
        #expect(try codec.batch(pending, scope: .recordIDs([])) == nil)
        let id = CloudRecordCodec.recordID(local.id)
        let batch = try #require(try codec.batch(pending, scope: .recordIDs([id])))
        #expect(batch.recordsToSave.map(\.recordID) == [id])
    }

    @Test func conflictWithMissingContentsFetchesOnlyTheExpectedRecord() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent("oralo-conflict-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = ScriptLibraryRepository(directory: root)
        let lease = try await repo.enableSync(accountID: "fixture")
        let local = try await repo.save(ScriptDocument(text: "Use an asset."))
        let pending = try #require(try await repo.pendingSyncChanges(lease: lease).first)
        let codec = CloudRecordCodec(assetDirectory: root, inlineLimit: 1)
        let full = try codec.encode(pending)
        let id = full.recordID
        let incomplete = CKRecord(recordType: CloudRecordCodec.recordType, recordID: id)
        let resolved = try await CloudRecordCodec.conflictRecord(incomplete, for: id) { requested in
            #expect(requested == id)
            return full
        }
        #expect(resolved.record.document == local)
        let direct = try await CloudRecordCodec.conflictRecord(full, for: id) { _ in
            throw URLError(.notConnectedToInternet)
        }
        #expect(direct.record == resolved.record)
        await #expect(throws: ScriptLibraryError.corruptLibrary) {
            try await CloudRecordCodec.conflictRecord(nil, for: CloudRecordCodec.recordID(UUID())) { _ in full }
        }
        await #expect(throws: URLError.self) {
            try await CloudRecordCodec.conflictRecord(incomplete, for: id) { _ in
                throw URLError(.notConnectedToInternet)
            }
        }
        #expect(try await repo.pendingSyncChanges(lease: lease).first?.document == local)
    }
}
