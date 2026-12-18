import Foundation

/// Cloud versions are opaque identities; local revision numbers and clocks do not order them.
public struct ScriptSyncEntry: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID { scriptID }
    public let scriptID: UUID
    public internal(set) var changeID: UUID
    public internal(set) var baseChangeID: UUID?
    // Optional so existing archives remain readable. Only store identities, never old text.
    var baseParentChangeID: UUID?
    var previousPendingChangeID: UUID?
    public internal(set) var serverRecord: Data?
    public internal(set) var isDeleted: Bool
    public internal(set) var needsUpload: Bool

    init(scriptID: UUID, isDeleted: Bool = false) {
        self.scriptID = scriptID
        changeID = UUID()
        self.isDeleted = isDeleted
        needsUpload = true
    }

    mutating func changed(isDeleted: Bool) {
        previousPendingChangeID = needsUpload ? changeID : nil
        changeID = UUID()
        self.isDeleted = isDeleted
        needsUpload = true
    }
}

/// Persisted in the SAME atomic archive as the manuscripts, including deletion tombstones.
public struct ScriptSyncMetadata: Codable, Equatable, Sendable {
    public internal(set) var schemaVersion = 1
    public internal(set) var accountID: String?
    public internal(set) var isEnabled = false
    public internal(set) var generation = UUID()
    public internal(set) var entries: [ScriptSyncEntry] = []
    /// A CloudKit cursor and server tags are valid only within their original database.
    /// Pre-33 libraries decode with no scope and are reconciled before sending.
    public internal(set) var transportScope: String?
    public internal(set) var engineState: Data?

    init(documents: [ScriptDocument] = []) {
        entries = documents.map { ScriptSyncEntry(scriptID: $0.id) }
    }

    mutating func recordChange(id: UUID, deleted: Bool) {
        if let index = entries.firstIndex(where: { $0.scriptID == id }) {
            entries[index].changed(isDeleted: deleted)
        } else {
            entries.append(ScriptSyncEntry(scriptID: id, isDeleted: deleted))
        }
    }
}

/// A stale account/engine callback cannot acknowledge or replace another session's work.
public struct ScriptSyncLease: Equatable, Sendable {
    public let accountID: String
    public let generation: UUID
}

public struct ScriptSyncChange: Sendable {
    public let entry: ScriptSyncEntry
    public let document: ScriptDocument?
}

public struct ScriptSyncAcknowledgement: Sendable {
    public let scriptID: UUID
    public let changeID: UUID
    public let expectedBaseChangeID: UUID?
    public let serverRecord: Data

    public init(scriptID: UUID, changeID: UUID, expectedBaseChangeID: UUID?, serverRecord: Data) {
        self.scriptID = scriptID
        self.changeID = changeID
        self.expectedBaseChangeID = expectedBaseChangeID
        self.serverRecord = serverRecord
    }
}

public enum ScriptSyncError: Error, LocalizedError, Equatable, Sendable {
    case accountChanged, inactiveSession, invalidAccount, localClearRequiresSyncDisabled

    public var errorDescription: String? {
        switch self {
        case .accountChanged: "These scripts belong to a different iCloud account. They have been kept on this device."
        case .inactiveSession: "The iCloud sync session has changed. Your local changes are still saved."
        case .invalidAccount: "Sign in to iCloud before enabling sync."
        case .localClearRequiresSyncDisabled: "Turn off iCloud sync before clearing this device."
        }
    }
}

struct ScriptLibraryArchive: Codable {
    var schemaVersion = 3
    var documents: [ScriptDocument]
    var sync: ScriptSyncMetadata

    init(documents: [ScriptDocument] = []) {
        self.documents = documents
        sync = ScriptSyncMetadata(documents: documents)
    }

    private enum CodingKeys: String, CodingKey { case schemaVersion, documents, sync }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(Int.self, forKey: .schemaVersion)
        documents = try values.decode([ScriptDocument].self, forKey: .documents)
        // Missing v3 metadata is corruption, not an invitation to lose the outbox.
        sync = schemaVersion < 3 ? ScriptSyncMetadata(documents: documents)
            : try values.decode(ScriptSyncMetadata.self, forKey: .sync)
    }
}
