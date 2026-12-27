import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private struct SavedMusicCacheFixture: Codable {
    let files: [TelegramMediaFile]
    let count: Int32
}

final class SavedMusicEdgesContracts: OfflineAccountCase {
    private let savedIdsMethod = "account.getSavedMusicIds"
    private let saveMethod = "account.saveMusic"
    private let lookupMethod = "users.getSavedMusicByID"
    private let pageMethod = "users.getSavedMusic"

    func testSavedIdsDistinguishAbsentEmptyNotModifiedAndFailure() throws {
        try withAccount { account, script in
            let peers = TelegramEngine(account: account).peers
            XCTAssertNil(try first(peers.savedMusicIds()))
            script.enqueue(savedIdsMethod, [
                .value(wireWords(0x4fc81d6e)),
                .value(wireWords(0x998d6636) + wireVector([wireLong(9), wireLong(7), wireLong(9)])),
                .error("USER_ID_INVALID"), .rpcError(500, "INTERNAL_SERVER_ERROR"), .value(wireWords(0x4fc81d6e)),
                .value(wireWords(0x998d6636) + wireVector([]))
            ])
            let sync = synchronizeSavedMusicIdsOnce(postbox: account.postbox, network: account.network)
            XCTAssertEqual(try first(sync), .answered(nextMillis: nil))
            XCTAssertNil(try first(peers.savedMusicIds()))
            XCTAssertEqual(try first(sync), .answered(nextMillis: nil))
            XCTAssertEqual(try first(peers.savedMusicIds()), Set([9, 7]))
            let stored = try first(account.postbox.transaction { $0.getPreferencesEntry(key: PreferencesKeys.savedMusicIds())?.get(SavedMusicIdsList.self) })
            XCTAssertEqual(stored, SavedMusicIdsList(items: [9, 7, 9]))
            XCTAssertEqual(stored, stored)
            XCTAssertNotEqual(stored, SavedMusicIdsList(items: [7, 9]))
            XCTAssertEqual(try first(sync), .refused)
            XCTAssertEqual(try first(sync), .failed)
            XCTAssertEqual(try first(sync), .answered(nextMillis: nil))
            XCTAssertEqual(try first(peers.savedMusicIds()), Set([9, 7]))
            XCTAssertTrue(try terminal(_internal_keepSavedMusicIdsUpdated(postbox: account.postbox, network: account.network, accountPeerId: account.peerId)))
            XCTAssertEqual(try first(peers.savedMusicIds()), Set<Int64>())
            XCTAssertEqual(script.payloads(savedIdsMethod), Array(repeating: wireWords(0xe09d5faf) + wireLong(0), count: 6))
        }
    }

    func testByIdReturnsFirstDocumentAndUsesInputUserAndFileReference() throws {
        try withAccount { account, script in
            let user: PeerReference = .user(id: 31, accessHash: 1031)
            let requested = file(32, marker: 6)
            let empty = wireWords(0x36f8c871) + wireLong(32)
            let refreshed = document(32, title: "Refreshed metadata", marker: 8)
            script.enqueue(lookupMethod, [
                .value(page(2, [refreshed, document(33, title: "Other")])),
                .value(page(2, [empty, refreshed])),
                .value(wireWords(0xe3878aa4, 2)),
                .error("DOCUMENT_INVALID")
            ])
            for peer in [PeerReference.group(id: 31), .channel(id: 31, accessHash: 1031)] {
                XCTAssertNil(try first(_internal_getSavedMusicById(postbox: account.postbox, network: account.network, peer: peer, file: requested)))
            }
            XCTAssertNil(try first(_internal_getSavedMusicById(postbox: account.postbox, network: account.network, peer: user, file: file(32, marker: 6, cloud: false))))
            let lookup = _internal_getSavedMusicById(postbox: account.postbox, network: account.network, peer: user, file: requested)
            let result = try XCTUnwrap(first(lookup))
            XCTAssertEqual(result.fileId.id, 32)
            XCTAssertEqual(title(result), "Refreshed metadata")
            XCTAssertEqual((result.resource as? CloudDocumentMediaResource)?.fileReference, Data([8]))
            XCTAssertEqual((result.resource as? CloudDocumentMediaResource)?.accessHash, 2032)
            for _ in 0 ..< 3 {
                XCTAssertNil(try first(lookup))
            }
            let payload = wireWords(0x7573a4e9) + inputUser(31) + wireVector([inputDocument(32, marker: 6)])
            XCTAssertEqual(script.payloads(lookupMethod), Array(repeating: payload, count: 4))
        }
    }

    func testAddingAndMovingFilesKeepsCountsAndProfilePreviewConsistent() throws {
        try withAccount { account, script in
            let a = file(41, title: "A")
            let b = file(42, title: "B")
            let updatedB = file(42, title: "New B", marker: 9)
            let known = file(43, title: "Known remote")
            let new = file(44, title: "New")
            let absentAnchor = file(45)
            try seed(account, files: [a, b], count: 8, ids: [41, 42, 43, 43], preview: a)
            let peers = TelegramEngine(account: account).peers
            let yes = ScriptedEngine.Reply.value(wireWords(0x997275b5))
            script.enqueue(saveMethod, [.value(wireWords(0xbc799737)), .error("DOCUMENT_INVALID"), yes, yes, yes])

            XCTAssertTrue(try terminal(peers.addSavedMusic(file: .standalone(media: updatedB), afterFile: .standalone(media: b))))
            XCTAssertFalse(try terminal(peers.addSavedMusic(file: .standalone(media: new), afterFile: .standalone(media: file(99, cloud: false)))))
            XCTAssertFalse(try terminal(peers.addSavedMusic(file: .standalone(media: file(99, cloud: false)))))
            XCTAssertFalse(try terminal(peers.addSavedMusic(file: .standalone(media: new))))
            XCTAssertFalse(try terminal(peers.addSavedMusic(file: .standalone(media: new))))
            try assertStored(account, files: [41, 42], count: 8, ids: [41, 42, 43], preview: 41)

            XCTAssertTrue(try terminal(peers.addSavedMusic(file: .standalone(media: known), afterFile: .standalone(media: absentAnchor))))
            try assertStored(account, files: [41, 42, 43], count: 8, ids: [41, 42, 43], preview: 41)
            XCTAssertTrue(try terminal(peers.addSavedMusic(file: .standalone(media: updatedB))))
            try assertStored(account, files: [42, 41, 43], count: 8, ids: [41, 42, 43], preview: 42)
            XCTAssertEqual(try snapshot(account).0?.files.first.flatMap(title), "New B")
            XCTAssertTrue(try terminal(peers.addSavedMusic(file: .standalone(media: new), afterFile: .standalone(media: a))))
            try assertStored(account, files: [42, 41, 44, 43], count: 9, ids: [41, 42, 43, 44], preview: 42)
            XCTAssertEqual(script.payloads(saveMethod), [
                saveRequest(44), saveRequest(44), saveRequest(43, after: 45), saveRequest(42, marker: 9), saveRequest(44, after: 41)
            ])
        }
    }

    func testRemovalPreservesStateOnErrorAndPromotesNextPreviewOnlyWhenNeeded() throws {
        try withAccount { account, script in
            let a = file(51)
            let b = file(52)
            let idOnly = file(53)
            let absent = file(54)
            try seed(account, files: [a, b], count: 5, ids: [51, 52, 53], preview: a)
            let peers = TelegramEngine(account: account).peers
            let yes = ScriptedEngine.Reply.value(wireWords(0x997275b5))
            script.enqueue(saveMethod, [.error("DOCUMENT_INVALID"), .value(wireWords(0xbc799737)), yes, yes, yes, yes])
            for _ in 0 ..< 2 {
                XCTAssertTrue(try terminal(peers.removeSavedMusic(file: .standalone(media: a))))
                try assertStored(account, files: [51, 52], count: 5, ids: [51, 52, 53], preview: 51)
            }
            XCTAssertTrue(try terminal(peers.removeSavedMusic(file: .standalone(media: absent))))
            try assertStored(account, files: [51, 52], count: 5, ids: [51, 52, 53], preview: 51)
            XCTAssertTrue(try terminal(peers.removeSavedMusic(file: .standalone(media: idOnly))))
            try assertStored(account, files: [51, 52], count: 4, ids: [51, 52], preview: 51)
            XCTAssertTrue(try terminal(peers.removeSavedMusic(file: .standalone(media: a))))
            try assertStored(account, files: [52], count: 3, ids: [52], preview: 52)
            XCTAssertTrue(try terminal(peers.removeSavedMusic(file: .standalone(media: b))))
            try assertStored(account, files: [], count: 2, ids: [], preview: nil)
            XCTAssertEqual(script.payloads(saveMethod), [51, 51, 54, 53, 51, 52].map { saveRequest($0, remove: true) })
        }
    }

    func testExpiredReferenceReloadsDocumentAndRetriesWithNewAccessData() throws {
        try withAccount { account, script in
            let old = file(61, marker: 3)
            let peer: PeerReference = .user(id: 62, accessHash: 1062)
            let reference: FileMediaReference = .savedMusic(peer: peer, media: old)
            try seed(account, files: [], count: 0, ids: [], preview: nil)
            script.enqueue(saveMethod, [
                .error("FILE_REFERENCE_EXPIRED"), .value(wireWords(0x997275b5)), .error("FILE_REFERENCE_EXPIRED")
            ])
            script.enqueue(lookupMethod, [
                .value(page(1, [document(61, title: "Refreshed", marker: 11, hash: 9090)])),
                .value(page(1, [document(999, title: "Different document")]))
            ])
            let peers = TelegramEngine(account: account).peers
            XCTAssertTrue(try terminal(peers.addSavedMusic(file: reference)))
            try assertStored(account, files: [61], count: 1, ids: [61], preview: 61)
            XCTAssertFalse(try terminal(peers.addSavedMusic(file: reference)))
            try assertStored(account, files: [61], count: 1, ids: [61], preview: 61)
            let refreshed = wireWords(0xb26732a9, 0) + inputDocument(61, marker: 11, hash: 9090)
            XCTAssertEqual(script.payloads(saveMethod), [saveRequest(61, marker: 3), refreshed, saveRequest(61, marker: 3)])
            let lookup = wireWords(0x7573a4e9) + inputUser(62) + wireVector([inputDocument(61, marker: 3)])
            XCTAssertEqual(script.payloads(lookupMethod), [lookup, lookup])
        }
    }

    func testProfilePagingPreservesCachedRowsAndTracksRawOffsetsAcrossFailuresAndDuplicates() throws {
        try withAccount { account, script in
            try seedUsers([1000], in: account)
            try seed(account, files: [file(70, title: "Cached")], count: 9, ids: [], preview: nil)
            let invalid = wireWords(0x36f8c871) + wireLong(99)
            script.enqueue(pageMethod, [
                .value(wireWords(0xe3878aa4, 9)),
                .value(page(8, [document(71, title: "First"), invalid, document(72, title: "Old"), document(72, title: "Updated")])),
                .error("DOCUMENT_INVALID"),
                .value(page(8, [document(72, title: "Refreshed"), document(73, title: "Next")])),
                .value(page(8, [])),
                .value(page(1, [document(74, title: "Replacement"), document(75, title: "More than declared count")]))
            ])
            let context = ProfileSavedMusicContext(account: account, peerId: account.peerId)
            let warm = try state(context, ready: true, ids: [70])
            XCTAssertEqual(warm.count, 9)
            XCTAssertEqual(warm.files.first.flatMap(title), "Cached")
            Queue.mainQueue().sync { context.loadMore() }
            let initial = try state(context, ready: true, ids: [71, 72])
            XCTAssertEqual(initial.count, 8)
            XCTAssertEqual(initial.files.last.flatMap(title), "Updated")
            try assertStored(account, files: [71, 72], count: 8, ids: [], preview: nil)

            let failed = try requestState(context) { context.loadMore() }
            XCTAssertEqual(failed, initial)
            Queue.mainQueue().sync { context.loadMore() }
            let paged = try state(context, ready: true, ids: [71, 72, 73])
            XCTAssertEqual(paged.files.compactMap(title), ["First", "Refreshed", "Next"])
            XCTAssertEqual(paged.count, 8)
            try assertStored(account, files: [71, 72], count: 8, ids: [], preview: nil)

            Queue.mainQueue().sync { context.loadMore() }
            let exhausted = try state(context, ready: false, ids: [71, 72, 73])
            XCTAssertEqual(exhausted.count, 8)
            Queue.mainQueue().sync { context.loadMore() }
            XCTAssertEqual(script.payloads(pageMethod).count, 5)
            Queue.mainQueue().sync { context.reload() }
            let replacement = try state(context, ready: false, ids: [74, 75])
            XCTAssertEqual(replacement.count, 2)
            try assertStored(account, files: [74, 75], count: 1, ids: [], preview: nil)
            XCTAssertEqual(script.payloads(pageMethod), [0, 0, 4, 4, 6, 0].map { pageRequest(1000, offset: $0) })
        }
    }

    func testLocalOnlyMutationInvalidatesOutstandingPageAndUsesOffsetZeroForRetry() throws {
        try withAccount { account, script in
            try seedUsers([1000], in: account)
            let old = file(81, title: "Cached")
            let new = file(82, title: "Local")
            try seed(account, files: [old], count: 7, ids: [81], preview: old)
            let context = ProfileSavedMusicContext(account: account, peerId: account.peerId)
            let cached = try first(context.state |> filter { $0.dataState == .loading && $0.files.map(\.fileId.id) == [81] })
            XCTAssertEqual(cached.count, 7)
            let pageIssued = expectation(for: NSPredicate { _, _ in script.payloads(self.pageMethod).count == 1 }, evaluatedWith: nil)
            wait(for: [pageIssued], timeout: 5)
            var mutation: Signal<Never, AddSavedMusicError>?
            Queue.mainQueue().sync {
                mutation = context.addMusic(file: .standalone(media: new), afterFile: .standalone(media: old), apply: false)
            }
            XCTAssertTrue(try terminal(XCTUnwrap(mutation)))
            let optimistic = try state(context, ready: true, ids: [81, 82])
            XCTAssertEqual(optimistic.count, 8)
            try assertStored(account, files: [81], count: 7, ids: [81], preview: 81)
            XCTAssertTrue(script.payloads(saveMethod).isEmpty)

            script.enqueue(pageMethod, [.value(page(1, [document(83, title: "Server state")]))])
            Queue.mainQueue().sync { context.loadMore() }
            let final = try state(context, ready: false, ids: [83])
            XCTAssertEqual(final.count, 1)
            try assertStored(account, files: [83], count: 1, ids: [81], preview: 81)
            XCTAssertEqual(script.payloads(pageMethod), [pageRequest(1000, offset: 0), pageRequest(1000, offset: 0)])
        }
    }

    func testConcurrentOptimisticEditsReconcileWithOneReloadAfterBothFinish() throws {
        try withAccount { account, script in
            try seedUsers([1000], in: account)
            let a = file(91)
            let new = file(93)
            try seed(account, files: [a, file(92)], count: 2, ids: [91, 92], preview: a)
            script.enqueue(pageMethod, [
                .value(page(2, [document(91, title: "A"), document(92, title: "B")])),
                .value(page(1, [document(92, title: "B retained")]))
            ])
            script.enqueue(saveMethod, [.error("DOCUMENT_INVALID"), .value(wireWords(0x997275b5))])
            let context = ProfileSavedMusicContext(account: account, peerId: account.peerId)
            _ = try state(context, ready: false, ids: [91, 92])
            let updates = Atomic<[[Int64]]>(value: [])
            let observation = context.state.start(next: { value in
                _ = updates.modify { $0 + [value.files.map(\.fileId.id)] }
            })
            defer { observation.dispose() }
            let addFailed = expectation(description: "Add rejected")
            let removeFinished = expectation(description: "Removal completed")
            let mutations = DisposableSet()
            defer { mutations.dispose() }
            Queue.mainQueue().sync {
                mutations.add(context.addMusic(file: .standalone(media: new)).start(error: { _ in addFailed.fulfill() }))
                mutations.add(context.removeMusic(file: .standalone(media: a)).start(completed: { removeFinished.fulfill() }))
            }
            wait(for: [addFailed, removeFinished], timeout: 5)
            let final = try state(context, ready: false, ids: [92])
            XCTAssertEqual(final.count, 1)
            XCTAssertEqual(final.files.first.flatMap(title), "B retained")
            XCTAssertTrue(updates.with { $0.contains([93, 91, 92]) })
            XCTAssertTrue(updates.with { $0.contains([93, 92]) })
            try assertStored(account, files: [92], count: 1, ids: [92], preview: 92)
            XCTAssertEqual(script.payloads(saveMethod), [saveRequest(93), saveRequest(91, remove: true)])
            XCTAssertEqual(script.payloads(pageMethod), [pageRequest(1000, offset: 0), pageRequest(1000, offset: 0)])
        }
    }

    func testForeignContextDoesNotRewriteItsRowsWhenEditingAccountMusic() throws {
        try withAccount { account, script in
            try seedUsers([101], in: account)
            let own = file(102)
            let fromProfile = file(103)
            try seed(account, files: [own], count: 1, ids: [102], preview: own)
            script.enqueue(pageMethod, [.value(page(1, [document(103, title: "Foreign track")]))])
            let context = ProfileSavedMusicContext(account: account, peerId: PeerId(101))
            _ = try state(context, ready: false, ids: [103])
            let reference = FileMediaReference.standalone(media: fromProfile)
            var localOnly: Signal<Never, AddSavedMusicError>?
            Queue.mainQueue().sync { localOnly = context.addMusic(file: reference, apply: false) }
            XCTAssertTrue(try terminal(XCTUnwrap(localOnly)))
            XCTAssertTrue(script.payloads(saveMethod).isEmpty)

            let yes = ScriptedEngine.Reply.value(wireWords(0x997275b5))
            script.enqueue(saveMethod, [yes, yes])
            XCTAssertTrue(try terminal(context.addMusic(file: reference)))
            try assertStored(account, files: [103, 102], count: 2, ids: [102, 103], preview: 103)
            XCTAssertTrue(try terminal(context.removeMusic(file: reference)))
            try assertStored(account, files: [102], count: 1, ids: [102], preview: 102)
            let unchanged = try first(context.state)
            XCTAssertEqual(unchanged.files.map(\.fileId.id), [103])
            XCTAssertEqual(unchanged.files.first.flatMap(title), "Foreign track")
            XCTAssertEqual(script.payloads(pageMethod), [pageRequest(101, offset: 0)])
            XCTAssertEqual(script.payloads(saveMethod), [saveRequest(103), saveRequest(103, remove: true)])
        }
    }

    private func requestState(_ context: ProfileSavedMusicContext, trigger: @escaping () -> Void) throws -> ProfileSavedMusicContext.State {
        let signal = Signal<ProfileSavedMusicContext.State, NoError> { subscriber in
            var sawLoading = false
            let subscription = context.state.start(next: { value in
                if value.dataState == .loading {
                    sawLoading = true
                } else if sawLoading {
                    subscriber.putNext(value)
                }
            })
            trigger()
            return subscription
        } |> runOn(Queue.mainQueue())
        return try first(signal)
    }

    private func state(_ context: ProfileSavedMusicContext, ready: Bool, ids: [Int64]) throws -> ProfileSavedMusicContext.State {
        try first(context.state |> filter { $0.dataState == .ready(canLoadMore: ready) && $0.files.map(\.fileId.id) == ids })
    }

    private func pageRequest(_ id: Int64, offset: UInt32) -> Data {
        wireWords(0x788d7fe3) + inputUser(id) + wireWords(offset, 32) + wireLong(0)
    }

    private func file(_ id: Int64, title: String = "Synthetic audio", marker: UInt8 = 1, cloud: Bool = true) -> TelegramMediaFile {
        let resource: TelegramMediaResource
        if cloud {
            resource = CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id + 2000, size: 128,
                fileReference: Data([marker]), fileName: nil)
        } else {
            resource = EmptyMediaResource()
        }
        return TelegramMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource,
            previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/ogg", size: 128,
            attributes: [.Audio(isVoice: false, duration: 11, title: title, performer: "Fixture", waveform: nil)], alternativeRepresentations: []
        )
    }

    private func title(_ file: TelegramMediaFile) -> String? {
        for attribute in file.attributes {
            if case let .Audio(_, _, title, _, _) = attribute { return title }
        }
        return nil
    }

    private func cacheId(_ id: PeerId) -> ItemCacheEntryId {
        let key = ValueBoxKey(length: 8)
        key.setInt64(0, value: id.toInt64())
        return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedProfileSavedMusic, key: key)
    }

    private func seed(_ account: Account, files: [TelegramMediaFile], count: Int32, ids: [Int64], preview: TelegramMediaFile?) throws {
        let entry = try XCTUnwrap(CodableEntry(SavedMusicCacheFixture(files: files, count: count)))
        let key = cacheId(account.peerId)
        _ = try first(account.postbox.transaction { transaction in
            transaction.putItemCacheEntry(id: key, entry: entry)
            transaction.setPreferencesEntry(key: PreferencesKeys.savedMusicIds(), value: PreferencesEntry(SavedMusicIdsList(items: ids)))
            transaction.updatePeerCachedData(peerIds: [account.peerId]) { _, _ in CachedUserData().withUpdatedSavedMusic(preview) }
        })
    }

    private func snapshot(_ account: Account) throws -> (SavedMusicCacheFixture?, Set<Int64>?, Int64?) {
        let key = cacheId(account.peerId)
        return try first(account.postbox.transaction { transaction in
            let cache = transaction.retrieveItemCacheEntry(id: key)?.get(SavedMusicCacheFixture.self)
            let ids = transaction.getPreferencesEntry(key: PreferencesKeys.savedMusicIds())?.get(SavedMusicIdsList.self)?.items
            let preview = (transaction.getPeerCachedData(peerId: account.peerId) as? CachedUserData)?.savedMusic?.fileId.id
            return (cache, ids.map { Set($0) }, preview)
        })
    }

    private func assertStored(_ account: Account, files: [Int64], count: Int32, ids: Set<Int64>, preview: Int64?,
                              file: StaticString = #filePath, line: UInt = #line) throws {
        let saved = try snapshot(account)
        XCTAssertEqual(saved.0?.files.map(\.fileId.id), files, file: file, line: line)
        XCTAssertEqual(saved.0?.count, count, file: file, line: line)
        XCTAssertEqual(saved.1, ids, file: file, line: line)
        XCTAssertEqual(saved.2, preview, file: file, line: line)
    }

    private func inputUser(_ id: Int64) -> Data {
        wireWords(0xf21158c6) + wireLong(id) + wireLong(id + 1000)
    }

    private func inputDocument(_ id: Int64, marker: UInt8 = 1, hash: Int64? = nil) -> Data {
        wireWords(0x1abfb575) + wireLong(id) + wireLong(hash ?? id + 2000) + bytes(Data([marker]))
    }

    private func saveRequest(_ id: Int64, marker: UInt8 = 1, after: Int64? = nil, remove: Bool = false) -> Data {
        let flags: UInt32 = (remove ? 1 : 0) + (after == nil ? 0 : 2)
        return wireWords(0xb26732a9, flags) + inputDocument(id, marker: marker) + (after.map { inputDocument($0) } ?? Data())
    }

    private func document(_ id: Int64, title: String, marker: UInt8 = 1, hash: Int64? = nil) -> Data {
        let header = wireWords(0x8fd4c4d8, 0) + wireLong(id) + wireLong(hash ?? id + 2000)
        let details = bytes(Data([marker])) + wireWords(7200) + bytes(Data("audio/ogg".utf8)) + wireLong(128) + wireWords(2)
        let audio = wireWords(0x9852f9c6, 3, 11) + bytes(Data(title.utf8)) + bytes(Data("Fixture".utf8))
        return header + details + wireVector([audio])
    }

    private func page(_ count: UInt32, _ documents: [Data]) -> Data {
        wireWords(0x34a2f297, count) + wireVector(documents)
    }

    private func bytes(_ value: Data) -> Data {
        Data([UInt8(value.count)]) + value + Data(count: (4 - (value.count + 1) % 4) % 4)
    }
}
