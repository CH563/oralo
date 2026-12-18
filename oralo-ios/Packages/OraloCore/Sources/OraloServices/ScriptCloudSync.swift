import CloudKit
import Foundation
import Observation
import OraloCore
import OSLog
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// CloudKit owns transport/retry scheduling. The repository owns all durable business state.
@MainActor @Observable
public final class ScriptCloudSync: CKSyncEngineDelegate {
    private static let logger = Logger(subsystem: "com.ch563.oralo", category: "ScriptCloudSync")
    public enum Status: Equatable, Sendable {
        case off, unavailable, checkingAccount, syncing, savedLocally, synced
        case needsAccount, accountChanged, cloudDataRemoved, failed(String)
    }
    public private(set) var status: Status = .off
    public private(set) var pendingCount = 0
    public private(set) var isEnabled = false
    public private(set) var lastSyncedAt: Date?
    public private(set) var lastErrorCode: Int?
    public var isBusy: Bool { starting || stopping || refreshing }
    private var starting = false
    private var stopping = false
    private var refreshing = false
    public var isConfigured: Bool { containerIdentifier != nil }
    public var didMerge: (@MainActor (ScriptSyncMergeResult) async throws -> Void)?
    @ObservationIgnored public var didEncounterError: (@MainActor (any Error) -> Void)?
    public var prepareToSync: (@MainActor () async -> Bool)?
    @ObservationIgnored private let repository: ScriptLibraryRepository
    @ObservationIgnored private let containerIdentifier: String?
    @ObservationIgnored private let automaticallySync: Bool
    @ObservationIgnored private let codec: CloudRecordCodec
    @ObservationIgnored private var engine: CKSyncEngine?
    @ObservationIgnored private var container: CKContainer?
    @ObservationIgnored private var lease: ScriptSyncLease?
    @ObservationIgnored private var monitor: Task<Void, Never>?
    @ObservationIgnored private var operationID = UUID()
    @ObservationIgnored private var failedToPersist = false
    @ObservationIgnored private var readyToSend = false
    @ObservationIgnored private var needsReconciliation = false
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var retryCount = 0

    public init(repository: ScriptLibraryRepository, containerIdentifier: String?, assetDirectory: URL, automaticallySync: Bool = true) {
        self.automaticallySync = automaticallySync
        self.repository = repository
        self.containerIdentifier = containerIdentifier.flatMap { $0.isEmpty ? nil : $0 }
        codec = CloudRecordCodec(assetDirectory: assetDirectory)
        if self.containerIdentifier == nil { status = .unavailable }
    }

    public func restore() async {
        do {
            let operation = operationID
            let metadata = try await repository.syncMetadata()
            guard operationID == operation, metadata.isEnabled else { return }
            isEnabled = true
            pendingCount = metadata.entries.filter(\.needsUpload).count
            await enable()
        } catch { status = .failed(error.localizedDescription) }
    }

    public func enable() async {
        guard let identifier = containerIdentifier else { status = .unavailable; return }
        guard engine == nil, !isBusy else { return }
        retryTask?.cancel()
        retryTask = nil
        starting = true
        defer { starting = false }
        let operation = UUID()
        operationID = operation
        status = .checkingAccount
        do {
            let cloud = CKContainer(identifier: identifier)
            let availability = try await cloud.accountStatus()
            guard operationID == operation else { return }
            if availability == .temporarilyUnavailable || availability == .couldNotDetermine {
                throw CKError(.accountTemporarilyUnavailable)
            }
            guard availability == .available else { status = .needsAccount; return }
            let account = try await cloud.userRecordID().recordName
            guard operationID == operation else { return }
            guard await prepareToSync?() != false else { status = .savedLocally; return }
            guard operationID == operation else { return }
            let session = try await repository.enableSync(accountID: account)
            guard operationID == operation else {
                try await repository.disableSync(lease: session)
                return
            }
            lease = session
            isEnabled = true
            var metadata = try await repository.syncMetadata()
            guard operationID == operation else { return }
            pendingCount = metadata.entries.filter(\.needsUpload).count
            let database = cloud.privateCloudDatabase
            let environment = Bundle.main.object(forInfoDictionaryKey: "OraloCloudEnvironment") as? String ?? "Development"
            let scope = [identifier, environment, CloudRecordCodec.zoneID.zoneName].joined(separator: "/")
            let created = try await CloudSyncRecovery.ensureZone {
                _ = try await database.recordZone(for: CloudRecordCodec.zoneID)
            } create: {
                try await checkOwner(cloud, session: session, operation: operation)
                try await repository.invalidateSyncCursor(lease: session)
                guard operationID == operation else { throw CancellationError() }
                _ = try await database.save(CKRecordZone(zoneID: CloudRecordCodec.zoneID))
            }
            guard operationID == operation else { return }
            if created { metadata = try await repository.syncMetadata() }
            var serialization = metadata.engineState.flatMap {
                try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: $0)
            }
            if created || needsReconciliation || metadata.transportScope != scope || serialization == nil {
                let ids = metadata.entries.filter { $0.serverRecord != nil }.map(\.scriptID)
                var legacyFields: [UUID: Data] = [:]
                if metadata.transportScope == nil {
                    for entry in metadata.entries where !entry.needsUpload {
                        legacyFields[entry.scriptID] = entry.serverRecord
                    }
                }
                let inventory = try await CloudSyncRecovery.inventory(ids, legacyFields: legacyFields) { keys in
                    guard operationID == operation else { throw CancellationError() }
                    return try await database.records(for: keys)
                }
                try await checkOwner(cloud, session: session, operation: operation)
                let result = try await repository.reconcileTransport(scope: scope, snapshot: metadata,
                    records: inventory.records, missing: inventory.missing,
                    verifiedSuccessors: inventory.verifiedSuccessors, lease: session)
                guard operationID == operation else { return }
                if !result.changedScriptIDs.isEmpty || !result.deletedScriptIDs.isEmpty {
                    try await didMerge?(result)
                }
                serialization = nil
                needsReconciliation = false
            }
            try await checkOwner(cloud, session: session, operation: operation)
            readyToSend = false
            var configuration = CKSyncEngine.Configuration(database: cloud.privateCloudDatabase,
                stateSerialization: serialization, delegate: self)
            configuration.automaticallySync = automaticallySync
            container = cloud; lease = session; failedToPersist = false
            let sync = CKSyncEngine(configuration)
            engine = sync; isEnabled = true
            #if os(iOS)
            UIApplication.shared.registerForRemoteNotifications()
            #elseif os(macOS)
            NSApplication.shared.registerForRemoteNotifications()
            #endif
            status = .savedLocally
            monitor?.cancel()
            let stream = await repository.changes()
            guard self.engine === sync else { return }
            monitor = Task { [weak self] in
                for await _ in stream {
                    guard !Task.isCancelled, let self else { return }
                    await self.enqueuePendingChanges()
                }
            }
            await fetchThenSend(sync)
        } catch {
            guard operationID == operation else { return }
            if (error as? ScriptSyncError) == .accountChanged || (error as? CKError)?.code == .userDeletedZone {
                if let lease {
                    do { try await repository.disableSync(lease: lease) }
                    catch { status = .failed(message(error)); return }
                }
                guard operationID == operation else { return }
                lease = nil
                isEnabled = false
                status = (error as? CKError)?.code == .userDeletedZone ? .cloudDataRemoved : .accountChanged
            } else {
                status = .failed(message(error))
                if let cloudError = error as? CKError { scheduleRetry(cloudError) }
            }
        }
    }

    private func checkOwner(_ cloud: CKContainer, session: ScriptSyncLease, operation: UUID) async throws {
        guard try await cloud.userRecordID().recordName == session.accountID else { throw ScriptSyncError.accountChanged }
        guard operationID == operation, lease == session else { throw CancellationError() }
    }

    public func disable() async {
        retryTask?.cancel()
        retryTask = nil
        retryCount = 0
        needsReconciliation = false
        guard !stopping else { return }
        stopping = true
        defer { stopping = false }
        operationID = UUID()
        let old = engine
        engine = nil; lease = nil; monitor?.cancel(); monitor = nil
        do {
            try await repository.disableSync()
            isEnabled = false; status = isConfigured ? .off : .unavailable
        } catch { status = .failed(error.localizedDescription) }
        await old?.cancelOperations()
        do { try codec.removeAllAssets() }
        catch { status = .failed(message(error)) }
    }

    public func refresh() async {
        guard isEnabled, !isBusy else { return }
        retryTask?.cancel()
        retryTask = nil
        guard let engine else { await enable(); return }
        await fetchThenSend(engine)
    }

    private func fetchThenSend(_ engine: CKSyncEngine) async {
        refreshing = true
        defer { refreshing = false }
        status = .syncing
        do {
            guard await prepareToSync?() != false else { status = .savedLocally; return }
            guard self.engine === engine else { return }
            try await engine.fetchChanges(.init(scope: .zoneIDs([CloudRecordCodec.zoneID])))
            guard self.engine === engine else { return }
            if case .failed = status { return }
            readyToSend = true
            await enqueuePendingChanges()
            guard self.engine === engine else { return }
            try await engine.sendChanges()
            guard self.engine === engine, !failedToPersist else { return }
            if case .failed = status { return }
            await updateStatus()
        } catch {
            await handleTransportError(error, engine: engine)
        }
    }

    /// Called only after the app presents the separate cloud-wide deletion confirmation.
    public func deleteSyncedScripts() async {
        guard let engine, let lease, readyToSend, !isBusy else { return }
        refreshing = true
        defer { refreshing = false }
        do {
            try await engine.fetchChanges(.init(scope: .zoneIDs([CloudRecordCodec.zoneID])))
            guard self.engine === engine, await prepareToSync?() != false, self.engine === engine else { return }
            if case .failed = status { return }
            let result = try await repository.deleteSyncedScripts(lease: lease)
            try await didMerge?(result)
            await enqueuePendingChanges()
            try await engine.sendChanges()
        } catch { if self.engine === engine { status = .failed(message(error)) } }
    }

    private func enqueuePendingChanges() async {
        guard let engine, let lease, readyToSend, !failedToPersist else { return }
        do {
            let changes = try await repository.pendingSyncChanges(lease: lease)
            guard self.engine === engine else { return }
            pendingCount = changes.count
            let wanted = Set(changes.map { CKSyncEngine.PendingRecordZoneChange.saveRecord(CloudRecordCodec.recordID($0.entry.scriptID)) })
            let current = Set(engine.state.pendingRecordZoneChanges)
            let missing = wanted.subtracting(current)
            if !missing.isEmpty { engine.state.add(pendingRecordZoneChanges: Array(missing)) }
            let obsolete = current.subtracting(wanted)
            if !obsolete.isEmpty { engine.state.remove(pendingRecordZoneChanges: Array(obsolete)) }
            if pendingCount > 0, status == .synced { status = .savedLocally }
        } catch { failPersistence(error, engine: engine, stage: "pendingChanges") }
    }

    private func updateStatus() async {
        guard let lease, let engine, readyToSend else { return }
        do {
            let count = try await repository.pendingSyncChanges(lease: lease).count
            guard self.engine === engine else { return }
            pendingCount = count
            status = pendingCount == 0 ? .synced : .savedLocally
            if pendingCount == 0, readyToSend {
                lastSyncedAt = .now
                lastErrorCode = nil
                retryCount = 0
            }
        } catch { if self.engine === engine { status = .failed(message(error)) } }
    }

    public func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext,
                                         syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        guard engine === syncEngine, let lease, let container, readyToSend, !failedToPersist else { return nil }
        do {
            // Recheck account ownership immediately before handing manuscript bytes to CloudKit.
            guard try await container.userRecordID().recordName == lease.accountID else {
                await stopForAccountChange(syncEngine)
                return nil
            }
            let pending = try await repository.pendingSyncChanges(lease: lease)
            guard engine === syncEngine else { return nil }
            return try codec.batch(pending, scope: context.options.scope)
        } catch {
            await handleTransportError(error, engine: syncEngine)
            return nil
        }
    }

    /// CKSyncEngine delivers events serially, including across these suspension points.
    public func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        guard engine === syncEngine, let lease, !failedToPersist else { return }
        var stage = "engineState"
        do {
            switch event {
            case .stateUpdate(let event):
                try await repository.saveSyncEngineState(JSONEncoder().encode(event.stateSerialization), lease: lease)
            case .accountChange(let event):
                switch event.changeType {
                case .signIn(let user):
                    if user.recordName != lease.accountID { await stopForAccountChange(syncEngine) }
                case .signOut, .switchAccounts: await stopForAccountChange(syncEngine)
                @unknown default: await stopForAccountChange(syncEngine)
                }
            case .fetchedRecordZoneChanges(let event):
                stage = "decodeFetchedRecords"
                var changes = try event.modifications.filter { $0.record.recordID.zoneID == CloudRecordCodec.zoneID }
                    .map { try CloudRecordCodec.decode($0.record) }
                for deletion in event.deletions where deletion.recordID.zoneID == CloudRecordCodec.zoneID {
                    guard let id = UUID(uuidString: deletion.recordID.recordName) else { continue }
                    let tombstone = ScriptSyncRecord(scriptID: id, changeID: UUID(), document: nil)
                    let record = CKRecord(recordType: CloudRecordCodec.recordType, recordID: deletion.recordID)
                    changes.append(ScriptRemoteChange(record: tombstone, serverRecord: CloudRecordCodec.systemFields(record)))
                }
                if !changes.isEmpty {
                    stage = "mergeFetchedRecords"
                    let result = try await repository.applyRemoteChanges(changes, lease: lease)
                    guard engine === syncEngine else { return }
                    stage = "refreshLibrary"
                    try await didMerge?(result)
                    await enqueuePendingChanges()
                }
            case .sentRecordZoneChanges(let event):
                stage = "decodeSavedRecords"
                let acknowledgements = try event.savedRecords.map(CloudRecordCodec.acknowledgement)
                stage = "acknowledgeSavedRecords"
                try await repository.acknowledgeSyncChanges(acknowledgements, lease: lease)
                guard engine === syncEngine else { return }
                for acknowledgement in acknowledgements { codec.removeAsset(acknowledgement.changeID) }
                let errors = event.failedRecordSaves.map(\.error).filter { $0.code != .serverRecordChanged }
                if let error = CloudSyncRecovery.cause(errors), error.code != .batchRequestFailed {
                    await handleTransportError(error, engine: syncEngine)
                    return
                }
                for failure in event.failedRecordSaves {
                    if failure.error.code == .serverRecordChanged {
                        guard engine === syncEngine else { return }
                        stage = "resolveServerConflict"
                        let remote = try await CloudRecordCodec.conflictRecord(
                            failure.error.serverRecord, for: failure.record.recordID
                        ) { id in
                            try await syncEngine.database.record(for: id)
                        }
                        guard engine === syncEngine else { return }
                        guard let container else { return }
                        try await checkOwner(container, session: lease, operation: operationID)
                        guard engine === syncEngine else { return }
                        stage = "mergeServerConflict"
                        let result = try await repository.applyRemoteChanges([remote], lease: lease)
                        guard engine === syncEngine else { return }
                        stage = "refreshLibrary"
                        try await didMerge?(result)
                    }
                }
                if !errors.isEmpty, errors.count == event.failedRecordSaves.count {
                    await handleTransportError(errors[0], engine: syncEngine)
                    return
                }
                await enqueuePendingChanges()
            case .fetchedDatabaseChanges(let event):
                if event.deletions.contains(where: { $0.zoneID == CloudRecordCodec.zoneID }) {
                    await stopForRemovedCloudData(syncEngine)
                }
            case .sentDatabaseChanges(let event):
                if let error = CloudSyncRecovery.cause(event.failedZoneSaves.map(\.error)) {
                    await handleTransportError(error, engine: syncEngine)
                }
            case .willFetchChanges, .willSendChanges:
                if case .failed = status { break }
                status = .syncing
            case .didFetchRecordZoneChanges(let event):
                if let error = event.error { await handleTransportError(error, engine: syncEngine) }
            case .didFetchChanges, .didSendChanges:
                if case .failed = status { break }
                await updateStatus()
            case .willFetchRecordZoneChanges: break
            @unknown default: break
            }
        } catch ScriptSyncError.accountChanged {
            await stopForAccountChange(syncEngine)
        } catch let error as CKError {
            await handleTransportError(error, engine: syncEngine)
        } catch { failPersistence(error, engine: syncEngine, stage: stage) }
    }

    private func handleTransportError(_ error: any Error, engine: CKSyncEngine) async {
        guard self.engine === engine else { return }
        guard let cloud = error as? CKError, let cause = CloudSyncRecovery.cause([cloud]) else {
            status = .failed(message(error))
            return
        }
        if cause.code == .userDeletedZone {
            await stopForRemovedCloudData(engine)
            return
        }
        status = .failed(message(cause))
        switch cause.code {
        case .zoneNotFound, .changeTokenExpired, .unknownItem:
            // Fence off all callbacks from this cursor before leaving the delegate.
            // Reconnect only after cancellation and the original fetch/send have returned.
            needsReconciliation = true
            self.engine = nil
            readyToSend = false
            monitor?.cancel()
            monitor = nil
            cancelOutsideDelegate { await engine.cancelOperations() }
            if let lease {
                do { try await repository.invalidateSyncCursor(lease: lease) }
                catch { status = .failed(message(error)); return }
            }
        default: break
        }
        scheduleRetry(cause)
    }

    private func scheduleRetry(_ error: CKError) {
        guard isEnabled, retryTask == nil else { return }
        switch error.code {
        case .zoneNotFound, .changeTokenExpired, .unknownItem:
            guard retryCount < 2 else { return }
        case .networkFailure, .networkUnavailable, .serviceUnavailable, .requestRateLimited,
             .zoneBusy, .accountTemporarilyUnavailable, .serverResponseLost:
            guard retryCount < 5 else { return }
        default: return
        }
        let delay = max(error.retryAfterSeconds ?? 0, Double(1 << (retryCount * 2)))
        retryCount += 1
        let operation = operationID
        // A detached task cannot inherit CloudKit's delegate task-local guard.
        retryTask = Task.detached { [weak self] in
            do {
                try await Task.sleep(for: .seconds(delay))
                while await self?.isBusy == true { try await Task.sleep(for: .milliseconds(150)) }
                try Task.checkCancellation()
                await self?.retryIfCurrent(operation)
            } catch { return }
        }
    }

    private func retryIfCurrent(_ operation: UUID) async {
        guard operation == operationID, isEnabled, !Task.isCancelled else { return }
        retryTask = nil
        await refresh()
    }

    private func stopForAccountChange(_ engine: CKSyncEngine) async {
        guard self.engine === engine else { return }
        let session = lease
        stopping = true
        self.engine = nil; self.lease = nil; monitor?.cancel(); monitor = nil
        retryTask?.cancel()
        retryTask = nil
        isEnabled = false; status = .accountChanged
        do { try await repository.disableSync(lease: session) }
        catch { status = .failed(message(error)) }
        cancelOutsideDelegate { await engine.cancelOperations() }
    }

    private func stopForRemovedCloudData(_ engine: CKSyncEngine) async {
        guard self.engine === engine else { return }
        await stopForAccountChange(engine)
        status = .cloudDataRemoved
    }

    private func failPersistence(_ error: Error, engine: CKSyncEngine, stage: String) {
        guard self.engine === engine else { return }
        // Only log the operation and error classification, never records or userInfo.
        let kind = String(describing: type(of: error))
        let code = (error as NSError).code
        Self.logger.error("Sync stopped at \(stage, privacy: .public) (\(kind, privacy: .public) \(code))")
        stopping = true
        retryTask?.cancel()
        retryTask = nil
        failedToPersist = true
        self.engine = nil; self.lease = nil; monitor?.cancel(); monitor = nil
        status = .failed(message(error))
        // Keep the previous durable engine cursor. The failed batch will replay on retry.
        cancelOutsideDelegate { await engine.cancelOperations() }
    }

    /// A regular Task inherits CKSyncEngine's delegate task-local context, which
    /// traps on cancellation. Detach and let the callback return without waiting.
    @discardableResult
    func cancelOutsideDelegate(_ cancel: @escaping @Sendable () async -> Void) -> Task<Void, Never> {
        stopping = true
        return Task.detached { [self] in
            await cancel()
            await finishCancellation()
        }
    }

    private func finishCancellation() {
        try? codec.removeAllAssets()
        stopping = false
    }

    private func message(_ error: Error) -> String {
        didEncounterError?(error)
        if let cloud = error as? CKError {
            lastErrorCode = cloud.code.rawValue
            switch cloud.code {
            case .quotaExceeded: return "iCloud storage is full. Your changes are saved on this device."
            case .notAuthenticated, .accountTemporarilyUnavailable: return "Sign in to iCloud to continue syncing."
            case .networkFailure, .networkUnavailable: return "Waiting for a connection. Your changes are saved on this device."
            default: return "iCloud sync could not finish. Your changes are saved on this device. Try again."
            }
        }
        return error.localizedDescription
    }
}
