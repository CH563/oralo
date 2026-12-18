import Foundation

/// Serializes manuscripts and the durable sync outbox in a single atomic transaction.
/// Failed writes never publish an unsaved library or acknowledge pending changes.
public actor ScriptLibraryRepository {
    public struct LoadResult: Sendable {
        public let documents: [ScriptDocument]
        public let recoveredFromBackup: Bool
    }
    private let directory: URL
    private let writeData: @Sendable (Data, URL) throws -> Void
    private var writeGeneration = UUID()
    private var writesSuspended = false
    public func generation() -> UUID { writeGeneration }
    public func suspendWrites() { writesSuspended = true; writeGeneration = UUID() }
    public func resumeWrites() { writesSuspended = false }
    private var deletion: ArchiveDeletion { ArchiveDeletion(directory: directory, name: "library") }
    private var cached: ScriptLibraryArchive?
    private var validatedData: Data?
    private var observers: [UUID: AsyncStream<Void>.Continuation] = [:]
    private var primary: URL { directory.appendingPathComponent("library.json") }
    private var backup: URL { directory.appendingPathComponent("library.backup.json") }

    public init(directory: URL) {
        self.directory = directory
        writeData = { try $0.write(to: $1, options: .atomic) }
    }

    init(directory: URL, writeData: @escaping @Sendable (Data, URL) throws -> Void) {
        self.directory = directory; self.writeData = writeData
    }

    public func load() throws -> LoadResult {
        if let pending = try deletion.staged() {
            let archive = try decode(pending)
            try deletion.finish(pending, write: writeData)
            return try install(archive, data: pending, recovered: false)
        }
        if let cached { return LoadResult(documents: cached.documents, recoveredFromBackup: false) }
        let manager = FileManager.default
        if !manager.fileExists(atPath: primary.path), !manager.fileExists(atPath: backup.path) {
            cached = ScriptLibraryArchive()
            return LoadResult(documents: [], recoveredFromBackup: false)
        }
        var archive: ScriptLibraryArchive
        var data: Data
        var recovered = false
        do {
            data = try Data(contentsOf: primary)
            archive = try decode(data)
        } catch ScriptLibraryError.newerVersion { throw ScriptLibraryError.newerVersion }
        catch {
            // Permission errors are not corruption and must never cause an overwrite.
            if let cocoa = error as? CocoaError, cocoa.code != .fileReadNoSuchFile { throw error }
            do {
                data = try Data(contentsOf: backup)
                archive = try decode(data)
                if manager.fileExists(atPath: primary.path) {
                    let quarantined = directory.appendingPathComponent("unreadable-\(UUID().uuidString).json")
                    try manager.copyItem(at: primary, to: quarantined)
                }
                try writeData(data, primary)
                recovered = true
            } catch ScriptLibraryError.newerVersion { throw ScriptLibraryError.newerVersion }
            catch { throw ScriptLibraryError.corruptLibrary }
        }
        // Migration writes happen outside the recovery catch: a full disk must not
        // roll a readable primary back to an older backup.
        return try install(archive, data: data, recovered: recovered)
    }

    private func install(_ archive: ScriptLibraryArchive, data: Data, recovered: Bool) throws -> LoadResult {
        if archive.schemaVersion < 3 {
            var migrated = archive
            migrated.schemaVersion = 3
            try commit(migrated, previous: data)
        } else {
            cached = archive; validatedData = data
        }
        return LoadResult(documents: archive.documents, recoveredFromBackup: recovered)
    }

    private func current() throws -> ScriptLibraryArchive {
        _ = try load()
        guard let cached else { throw ScriptLibraryError.corruptLibrary }
        return cached
    }

    @discardableResult
    public func save(_ document: ScriptDocument, generation: UUID? = nil) throws -> ScriptDocument {
        guard !writesSuspended, generation == nil || generation == writeGeneration else { throw LocalDataError.staleWriter }
        var archive = try current()
        let index = archive.documents.firstIndex(where: { $0.id == document.id })
        if let index {
            guard archive.documents[index].revision == document.revision else { throw ScriptLibraryError.conflict }
        } else {
            guard document.revision == 0, !archive.sync.entries.contains(where: { $0.scriptID == document.id }) else {
                throw ScriptLibraryError.conflict
            }
        }
        guard document.revision < Int.max else { throw ScriptLibraryError.conflict }
        var saved = document
        saved.revision += 1; saved.updatedAt = .now
        if let index { archive.documents[index] = saved } else { archive.documents.append(saved) }
        archive.sync.recordChange(id: saved.id, deleted: false)
        try commit(archive)
        return saved
    }

    public func delete(id: UUID, revision: Int) throws {
        guard !writesSuspended else { throw LocalDataError.staleWriter }
        let archive = try current()
        guard let document = archive.documents.first(where: { $0.id == id }) else { return }
        guard document.revision == revision else { throw ScriptLibraryError.conflict }
        try remove(id: id)
    }

    /// An editor can hold unsaved text while a remote revision replaces its baseline.
    /// Preserve that text as a separate manuscript instead of overwriting either version.
    public func savePreservingEdits(_ document: ScriptDocument, generation: UUID) throws -> ScriptDocument {
        guard !writesSuspended, generation == writeGeneration else { throw LocalDataError.staleWriter }
        let archive = try current()
        let latest = archive.documents.first { $0.id == document.id }
        if latest?.revision == document.revision || (latest == nil && document.revision == 0) {
            return try save(document, generation: generation)
        }
        if let latest, latest.hasSameSyncContent(as: document) { return latest }
        // The merge or a previous autosave may already have preserved this exact draft.
        let reason: ScriptConflict.Reason = latest == nil ? .deletionAndEdit : .concurrentEdit
        let conflict = ScriptConflict(sourceID: document.id, reason: reason)
        for existing in archive.documents where existing.conflict == conflict && existing.text == document.text {
            let candidate = document.conflictCopy(id: existing.id, sourceID: document.id, reason: reason)
            if existing.hasSameSyncContent(as: candidate) { return existing }
        }
        var copy = document.conflictCopy(id: UUID(), sourceID: document.id, reason: reason)
        copy.revision = 0
        return try save(copy, generation: generation)
    }

    /// Used by LocalDataRemoval while ordinary editor writes are suspended.
    public func remove(id: UUID) throws {
        try remove(ids: [id])
    }

    public func remove(ids: Set<UUID>) throws {
        var archive = try current()
        let removedIDs = ids.intersection(archive.documents.map(\.id))
        guard !removedIDs.isEmpty else { return }
        archive.documents.removeAll { removedIDs.contains($0.id) }
        for id in removedIDs { archive.sync.recordChange(id: id, deleted: true) }
        try commitDeletion(archive)
    }

    /// Explicit device-local erasure. Cloud-wide deletion is a separate operation.
    public func removeAll() throws {
        if let archive = try? current(), archive.sync.isEnabled { throw ScriptSyncError.localClearRequiresSyncDisabled }
        try commitDeletion(ScriptLibraryArchive(), explicitlyClearing: true)
    }

    public func syncMetadata() throws -> ScriptSyncMetadata { try current().sync }

    public func deleteSyncedScripts(lease: ScriptSyncLease) throws -> ScriptSyncMergeResult {
        guard !writesSuspended else { throw LocalDataError.staleWriter }
        var archive = try current()
        try validate(lease, in: archive)
        var result = ScriptSyncMergeResult()
        result.deletedScriptIDs = Set(archive.documents.map(\.id))
        for id in result.deletedScriptIDs { archive.sync.recordChange(id: id, deleted: true) }
        archive.documents = []
        try commitDeletion(archive, invalidatingWriters: false)
        return result
    }

    public func changes() -> AsyncStream<Void> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        observers[id] = continuation
        continuation.onTermination = { [weak self] _ in Task { await self?.removeObserver(id) } }
        return stream
    }

    private func removeObserver(_ id: UUID) { observers[id] = nil }
    private func notifyObservers() { for observer in observers.values { observer.yield(()) } }

    /// Bind only after the user enables sync and the platform verifies the account.
    /// An account change never implicitly adopts or uploads the previous account's data.
    public func enableSync(accountID: String) throws -> ScriptSyncLease {
        guard !accountID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ScriptSyncError.invalidAccount }
        guard !writesSuspended else { throw LocalDataError.staleWriter }
        var archive = try current()
        guard archive.sync.accountID == nil || archive.sync.accountID == accountID else { throw ScriptSyncError.accountChanged }
        archive.sync.accountID = accountID
        archive.sync.isEnabled = true
        archive.sync.generation = UUID()
        try commit(archive)
        return ScriptSyncLease(accountID: accountID, generation: archive.sync.generation)
    }

    public func disableSync(lease: ScriptSyncLease? = nil) throws {
        var archive = try current()
        if let lease { try validate(lease, in: archive) }
        archive.sync.isEnabled = false
        archive.sync.generation = UUID()
        try commit(archive)
    }

    public func pendingSyncChanges(lease: ScriptSyncLease) throws -> [ScriptSyncChange] {
        let archive = try current()
        try validate(lease, in: archive)
        let documents = Dictionary(uniqueKeysWithValues: archive.documents.map { ($0.id, $0) })
        return archive.sync.entries.filter(\.needsUpload).map {
            ScriptSyncChange(entry: $0, document: documents[$0.scriptID])
        }
    }

    /// An acknowledgement for an older in-flight save advances the cloud baseline
    /// but leaves newer local edits/deletions pending. Late duplicate responses are inert.
    public func acknowledgeSyncChanges(_ acknowledgements: [ScriptSyncAcknowledgement], lease: ScriptSyncLease) throws {
        guard !writesSuspended else { throw LocalDataError.staleWriter }
        var archive = try current()
        try validate(lease, in: archive)
        for acknowledgement in acknowledgements {
            guard let index = archive.sync.entries.firstIndex(where: { $0.scriptID == acknowledgement.scriptID }) else { continue }
            let entry = archive.sync.entries[index]
            guard entry.baseChangeID != acknowledgement.changeID,
                  entry.baseChangeID == acknowledgement.expectedBaseChangeID else { continue }
            archive.sync.entries[index].baseParentChangeID = entry.baseChangeID
            if entry.previousPendingChangeID == acknowledgement.changeID || entry.changeID == acknowledgement.changeID {
                archive.sync.entries[index].previousPendingChangeID = nil
            }
            archive.sync.entries[index].baseChangeID = acknowledgement.changeID
            archive.sync.entries[index].serverRecord = acknowledgement.serverRecord
            archive.sync.entries[index].needsUpload = entry.changeID != acknowledgement.changeID
        }
        try commit(archive)
    }

    /// Make an interrupted zone repair restartable before creating the zone.
    /// Keep every record tag until the server has answered the entire lookup.
    public func invalidateSyncCursor(lease: ScriptSyncLease) throws {
        guard !writesSuspended else { throw LocalDataError.staleWriter }
        var archive = try current()
        try validate(lease, in: archive)
        guard archive.sync.engineState != nil else { return }
        archive.sync.engineState = nil
        try commit(archive)
    }

    /// Apply a complete, verified lookup to the *current* outbox. Editing may have
    /// continued while CloudKit was answering. No manuscript is rebuilt from the snapshot.
    public func reconcileTransport(scope: String, snapshot: ScriptSyncMetadata,
                                   records: [ScriptRemoteChange], missing: Set<UUID>,
                                   verifiedSuccessors: Set<UUID> = [],
                                   lease: ScriptSyncLease) throws -> ScriptSyncMergeResult {
        guard !writesSuspended else { throw LocalDataError.staleWriter }
        var archive = try current()
        try validate(lease, in: archive)
        guard !scope.isEmpty, snapshot.generation == lease.generation,
              snapshot.accountID == lease.accountID, snapshot.transportScope == archive.sync.transportScope,
              snapshot.engineState == archive.sync.engineState else { throw ScriptSyncError.inactiveSession }
        let tagged = snapshot.entries.filter { $0.serverRecord != nil }
        let found = Set(records.map { $0.record.scriptID })
        guard found.count == records.count, found.isDisjoint(with: missing),
              verifiedSuccessors.isSubset(of: found),
              found.union(missing) == Set(tagged.map(\.scriptID)) else { throw ScriptLibraryError.corruptLibrary }
        guard Set(archive.sync.entries.filter { $0.serverRecord != nil }.map(\.scriptID)) == Set(tagged.map(\.scriptID))
        else { throw ScriptSyncError.inactiveSession }
        let byID = Dictionary(uniqueKeysWithValues: records.map { ($0.record.scriptID, $0) })
        let indices = Dictionary(uniqueKeysWithValues: archive.sync.entries.indices.map { (archive.sync.entries[$0].scriptID, $0) })
        for old in tagged {
            guard let index = indices[old.scriptID],
                  archive.sync.entries[index].baseChangeID == old.baseChangeID,
                  archive.sync.entries[index].serverRecord == old.serverRecord else { throw ScriptSyncError.inactiveSession }
            var entry = archive.sync.entries[index]
            if missing.contains(entry.scriptID) {
                // Historical tombstones never contain text and need no re-upload.
                guard !entry.isDeleted || entry.needsUpload else { continue }
                entry.serverRecord = nil
                entry.baseChangeID = nil
                entry.baseParentChangeID = nil
                entry.needsUpload = true
            } else if let remote = byID[entry.scriptID], remote.record.changeID == entry.baseParentChangeID {
                // An authoritative lookup of an older head differs from a late callback.
                entry.baseParentChangeID = remote.record.parentChangeID
                entry.baseChangeID = remote.record.changeID
                entry.serverRecord = remote.serverRecord
                entry.needsUpload = true
            } else if archive.sync.transportScope != scope {
                // A clean legacy baseline can be several edits behind the same
                // server record. Do not fabricate a local edit in that case.
                // Never clear a real edit/deletion made while the lookup was in flight.
                let sameHistory = archive.sync.transportScope == nil && verifiedSuccessors.contains(entry.scriptID)
                if !sameHistory { entry.needsUpload = true }
            }
            archive.sync.entries[index] = entry
        }
        archive.sync.transportScope = scope
        archive.sync.engineState = nil
        return try mergeAndCommit(records, into: &archive)
    }

    public func saveSyncEngineState(_ data: Data, lease: ScriptSyncLease) throws {
        guard !writesSuspended else { throw LocalDataError.staleWriter }
        var archive = try current()
        try validate(lease, in: archive)
        archive.sync.engineState = data
        try commit(archive)
    }

    /// Every record in a fetched batch is accepted atomically. Callers may advance
    /// CKSyncEngine's persisted cursor only after this operation succeeds.
    public func applyRemoteChanges(_ changes: [ScriptRemoteChange], lease: ScriptSyncLease) throws -> ScriptSyncMergeResult {
        guard !writesSuspended else { throw LocalDataError.staleWriter }
        var archive = try current()
        try validate(lease, in: archive)
        return try mergeAndCommit(changes, into: &archive)
    }

    private func mergeAndCommit(_ changes: [ScriptRemoteChange], into archive: inout ScriptLibraryArchive) throws -> ScriptSyncMergeResult {
        var result = ScriptSyncMergeResult()
        for change in changes {
            let merged = try archive.merge(change)
            result.changedScriptIDs.formUnion(merged.changedScriptIDs)
            result.deletedScriptIDs.formUnion(merged.deletedScriptIDs)
            result.conflictCopyIDs.formUnion(merged.conflictCopyIDs)
        }
        if result.deletedScriptIDs.isEmpty { try commit(archive) }
        else { try commitDeletion(archive, invalidatingWriters: false) }
        return result
    }

    private func validate(_ lease: ScriptSyncLease, in archive: ScriptLibraryArchive) throws {
        guard archive.sync.isEnabled, archive.sync.accountID == lease.accountID,
              archive.sync.generation == lease.generation else { throw ScriptSyncError.inactiveSession }
    }

    private func commitDeletion(_ archive: ScriptLibraryArchive, explicitlyClearing: Bool = false, invalidatingWriters: Bool = true) throws {
        if !explicitlyClearing { try checkDiskMatches(validatedData) }
        let data = try JSONEncoder().encode(archive)
        _ = try decode(data)
        if invalidatingWriters { writeGeneration = UUID() }
        try deletion.perform(data, write: writeData)
        cached = archive; validatedData = data
        notifyObservers()
    }

    private func commit(_ archive: ScriptLibraryArchive, previous: Data? = nil) throws {
        let expected = previous ?? validatedData
        try checkDiskMatches(expected)
        let data = try JSONEncoder().encode(archive)
        _ = try decode(data)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let prior = try expected ?? JSONEncoder().encode(cached ?? ScriptLibraryArchive())
        try writeData(prior, backup)
        try writeData(data, primary)
        cached = archive; validatedData = data
        notifyObservers()
    }

    /// Do not overwrite a newer-format or externally replaced archive from a stale cache.
    private func checkDiskMatches(_ expected: Data?) throws {
        if FileManager.default.fileExists(atPath: primary.path) {
            let disk = try Data(contentsOf: primary)
            if disk != expected {
                _ = try decode(disk)
                throw ScriptLibraryError.conflict
            }
        } else if expected != nil {
            throw ScriptLibraryError.conflict
        }
    }

    private func decode(_ data: Data) throws -> ScriptLibraryArchive {
        struct Version: Decodable { let schemaVersion: Int }
        struct SyncVersion: Decodable { let sync: Version }
        let decoder = JSONDecoder()
        let version = try decoder.decode(Version.self, from: data)
        guard (1...3).contains(version.schemaVersion) else { throw ScriptLibraryError.newerVersion }
        if version.schemaVersion == 3 {
            guard try decoder.decode(SyncVersion.self, from: data).sync.schemaVersion == 1 else {
                throw ScriptLibraryError.newerVersion
            }
        }
        let archive = try decoder.decode(ScriptLibraryArchive.self, from: data)
        let liveIDs = Set(archive.documents.map(\.id))
        guard liveIDs.count == archive.documents.count,
              archive.documents.allSatisfy({ doc in
                  doc.revision > 0 && Set(doc.segments.map(\.id)).count == doc.segments.count
                  && Set(doc.pronunciations.map(\.id)).count == doc.pronunciations.count
                  && doc.segments.allSatisfy { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
              }), Set(archive.sync.entries.map(\.scriptID)).count == archive.sync.entries.count,
              Set(archive.sync.entries.filter { !$0.isDeleted }.map(\.scriptID)) == liveIDs,
              archive.sync.entries.allSatisfy({ entry in
                  (!entry.isDeleted || !liveIDs.contains(entry.scriptID))
                  && (entry.baseChangeID == nil) == (entry.serverRecord == nil)
                  && (entry.needsUpload || entry.baseChangeID == entry.changeID)
              }), !archive.sync.isEnabled || archive.sync.accountID?.isEmpty == false else {
            throw ScriptLibraryError.corruptLibrary
        }
        return archive
    }
}
