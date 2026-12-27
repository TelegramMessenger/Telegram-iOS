import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func quickReplyString(_ value: String) -> Data {
    let contents = Data(value.utf8)
    var encoded: Data
    if contents.count < 254 {
        encoded = Data([UInt8(contents.count)])
    } else {
        encoded = Data([254, UInt8(truncatingIfNeeded: contents.count), UInt8(truncatingIfNeeded: contents.count >> 8), UInt8(truncatingIfNeeded: contents.count >> 16)])
    }
    encoded.append(contents)
    encoded.append(Data(count: (4 - encoded.count % 4) % 4))
    return encoded
}

private func quickReplyUser(_ id: Int64) -> Data {
    wireWords(0xf21158c6) + wireLong(id) + wireLong(id + 1000)
}

private func quickReplyPeer(_ id: Int64) -> Data {
    wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
}

private func quickReplyRecord(_ id: UInt32, name: String, top: UInt32) -> Data {
    wireWords(0x0697102b, id) + quickReplyString(name) + wireWords(top, 1)
}

private func quickReplyMessage(_ id: UInt32, thread: UInt32, text: String, edited: UInt32? = nil) -> Data {
    let flags: UInt32 = edited == nil ? 0x40000002 : 0x40008002
    let header = wireWords(0xf901a47e, flags, 0, id, 0x59511722) + wireLong(1000)
    let edit = edited.map { wireWords($0) } ?? Data()
    return header + wireWords(7200) + quickReplyString(text) + edit + wireWords(thread)
}

private func quickReplySnapshot(_ shortcuts: [Data], _ messages: [Data]) -> Data {
    wireWords(0xc68d6695) + wireVector(shortcuts) + wireVector(messages) + wireVector([]) + wireVector([])
}

private let quickReplyTrue = wireWords(0x997275b5)
private let quickReplyFalse = wireWords(0xbc799737)
private let quickReplyUpdates = wireWords(0x74ae4240) + wireVector([]) + wireVector([]) + wireVector([]) + wireWords(7200, 0)

final class QuickReplyNetworkContracts: OfflineAccountCase {
    private func shortcuts(_ account: Account) throws -> [QuickReplyMessageShortcut]? {
        try first(_internal_quickReplyMessageShortcutsState(account: account))?.shortcuts
    }

    private func seedShortcuts(_ account: Account, _ entries: [QuickReplyMessageShortcut]) throws {
        _ = try first(account.postbox.transaction { transaction in
            transaction.setPreferencesEntry(key: PreferencesKeys.shortcutMessages(), value: PreferencesEntry(QuickReplyMessageShortcutsState(shortcuts: entries)))
        })
    }

    private func cachedSelf(_ account: Account) throws -> CachedUserData {
        try XCTUnwrap(first(account.postbox.transaction { transaction in
            transaction.getPeerCachedData(peerId: account.peerId) as? CachedUserData
        }))
    }

    private func channel(_ rawID: Int64, accessHash: Int64?) -> TelegramChannel {
        TelegramChannel(
            id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(rawID)),
            accessHash: accessHash.map { .genericPublic($0) }, title: "Fixture Channel", username: nil, photo: [],
            creationDate: 100, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [],
            restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: false,
            nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
            approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
            linkedMonoforumId: nil, linkedCommunityId: nil
        )
    }

    func testRefreshAppliesRemoteShortcutsAndMessagesThenSkipsUnchangedAndFailedReplies() throws {
        try withAccount { account, engine in
            try seedUsers([1000], in: account)
            let method = "messages.getQuickReplies"
            let initial = quickReplySnapshot(
                [quickReplyRecord(3, name: "faq", top: 80), quickReplyRecord(5, name: "intro", top: 81)],
                [quickReplyMessage(80, thread: 3, text: "Frequently asked", edited: 7300), quickReplyMessage(81, thread: 5, text: "Welcome")]
            )
            let replacement = quickReplySnapshot([quickReplyRecord(5, name: "welcome", top: 81)], [])
            engine.enqueue(method, [.value(initial), .value(wireWords(0x5f91eb5b)), .error("SHORTCUT_INVALID"), .value(replacement), .value(wireWords(0x5f91eb5b))])

            let unloaded = try first(_internal_shortcutMessageList(account: account, onlyRemote: true))
            XCTAssertTrue(unloaded.isLoading)
            XCTAssertTrue(unloaded.items.isEmpty)
            XCTAssertNil(try shortcuts(account))

            let expected = [QuickReplyMessageShortcut(id: 3, shortcut: "faq"), QuickReplyMessageShortcut(id: 5, shortcut: "intro")]
            for _ in 0 ..< 3 {
                XCTAssertTrue(try terminal(_internal_keepShortcutMessagesUpdated(account: account)))
                XCTAssertEqual(try shortcuts(account), expected)
                let list = try first(_internal_shortcutMessageList(account: account, onlyRemote: true))
                XCTAssertFalse(list.isLoading)
                XCTAssertEqual(list.items.map(\.id), [3, 5])
                XCTAssertEqual(list.items.map(\.shortcut), ["faq", "intro"])
                XCTAssertEqual(list.items.map { $0.topMessage.id.id }, [80, 81])
                XCTAssertEqual(list.items.map { $0.topMessage.text }, ["Frequently asked", "Welcome"])
                XCTAssertEqual(list.items.map(\.totalCount), [1, 1])
            }

            XCTAssertTrue(try terminal(_internal_keepShortcutMessagesUpdated(account: account)))
            XCTAssertEqual(try shortcuts(account), [QuickReplyMessageShortcut(id: 5, shortcut: "welcome")])
            let removed = MessageId(peerId: account.peerId, namespace: Namespaces.Message.QuickReplyCloud, id: 80)
            let retained = MessageId(peerId: account.peerId, namespace: Namespaces.Message.QuickReplyCloud, id: 81)
            let stored = try first(account.postbox.transaction { transaction in
                (transaction.getMessage(removed), transaction.getMessage(retained))
            })
            XCTAssertNil(stored.0)
            XCTAssertEqual(stored.1?.text, "Welcome")
            XCTAssertEqual(stored.1?.threadId, 5)
            XCTAssertTrue(try terminal(_internal_keepShortcutMessagesUpdated(account: account)))
            let request = wireWords(0xd483f2a8)
            let initialHash = wireLong(Int64(bitPattern: 0xfe601d00356abccf))
            let replacementHash = wireLong(Int64(bitPattern: 0x19a5485b50f622b8))
            let expectedPayloads: [Data] = [
                request + wireLong(0),
                request + initialHash,
                request + initialHash,
                request + initialHash,
                request + replacementHash
            ]
            XCTAssertEqual(engine.payloads(method), expectedPayloads)
        }
    }

    func testRenamePersistsLocalChangeAndSendsUnknownShortcutWithoutAddingIt() throws {
        try withAccount { account, engine in
            let method = "messages.editQuickReplyShortcut"
            let unrelated = QuickReplyMessageShortcut(id: 7, shortcut: "later")
            try seedShortcuts(account, [QuickReplyMessageShortcut(id: 3, shortcut: "old"), unrelated])
            engine.enqueue(method, [.error("SHORTCUT_INVALID"), .value(quickReplyFalse), .value(quickReplyTrue)])

            XCTAssertTrue(try terminal(_internal_editMessageShortcut(account: account, id: 3, shortcut: "new 📌")))
            XCTAssertEqual(try shortcuts(account), [QuickReplyMessageShortcut(id: 3, shortcut: "new 📌"), unrelated])
            XCTAssertTrue(try terminal(_internal_editMessageShortcut(account: account, id: 99, shortcut: "missing")))
            XCTAssertEqual(try shortcuts(account), [QuickReplyMessageShortcut(id: 3, shortcut: "new 📌"), unrelated])
            XCTAssertTrue(try terminal(_internal_editMessageShortcut(account: account, id: 7, shortcut: "followup")))
            XCTAssertEqual(try shortcuts(account), [QuickReplyMessageShortcut(id: 3, shortcut: "new 📌"), QuickReplyMessageShortcut(id: 7, shortcut: "followup")])

            let expectedPayloads: [Data] = [
                wireWords(0x5c003cef, 3) + quickReplyString("new 📌"),
                wireWords(0x5c003cef, 99) + quickReplyString("missing"),
                wireWords(0x5c003cef, 7) + quickReplyString("followup")
            ]
            XCTAssertEqual(engine.payloads(method), expectedPayloads)
        }
    }

    func testReorderAppendsUnlistedShortcutsAndReportsLocalCompletion() throws {
        try withAccount { account, engine in
            let method = "messages.reorderQuickReplies"
            let faq = QuickReplyMessageShortcut(id: 3, shortcut: "faq")
            let greet = QuickReplyMessageShortcut(id: 5, shortcut: "greet")
            let bye = QuickReplyMessageShortcut(id: 7, shortcut: "bye")
            try seedShortcuts(account, [faq, greet, bye])
            engine.enqueue(method, [.error("SHORTCUT_INVALID"), .value(quickReplyFalse)])

            let reordered = expectation(description: "Local reorder completed")
            XCTAssertTrue(try terminal(_internal_reorderMessageShortcuts(account: account, ids: [7, 99, 3], localCompletion: {
                reordered.fulfill()
            })))
            wait(for: [reordered], timeout: 5)
            XCTAssertEqual(try shortcuts(account), [bye, faq, greet])

            let keptOrder = expectation(description: "Local empty reorder completed")
            XCTAssertTrue(try terminal(_internal_reorderMessageShortcuts(account: account, ids: [], localCompletion: {
                keptOrder.fulfill()
            })))
            wait(for: [keptOrder], timeout: 5)
            XCTAssertEqual(try shortcuts(account), [bye, faq, greet])
            let request = wireWords(0x60331907)
            let expectedPayloads: [Data] = [request + wireVector([wireWords(7), wireWords(99), wireWords(3)]), request + wireVector([])]
            XCTAssertEqual(engine.payloads(method), expectedPayloads)
        }
    }

    func testDeleteRemovesSelectedPreferenceAndSendsShortcutDeletionForStoredHistory() throws {
        try withAccount { account, engine in
            try seedUsers([1000], in: account)
            engine.enqueue("messages.getQuickReplies", [.value(quickReplySnapshot(
                [quickReplyRecord(3, name: "faq", top: 80), quickReplyRecord(5, name: "intro", top: 81)],
                [quickReplyMessage(80, thread: 3, text: "FAQ")]
            ))])
            XCTAssertTrue(try terminal(_internal_keepShortcutMessagesUpdated(account: account)))
            let deleteMessages = "messages.deleteQuickReplyMessages"
            let deleteShortcut = "messages.deleteQuickReplyShortcut"
            engine.route(deleteMessages) { _ in .value(quickReplyUpdates) }
            let performed = expectation(description: "Deletes the shortcut through the operation log")
            engine.route(deleteShortcut) { _ in
                performed.fulfill()
                return .value(quickReplyTrue)
            }

            XCTAssertTrue(try terminal(_internal_deleteMessageShortcuts(account: account, ids: [3])))
            XCTAssertEqual(try shortcuts(account), [QuickReplyMessageShortcut(id: 5, shortcut: "intro")])
            wait(for: [performed], timeout: 5)
            let expectedDeletedMessages: [Data] = [wireWords(0xe105e910, 3) + wireVector([wireWords(80)])]
            let expectedDeletedShortcuts: [Data] = [wireWords(0x3cc04740, 3)]
            XCTAssertEqual(engine.payloads(deleteMessages), expectedDeletedMessages)
            XCTAssertEqual(engine.payloads(deleteShortcut), expectedDeletedShortcuts)
        }
    }

    func testSendingShortcutUsesPeerAndEmptyVectorsAndSwallowsMissingPeerAndRPCFailure() throws {
        try withAccount { account, engine in
            try seedUsers([11, 12], in: account)
            let method = "messages.sendQuickReplyMessages"
            engine.enqueue(method, [.value(quickReplyUpdates), .error("SHORTCUT_INVALID")])

            XCTAssertTrue(try terminal(_internal_sendMessageShortcut(account: account, peerId: PeerId(11), id: 7)))
            XCTAssertTrue(try terminal(_internal_sendMessageShortcut(account: account, peerId: PeerId(12), id: 19)))
            XCTAssertTrue(try terminal(_internal_sendMessageShortcut(account: account, peerId: PeerId(99), id: 8)))
            let send = wireWords(0x6c750de1)
            let vectors = wireVector([]) + wireVector([])
            let expectedPayloads: [Data] = [
                send + quickReplyPeer(11) + wireWords(7) + vectors,
                send + quickReplyPeer(12) + wireWords(19) + vectors
            ]
            XCTAssertEqual(engine.payloads(method), expectedPayloads)
        }
    }

    func testGreetingSendsResolvedRecipientsAndKeepsLocalSettingsOnRemoteRejection() throws {
        try withAccount { account, engine in
            try seedUsers([11, 1000], in: account)
            let method = "account.updateBusinessGreetingMessage"
            let recipients = TelegramBusinessRecipients(categories: [.existingChats, .contacts], additionalPeers: [PeerId(11), PeerId(99)], excludePeers: [PeerId(12)], exclude: true)
            let greeting = TelegramBusinessGreetingMessage(shortcutId: 17, recipients: recipients, inactivityDays: 28)
            engine.enqueue(method, [.error("SHORTCUT_INVALID"), .value(quickReplyFalse)])

            XCTAssertTrue(try terminal(_internal_updateBusinessGreetingMessage(account: account, greetingMessage: greeting)))
            XCTAssertEqual(try cachedSelf(account).greetingMessage, greeting)
            XCTAssertTrue(try terminal(_internal_updateBusinessGreetingMessage(account: account, greetingMessage: nil)))
            XCTAssertNil(try cachedSelf(account).greetingMessage)

            let mappedRecipients = wireWords(0x6f8b32aa, 0x35) + wireVector([quickReplyUser(11)])
            let expectedPayloads: [Data] = [
                wireWords(0x66cdafc4, 1, 0x0194cb3b, 17) + mappedRecipients + wireWords(28),
                wireWords(0x66cdafc4, 0)
            ]
            XCTAssertEqual(engine.payloads(method), expectedPayloads)
        }
    }

    func testAwaySchedulesEncodeDistinctConstructorsAndOfflineAndClearFlags() throws {
        try withAccount { account, engine in
            try seedUsers([11, 1000], in: account)
            let method = "account.updateBusinessAwayMessage"
            let targets = TelegramBusinessRecipients(categories: [.newChats, .nonContacts], additionalPeers: [PeerId(11)], excludePeers: [], exclude: false)
            let noTargets = TelegramBusinessRecipients(categories: [], additionalPeers: [], excludePeers: [], exclude: false)
            let always = TelegramBusinessAwayMessage(shortcutId: 21, recipients: noTargets, schedule: .always, sendWhenOffline: false)
            let outside = TelegramBusinessAwayMessage(shortcutId: 22, recipients: targets, schedule: .outsideWorkingHours, sendWhenOffline: true)
            let custom = TelegramBusinessAwayMessage(shortcutId: 23, recipients: targets, schedule: .custom(beginTimestamp: 10_000, endTimestamp: 20_000), sendWhenOffline: false)
            engine.enqueue(method, [.value(quickReplyTrue), .error("SHORTCUT_INVALID"), .value(quickReplyFalse), .value(quickReplyTrue)])

            for entry: TelegramBusinessAwayMessage? in [always, outside, custom, nil] {
                XCTAssertTrue(try terminal(_internal_updateBusinessAwayMessage(account: account, awayMessage: entry)))
                XCTAssertEqual(try cachedSelf(account).awayMessage, entry)
            }
            let header = wireWords(0xa26a7fa5, 1, 0x832175e0)
            let mappedRecipients = wireWords(0x6f8b32aa, 0x1a) + wireVector([quickReplyUser(11)])
            let expectedPayloads: [Data] = [
                header + wireWords(0, 21, 0xc9b9e2b9, 0x6f8b32aa, 0),
                header + wireWords(1, 22, 0xc3f2f501) + mappedRecipients,
                header + wireWords(0, 23, 0xcc4d9ecc, 10_000, 20_000) + mappedRecipients,
                wireWords(0xa26a7fa5, 0)
            ]
            XCTAssertEqual(engine.payloads(method), expectedPayloads)
        }
    }

    func testBusinessIntroSendsStickerOnlyWithFileReferenceAndCachesExplicitClear() throws {
        try withAccount { account, engine in
            try seedUsers([1000], in: account)
            let method = "account.updateBusinessIntro"
            let fileId: Int64 = 9_007_199_254_740_993
            let hash: Int64 = -4_294_967_299
            func file(reference: Data?) -> TelegramMediaFile {
                let resource = CloudDocumentMediaResource(datacenterId: 2, fileId: fileId, accessHash: hash, size: 15, fileReference: reference, fileName: "sticker.webp")
                return TelegramMediaFile(
                    fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: fileId), partialReference: nil,
                    resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                    mimeType: "image/webp", size: 15, attributes: [.FileName(fileName: "sticker.webp")], alternativeRepresentations: []
                )
            }
            let full = TelegramBusinessIntro(title: "Welcome", text: "Ask us 📌", stickerFile: file(reference: Data([1, 0xfe, 0x80])))
            let withoutReference = TelegramBusinessIntro(title: "Welcome", text: "Ask us 📌", stickerFile: file(reference: nil))
            let onlyText = TelegramBusinessIntro(title: "Hello", text: "", stickerFile: nil)
            engine.enqueue(method, [.value(quickReplyTrue), .error("FILE_REFERENCE_EXPIRED"), .value(quickReplyFalse), .value(quickReplyTrue)])

            for entry: TelegramBusinessIntro? in [full, withoutReference, onlyText, nil] {
                XCTAssertTrue(try terminal(_internal_updateBusinessIntro(account: account, intro: entry)))
                XCTAssertEqual(try cachedSelf(account).businessIntro, .known(entry))
            }
            let header = wireWords(0xa614d034, 1, 0x09c469cd)
            let text = quickReplyString("Welcome") + quickReplyString("Ask us 📌")
            let sticker = wireWords(0x1abfb575) + wireLong(fileId) + wireLong(hash) + Data([3, 1, 0xfe, 0x80])
            let expectedPayloads: [Data] = [
                header + wireWords(1) + text + sticker,
                header + wireWords(0) + text,
                header + wireWords(0) + quickReplyString("Hello") + quickReplyString(""),
                wireWords(0xa614d034, 0)
            ]
            XCTAssertEqual(engine.payloads(method), expectedPayloads)
        }
    }

    func testConnectedBotSendsPermissionsAndRecipientListsAndPreservesConnectionMetadata() throws {
        try withAccount { account, engine in
            try seedUsers([11, 12, 13, 1000], in: account)
            let method = "account.updateConnectedBot"
            let initialRecipients = TelegramBusinessRecipients(categories: [], additionalPeers: [], excludePeers: [], exclude: false)
            let bot = PeerId(11)
            let initial = TelegramAccountConnectedBot(id: bot, recipients: initialRecipients, rights: [], device: "Fixture Device", date: 123, location: "Fixture City")
            let recipients = TelegramBusinessRecipients(categories: [.existingChats, .newChats, .contacts, .nonContacts], additionalPeers: [PeerId(12), PeerId(99)], excludePeers: [PeerId(13), PeerId(98)], exclude: true)
            let update = TelegramAccountConnectedBot(id: bot, recipients: recipients, rights: .All)
            let sameBotWithMetadata = TelegramAccountConnectedBot(id: bot, recipients: recipients, rights: .All, device: initial.device, date: initial.date, location: initial.location)
            let newBot = TelegramAccountConnectedBot(id: PeerId(12), recipients: initialRecipients, rights: [.readMessages, .transferStars], device: "New Device")
            engine.enqueue(method, [.value(quickReplyUpdates), .error("BOT_INVALID"), .value(quickReplyUpdates), .value(quickReplyUpdates)])

            XCTAssertTrue(try terminal(_internal_setAccountConnectedBot(account: account, bot: initial)))
            XCTAssertEqual(try cachedSelf(account).connectedBot, initial)
            XCTAssertTrue(try terminal(_internal_setAccountConnectedBot(account: account, bot: update)))
            XCTAssertEqual(try cachedSelf(account).connectedBot, sameBotWithMetadata)
            XCTAssertTrue(try terminal(_internal_setAccountConnectedBot(account: account, bot: newBot)))
            XCTAssertEqual(try cachedSelf(account).connectedBot, newBot)
            XCTAssertTrue(try terminal(_internal_setAccountConnectedBot(account: account, bot: nil)))
            XCTAssertNil(try cachedSelf(account).connectedBot)

            let header = wireWords(0x66a08c7e, 1, 0xa0624cf7)
            let emptyRecipients = wireWords(0xc4e5921e, 0)
            let mappedRecipients = wireWords(0xc4e5921e, 0x7f) + wireVector([quickReplyUser(12)]) + wireVector([quickReplyUser(13)])
            let expectedPayloads: [Data] = [
                header + wireWords(0) + quickReplyUser(11) + emptyRecipients,
                header + wireWords(0x3fff) + quickReplyUser(11) + mappedRecipients,
                header + wireWords(0x1002) + quickReplyUser(12) + emptyRecipients,
                wireWords(0x66a08c7e, 2, 0xb98886cf) + emptyRecipients
            ]
            XCTAssertEqual(engine.payloads(method), expectedPayloads)
        }
    }

    func testPersonalChannelUsesAccessHashAndFallsBackToEmptyInputForUnresolvedChannels() throws {
        try withAccount { account, engine in
            try seedUsers([1000], in: account)
            let method = "account.updatePersonalChannel"
            let peer = channel(53, accessHash: -9_007_199_254_740_993)
            let withoutHash = channel(54, accessHash: nil)
            let missing = channel(55, accessHash: 77)
            _ = try first(account.postbox.transaction { transaction in
                updatePeersCustom(transaction: transaction, peers: [peer, withoutHash], update: { _, updated in updated })
            })
            let present = TelegramPersonalChannel(peerId: peer.id, subscriberCount: 500, topMessageId: 12)
            let unresolved = TelegramPersonalChannel(peerId: withoutHash.id, subscriberCount: nil, topMessageId: 13)
            let absent = TelegramPersonalChannel(peerId: missing.id, subscriberCount: 80, topMessageId: nil)
            engine.enqueue(method, [.value(quickReplyTrue), .value(quickReplyFalse), .error("CHANNEL_INVALID"), .value(quickReplyTrue)])

            for entry: TelegramPersonalChannel? in [present, unresolved, absent, nil] {
                XCTAssertTrue(try terminal(_internal_updatePersonalChannel(account: account, personalChannel: entry)))
                XCTAssertEqual(try cachedSelf(account).personalChannel, .known(entry))
            }
            let input = wireWords(0xd94305e0, 0xf35aec28) + wireLong(53) + wireLong(-9_007_199_254_740_993)
            let empty = wireWords(0xd94305e0, 0xee8c1e86)
            let expectedPayloads: [Data] = [input, empty, empty, empty]
            XCTAssertEqual(engine.payloads(method), expectedPayloads)
        }
    }
}
