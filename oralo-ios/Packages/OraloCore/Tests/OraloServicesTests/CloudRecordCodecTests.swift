import CloudKit
import Foundation
import OraloCore
import Testing
@testable import OraloServices

struct CloudRecordCodecTests {
    @Test func inlineRecordRoundTripKeepsManuscriptIdentity() async throws {
        let url = URL.temporaryDirectory.appendingPathComponent("oralo-codec-\(UUID())")
        defer { try? FileManager.default.removeItem(at: url) }
        let repository = ScriptLibraryRepository(directory: url)
        var manuscript = ScriptDocument(title: "日本語 한국어", text: "A script.\n次の文。\n東京。서울.", localeID: "ja-JP")
        for (word, reading, kind) in [("東京", "とうきょう", Pronunciation.Kind.japanese), ("서울", "seoul", .korean)] {
            let span = TextSpan((manuscript.text as NSString).range(of: word))
            try manuscript.setPronunciation(Pronunciation(span: span, term: word, reading: reading, kind: kind))
        }
        let document = try await repository.save(manuscript)
        let lease = try await repository.enableSync(accountID: "fixture-account")
        let change = try #require(try await repository.pendingSyncChanges(lease: lease).first)
        let codec = CloudRecordCodec(assetDirectory: url.appendingPathComponent("assets"))
        let encoded = try codec.encode(change)
        let decoded = try CloudRecordCodec.decode(encoded)
        #expect(decoded.record.document == document)
        #expect(decoded.record.changeID == change.entry.changeID)
        #expect(encoded["asset"] == nil)
        try await repository.acknowledgeSyncChanges([CloudRecordCodec.acknowledgement(encoded)], lease: lease)
        var edited = document
        edited.title = "Updated"
        _ = try await repository.save(edited)
        let next = try #require(try await repository.pendingSyncChanges(lease: lease).first)
        let restoredRecord = try codec.encode(next)
        #expect(restoredRecord.recordID == encoded.recordID)
        #expect(try CloudRecordCodec.decode(restoredRecord).record.parentChangeID == change.entry.changeID)
    }

    @Test func largeManuscriptUsesAssetAndTombstoneContainsNoText() async throws {
        let url = URL.temporaryDirectory.appendingPathComponent("oralo-asset-\(UUID())")
        defer { try? FileManager.default.removeItem(at: url) }
        let repository = ScriptLibraryRepository(directory: url)
        let document = try await repository.save(ScriptDocument(text: String(repeating: "私人稿件秘密。", count: 100)))
        let lease = try await repository.enableSync(accountID: "fixture-account")
        let change = try #require(try await repository.pendingSyncChanges(lease: lease).first)
        let codec = CloudRecordCodec(assetDirectory: url.appendingPathComponent("assets"), inlineLimit: 1_000)
        let record = try codec.encode(change)
        #expect(record["asset"] is CKAsset)
        #expect(record["payload"] == nil)
        #expect(try CloudRecordCodec.decode(record).record.document == document)
        try await repository.acknowledgeSyncChanges([CloudRecordCodec.acknowledgement(record)], lease: lease)
        codec.removeAsset(change.entry.changeID)
        #expect(!FileManager.default.fileExists(atPath: codec.assetURL(change.entry.changeID).path))
        try await repository.delete(id: document.id, revision: document.revision)
        let deletion = try #require(try await repository.pendingSyncChanges(lease: lease).first)
        let tombstone = try codec.encode(deletion)
        #expect(try CloudRecordCodec.decode(tombstone).record.isDeleted)
        #expect(tombstone["asset"] == nil)
        let payload = try #require(tombstone["payload"] as? Data)
        #expect(!String(decoding: payload, as: UTF8.self).contains("私人稿件秘密"))
    }

    @Test func mismatchedRecordIdentityAndNewFormatAreRejected() async throws {
        let url = URL.temporaryDirectory.appendingPathComponent("oralo-codec-invalid-\(UUID())")
        defer { try? FileManager.default.removeItem(at: url) }
        let repository = ScriptLibraryRepository(directory: url)
        _ = try await repository.save(ScriptDocument(text: "Test content."))
        let lease = try await repository.enableSync(accountID: "fixture-account")
        let change = try #require(try await repository.pendingSyncChanges(lease: lease).first)
        let codec = CloudRecordCodec(assetDirectory: url)
        let record = try codec.encode(change)
        record["changeID"] = UUID().uuidString
        #expect(throws: ScriptLibraryError.corruptLibrary) { try CloudRecordCodec.decode(record) }
        record["schemaVersion"] = 99
        #expect(throws: ScriptLibraryError.newerVersion) { try CloudRecordCodec.decode(record) }
    }

    @MainActor @Test func unconfiguredBuildDoesNotStartCloudKit() async throws {
        let url = URL.temporaryDirectory.appendingPathComponent("oralo-cloud-disabled-\(UUID())")
        defer { try? FileManager.default.removeItem(at: url) }
        let repository = ScriptLibraryRepository(directory: url)
        let sync = ScriptCloudSync(repository: repository, containerIdentifier: nil, assetDirectory: url)
        await sync.enable()
        #expect(sync.status == .unavailable)
        #expect(!sync.isEnabled)
        #expect(try await repository.syncMetadata().accountID == nil)
    }
}
