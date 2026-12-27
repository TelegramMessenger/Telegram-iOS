import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func readId(_ id: Int32, peer: PeerId = PeerId(41), namespace: Int32 = Namespaces.Message.Cloud) -> MessageId {
    MessageId(peerId: peer, namespace: namespace, id: id)
}

private func suggestionText(_ value: String) -> Data {
    let bytes = Data(value.utf8)
    precondition(bytes.count < 254)
    return Data([UInt8(bytes.count)]) + bytes + Data(count: 3 - bytes.count % 4)
}

final class InteractiveReadContracts: OfflineAccountCase {
    private func row(_ id: MessageId, thread: Int64? = nil, attributes: [MessageAttribute] = [], media: [Media] = [], flags: StoreMessageFlags = [.Incoming]) -> StoreMessage {
        StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: thread, timestamp: 100 + id.id,
            flags: flags, tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: id.peerId, text: "body", attributes: attributes, media: media)
    }

    private func insert(_ rows: [StoreMessage], in account: Account) throws {
        _ = try first(account.postbox.transaction { _ in true })
        _ = try first(account.postbox.transaction { tx in _ = tx.addMessages(rows, location: .UpperHistoryBlock) })
    }

    private func stored(_ id: MessageId, in account: Account) throws -> Message {
        try XCTUnwrap(try first(account.postbox.transaction { $0.getMessage(id) }))
    }

    private func reaction() -> ReactionsMessageAttribute {
        let reaction = MessageReaction(value: .builtin("👍"), count: 1, chosenOrder: nil)
        let recent = ReactionsMessageAttribute.RecentPeer(value: reaction.value, isLarge: true, isUnseen: true, isMy: false, peerId: PeerId(42), timestamp: 20)
        return ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [reaction], recentPeers: [recent], topPeers: [])
    }

    private func poll(_ id: Int64) -> TelegramMediaPoll {
        let results = TelegramMediaPollResults(voters: [], totalVoters: 3, recentVoters: [], solution: nil, hasUnseenVotes: true, canViewStats: false)
        return TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: id), publicity: .public, kind: .poll(multipleAnswers: false), text: "Vote", textEntities: [], options: [], correctAnswers: nil, results: results, isClosed: true, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
    }

    @MainActor
    func testThreadHookDistinguishesPendingConsumedAndUnopenedMentions() throws {
        try withAccount { account, _ in
            try seedUsers([41, 42], in: account)
            let hook = TelegramEngine(account: account).messages.installInteractiveReadMessagesAction(peerId: PeerId(41), threadId: 20)
            let fresh = ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false)
            let ids = (1...6).map { readId(Int32($0)) } + [readId(7, namespace: Namespaces.Message.EphemeralAnchored), readId(8, peer: PeerId(42)), readId(9)]
            try insert([
                row(ids[0], thread: 20, attributes: [fresh]),
                row(ids[1], thread: 20, attributes: [fresh, ConsumableContentMessageAttribute(consumed: false)]),
                row(ids[2], thread: 20, attributes: [ConsumableContentMessageAttribute(consumed: true), fresh]),
                row(ids[3], thread: 20, attributes: [ConsumablePersonalMentionMessageAttribute(consumed: true, pending: false)]),
                row(ids[4], thread: 20, attributes: [ConsumablePersonalMentionMessageAttribute(consumed: false, pending: true)]),
                row(ids[5], thread: 21, attributes: [fresh]),
                row(ids[6], thread: 20, attributes: [fresh]),
                row(ids[7], thread: 20, attributes: [fresh])
            ], in: account)
            hook.dispose()
            try insert([row(ids[8], thread: 20, attributes: [fresh])], in: account)
            let mentions = try ids.map { id in
                try XCTUnwrap(stored(id, in: account).attributes.compactMap { $0 as? ConsumablePersonalMentionMessageAttribute }.first)
            }
            XCTAssertEqual(mentions.map { $0.pending }, [true, false, true, false, true, false, false, false, false])
            XCTAssertEqual(mentions.map { $0.consumed }, [false, false, false, true, false, false, false, false, false])
            let pending = try first(account.postbox.transaction { tx in
                ids.map { tx.getPendingMessageAction(type: .consumeUnseenPersonalMessage, id: $0) is ConsumePersonalMessageAction }
            })
            XCTAssertEqual(pending, [true, false, true, false, false, false, false, false, false])
        }
    }

    @MainActor
    func testChatHookReadsVotesAndReactionsOnOutgoingMessagesAndCombinesActions() throws {
        try withAccount { account, _ in
            try seedUsers([41, 42], in: account)
            let hook = TelegramEngine(account: account).messages.installInteractiveReadMessagesAction(peerId: PeerId(41), threadId: nil)
            defer { hook.dispose() }
            let mention = ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false)
            try insert([
                row(readId(10), attributes: [reaction(), mention], media: [poll(50)], flags: []),
                row(readId(11), media: [poll(51)], flags: []),
                row(readId(12), attributes: [reaction().withAllSeen()], flags: [])
            ], in: account)
            let message = try stored(readId(10), in: account)
            let seen = try XCTUnwrap(message.attributes.first as? ReactionsMessageAttribute)
            XCTAssertFalse(seen.hasUnseen)
            XCTAssertEqual(seen.reactions, reaction().reactions)
            XCTAssertEqual(seen.recentPeers.first?.peerId, PeerId(42))
            XCTAssertEqual((message.attributes.last as? ConsumablePersonalMentionMessageAttribute)?.pending, true)
            for n: Int32 in [10, 11] {
                let result = try XCTUnwrap(stored(readId(n), in: account).media.first as? TelegramMediaPoll)
                XCTAssertFalse(result.results.hasUnseenVotes == true)
                XCTAssertEqual(result.results.totalVoters, 3)
            }
            let pending = try first(account.postbox.transaction { tx in
                [10, 11, 12].map { tx.getPendingMessageAction(type: .readReactionOrPollVote, id: readId($0)) is ReadReactionAction }
                    + [tx.getPendingMessageAction(type: .consumeUnseenPersonalMessage, id: readId(10)) is ConsumePersonalMessageAction]
            })
            XCTAssertEqual(pending, [true, true, false, true])
        }
    }

    @MainActor
    func testVisibleReactionHookUsesInclusiveBoundsAndOriginalPeersOnInsertAndUpdate() throws {
        try withAccount { account, _ in
            try seedUsers([41, 42], in: account)
            let range = Atomic<VisibleMessageRange?>(value: nil)
            let read = Atomic<[MessageId: [ReactionsMessageAttribute.RecentPeer]]>(value: [:])
            let hook = TelegramEngine(account: account).messages.installInteractiveReadReactionsAction(peerId: PeerId(41), getVisibleRange: {
                range.with { $0 }
            }, didReadReactionsInMessages: { items in
                if !items.isEmpty { _ = read.swap(items) }
            })
            defer { hook.dispose() }
            try insert([row(readId(1), attributes: [reaction()])], in: account)
            XCTAssertTrue(read.with { $0.isEmpty })
            let lower = MessageIndex(id: readId(3), timestamp: 103)
            let upper = MessageIndex(id: readId(5), timestamp: 105)
            _ = range.swap(VisibleMessageRange(lowerBound: lower, upperBound: upper))
            let transient = readId(4, namespace: Namespaces.Message.EphemeralLocal)
            try insert([
                row(readId(2), attributes: [reaction()]), row(readId(3), attributes: [reaction()]),
                row(readId(4), media: [poll(71)]), row(readId(5), attributes: [reaction()]),
                row(readId(6), attributes: [reaction()]), row(transient, attributes: [reaction()])
            ], in: account)
            XCTAssertEqual(read.with { $0 }, [readId(3): reaction().recentPeers, readId(5): reaction().recentPeers])
            let ids = (1...6).map { readId(Int32($0)) } + [transient]
            let pending = try first(account.postbox.transaction { tx in
                ids.map { tx.getPendingMessageAction(type: .readReactionOrPollVote, id: $0) is ReadReactionAction }
            })
            XCTAssertEqual(pending, [false, false, true, true, true, false, false])
            let changed = try XCTUnwrap(stored(readId(4), in: account).media.first as? TelegramMediaPoll)
            XCTAssertFalse(changed.results.hasUnseenVotes == true)
            _ = range.swap(VisibleMessageRange(lowerBound: upper, upperBound: nil))
            let updated = row(readId(6), attributes: [reaction(), ConsumableContentMessageAttribute(consumed: true)])
            _ = try first(account.postbox.transaction { tx in tx.updateMessage(readId(6), update: { _ in .update(updated) }) })
            XCTAssertEqual(read.with { $0 }, [readId(6): reaction().recentPeers])
            for n: Int32 in [1, 2, 3, 5, 6] {
                let value = try XCTUnwrap(stored(readId(n), in: account).attributes.first as? ReactionsMessageAttribute)
                XCTAssertEqual(value.hasUnseen, n < 3)
            }
        }
    }

    @MainActor
    func testChatReadHookAdvancesToNewestIncomingAndOlderReadsCannotRewind() throws {
        try withAccount { account, _ in
            try seedUsers([41], in: account)
            let messages = TelegramEngine(account: account).messages
            let peer = PeerId(41)
            let cloud = Namespaces.Message.Cloud
            try insert([row(readId(10))], in: account)
            _ = try first(account.postbox.transaction { tx in
                tx.resetIncomingReadStates([peer: [cloud: .idBased(maxIncomingReadId: 10, maxOutgoingReadId: 5, maxKnownId: 10, count: 0, markedUnread: false)]])
            })
            let hook = messages.installInteractiveReadMessagesAction(peerId: peer, threadId: nil)
            try insert([row(readId(13)), row(readId(12), flags: []), row(readId(11))], in: account)
            hook.dispose()
            func verify() throws {
                let state = try first(account.postbox.transaction { tx in
                    tx.getCombinedPeerReadState(peer)?.states.first(where: { $0.0 == cloud })?.1
                })
                guard case let .idBased(incoming, outgoing, _, count, marked)? = state else { return XCTFail("Missing cloud read state") }
                XCTAssertEqual(incoming, 13)
                XCTAssertEqual(outgoing, 5)
                XCTAssertEqual(count, 0)
                XCTAssertFalse(marked)
            }
            try verify()
            XCTAssertTrue(try first(messages.applyMaxReadMessageIdInteractively(messageId: readId(11))))
            XCTAssertTrue(try first(messages.applyMaxReadMessageIdInteractively(messageId: readId(9))))
            try first(messages.applyMaxReadIndexInteractively(index: MessageIndex(id: readId(10), timestamp: 110)))
            try verify()
        }
    }

    private func seedForum(_ id: Int64, flags: TelegramChannelFlags = [.isForum], in account: Account) throws -> PeerId {
        let idValue = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id))
        let peer = TelegramChannel(
            id: idValue, accessHash: .personal(id + 2000), title: "Forum", username: nil, photo: [], creationDate: 1, version: 1,
            participationStatus: .member, info: .group(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil,
            bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
            profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
            verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil
        )
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: [peer], update: { _, updated in updated })
        })
        return idValue
    }

    @MainActor
    func testForumHookReadsOnlyItsTopicAndManualMarksQueueTheTopOnce() throws {
        try withAccount { account, _ in
            let peer = try seedForum(63, in: account)
            let messages = TelegramEngine(account: account).messages
            try insert([row(readId(80, peer: peer), thread: 25), row(readId(81, peer: peer), thread: 26)], in: account)
            let data = MessageHistoryThreadData(
                creationDate: 100, isOwnedByMe: false, author: PeerId(11), info: .init(title: "Topic", icon: 3, iconColor: 31),
                incomingUnreadCount: 2, isMarkedUnread: false, maxIncomingReadId: 80, maxKnownMessageId: 100,
                maxOutgoingReadId: 83, isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false
            )
            let entry = try XCTUnwrap(StoredMessageHistoryThreadInfo(data))
            _ = try first(account.postbox.transaction { tx in
                for id: Int64 in [25, 26] {
                    tx.setMessageHistoryThreadInfo(peerId: peer, threadId: id, info: entry)
                    replyThreadCloseFilledHoles(transaction: tx, peerId: peer, threadId: id, indices: IndexSet(integersIn: 1...120))
                }
            })
            func topic(_ id: Int64) throws -> MessageHistoryThreadData {
                try XCTUnwrap(try first(account.postbox.transaction { storedMessageHistoryThreadData(transaction: $0, peerId: peer, threadId: id) }))
            }
            let hook = messages.installInteractiveReadMessagesAction(peerId: peer, threadId: 25)
            try insert([
                row(readId(100, peer: peer), thread: 25), row(readId(90, peer: peer), thread: 25),
                row(readId(110, peer: peer), thread: 26)
            ], in: account)
            hook.dispose()
            let read = try topic(25)
            XCTAssertEqual(read.maxIncomingReadId, 100)
            XCTAssertEqual(read.incomingUnreadCount, 0)
            XCTAssertEqual(read.maxKnownMessageId, 100)
            XCTAssertEqual(read.maxOutgoingReadId, 83)
            XCTAssertEqual(try topic(26).maxIncomingReadId, 80)
            XCTAssertEqual(try topic(26).incomingUnreadCount, 2)
            XCTAssertTrue(try terminal(messages.togglePeerUnreadMarkInteractively(peerId: peer, threadId: 25, setToValue: nil)))
            XCTAssertTrue(try topic(25).isMarkedUnread)
            XCTAssertTrue(try terminal(messages.markForumThreadAsRead(peerId: peer, threadId: 25)))
            XCTAssertTrue(try topic(25).isMarkedUnread)
            XCTAssertTrue(try terminal(messages.togglePeerUnreadMarkInteractively(peerId: peer, threadId: 25, setToValue: nil)))
            XCTAssertFalse(try topic(25).isMarkedUnread)
            XCTAssertTrue(try terminal(messages.markForumThreadsAsRead(peerId: peer, threadIds: [26, 26, 27])))
            let other = try topic(26)
            XCTAssertEqual(other.maxIncomingReadId, 110)
            XCTAssertEqual(other.maxKnownMessageId, 110)
            XCTAssertEqual(other.incomingUnreadCount, 0)
            let pending = try first(account.postbox.transaction { $0.getPreferencesEntry(key: PreferencesKeys.pendingThreadReads)?.get(PendingThreadReads.self)?.items })
            XCTAssertEqual(pending, [.init(peerId: peer.toInt64(), threadId: 25, maxId: 100), .init(peerId: peer.toInt64(), threadId: 26, maxId: 110)])
        }
    }

    @MainActor
    func testConsumptionStartsBothTimersOnlyOnIncomingContent() throws {
        try withAccount { account, _ in
            try seedUsers([41], in: account)
            let messages = TelegramEngine(account: account).messages
            let content: [MessageAttribute] = [
                ConsumableContentMessageAttribute(consumed: false), ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false),
                AutoremoveTimeoutMessageAttribute(timeout: 30, countdownBeginTime: nil), AutoclearTimeoutMessageAttribute(timeout: 45, countdownBeginTime: nil)
            ]
            try insert([row(readId(1), attributes: content), row(readId(2), attributes: content, flags: [])], in: account)
            let start = Int32(Date().timeIntervalSince1970)
            for id: Int32 in [1, 2, 3] { try first(messages.markMessageContentAsConsumedInteractively(messageId: readId(id))) }
            let changed = try stored(readId(1), in: account)
            XCTAssertEqual((changed.attributes.first as? ConsumableContentMessageAttribute)?.consumed, true)
            XCTAssertEqual(changed.attributes.compactMap { $0 as? ConsumablePersonalMentionMessageAttribute }.first?.pending, true)
            let remove = try XCTUnwrap(changed.attributes.compactMap { $0 as? AutoremoveTimeoutMessageAttribute }.first)
            let clear = try XCTUnwrap(changed.attributes.compactMap { $0 as? AutoclearTimeoutMessageAttribute }.first)
            XCTAssertEqual(remove.timeout, 30)
            XCTAssertEqual(clear.timeout, 45)
            let began = try XCTUnwrap(remove.countdownBeginTime)
            XCTAssertEqual(clear.countdownBeginTime, began)
            XCTAssertEqual(remove.automaticTimestampBasedAttribute?.1, began + 30)
            XCTAssertEqual(clear.automaticTimestampBasedAttribute?.1, began + 45)
            XCTAssertGreaterThanOrEqual(began, start)
            XCTAssertLessThanOrEqual(began, Int32(Date().timeIntervalSince1970))
            try first(messages.markMessageContentAsConsumedInteractively(messageId: readId(1)))
            XCTAssertEqual(try stored(readId(1), in: account).stableVersion, changed.stableVersion)
            let untouched = try stored(readId(2), in: account)
            XCTAssertEqual((untouched.attributes.first as? ConsumableContentMessageAttribute)?.consumed, false)
            XCTAssertNil(try XCTUnwrap(untouched.autoremoveAttribute).countdownBeginTime)
            XCTAssertNil(try XCTUnwrap(untouched.autoclearAttribute).countdownBeginTime)
            let pending = try first(account.postbox.transaction { tx in
                [1, 2, 3].map { tx.getPendingMessageAction(type: .consumeUnseenPersonalMessage, id: readId($0)) is ConsumePersonalMessageAction }
            })
            XCTAssertEqual(pending, [true, false, false])
        }
    }

    @MainActor
    func testIdOnlyReadsRefuseSecretChatsAndExplicitReceiptsStartSentTimerOnce() throws {
        try withAccount { account, _ in
            let peer = PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(73))
            let ids = (1...4).map { readId(Int32($0), peer: peer, namespace: Namespaces.Message.Local) }
            let receipt = Int32(Date().timeIntervalSince1970)
            let existing = receipt - 10
            let timer = AutoremoveTimeoutMessageAttribute(timeout: 120, countdownBeginTime: nil)
            try insert([
                row(ids[0], attributes: [timer], flags: []), row(ids[1], attributes: [timer]),
                row(ids[2], attributes: [timer], flags: [.Failed]),
                row(ids[3], attributes: [AutoremoveTimeoutMessageAttribute(timeout: 120, countdownBeginTime: existing)], flags: [])
            ], in: account)
            let messages = TelegramEngine(account: account).messages
            XCTAssertFalse(try first(messages.applyMaxReadMessageIdInteractively(messageId: ids[1])))
            _ = try first(account.postbox.transaction { tx in
                for id in ids {
                    applySecretOutgoingMessageReadActions(transaction: tx, id: id, beginCountdownAt: receipt)
                    applySecretOutgoingMessageReadActions(transaction: tx, id: id, beginCountdownAt: receipt + 1)
                }
            })
            let timers = try ids.map { id in try XCTUnwrap(stored(id, in: account).attributes.first as? AutoremoveTimeoutMessageAttribute) }
            XCTAssertEqual(timers.map { $0.countdownBeginTime }, [receipt, nil, nil, existing])
            XCTAssertEqual(timers.map { $0.timeout }, [120, 120, 120, 120])
        }
    }

    func testLegacySuggestionIdentifiersAreExactAndCaseSensitive() {
        let known: [(String, ServerProvidedSuggestion)] = [
            ("AUTOARCHIVE_POPULAR", .autoarchivePopular), ("NEWCOMER_TICKS", .newcomerTicks),
            ("VALIDATE_PHONE_NUMBER", .validatePhoneNumber), ("VALIDATE_PASSWORD", .validatePassword),
            ("SETUP_PASSWORD", .setupPassword), ("PREMIUM_UPGRADE", .upgradePremium),
            ("PREMIUM_ANNUAL", .annualPremium), ("PREMIUM_RESTORE", .restorePremium),
            ("PREMIUM_CHRISTMAS", .xmasPremiumGift), ("BIRTHDAY_SETUP", .setupBirthday),
            ("BIRTHDAY_CONTACTS_TODAY", .todayBirthdays), ("PREMIUM_GRACE", .gracePremium),
            ("STARS_SUBSCRIPTION_LOW_BALANCE", .starsSubscriptionLowBalance), ("USERPIC_SETUP", .setupPhoto),
            ("SETUP_LOGIN_EMAIL", .setupLoginEmail), ("SETUP_LOGIN_EMAIL_NOSKIP", .setupLoginEmailBlocking),
            ("SETUP_PASSKEY", .setupPasskey), ("WALLET_FIRST_INCOMING_TRANSFER", .walletFirstIncomingTransfer)
        ]
        for (raw, suggestion) in known {
            XCTAssertEqual(ServerProvidedSuggestion(string: raw), suggestion)
            XCTAssertEqual(suggestion.id, raw)
            XCTAssertNil(ServerProvidedSuggestion(string: raw.lowercased()))
        }
        XCTAssertNil(ServerProvidedSuggestion(string: "CONVERT_GIGAGROUP"))
    }

    @MainActor
    func testSuggestionDismissalFiltersLinksAfterRpcFailureAndSkipsBlockingEmailRpc() throws {
        try withAccount { account, network in
            let notices = TelegramEngine(account: account).notices
            XCTAssertEqual(try first(notices.getServerProvidedSuggestions()), [])
            XCTAssertEqual(try first(notices.getServerDismissedSuggestions()), [])
            let title = ServerSuggestionInfo.Item.Text(string: "Title", entities: [MessageTextEntity(range: 0..<2, type: .Bold)])
            let text = ServerSuggestionInfo.Item.Text(string: "Details", entities: [])
            let link = ServerSuggestionInfo.Item(id: "PROMO_X", title: title, text: text, action: .link(url: "https://example.test"))
            let info = ServerSuggestionInfo(legacyItems: ["NEWCOMER_TICKS", "UNKNOWN", "SETUP_LOGIN_EMAIL_NOSKIP", "USERPIC_SETUP"], items: [link], dismissedIds: ["legacy"])
            _ = try first(account.postbox.transaction { tx in
                tx.updatePreferencesEntry(key: PreferencesKeys.serverSuggestionInfo(), { _ in PreferencesEntry(info) })
            })
            let shown = try first(notices.getServerProvidedSuggestions())
            XCTAssertEqual(shown, [.newcomerTicks, .setupLoginEmailBlocking, .setupPhoto, .link(id: "PROMO_X", url: "https://example.test", title: title, subtitle: text)])
            XCTAssertEqual(shown.last?.id, "PROMO_X")
            let method = "help.dismissSuggestion"
            network.enqueue(method, [.error("DENIED"), .value(wireWords(0x997275b5))])
            XCTAssertTrue(try terminal(notices.dismissServerProvidedSuggestion(suggestion: "SETUP_LOGIN_EMAIL_NOSKIP")))
            XCTAssertTrue(network.payloads(method).isEmpty)
            XCTAssertTrue(try terminal(notices.dismissServerProvidedSuggestion(suggestion: "PROMO_X")))
            XCTAssertEqual(try first(notices.getServerProvidedSuggestions()), [.newcomerTicks, .setupPhoto])
            XCTAssertTrue(try terminal(notices.dismissServerProvidedSuggestion(suggestion: "USERPIC_SETUP")))
            XCTAssertEqual(try first(notices.getServerProvidedSuggestions()), [.newcomerTicks])
            let dismissed = try first(notices.getServerDismissedSuggestions())
            XCTAssertEqual(dismissed.first, "legacy")
            XCTAssertEqual(dismissed.dropFirst().sorted(), ["PROMO_X", "SETUP_LOGIN_EMAIL_NOSKIP", "USERPIC_SETUP"])
            let expected: [Data] = ["PROMO_X", "USERPIC_SETUP"].map { wireWords(0xf50dbaa1, 0x7f3b18ea) + suggestionText($0) }
            XCTAssertEqual(network.payloads(method), expected)
            let persisted = try first(account.postbox.transaction { $0.getPreferencesEntry(key: PreferencesKeys.serverSuggestionInfo())?.get(ServerSuggestionInfo.self) })
            XCTAssertEqual(persisted?.dismissedIds, ["legacy"])
            XCTAssertEqual(persisted?.items, [link])
        }
    }

    @MainActor
    func testPeerDismissalRemovesDuplicateSuggestionsAndPreservesUnknownValues() throws {
        try withAccount { account, network in
            let peer = try seedForum(63, in: account)
            try seedUsers([41], in: account)
            let notices = TelegramEngine(account: account).notices
            let raw = "CONVERT_GIGAGROUP"
            _ = try first(account.postbox.transaction { tx in
                tx.updatePeerCachedData(peerIds: [peer]) { _, _ in CachedChannelData().withUpdatedPendingSuggestions([raw, "FUTURE", raw]) }
            })
            XCTAssertEqual(try first(notices.getPeerSpecificServerProvidedSuggestions(peerId: peer)), [.convertToGigagroup, .convertToGigagroup])
            XCTAssertEqual(try first(notices.getPeerSpecificServerProvidedSuggestions(peerId: PeerId(41))), [])
            let method = "help.dismissSuggestion"
            network.enqueue(method, [.error("DENIED"), .value(wireWords(0x997275b5))])
            for id in [peer, PeerId(41)] {
                XCTAssertTrue(try terminal(notices.dismissPeerSpecificServerProvidedSuggestion(peerId: id, suggestion: .convertToGigagroup)))
            }
            XCTAssertEqual(try first(notices.getPeerSpecificServerProvidedSuggestions(peerId: peer)), [])
            let remaining = try first(account.postbox.transaction { ($0.getPeerCachedData(peerId: peer) as? CachedChannelData)?.pendingSuggestions })
            XCTAssertEqual(remaining, ["FUTURE"])
            let expected: [Data] = [
                wireWords(0xf50dbaa1, 0x27bcbbfc) + wireLong(63) + wireLong(2063) + suggestionText(raw),
                wireWords(0xf50dbaa1, 0xdde8a54c) + wireLong(41) + wireLong(1041) + suggestionText(raw)
            ]
            XCTAssertEqual(network.payloads(method), expected)
        }
    }
}
