import CloudKit
import Foundation
import OraloCore

/// Only an explicit per-item answer is evidence that a manuscript is absent.
/// Never infer absence from an incomplete batch, a connection error or a stale token.
enum CloudSyncRecovery {
    struct Inventory {
        var records: [ScriptRemoteChange] = []
        var missing: Set<UUID> = []
        var verifiedSuccessors: Set<UUID> = []
    }

    @MainActor static func ensureZone(lookup: () async throws -> Void,
                                      create: () async throws -> Void) async throws -> Bool {
        do { try await lookup(); return false }
        catch let error as CKError where error.code == .zoneNotFound {
            try await create()
            return true
        }
    }

    @MainActor static func inventory(_ ids: [UUID], legacyFields: [UUID: Data] = [:],
                                     fetch: ([CKRecord.ID]) async throws
        -> [CKRecord.ID: Result<CKRecord, any Error>]) async throws -> Inventory {
        var inventory = Inventory()
        for start in stride(from: 0, to: ids.count, by: 100) {
            let batch = ids[start...].prefix(100)
            let result = try await fetch(batch.map(CloudRecordCodec.recordID))
            for id in batch {
                let key = CloudRecordCodec.recordID(id)
                guard let item = result[key] else { throw CKError(.serverResponseLost) }
                switch item {
                case .success(let record):
                    guard record.recordID == key else { throw ScriptLibraryError.corruptLibrary }
                    inventory.records.append(try CloudRecordCodec.decode(record))
                    if let fields = legacyFields[id],
                       CloudRecordCodec.isNewerVersion(of: fields, for: id, incoming: record) {
                        inventory.verifiedSuccessors.insert(id)
                    }
                case .failure(let error as CKError) where error.code == .unknownItem:
                    inventory.missing.insert(id)
                case .failure(let error): throw error
                }
            }
        }
        return inventory
    }

    /// Atomic batches report a secondary batchRequestFailed for unaffected rows.
    static func cause(_ errors: [CKError]) -> CKError? {
        let leaves = errors.flatMap { error -> [CKError] in
            guard error.code == .partialFailure, let items = error.partialErrorsByItemID else { return [error] }
            return items.values.compactMap { $0 as? CKError }
        }
        for code: CKError.Code in [.userDeletedZone, .zoneNotFound, .changeTokenExpired, .unknownItem] {
            if let error = leaves.first(where: { $0.code == code }) { return error }
        }
        return leaves.first(where: { $0.code != .batchRequestFailed }) ?? errors.first
    }
}
