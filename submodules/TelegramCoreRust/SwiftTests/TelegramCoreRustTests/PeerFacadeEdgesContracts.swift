import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

final class PeerFacadeEdgesContracts: OfflineAccountCase {
    private struct PersistentState: Codable, Equatable {
        let tab: Int32
        let text: String
    }

    func testOpaqueChatStateRoundTripsDraftAndScrollAndKeepsClearTimestamp() throws {
        try withAccount { account, _ in
            let user = fixtureUser(21)
            try seed([user], in: account)
            let peers = TelegramEngine(account: account).peers
            let message = messageId(user.id, 5)
            let index = MessageIndex(id: message, timestamp: 6100)
            let reply = EngineMessageReplySubject(messageId: message, quote: nil, innerSubject: nil)
            let draft = SynchronizeableChatInputState(
                replySubject: reply, text: "Draft text", entities: [.init(range: 0 ..< 5, type: .Bold)],
                timestamp: 6200, textSelection: 1 ..< 4, messageEffectId: 12, suggestedPost: nil
            )
            let media = MediaDraftState(contentType: .audio, timestamp: 6300)
            let ordinary = OpaqueChatInterfaceState(opaqueData: Data([10, 20]), historyScrollMessageIndex: index,
                mediaDraftState: media, synchronizeableInputState: draft)
            let thread = OpaqueChatInterfaceState(opaqueData: Data([30]), historyScrollMessageIndex: nil,
                mediaDraftState: .init(contentType: .audio, timestamp: 6000), synchronizeableInputState: draft)
            XCTAssertNil(try first(peers.getOpaqueChatInterfaceState(peerId: user.id, threadId: nil)))
            XCTAssertTrue(try terminal(peers.setOpaqueChatInterfaceState(peerId: user.id, threadId: nil, state: ordinary)))
            XCTAssertTrue(try terminal(peers.setOpaqueChatInterfaceState(peerId: user.id, threadId: 3, state: thread)))
            let root = try XCTUnwrap(first(peers.getOpaqueChatInterfaceState(peerId: user.id, threadId: nil)))
            let nested = try XCTUnwrap(first(peers.getOpaqueChatInterfaceState(peerId: user.id, threadId: 3)))
            XCTAssertEqual(root.opaqueData, Data([10, 20]))
            XCTAssertEqual(root.historyScrollMessageIndex, index)
            XCTAssertEqual(root.mediaDraftState, media)
            XCTAssertEqual(root.synchronizeableInputState, draft)
            XCTAssertEqual(nested.opaqueData, Data([30]))
            XCTAssertNil(nested.historyScrollMessageIndex)
            let raw = try first(account.postbox.transaction { transaction in
                (transaction.getPeerChatInterfaceState(user.id), transaction.getPeerChatThreadInterfaceState(user.id, threadId: 3))
            })
            XCTAssertEqual(raw.0?.overrideChatTimestamp, 6300)
            XCTAssertEqual(raw.1?.overrideChatTimestamp, 6200)
            XCTAssertEqual(raw.0?.associatedMessageIds, [message])
            XCTAssertEqual(raw.1?.associatedMessageIds, [message])

            let cleared = OpaqueChatInterfaceState(opaqueData: Data([40]), historyScrollMessageIndex: nil, mediaDraftState: nil, synchronizeableInputState: nil)
            let lowerBound = Int32(Date().timeIntervalSince1970)
            XCTAssertTrue(try terminal(peers.setOpaqueChatInterfaceState(peerId: user.id, threadId: 3, state: cleared)))
            let upperBound = Int32(Date().timeIntervalSince1970)
            let firstClear = try XCTUnwrap(try rawState(user.id, thread: 3, in: account).clearedAt)
            XCTAssertTrue((lowerBound ... upperBound).contains(firstClear))
            XCTAssertTrue(try terminal(peers.setOpaqueChatInterfaceState(peerId: user.id, threadId: 3, state: cleared)))
            let storedClear = try rawState(user.id, thread: 3, in: account)
            XCTAssertEqual(storedClear.clearedAt, firstClear)
            XCTAssertNil(storedClear.synchronizeableInputState)
            XCTAssertEqual(storedClear.opaqueData, Data([40]))
            XCTAssertEqual(try rawState(user.id, thread: nil, in: account).synchronizeableInputState, draft)
            XCTAssertTrue(try terminal(peers.setOpaqueChatInterfaceState(peerId: user.id, threadId: 3, state: thread)))
            XCTAssertNil(try rawState(user.id, thread: 3, in: account).clearedAt)
        }
    }

    func testPersistentChatStateIsPeerScopedAndClearingDoesNotTouchOpaqueState() throws {
        try withAccount { account, _ in
            let a = PeerId(31)
            let b = PeerId(32)
            let peers = TelegramEngine(account: account).peers
            let firstValue = PersistentState(tab: 3, text: "First")
            let secondValue = PersistentState(tab: 9, text: "Second")
            let opaque = OpaqueChatInterfaceState(opaqueData: Data([3, 2, 1]), historyScrollMessageIndex: nil,
                mediaDraftState: nil, synchronizeableInputState: nil)
            XCTAssertTrue(try terminal(peers.setOpaqueChatInterfaceState(peerId: a, threadId: nil, state: opaque)))
            XCTAssertNil(try first(peers.getPerstistentChatInterfaceState(peerId: a)))
            peers.setPerstistentChatInterfaceState(peerId: a, state: try XCTUnwrap(CodableEntry(firstValue)))
            peers.setPerstistentChatInterfaceState(peerId: b, state: try XCTUnwrap(CodableEntry(secondValue)))
            XCTAssertEqual(try first(peers.getPerstistentChatInterfaceState(peerId: a))?.get(PersistentState.self), firstValue)
            XCTAssertEqual(try first(peers.getPerstistentChatInterfaceState(peerId: b))?.get(PersistentState.self), secondValue)
            peers.setPerstistentChatInterfaceState(peerId: a, state: nil)
            XCTAssertNil(try first(peers.getPerstistentChatInterfaceState(peerId: a)))
            XCTAssertEqual(try first(peers.getPerstistentChatInterfaceState(peerId: b))?.get(PersistentState.self), secondValue)
            XCTAssertEqual(try first(peers.getOpaqueChatInterfaceState(peerId: a, threadId: nil))?.opaqueData, Data([3, 2, 1]))
        }
    }

    func testMembersAndForumDisplayPreferencesUpdateIndependentlyOnServerError() throws {
        try withAccount { account, script in
            let channel = fixtureChannel(41)
            let noCache = fixtureChannel(42)
            let user = fixtureUser(43)
            try seed([channel, noCache, user], cached: [
                channel.id: CachedChannelData().withUpdatedAbout("Keep me"), user.id: CachedUserData().withUpdatedAbout("User")
            ], in: account)
            let peers = TelegramEngine(account: account).peers
            let ok = ScriptedEngine.Reply.value(updates())
            let rejected = ScriptedEngine.Reply.error("CHAT_ADMIN_REQUIRED")
            script.enqueue("channels.toggleParticipantsHidden", [ok, rejected, ok])
            script.enqueue("channels.toggleViewForumAsMessages", [rejected, ok])
            XCTAssertTrue(try terminal(peers.updateChannelMembersHidden(peerId: channel.id, value: true)))
            XCTAssertTrue(try terminal(peers.updateForumViewAsMessages(peerId: channel.id, value: true)))
            let firstCache: CachedChannelData? = try cached(channel.id, in: account)
            XCTAssertEqual(firstCache?.membersHidden, .known(.init(value: true)))
            XCTAssertEqual(firstCache?.viewForumAsMessages, .known(true))
            XCTAssertTrue(try terminal(peers.updateChannelMembersHidden(peerId: channel.id, value: false)))
            let secondCache: CachedChannelData? = try cached(channel.id, in: account)
            XCTAssertEqual(secondCache?.membersHidden, .known(.init(value: false)))
            XCTAssertEqual(secondCache?.viewForumAsMessages, .known(true))
            XCTAssertTrue(try terminal(peers.updateForumViewAsMessages(peerId: channel.id, value: false)))
            XCTAssertTrue(try terminal(peers.updateChannelMembersHidden(peerId: noCache.id, value: true)))
            XCTAssertTrue(try terminal(peers.updateChannelMembersHidden(peerId: user.id, value: true)))
            XCTAssertTrue(try terminal(peers.updateForumViewAsMessages(peerId: PeerId(999), value: true)))
            let finalCache: CachedChannelData? = try cached(channel.id, in: account)
            let stillMissing: CachedChannelData? = try cached(noCache.id, in: account)
            let untouched: CachedUserData? = try cached(user.id, in: account)
            XCTAssertEqual(finalCache?.membersHidden, .known(.init(value: false)))
            XCTAssertEqual(finalCache?.viewForumAsMessages, .known(false))
            XCTAssertEqual(finalCache?.about, "Keep me")
            XCTAssertNil(stillMissing)
            XCTAssertEqual(untouched?.about, "User")
            let hide = wireWords(0x6a6e7854)
            let view = wireWords(0x9738bb15)
            let yes = wireWords(0x997275b5)
            let no = wireWords(0xbc799737)
            XCTAssertEqual(script.payloads("channels.toggleParticipantsHidden"), [hide + inputChannel(41) + yes, hide + inputChannel(41) + no, hide + inputChannel(42) + yes])
            XCTAssertEqual(script.payloads("channels.toggleViewForumAsMessages"), [view + inputChannel(41) + yes, view + inputChannel(41) + no])
        }
    }

    func testTopicPinningImposesConfiguredLimitAndMovesNewPinsToFront() throws {
        try withAccount { account, script in
            let forum = fixtureChannel(51, flags: [.isForum])
            try seed([forum], in: account)
            let peers = TelegramEngine(account: account).peers
            _ = try first(account.postbox.transaction { transaction in
                let config = AppConfiguration(data: .dictionary(["topics_pinned_limit": .number(2)]), hash: 9)
                transaction.setPreferencesEntry(key: PreferencesKeys.appConfiguration, value: PreferencesEntry(config))
            })
            let method = "messages.reorderPinnedForumTopics"
            script.enqueue(method, [.value(updates()), .value(updates()), .error("CHAT_ADMIN_REQUIRED")])
            XCTAssertEqual(try first(peers.getForumChannelPinnedTopics(id: forum.id)), [])
            XCTAssertTrue(try terminal(peers.setForumChannelPinnedTopics(id: forum.id, threadIds: [3, 5])))
            guard case .limitReached(2)? = try failure(peers.toggleForumChannelTopicPinned(id: forum.id, threadId: 7)) else {
                return XCTFail("Expected configured topic pin limit")
            }
            XCTAssertEqual(try first(peers.getForumChannelPinnedTopics(id: forum.id)), [3, 5])
            XCTAssertTrue(try terminal(peers.toggleForumChannelTopicPinned(id: forum.id, threadId: 3)))
            XCTAssertEqual(try first(peers.getForumChannelPinnedTopics(id: forum.id)), [5])
            guard case .generic? = try failure(peers.toggleForumChannelTopicPinned(id: forum.id, threadId: 7)) else {
                return XCTFail("Expected generic RPC failure")
            }
            XCTAssertEqual(try first(peers.getForumChannelPinnedTopics(id: forum.id)), [7, 5])
            let prefix = wireWords(0x0e7841f0, 1) + inputPeerChannel(51)
            XCTAssertEqual(script.payloads(method), [
                prefix + wireVector([wireWords(3), wireWords(5)]), prefix + wireVector([wireWords(5)]),
                prefix + wireVector([wireWords(7), wireWords(5)])
            ])
        }
    }

    func testNextUnreadTopicFollowsNewestCloudMessageAndRemovalClearsOnlySpecifiedThreads() throws {
        try withAccount { account, _ in
            let forum = fixtureChannel(61, flags: [.isForum])
            try seed([forum], in: account)
            let peers = TelegramEngine(account: account).peers
            let topics: [(id: Int64, unread: Int32, timestamp: Int32, namespace: MessageId.Namespace)] = [
                (10, 3, 400, Namespaces.Message.Cloud), (11, 2, 200, Namespaces.Message.Cloud),
                (12, 1, 300, Namespaces.Message.Cloud), (13, 0, 500, Namespaces.Message.Cloud),
                (14, 4, 600, Namespaces.Message.Local)
            ]
            var entries: [(Int64, StoredMessageHistoryThreadInfo)] = []
            for topic in topics {
                let data = MessageHistoryThreadData(
                    creationDate: 100, isOwnedByMe: false, author: account.peerId,
                    info: .init(title: "Topic \(topic.id)", icon: nil, iconColor: 0),
                    incomingUnreadCount: topic.unread, isMarkedUnread: false, maxIncomingReadId: 5, maxKnownMessageId: 15,
                    maxOutgoingReadId: 5, isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false
                )
                entries.append((topic.id, try XCTUnwrap(StoredMessageHistoryThreadInfo(data))))
            }
            _ = try first(account.postbox.transaction { transaction in
                let messages = topics.map {
                    self.message(forum.id, id: Int32($0.id), timestamp: $0.timestamp, thread: $0.id, namespace: $0.namespace)
                }
                _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
                for (id, info) in entries {
                    transaction.setMessageHistoryThreadInfo(peerId: forum.id, threadId: id, info: info)
                }
            })
            let next = try first(peers.getNextUnreadForumTopic(peerId: forum.id, topicId: 10))
            XCTAssertEqual(next?.id, 12)
            XCTAssertEqual(next?.data.info.title, "Topic 12")
            XCTAssertEqual(next?.data.incomingUnreadCount, 1)
            XCTAssertTrue(try terminal(peers.removeForumChannelThread(id: forum.id, threadId: 12)))
            XCTAssertEqual(try first(peers.getNextUnreadForumTopic(peerId: forum.id, topicId: 10))?.id, 11)
            XCTAssertTrue(try terminal(peers.removeForumChannelThreads(id: forum.id, threadIds: [10, 11])))
            XCTAssertNil(try first(peers.getNextUnreadForumTopic(peerId: forum.id, topicId: 10)))
            let kept = try first(account.postbox.transaction { transaction in
                [10, 11, 12, 13, 14].map { transaction.getMessageHistoryThreadInfo(peerId: forum.id, threadId: $0) != nil }
            })
            XCTAssertEqual(kept, [false, false, false, true, true])
        }
    }

    func testNotificationExceptionListsMergeWithMessageSettingsWinningOverStorySettings() throws {
        try withAccount { account, script in
            let common = PeerId(71)
            let story = PeerId(72)
            let message = PeerId(73)
            let previewOff = wireWords(0x99622c0c, 5, 0xbc799737, 8500)
            let previewOn = wireWords(0x99622c0c, 1, 0x997275b5)
            let storyMuted = wireWords(0x99622c0c, 64, 0x997275b5)
            let messageResult = updates([
                notify(71, settings: previewOff), notify(73, settings: previewOn),
                wireWords(0xbec268ef, 0xb4c83b4c) + previewOff
            ], users: [userWire(71, "Message version"), userWire(73, "Message only")])
            let storyResult = updates([
                notify(71, settings: storyMuted), notify(72, settings: storyMuted)
            ], users: [userWire(71, "Story version"), userWire(72, "Story only")])
            let method = "account.getNotifyExceptions"
            script.route(method) { payload in
                payload == wireWords(0x53577479, 2) ? .value(messageResult) : .value(storyResult)
            }
            let result = try first(TelegramEngine(account: account).peers.notificationExceptionsList())
            XCTAssertEqual(Set(result.peers.keys), [common, story, message])
            XCTAssertEqual(Set(result.settings.keys), [common, story, message])
            guard case let .user(peer)? = result.peers[common] else { return XCTFail("Expected merged user") }
            XCTAssertEqual(peer.firstName, "Message version")
            XCTAssertEqual(result.settings[common]?.displayPreviews, .hide)
            XCTAssertEqual(result.settings[common]?.muteState, .muted(until: 8500))
            XCTAssertEqual(result.settings[common]?.storySettings.mute, .default)
            XCTAssertEqual(result.settings[story]?.storySettings.mute, .muted)
            XCTAssertEqual(result.settings[message]?.displayPreviews, .show)
            let persisted = try first(account.postbox.transaction { transaction in
                (transaction.getPeer(story) as? TelegramUser, transaction.getPeer(message) as? TelegramUser, transaction.getPeerNotificationSettings(id: common))
            })
            XCTAssertEqual(persisted.0?.firstName, "Story only")
            XCTAssertEqual(persisted.1?.firstName, "Message only")
            XCTAssertNil(persisted.2)
            XCTAssertEqual(Set(script.payloads(method)), [wireWords(0x53577479, 2), wireWords(0x53577479, 4)])
            XCTAssertEqual(script.payloads(method).count, 2)
        }
    }

    func testBusinessMessageLinkPersistsReturnedPeersAndUsesExistingPeerWhenOmitted() throws {
        try withAccount { account, script in
            let known = fixtureUser(81)
            try seed([known], in: account)
            let peers = TelegramEngine(account: account).peers
            let firstPrefix = wireWords(0x9a23af21, 1, 0x59511722) + wireLong(82)
            let firstResponse = firstPrefix + tlText("Welcome") + wireVector([wireWords(0xbd610bc9, 0, 7)])
                + wireVector([]) + wireVector([userWire(82, "New link user")])
            let returningPrefix = wireWords(0x9a23af21, 0, 0x59511722) + wireLong(81)
            let returning = returningPrefix + tlText("Hello again") + wireVector([]) + wireVector([])
            let missingPrefix = wireWords(0x9a23af21, 0, 0x59511722) + wireLong(83)
            let missing = missingPrefix + tlText("Unknown") + wireVector([]) + wireVector([])
            let method = "account.resolveBusinessChatLink"
            script.enqueue(method, [.value(firstResponse), .value(returning), .value(missing), .error("BUSINESS_LINK_INVALID")])
            let resolved = try XCTUnwrap(first(peers.resolveMessageLink(slug: "new")))
            XCTAssertEqual(resolved.peer.id, PeerId(82))
            XCTAssertEqual(resolved.message, "Welcome")
            XCTAssertEqual(resolved.entities, [.init(range: 0 ..< 7, type: .Bold)])
            let old = try XCTUnwrap(first(peers.resolveMessageLink(slug: "existing")))
            XCTAssertEqual(old.peer.id, known.id)
            XCTAssertEqual(old.message, "Hello again")
            XCTAssertEqual(old.entities, [])
            XCTAssertNil(try first(peers.resolveMessageLink(slug: "missing")))
            XCTAssertNil(try first(peers.resolveMessageLink(slug: "bad")))
            let saved = try first(account.postbox.transaction { $0.getPeer(PeerId(82)) as? TelegramUser })
            XCTAssertEqual(saved?.firstName, "New link user")
            XCTAssertEqual(script.payloads(method), ["new", "existing", "missing", "bad"].map { wireWords(0x5492e5ee) + tlText($0) })
        }
    }

    func testPremiumMessagingGateTracksCachedRequirementAndIncomingHistory() throws {
        try withAccount { account, _ in
            let target = fixtureUser(91).withUpdatedFlags([.isPremium, .requirePremium])
            let other = fixtureUser(92)
            let channel = fixtureChannel(93)
            let current = fixtureUser(1000)
            try seed([target, other, channel], in: account)
            let peers = TelegramEngine(account: account).peers
            XCTAssertFalse(try first(peers.subscribeIsPremiumRequiredForMessaging(id: target.id)))
            try seed([current], in: account)
            XCTAssertFalse(try first(peers.subscribeIsPremiumRequiredForMessaging(id: current.id)))
            XCTAssertFalse(try first(peers.subscribeIsPremiumRequiredForMessaging(id: channel.id)))
            XCTAssertFalse(try first(peers.subscribeIsPremiumRequiredForMessaging(id: other.id)))
            XCTAssertFalse(try first(peers.subscribeIsPremiumRequiredForMessaging(id: PeerId(999))))
            XCTAssertTrue(try first(peers.subscribeIsPremiumRequiredForMessaging(id: target.id)))
            try seed([], cached: [target.id: CachedUserData()], in: account)
            XCTAssertFalse(try first(peers.subscribeIsPremiumRequiredForMessaging(id: target.id)))
            try seed([], cached: [target.id: CachedUserData().withUpdatedFlags([.premiumRequired])], in: account)
            _ = try first(account.postbox.transaction { $0.addMessages([
                self.message(target.id, id: 2, timestamp: 7000, incoming: false)
            ], location: .UpperHistoryBlock) })
            XCTAssertTrue(try first(peers.subscribeIsPremiumRequiredForMessaging(id: target.id)))
            _ = try first(account.postbox.transaction { $0.addMessages([
                self.message(target.id, id: 3, timestamp: 7001)
            ], location: .UpperHistoryBlock) })
            XCTAssertFalse(try first(peers.subscribeIsPremiumRequiredForMessaging(id: target.id)))
            try seed([current.withUpdatedFlags([.isPremium])], in: account)
            let another = fixtureUser(94).withUpdatedFlags([.requirePremium])
            try seed([another], in: account)
            XCTAssertFalse(try first(peers.subscribeIsPremiumRequiredForMessaging(id: another.id)))
        }
    }

    func testLocalPeerAvailabilityResolvesMigrationWithoutOverwritingExistingPeers() throws {
        try withAccount { account, _ in
            let channel = fixtureChannel(101)
            let old = fixtureGroup(102, migration: .init(peerId: channel.id, accessHash: 1101))
            let original = fixtureUser(103)
            let changed = original.withUpdatedNames(firstName: "Remote name", lastName: nil)
            let new = fixtureUser(104)
            try seed([original], in: account)
            let peers = TelegramEngine(account: account).peers
            XCTAssertEqual(try first(peers.ensurePeerIsLocallyAvailable(peer: .legacyGroup(old))).id, old.id)
            XCTAssertTrue(try terminal(peers.ensurePeersAreLocallyAvailable(peers: [.channel(channel), .user(changed), .user(new)])))
            XCTAssertEqual(try first(peers.ensurePeerIsLocallyAvailable(peer: .legacyGroup(old))).id, channel.id)
            let stored = try first(account.postbox.transaction { transaction in
                (transaction.getPeer(original.id) as? TelegramUser, transaction.getPeer(new.id) as? TelegramUser)
            })
            XCTAssertEqual(stored.0?.firstName, "Fixture 103")
            XCTAssertEqual(stored.1?.firstName, "Fixture 104")
        }
    }

    func testBatchArchiveClearsPinWhileResettingStoredNotificationOverrides() throws {
        try withAccount { account, _ in
            let main = fixtureUser(111)
            let pendingOnly = fixtureUser(112)
            let missing = fixtureUser(113)
            try seed([main, pendingOnly, missing], in: account)
            let special = TelegramPeerNotificationSettings(muteState: .muted(until: Int32.max), messageSound: .none, displayPreviews: .hide,
                storySettings: .init(mute: .muted, hideSender: .hide, sound: .none))
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerChatListInclusion(main.id, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: 2, minTimestamp: 330))
                transaction.updatePeerChatListInclusion(pendingOnly.id, inclusion: .ifHasMessagesOrOneOf(groupId: Namespaces.PeerGroup.archive, pinningIndex: 1, minTimestamp: 320))
                transaction.updateCurrentPeerNotificationSettings([main.id: special])
                transaction.updatePendingPeerNotificationSettings(peerId: main.id, settings: special)
                transaction.updatePendingPeerNotificationSettings(peerId: pendingOnly.id, settings: special)
            })
            let peers = TelegramEngine(account: account).peers
            XCTAssertTrue(try terminal(peers.updatePeersGroupIdInteractively(peerIds: [main.id, pendingOnly.id, missing.id], groupId: .archive)))
            XCTAssertTrue(try terminal(peers.resetAllPeerNotificationSettings()))
            let archived = try first(account.postbox.transaction { transaction in
                [main.id, pendingOnly.id, missing.id].map { transaction.getPeerChatListInclusion($0) }
            })
            XCTAssertEqual(archived, [
                .ifHasMessagesOrOneOf(groupId: Namespaces.PeerGroup.archive, pinningIndex: nil, minTimestamp: 330),
                .ifHasMessagesOrOneOf(groupId: Namespaces.PeerGroup.archive, pinningIndex: 1, minTimestamp: 320),
                .notIncluded
            ])
            let settings = try first(account.postbox.transaction { transaction in
                (transaction.getPeerNotificationSettings(id: main.id) as? TelegramPeerNotificationSettings,
                 transaction.getPendingPeerNotificationSettings(main.id) as? TelegramPeerNotificationSettings,
                 transaction.getPendingPeerNotificationSettings(pendingOnly.id) as? TelegramPeerNotificationSettings)
            })
            XCTAssertEqual(settings.0, .defaultSettings)
            XCTAssertNil(settings.1)
            XCTAssertEqual(settings.2, special)
        }
    }

    func testNextUnreadChannelPrioritizesCurrentListAndReturnsFolderFallbackLocation() throws {
        try withAccount { account, _ in
            let current = fixtureChannel(121, broadcast: true)
            let main = fixtureChannel(122, broadcast: true)
            let archived = fixtureChannel(123, broadcast: true)
            let group = fixtureChannel(124)
            try seed([current, main, archived, group], in: account)
            let peers = TelegramEngine(account: account).peers
            let firstTitle = ChatFolderTitle(text: "Empty folder", entities: [], enableAnimations: false)
            let secondTitle = ChatFolderTitle(text: "Unread folder", entities: [], enableAnimations: false)
            let firstFilter = listFilter(13, title: firstTitle, peerIds: [])
            let secondFilter = listFilter(14, title: secondTitle, peerIds: [main.id, archived.id])
            _ = try first(account.postbox.transaction { transaction in
                for peer in [current, main, archived, group] {
                    let location: PeerGroupId = peer.id == archived.id ? Namespaces.PeerGroup.archive : .root
                    transaction.updatePeerChatListInclusion(peer.id, inclusion: .ifHasMessagesOrOneOf(groupId: location, pinningIndex: nil, minTimestamp: nil))
                }
                _ = transaction.addMessages([
                    self.message(current.id, id: 1, timestamp: 200), self.message(main.id, id: 1, timestamp: 300),
                    self.message(archived.id, id: 1, timestamp: 400), self.message(group.id, id: 1, timestamp: 500)
                ], location: .UpperHistoryBlock)
                transaction.resetIncomingReadStates([
                    current.id: [Namespaces.Message.Cloud: self.readState(0)],
                    main.id: [Namespaces.Message.Cloud: self.readState(4)],
                    archived.id: [Namespaces.Message.Cloud: self.readState(9)],
                    group.id: [Namespaces.Message.Cloud: self.readState(12)]
                ])
                _ = updateChatListFiltersState(transaction: transaction) { original in
                    var updated = original
                    updated.filters = [firstFilter, secondFilter]
                    return updated
                }
            })
            let inMain = try first(peers.getNextUnreadChannel(peerId: current.id, chatListFilterId: nil, getFilterPredicate: predicate))
            XCTAssertEqual(inMain?.peer.id, main.id)
            XCTAssertEqual(inMain?.unreadCount, 4)
            XCTAssertEqual(inMain?.location, .same)
            if case let .filter(_, _, _, data) = secondFilter {
                XCTAssertEqual(try first(peers.getChatListPeers(filterPredicate: predicate(data))).map(\.id), [main.id])
            }
            let inArchive = try first(peers.getNextUnreadChannel(peerId: archived.id, chatListFilterId: nil, getFilterPredicate: predicate))
            XCTAssertEqual(inArchive?.peer.id, main.id)
            XCTAssertEqual(inArchive?.location, .unarchived)

            let sameFolder = try first(peers.getNextUnreadChannel(peerId: current.id, chatListFilterId: 14, getFilterPredicate: predicate))
            XCTAssertEqual(sameFolder?.peer.id, archived.id)
            XCTAssertEqual(sameFolder?.location, .same)
            let fallbackFolder = try first(peers.getNextUnreadChannel(peerId: current.id, chatListFilterId: 13, getFilterPredicate: predicate))
            XCTAssertEqual(fallbackFolder?.peer.id, archived.id)
            XCTAssertEqual(fallbackFolder?.unreadCount, 9)
            XCTAssertEqual(fallbackFolder?.location, .folder(id: 14, title: secondTitle))
            XCTAssertNil(try first(peers.getNextUnreadChannel(peerId: current.id, chatListFilterId: 999, getFilterPredicate: predicate)))

            _ = try first(account.postbox.transaction { $0.resetIncomingReadStates([main.id: [Namespaces.Message.Cloud: self.readState(0)]]) })
            let fallbackArchive = try first(peers.getNextUnreadChannel(peerId: current.id, chatListFilterId: nil, getFilterPredicate: predicate))
            XCTAssertEqual(fallbackArchive?.peer.id, archived.id)
            XCTAssertEqual(fallbackArchive?.location, .archived)
            _ = try first(account.postbox.transaction { $0.resetIncomingReadStates([archived.id: [Namespaces.Message.Cloud: self.readState(0)]]) })
            XCTAssertNil(try first(peers.getNextUnreadChannel(peerId: current.id, chatListFilterId: nil, getFilterPredicate: predicate)))
        }
    }

    func testMainProfileTabRoutesToAccountOrChannelAndPersistsLocalChoice() throws {
        try withAccount { account, script in
            let channel = fixtureChannel(131)
            let own = fixtureUser(1000)
            let group = fixtureGroup(132)
            try seed([channel, own, group], cached: [
                channel.id: CachedChannelData().withUpdatedAbout("Channel bio"), own.id: CachedUserData().withUpdatedAbout("Own bio")
            ], in: account)
            let peers = TelegramEngine(account: account).peers
            script.enqueue("account.setMainProfileTab", [.error("TAB_INVALID"), .value(wireWords(0xbc799737))])
            script.enqueue("channels.setMainProfileTab", [.value(wireWords(0x997275b5))])
            XCTAssertTrue(try terminal(peers.setMainProfileTab(peerId: own.id, tab: .music)))
            XCTAssertTrue(try terminal(peers.setMainProfileTab(peerId: channel.id, tab: .gifts)))
            XCTAssertTrue(try terminal(peers.setMainProfileTab(peerId: group.id, tab: .media)))
            let ownCache: CachedUserData? = try cached(own.id, in: account)
            let channelCache: CachedChannelData? = try cached(channel.id, in: account)
            let groupCache: CachedGroupData? = try cached(group.id, in: account)
            XCTAssertEqual(ownCache?.mainProfileTab, .music)
            XCTAssertEqual(ownCache?.about, "Own bio")
            XCTAssertEqual(channelCache?.mainProfileTab, .gifts)
            XCTAssertEqual(channelCache?.about, "Channel bio")
            XCTAssertNil(groupCache)
            XCTAssertEqual(script.payloads("account.setMainProfileTab"), [
                wireWords(0x5dee78b0, 0x9f27d26e), wireWords(0x5dee78b0, 0x72c64955)
            ])
            XCTAssertEqual(script.payloads("channels.setMainProfileTab"), [
                wireWords(0x3583fcb1) + inputChannel(131) + wireWords(0x4d4bd46a)
            ])
        }
    }

    func testSuggestBirthdayEncodesOptionalYearAndSkipsNonUser() throws {
        try withAccount { account, script in
            let user = fixtureUser(141)
            let channel = fixtureChannel(142)
            try seed([user, channel], in: account)
            let peers = TelegramEngine(account: account).peers
            let method = "users.suggestBirthday"
            script.enqueue(method, [.value(updates()), .error("BIRTHDAY_INVALID")])
            let withoutYear = TelegramBirthday(day: 9, month: 5, year: nil)
            let withYear = TelegramBirthday(day: 19, month: 3, year: 1997)
            XCTAssertTrue(try terminal(peers.suggestBirthday(peerId: user.id, birthday: withoutYear)))
            guard case .generic? = try failure(peers.suggestBirthday(peerId: user.id, birthday: withYear)) else {
                return XCTFail("Expected suggestion error")
            }
            XCTAssertTrue(try terminal(peers.suggestBirthday(peerId: channel.id, birthday: withYear)))
            let prefix = wireWords(0xfc533372, 0xf21158c6) + wireLong(141) + wireLong(1141)
            XCTAssertEqual(script.payloads(method), [
                prefix + wireWords(0x6c8e1e06, 0, 9, 5), prefix + wireWords(0x6c8e1e06, 1, 19, 3, 1997)
            ])
        }
    }

    private func failure<E>(_ signal: Signal<Never, E>) throws -> E? {
        let result = Atomic<E?>(value: nil)
        let completion = expectation(description: "Request ended")
        let disposable = signal.start(error: { error in
            _ = result.swap(error)
            completion.fulfill()
        }, completed: { completion.fulfill() })
        defer { disposable.dispose() }
        wait(for: [completion], timeout: 5)
        return result.with { $0 }
    }

    private func rawState(_ peer: PeerId, thread: Int64?, in account: Account) throws -> InternalChatInterfaceState {
        let bytes = try first(account.postbox.transaction { transaction in
            if let thread { return transaction.getPeerChatThreadInterfaceState(peer, threadId: thread)?.data }
            return transaction.getPeerChatInterfaceState(peer)?.data
        })
        return try AdaptedPostboxDecoder().decode(InternalChatInterfaceState.self, from: XCTUnwrap(bytes))
    }

    private func messageId(_ peer: PeerId, _ id: Int32, namespace: MessageId.Namespace = Namespaces.Message.Cloud) -> MessageId {
        MessageId(peerId: peer, namespace: namespace, id: id)
    }

    private func readState(_ unread: Int32) -> PeerReadState {
        .idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 1, count: unread, markedUnread: false)
    }

    private func listFilter(_ id: Int32, title: ChatFolderTitle, peerIds: [PeerId]) -> ChatListFilter {
        .filter(id: id, title: title, emoticon: nil, data: .init(
            isShared: false, hasSharedLinks: false, categories: [], excludeMuted: false, excludeRead: false, excludeArchived: false,
            includePeers: .init(peers: peerIds, pinnedPeers: []), excludePeers: [], color: nil
        ))
    }

    private func predicate(_ data: ChatListFilterData) -> ChatListFilterPredicate {
        ChatListFilterPredicate(includePeerIds: Set(data.includePeers.peers), excludePeerIds: [], pinnedPeerIds: [],
            messageCounterKind: nil, includeAdditionalPeerGroupIds: [Namespaces.PeerGroup.archive], include: { _, _, _, _, _ in false })
    }

    private func message(_ peer: PeerId, id: Int32, timestamp: Int32, thread: Int64? = nil,
                         namespace: MessageId.Namespace = Namespaces.Message.Cloud, incoming: Bool = true) -> StoreMessage {
        StoreMessage(id: messageId(peer, id, namespace: namespace), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
            threadId: thread, timestamp: timestamp, flags: incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [],
            forwardInfo: nil, authorId: peer, text: "Message \(id)", attributes: [], media: [])
    }

    private func seed(_ peers: [Peer], cached: [PeerId: CachedPeerData] = [:], in account: Account) throws {
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
            transaction.updatePeerCachedData(peerIds: Set(cached.keys)) { id, _ in cached[id] }
        })
    }

    private func cached<T>(_ id: PeerId, in account: Account) throws -> T? {
        try first(account.postbox.transaction { $0.getPeerCachedData(peerId: id) as? T })
    }

    private func channelId(_ id: Int64) -> PeerId {
        PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id))
    }

    private func fixtureGroup(_ id: Int64, migration: TelegramGroupToChannelMigrationReference? = nil) -> TelegramGroup {
        TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(id)), title: "Group \(id)",
            photo: [], participantCount: 4, role: .member, membership: .Member, flags: [], defaultBannedRights: nil,
            migrationReference: migration, creationDate: 1, version: 0)
    }

    private func fixtureChannel(_ id: Int64, flags: TelegramChannelFlags = [], broadcast: Bool = false) -> TelegramChannel {
        TelegramChannel(
            id: channelId(id), accessHash: .personal(id + 1000), title: "Channel \(id)", username: nil, photo: [],
            creationDate: 1, version: 0, participationStatus: .member, info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])),
            flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil,
            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
            verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil
        )
    }

    private func updates(_ rows: [Data] = [], users: [Data] = [], chats: [Data] = []) -> Data {
        wireWords(0x74ae4240) + wireVector(rows) + wireVector(users) + wireVector(chats) + wireWords(7200, 0)
    }

    private func inputChannel(_ id: Int64) -> Data {
        wireWords(0xf35aec28) + wireLong(id) + wireLong(id + 1000)
    }

    private func inputPeerChannel(_ id: Int64) -> Data {
        wireWords(0x27bcbbfc) + wireLong(id) + wireLong(id + 1000)
    }

    private func notify(_ id: Int64, settings: Data) -> Data {
        wireWords(0xbec268ef, 0x9fd40bd8, 0x59511722) + wireLong(id) + settings
    }

    private func userWire(_ id: Int64, _ name: String) -> Data {
        wireWords(0xb1b8cc83, 3, 0) + wireLong(id) + wireLong(id + 1000) + tlText(name)
    }

    private func tlText(_ value: String) -> Data {
        let bytes = Data(value.utf8)
        return Data([UInt8(bytes.count)]) + bytes + Data(count: (4 - (bytes.count + 1) % 4) % 4)
    }
}
