import CloudKit
import Foundation
import OraloCore
import Testing
@testable import OraloServices

@MainActor struct CloudSyncRecoveryTests {
    @Test func neverTreatUnverifiedRecordNamesAsProofOfSharedHistory() throws {
        let id = UUID()
        let raw = CKRecord(recordType: CloudRecordCodec.recordType, recordID: CloudRecordCodec.recordID(id))
        let fields = CloudRecordCodec.systemFields(raw)
        #expect(!CloudRecordCodec.isNewerVersion(of: fields, for: id, incoming: raw))
        #expect(!CloudRecordCodec.isNewerVersion(of: Data([1, 2]), for: id, incoming: raw))
        #expect(throws: ScriptLibraryError.corruptLibrary) {
            try CloudRecordCodec.restoreSystemFields(fields, for: UUID())
        }
    }

    @Test func onlyMissingZoneAllowsCreation() async throws {
        var creations = 0
        let exists = try await CloudSyncRecovery.ensureZone(lookup: {}, create: { creations += 1 })
        #expect(!exists)
        for code: CKError.Code in [.userDeletedZone, .networkUnavailable, .notAuthenticated, .unknownItem, .partialFailure] {
            do {
                _ = try await CloudSyncRecovery.ensureZone(lookup: { throw CKError(code) }, create: { creations += 1 })
                Issue.record("The lookup error must propagate")
            } catch let failure as CKError { #expect(failure.code == code) }
        }
        #expect(creations == 0)
        let created = try await CloudSyncRecovery.ensureZone(lookup: { throw CKError(.zoneNotFound) }, create: { creations += 1 })
        #expect(created && creations == 1)
    }

    @Test func missingRowsRequirePositiveEvidenceInEveryBatch() async throws {
        let ids = (0..<201).map { _ in UUID() }
        var calls = [Int]()
        let result = try await CloudSyncRecovery.inventory(ids) { keys in
            calls.append(keys.count)
            return Dictionary(uniqueKeysWithValues: keys.map { ($0, .failure(CKError(.unknownItem))) })
        }
        #expect(calls == [100, 100, 1])
        #expect(result.missing == Set(ids))
        for code: CKError.Code in [.networkFailure, .userDeletedZone, .zoneNotFound, .serviceUnavailable, .serverResponseLost] {
            do {
                _ = try await CloudSyncRecovery.inventory(Array(ids.prefix(2))) { keys in
                    if code == .serverResponseLost { return [:] }
                    return [keys[0]: .failure(CKError(.unknownItem)), keys[1]: .failure(CKError(code))]
                }
                Issue.record("Partial inventory accepted")
            } catch let error as CKError { #expect(error.code == code) }
        }
    }

    @Test func atomicBatchClassifiesTheRootFailureAndHonoursRemoval() {
        let partial = CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey:
            ["a": CKError(.batchRequestFailed), "b": CKError(.unknownItem)]])
        #expect(CloudSyncRecovery.cause([partial])?.code == .unknownItem)
        #expect(CloudSyncRecovery.cause([partial, CKError(.zoneNotFound)])?.code == .zoneNotFound)
        #expect(CloudSyncRecovery.cause([CKError(.zoneNotFound), CKError(.userDeletedZone)])?.code == .userDeletedZone)
    }
}
