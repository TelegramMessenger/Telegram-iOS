import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

final class SavedTagContracts: OfflineAccountCase {
    func testSavedTagStorageMatchesPortableFixtures() throws {
        try replay("saved-tags", evaluate: observeSavedTagStorageMatchesPortableFixtures)
    }

    func observeSavedTagStorageMatchesPortableFixtures(_ input: [String: Any]) throws -> Any {
        func decoded(_ object: Any) throws -> SavedMessageTags {
            let data = try JSONSerialization.data(withJSONObject: object)
            return try JSONDecoder().decode(SavedMessageTags.self, from: data)
        }
        let record = try XCTUnwrap(input["record"])
        do {
            let tags = try decoded(record)
            if let other = input["other"] {
                return try tags == decoded(other)
            }
            if input["order"] != nil {
                return tags.tags.map { lhs in tags.tags.map { lhs.reaction < $0.reaction } }
            }
            return try JSONSerialization.jsonObject(with: JSONEncoder().encode(tags))
        } catch is DecodingError {
            return ["invalid": true]
        }
    }

    func testTitleChangesPreserveDuplicateCountsAndInvalidateHashEvenOnFailure() throws {
        try withAccount { account, engine in
            let method = "messages.updateSavedReactionTag"
            let fileId: Int64 = 9007199254740993
            let duplicate = SavedMessageTags.Tag(reaction: .custom(fileId), title: "keep", count: 4)
            let firstTag = SavedMessageTags.Tag(reaction: .custom(fileId), title: "old", count: 12)
            let initial = SavedMessageTags(hash: Int64.max, tags: [firstTag, duplicate])
            let loaded = try first(account.postbox.transaction { transaction -> SavedMessageTags? in
                _internal_setSavedMessageTags(transaction: transaction, savedMessageTags: initial)
                return transaction.retrieveItemCacheEntry(id: _internal_savedMessageTagsCacheKey())?.get(SavedMessageTags.self)
            })
            XCTAssertEqual(loaded, initial)
            engine.enqueue(method, [.error("TAG_INVALID"), .value(wireWords(0xbc799737)), .value(wireWords(0x997275b5))])
            XCTAssertTrue(try terminal(_internal_setSavedMessageTagTitle(account: account, reaction: .custom(fileId), title: nil)))
            let cleared = SavedMessageTags.Tag(reaction: .custom(fileId), title: nil, count: 12)
            XCTAssertEqual(try first(_internal_savedMessageTags(postbox: account.postbox)), SavedMessageTags(hash: 0, tags: [cleared, duplicate]))
            XCTAssertTrue(try terminal(_internal_setSavedMessageTagTitle(account: account, reaction: .builtin("A"), title: "")))
            let added = SavedMessageTags.Tag(reaction: .builtin("A"), title: "", count: 0)
            XCTAssertEqual(try first(_internal_savedMessageTags(postbox: account.postbox)), SavedMessageTags(hash: 0, tags: [cleared, duplicate, added]))
            XCTAssertTrue(try terminal(_internal_setSavedMessageTagTitle(account: account, reaction: .stars, title: "ok")))
            let stars = SavedMessageTags.Tag(reaction: .stars, title: "ok", count: 0)
            XCTAssertEqual(try first(_internal_savedMessageTags(postbox: account.postbox)), SavedMessageTags(hash: 0, tags: [cleared, duplicate, added, stars]))
            let requests: [Data] = [
                wireWords(0x60297dec, 0, 0x8935fc73) + wireLong(fileId),
                wireWords(0x60297dec, 1, 0x1b2286b8) + Data([1, 65, 0, 0, 0, 0, 0, 0]),
                wireWords(0x60297dec, 1, 0x523da4eb) + Data([2, 111, 107, 0])
            ]
            XCTAssertEqual(engine.payloads(method), requests)
        }
    }

    func testRefreshUsesStoredHashDropsEmptyReactionAndResolvesMissingFileBeforePublishing() throws {
        try withAccount { account, engine in
            let stickers = TelegramEngine(account: account).stickers
            XCTAssertNil(try first(stickers.savedMessageTagData()))
            _ = try first(account.postbox.transaction { transaction in
                _internal_setSavedMessageTags(transaction: transaction, savedMessageTags: SavedMessageTags(hash: 71, tags: []))
            })
            let request = "messages.getSavedReactionTags"
            let lookup = "messages.getCustomEmojiDocuments"
            let records: [Data] = [
                wireWords(0xcb6ff828, 0, 0x79f5d419, 20),
                wireWords(0xcb6ff828, 1, 0x1b2286b8) + Data([1, 65, 0, 0, 2, 111, 107, 0]) + wireWords(3),
                wireWords(0xcb6ff828, 0, 0x8935fc73) + wireLong(987) + wireWords(12),
                wireWords(0xcb6ff828, 0, 0x523da4eb, 7)
            ]
            engine.enqueue(request, [.value(wireWords(0x3259950a) + wireVector(records) + wireLong(72))])
            engine.enqueue(lookup, [.value(wireVector([]))])
            let refresh = managedSynchronizeSavedMessageTags(postbox: account.postbox, network: account.network, accountPeerId: account.peerId).start()
            defer { refresh.dispose() }
            let observed = try first(stickers.savedMessageTagData() |> filter { $0?.hash == 72 })
            XCTAssertEqual(observed, SavedMessageTags(hash: 72, tags: [
                .init(reaction: .builtin("A"), title: "ok", count: 3),
                .init(reaction: .custom(987), title: nil, count: 12),
                .init(reaction: .stars, title: nil, count: 7)
            ]))
            XCTAssertEqual(engine.payloads(request), [wireWords(0x3637e05b, 0) + wireLong(71)])
            XCTAssertEqual(engine.payloads(lookup), [wireWords(0xd9ab0f54) + wireVector([wireLong(987)])])
        }
    }
}
