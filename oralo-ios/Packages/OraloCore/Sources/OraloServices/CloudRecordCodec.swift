import CloudKit
import Foundation
import OraloCore

/// Network-free record encoding, shared by both applications and exercised in tests.
struct CloudRecordCodec {
    static let zoneID = CKRecordZone.ID(zoneName: "OraloScripts")
    static let recordType = "Script"
    let assetDirectory: URL
    let inlineLimit: Int

    init(assetDirectory: URL, inlineLimit: Int = 600_000) {
        self.assetDirectory = assetDirectory; self.inlineLimit = inlineLimit
    }

    static func recordID(_ id: UUID) -> CKRecord.ID {
        CKRecord.ID(recordName: id.uuidString, zoneID: zoneID)
    }

    func batch(_ changes: [ScriptSyncChange], scope: CKSyncEngine.SendChangesOptions.Scope) throws
        -> CKSyncEngine.RecordZoneChangeBatch? {
        let scoped = changes.lazy.filter { scope.contains(Self.recordID($0.entry.scriptID)) }
        let records = try scoped.prefix(100).map { try encode($0) }
        guard !records.isEmpty else { return nil }
        return CKSyncEngine.RecordZoneChangeBatch(recordsToSave: records, atomicByZone: true)
    }

    /// A serverRecordChanged error can contain a CKAsset without its file.
    /// Fetch the full record directly, without re-entering the sync engine.
    static func conflictRecord(_ server: CKRecord?, for id: CKRecord.ID,
                               fetch: @Sendable (CKRecord.ID) async throws -> CKRecord) async throws -> ScriptRemoteChange {
        if let server {
            guard server.recordID == id, server.recordType == recordType else { throw ScriptLibraryError.corruptLibrary }
            if server["payload"] is Data || (server["asset"] as? CKAsset)?.fileURL != nil {
                return try decode(server)
            }
        }
        let full = try await fetch(id)
        guard full.recordID == id else { throw ScriptLibraryError.corruptLibrary }
        return try decode(full)
    }

    static func restoreSystemFields(_ data: Data, for id: UUID) throws -> CKRecord {
        let decoder = try NSKeyedUnarchiver(forReadingFrom: data)
        decoder.requiresSecureCoding = true
        decoder.decodingFailurePolicy = .setErrorAndReturn
        defer { decoder.finishDecoding() }
        guard let decoded = CKRecord(coder: decoder), decoder.error == nil,
              decoded.recordID == recordID(id), decoded.recordType == recordType
        else { throw ScriptLibraryError.corruptLibrary }
        return decoded
    }

    /// Older archives have no environment marker. A record name can exist in
    /// two environments, or be reused after deletion. Require the same server-
    /// assigned creation identity and a strictly later server modification.
    static func isNewerVersion(of fields: Data, for id: UUID, incoming: CKRecord) -> Bool {
        guard let old = try? restoreSystemFields(fields, for: id),
              incoming.recordID == old.recordID, incoming.recordType == old.recordType,
              let created = old.creationDate, incoming.creationDate == created,
              let creator = old.creatorUserRecordID, incoming.creatorUserRecordID == creator,
              let before = old.modificationDate, let after = incoming.modificationDate, after > before,
              let oldTag = old.recordChangeTag, let newTag = incoming.recordChangeTag,
              !oldTag.isEmpty, !newTag.isEmpty, oldTag != newTag else { return false }
        return true
    }

    func encode(_ change: ScriptSyncChange) throws -> CKRecord {
        let id = change.entry.scriptID
        let record = try change.entry.serverRecord.map { try Self.restoreSystemFields($0, for: id) }
            ?? CKRecord(recordType: Self.recordType, recordID: Self.recordID(id))
        let value = ScriptSyncRecord(change: change)
        try value.validate()
        let data = try JSONEncoder().encode(value)
        record["changeID"] = value.changeID.uuidString
        record["parentChangeID"] = value.parentChangeID?.uuidString
        record["schemaVersion"] = 1
        record["deleted"] = value.isDeleted ? 1 : 0
        if data.count <= inlineLimit {
            record["payload"] = data
            record["asset"] = nil
        } else {
            try FileManager.default.createDirectory(at: assetDirectory, withIntermediateDirectories: true)
            let url = assetURL(value.changeID)
            try data.write(to: url, options: .atomic)
            record["asset"] = CKAsset(fileURL: url)
            record["payload"] = nil
        }
        return record
    }

    static func decode(_ record: CKRecord) throws -> ScriptRemoteChange {
        guard record.recordType == recordType, record.recordID.zoneID == zoneID,
              let scriptID = UUID(uuidString: record.recordID.recordName) else { throw ScriptLibraryError.corruptLibrary }
        guard let version = record["schemaVersion"] as? Int else { throw ScriptLibraryError.corruptLibrary }
        guard version == 1 else { throw ScriptLibraryError.newerVersion }
        let data: Data
        if let inline = record["payload"] as? Data { data = inline }
        else if let asset = record["asset"] as? CKAsset, let url = asset.fileURL { data = try Data(contentsOf: url) }
        else { throw ScriptLibraryError.corruptLibrary }
        let value = try ScriptSyncRecord.decode(data)
        guard value.scriptID == scriptID, value.changeID.uuidString == record["changeID"] as? String,
              value.parentChangeID?.uuidString == record["parentChangeID"] as? String,
              (value.isDeleted ? 1 : 0) == record["deleted"] as? Int else { throw ScriptLibraryError.corruptLibrary }
        return ScriptRemoteChange(record: value, serverRecord: systemFields(record))
    }

    static func acknowledgement(_ record: CKRecord) throws -> ScriptSyncAcknowledgement {
        guard let id = UUID(uuidString: record.recordID.recordName),
              let change = (record["changeID"] as? String).flatMap(UUID.init(uuidString:)) else { throw ScriptLibraryError.corruptLibrary }
        return ScriptSyncAcknowledgement(scriptID: id, changeID: change,
            expectedBaseChangeID: (record["parentChangeID"] as? String).flatMap(UUID.init(uuidString:)),
            serverRecord: systemFields(record))
    }

    static func systemFields(_ record: CKRecord) -> Data {
        let encoder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: encoder)
        encoder.finishEncoding()
        return encoder.encodedData
    }

    func removeAllAssets() throws {
        if FileManager.default.fileExists(atPath: assetDirectory.path) {
            try FileManager.default.removeItem(at: assetDirectory)
        }
    }

    func assetURL(_ changeID: UUID) -> URL { assetDirectory.appendingPathComponent("\(changeID.uuidString).json") }
    func removeAsset(_ changeID: UUID) { try? FileManager.default.removeItem(at: assetURL(changeID)) }
}
