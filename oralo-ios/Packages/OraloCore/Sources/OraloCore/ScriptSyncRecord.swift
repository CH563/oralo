import Foundation

public struct ScriptConflict: Codable, Equatable, Sendable {
    public enum Reason: String, Codable, Sendable { case concurrentEdit, deletionAndEdit }
    public let sourceID: UUID
    public let reason: Reason
}

/// Whole-manuscript transfer unit. Deleted records retain their identity, not their text.
public struct ScriptSyncRecord: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let scriptID: UUID
    public let changeID: UUID
    public let parentChangeID: UUID?
    public let document: ScriptDocument?
    public var isDeleted: Bool { document == nil }

    public init(change: ScriptSyncChange) {
        schemaVersion = 1
        scriptID = change.entry.scriptID
        changeID = change.entry.changeID
        parentChangeID = change.entry.baseChangeID
        document = change.document
    }

    public init(scriptID: UUID, changeID: UUID, parentChangeID: UUID? = nil, document: ScriptDocument?) {
        schemaVersion = 1
        self.scriptID = scriptID
        self.changeID = changeID
        self.parentChangeID = parentChangeID
        self.document = document
    }

    public func validate() throws {
        guard schemaVersion == 1 else { throw ScriptLibraryError.newerVersion }
        if let document {
            guard document.id == scriptID, document.revision > 0 else { throw ScriptLibraryError.corruptLibrary }
        }
    }

    public static func decode(_ data: Data) throws -> Self {
        struct Version: Decodable { let schemaVersion: Int }
        let decoder = JSONDecoder()
        guard try decoder.decode(Version.self, from: data).schemaVersion == 1 else { throw ScriptLibraryError.newerVersion }
        let value = try decoder.decode(Self.self, from: data)
        try value.validate()
        return value
    }
}

public struct ScriptRemoteChange: Sendable {
    public let record: ScriptSyncRecord
    public let serverRecord: Data
    public init(record: ScriptSyncRecord, serverRecord: Data) {
        self.record = record; self.serverRecord = serverRecord
    }
}

public struct ScriptSyncMergeResult: Sendable {
    public internal(set) var changedScriptIDs: Set<UUID> = []
    public internal(set) var deletedScriptIDs: Set<UUID> = []
    public internal(set) var conflictCopyIDs: Set<UUID> = []
}

extension ScriptDocument {
    /// Identical edits can generate different sentence and annotation IDs on each device.
    /// Keep the local editor's identities, revision and timestamps when only those differ.
    func hasSameSyncContent(as other: ScriptDocument) -> Bool {
        guard id == other.id, title == other.title, text == other.text,
              originalText == other.originalText, localeID == other.localeID,
              hasCustomLayout == other.hasCustomLayout, layoutNeedsReview == other.layoutNeedsReview,
              conflict == other.conflict, pronunciations.count == other.pronunciations.count,
              segments.elementsEqual(other.segments, by: {
                  $0.text == $1.text && $0.pauseAfter == $1.pauseAfter && $0.separatorAfter == $1.separatorAfter
              }) else { return false }

        // setPronunciation appends hints in edit order, independent of their position.
        func orderedHints(_ document: ScriptDocument) -> [Pronunciation] {
            document.pronunciations.sorted { ($0.span?.location ?? Int.max) < ($1.span?.location ?? Int.max) }
        }
        return orderedHints(self).elementsEqual(orderedHints(other)) {
            $0.span == $1.span && $0.term == $1.term && $0.reading == $1.reading && $0.kind == $1.kind
                && $0.referenceReading == $1.referenceReading && $0.source == $1.source
                && $0.showInPresentation == $1.showInPresentation && $0.context == $1.context
        }
    }
}

extension ScriptLibraryArchive {
    mutating func merge(_ remote: ScriptRemoteChange) throws -> ScriptSyncMergeResult {
        let record = remote.record
        try record.validate()
        let id = record.scriptID
        var result = ScriptSyncMergeResult()
        let localIndex = documents.firstIndex { $0.id == id }
        let local = localIndex.map { documents[$0] }
        let metadataIndex = sync.entries.firstIndex { $0.scriptID == id }
        let entry = metadataIndex.map { sync.entries[$0] }

        if let metadataIndex, record.changeID == entry?.baseChangeID {
            // A retry can have a new CloudKit change tag for the same logical
            // baseline. Keep newer local edits, but retry with current system fields.
            sync.entries[metadataIndex].serverRecord = remote.serverRecord
            if let parent = record.parentChangeID, parent != record.changeID {
                sync.entries[metadataIndex].baseParentChangeID = parent
            }
            if record.changeID == entry?.changeID {
                sync.entries[metadataIndex].needsUpload = false
            }
            return result
        }
        if let entry, record.changeID == entry.changeID {
            acceptMetadata(remote)
            return result
        }
        // A delayed parent must never replace its known child or roll back its change tag.
        if record.changeID == entry?.baseParentChangeID { return result }
        if let metadataIndex, record.changeID == entry?.previousPendingChangeID {
            // The previous local version reached iCloud before we edited or deleted it.
            // Rebase the pending version without restoring the earlier body.
            sync.entries[metadataIndex].advanceBaseline(to: remote)
            return result
        }

        if let local, let incoming = record.document, local.hasSameSyncContent(as: incoming) {
            acceptMetadata(remote)
            return result
        }
        if record.isDeleted, entry?.isDeleted == true {
            acceptMetadata(remote)
            return result
        }

        // A child of our pending upload proves that version reached the server
        // even if its acknowledgement never reached this device.
        let concurrent = entry?.needsUpload == true && record.parentChangeID != entry?.changeID
        if concurrent, let local, let entry {
            let copyID = entry.changeID
            if try keepConflict(local, copyID: copyID, sourceID: id,
                                reason: record.isDeleted ? .deletionAndEdit : .concurrentEdit) {
                result.conflictCopyIDs.insert(copyID)
                result.changedScriptIDs.insert(copyID)
            }
        } else if concurrent, entry?.isDeleted == true, let incoming = record.document {
            // Keep the local deletion pending, preserving the other device's edit in a
            // separate recoverable script. No original ID is silently resurrected.
            let copyID = record.changeID
            if try keepConflict(incoming, copyID: copyID, sourceID: id, reason: .deletionAndEdit) {
                result.conflictCopyIDs.insert(copyID)
                result.changedScriptIDs.insert(copyID)
            }
            if let metadataIndex { sync.entries[metadataIndex].advanceBaseline(to: remote) }
            return result
        }

        if var incoming = record.document {
            // Local editor leases compare local revision only; cloud counters are never
            // trusted to order edits or to make an old editor appear current again.
            let revision = local?.revision ?? 0
            guard revision < Int.max else { throw ScriptLibraryError.conflict }
            incoming.revision = revision + 1
            documents.removeAll { $0.id == id }
            documents.append(incoming)
            result.changedScriptIDs.insert(id)
        } else {
            documents.removeAll { $0.id == id }
            result.deletedScriptIDs.insert(id)
        }
        acceptMetadata(remote)
        return result
    }

    private mutating func keepConflict(_ document: ScriptDocument, copyID: UUID, sourceID: UUID,
                                      reason: ScriptConflict.Reason) throws -> Bool {
        guard copyID != sourceID else { throw ScriptLibraryError.corruptLibrary }
        if let existing = documents.first(where: { $0.id == copyID }) {
            guard existing.conflict?.sourceID == sourceID else { throw ScriptLibraryError.corruptLibrary }
            return false
        }
        // A user may already have removed this conflict copy; repeated fetches do not recreate it.
        if sync.entries.contains(where: { $0.scriptID == copyID && $0.isDeleted }) { return false }
        documents.append(document.conflictCopy(id: copyID, sourceID: sourceID, reason: reason))
        sync.recordChange(id: copyID, deleted: false)
        return true
    }

    private mutating func acceptMetadata(_ remote: ScriptRemoteChange) {
        let record = remote.record
        var entry = ScriptSyncEntry(scriptID: record.scriptID, isDeleted: record.isDeleted)
        entry.changeID = record.changeID
        entry.advanceBaseline(to: remote)
        entry.needsUpload = false
        if let index = sync.entries.firstIndex(where: { $0.scriptID == record.scriptID }) {
            sync.entries[index] = entry
        } else { sync.entries.append(entry) }
    }
}

private extension ScriptSyncEntry {
    mutating func advanceBaseline(to remote: ScriptRemoteChange) {
        baseParentChangeID = remote.record.parentChangeID
        baseChangeID = remote.record.changeID
        serverRecord = remote.serverRecord
        previousPendingChangeID = nil
    }
}
