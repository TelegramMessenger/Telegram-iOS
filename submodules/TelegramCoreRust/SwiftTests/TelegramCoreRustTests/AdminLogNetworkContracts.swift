import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

final class AdminLogNetworkContracts: OfflineAccountCase {
    private typealias Snapshot = ([ChannelAdminEventLogEntry], Bool, ChannelAdminEventLogUpdateType, Bool)

    func testRequestEncodesBoundsQueryActionFlagsAndOnlyResolvedAdmins() throws {
        try withAccount { account, script in
            let channel = fixtureChannel(101)
            let outsider = fixtureChannel(102)
            let one = fixtureUser(103)
            let two = fixtureUser(104)
            try seed([channel, outsider, one, two], in: account)
            let firstId: Int64 = 9_007_199_254_740_999
            let firstPage = page([
                event(firstId, at: 91, actor: 105, action: wireWords(0xe6dfb825) + tlText("Previous") + tlText("Current")),
                event(firstId - 2, at: 88, actor: 103, action: wireWords(0x50c7ac8) + wireLong(0) + wireLong(106)),
                event(firstId - 1, at: 88, actor: 104, action: wireWords(0x183040d3))
            ], chats: [channelWire(106, title: "Discussion")], users: [userWire(105, firstName: "New actor")])
            script.enqueue("channels.getAdminLog", [.value(firstPage), .value(page([])), .value(page([])), .error("CHAT_ADMIN_REQUIRED")])

            let filtered = try value(request(account, channel.id, max: 9_007_199_254_741_000, min: 42, limit: 17,
                q: "join 🔍", filter: [.join, .info, .ranks], admins: [two.id, PeerId(999), outsider.id, one.id]))
            XCTAssertEqual(filtered.peerId, channel.id)
            XCTAssertEqual(filtered.events.map(\.id), [firstId, firstId - 2, firstId - 1])
            XCTAssertEqual(filtered.events.map(\.date), [91, 88, 88])
            XCTAssertEqual(filtered.events.map(\.peerId), [PeerId(105), one.id, two.id])
            XCTAssertEqual((filtered.peers[channel.id] as? TelegramChannel)?.title, "Original 101")
            XCTAssertEqual((filtered.peers[PeerId(105)] as? TelegramUser)?.firstName, "New actor")
            guard filtered.events.count == 3,
                  case let .changeTitle(old, new) = filtered.events[0].action,
                  case let .linkedPeerUpdated(previous, updated) = filtered.events[1].action,
                  case .participantJoin = filtered.events[2].action else {
                return XCTFail("Unexpected decoded log actions")
            }
            XCTAssertEqual(old, "Previous")
            XCTAssertEqual(new, "Current")
            XCTAssertNil(previous)
            XCTAssertEqual((updated as? TelegramChannel)?.title, "Discussion")
            let stored = try first(account.postbox.transaction { transaction in
                (transaction.getPeer(PeerId(105)) as? TelegramUser, transaction.getPeer(self.channelId(106)) as? TelegramChannel)
            })
            XCTAssertEqual(stored.0?.firstName, "New actor")
            XCTAssertEqual(stored.1?.title, "Discussion")

            XCTAssertTrue(try value(request(account, channel.id, max: 23, min: 7)).events.isEmpty)
            XCTAssertTrue(try value(request(account, channel.id, max: 12, min: 0, q: "", filter: [], admins: [])).events.isEmpty)
            XCTAssertFalse(try terminal(request(account, channel.id, max: 5, min: 1)))
            XCTAssertEqual(try emissions(request(account, one.id, max: 7, min: 0)), 0)
            XCTAssertEqual(try emissions(request(account, PeerId(999), max: 7, min: 0)), 0)
            let channelInput = inputChannel(101)
            let filter = wireWords(0xea107ae4, 0x80201)
            let admins = wireVector([inputUser(104), inputUser(103)])
            let selected = wireWords(0x33ddf480, 3) + channelInput + tlText("join 🔍")
            let plain = wireWords(0x33ddf480, 0) + channelInput + wireWords(0)
            let explicitEmpty = wireWords(0x33ddf480, 3) + channelInput + wireWords(0, 0xea107ae4, 0)
            let expectedFiltered = selected + filter + admins + bounds(9_007_199_254_741_000, 42, 17)
            let expectedPlain = plain + bounds(23, 7)
            let expectedEmpty = explicitEmpty + wireVector([]) + bounds(12, 0)
            let expectedError = plain + bounds(5, 1)
            XCTAssertEqual(script.payloads("channels.getAdminLog"), [expectedFiltered, expectedPlain, expectedEmpty, expectedError])
        }
    }

    func testContextPaginatesByOldestIdAndRetainsStableIdsAcrossFiltersAndReloads() throws {
        try withAccount { account, script in
            let channel = fixtureChannel(111)
            let admin = fixtureUser(112)
            try seed([channel, admin], in: account)
            let context = TelegramEngine(account: account).peers.channelAdminEventLog(peerId: channel.id)
            let log = "channels.getAdminLog"
            let join = wireWords(0x183040d3)
            let leave = wireWords(0xf89777f2)
            script.enqueue(log, [
                .value(page([event(80, at: 100, action: leave), event(70, at: 100, action: join)], users: [userWire(9, firstName: "First page")])),
                .value(page([event(95, at: 40, action: join), event(70, at: 50, action: join), event(50, at: 90, action: leave)],
                    users: [userWire(9, firstName: "Older page")])),
                .value(page([event(50, at: 90, action: leave)])),
                .value(page([event(120, at: 130, action: join), event(70, at: 100, action: join)],
                    users: [userWire(9, firstName: "Filtered")])),
                .value(page([event(70, at: 100, action: join)]))
            ])
            let initial = try first(context.get())
            XCTAssertTrue(initial.0.isEmpty)
            XCTAssertTrue(initial.1)
            guard case .initial = initial.2 else { return XCTFail("Expected initial context update") }
            XCTAssertFalse(initial.3)

            let firstPage = try loaded(context) {
                context.loadMoreEntries()
                context.loadMoreEntries()
            }
            XCTAssertEqual(firstPage.0.map(\.event.id), [70, 80])
            XCTAssertEqual(firstPage.0.map(\.stableId), [1, 3])
            XCTAssertEqual(firstPage.0.map(\.headerStableId), [2, 4])
            XCTAssertTrue(firstPage.1)
            XCTAssertEqual(script.payloads(log).count, 1)

            let older = try loaded(context) { context.loadMoreEntries() }
            XCTAssertEqual(older.0.map(\.event.id), [50, 70, 80])
            XCTAssertEqual(older.0.map(\.stableId), [5, 1, 3])
            XCTAssertEqual(older.0.map(\.headerStableId), [6, 2, 4])
            XCTAssertEqual(older.0.map { ($0.peers[PeerId(9)] as? TelegramUser)?.firstName }, ["Older page", "First page", "First page"])
            XCTAssertTrue(older.1)

            let exhausted = try loaded(context) { context.loadMoreEntries() }
            XCTAssertEqual(exhausted.0.map(\.event.id), [50, 70, 80])
            XCTAssertFalse(exhausted.1)

            let transitions = Atomic<[[Int64]]>(value: [])
            let transitionSubscription = context.get().start(next: { snapshot in
                if case .load = snapshot.2, !snapshot.3 && !snapshot.1 {
                    _ = transitions.modify { $0 + [snapshot.0.map(\.event.id)] }
                }
            })
            defer { transitionSubscription.dispose() }
            let filter = ChannelAdminEventLogFilter(query: "only", events: [.join], adminPeerIds: [admin.id])
            let replacement = try loaded(context) { context.setFilter(filter) }
            XCTAssertEqual(transitions.with { $0 }, [[50, 70, 80]])
            XCTAssertEqual(replacement.0.map(\.event.id), [70, 120])
            XCTAssertEqual(replacement.0.map(\.stableId), [1, 7])
            XCTAssertEqual(replacement.0.map(\.headerStableId), [2, 8])
            XCTAssertEqual(replacement.0.map { ($0.peers[PeerId(9)] as? TelegramUser)?.firstName }, ["Filtered", "Filtered"])
            XCTAssertTrue(replacement.1)
            Queue.mainQueue().sync { context.setFilter(filter) }

            let reloaded = try loaded(context) { context.reload() }
            XCTAssertEqual(reloaded.0.map(\.event.id), [70])
            XCTAssertEqual(reloaded.0.map(\.stableId), [1])
            XCTAssertEqual(reloaded.0.map(\.headerStableId), [2])
            XCTAssertTrue(reloaded.1)
            let current = try first(context.get())
            XCTAssertEqual(current.0, reloaded.0)
            XCTAssertTrue(current.3)
            guard case .initial = current.2 else { return XCTFail("Expected initial update to new subscriber") }

            let standard = wireWords(0x33ddf480, 1) + inputChannel(111) + wireWords(0, 0xea107ae4, 0xbffff)
            let query = wireWords(0x33ddf480, 3) + inputChannel(111) + tlText("only")
            let filtered = query + wireWords(0xea107ae4, 1) + wireVector([inputUser(112)])
            let firstRequest = standard + bounds(Int64.max, Int64.min)
            let secondRequest = standard + bounds(70, Int64.min)
            let thirdRequest = standard + bounds(50, Int64.min)
            let filteredRequest = filtered + bounds(Int64.max, Int64.min)
            XCTAssertEqual(script.payloads(log), [firstRequest, secondRequest, thirdRequest, filteredRequest, filteredRequest])
        }
    }

    func testFilterBuildersPreserveUnchangedFieldsAndDistinguishExplicitEmptyValues() {
        let initial = ChannelAdminEventLogFilter()
        XCTAssertTrue(initial.isEmpty)
        XCTAssertEqual(AdminLogEventsFlags.all.rawValue, 0xbffff)
        XCTAssertEqual(AdminLogEventsFlags.flags, .all)
        XCTAssertFalse(initial.withQuery("").isEmpty)
        XCTAssertFalse(initial.withEvents([]).isEmpty)
        XCTAssertFalse(initial.withAdminPeerIds([]).isEmpty)
        let selected = initial.withQuery("edit").withEvents([.editMessages, .info]).withAdminPeerIds([PeerId(7), PeerId(8)])
        XCTAssertEqual(selected.query, "edit")
        XCTAssertEqual(selected.events.rawValue, 0x1200)
        XCTAssertEqual(selected.adminPeerIds, [PeerId(7), PeerId(8)])
        XCTAssertNotEqual(selected, selected.withAdminPeerIds([PeerId(8), PeerId(7)]))
        XCTAssertNotEqual(selected, selected.withAdminPeerIds(nil))
        XCTAssertNotEqual(selected, selected.withQuery(nil))
        XCTAssertNotEqual(selected, selected.withEvents(.all))
        XCTAssertEqual(selected.withQuery(nil).withEvents(.all).withAdminPeerIds(nil), initial)
    }

    func testMessageEventsResolveDeletedRepliesBeforeLocalRepliesWithoutWritingLogMessages() throws {
        try withAccount { account, script in
            let channel = fixtureChannel(121)
            let author = fixtureUser(9)
            try seed([channel, author], in: account)
            func localId(_ id: Int32) -> MessageId {
                MessageId(peerId: channel.id, namespace: Namespaces.Message.Cloud, id: id)
            }
            func cached(_ id: Int32, text: String) -> StoreMessage {
                StoreMessage(
                    id: localId(id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
                    timestamp: 45, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
                    authorId: author.id, text: text, attributes: [], media: []
                )
            }
            let stale = cached(1, text: "Stale local copy")
            let existing = cached(2, text: "Stored reply")
            _ = try first(account.postbox.transaction { $0.addMessages([stale, existing], location: .Random) })
            let deletes = wireWords(0x42e047bb) + message(1, channel: 121, text: "Deleted event copy")
            let sends = wireWords(0x278f2868) + message(3, channel: 121, text: "Sent message", reply: 1)
            let edited = wireWords(0x709b2405) + message(4, channel: 121, text: "Before edit", reply: 2)
                + message(4, channel: 121, text: "After edit", reply: 77)
            let pinned = wireWords(0xe9e82c18) + message(5, channel: 121, text: "Pinned")
            let unpinned = wireWords(0xe9e82c18, 0x90a6ca84, 0, 5)
            let poll = wireWords(0x8f079643) + message(6, channel: 121, text: "Poll message")
            let absent = wireWords(0x42e047bb, 0x90a6ca84, 0, 99)
            script.enqueue("channels.getAdminLog", [.value(page([
                event(11, at: 51, action: sends), event(12, at: 52, action: deletes), event(13, at: 53, action: edited),
                event(14, at: 54, action: pinned), event(15, at: 55, action: unpinned), event(16, at: 56, action: poll),
                event(17, at: 57, action: absent)
            ], chats: [channelWire(121, title: "Admin log channel")], users: [userWire(9, firstName: "Log author")]))])
            let result = try value(request(account, channel.id, max: 100, min: 0))

            XCTAssertEqual(result.events.map(\.id), [11, 12, 13, 14, 15, 16])
            let actions = Dictionary(uniqueKeysWithValues: result.events.map { ($0.id, $0.action) })
            guard case let .sendMessage(sent)? = actions[11], case let .deleteMessage(deleted)? = actions[12],
                  case let .editMessage(before, after)? = actions[13], case let .updatePinned(.some(pin))? = actions[14],
                  case .updatePinned(nil)? = actions[15], case let .pollStopped(stopped)? = actions[16] else {
                return XCTFail("Unexpected message actions")
            }
            XCTAssertEqual(sent.id, localId(3))
            XCTAssertEqual(sent.text, "Sent message")
            XCTAssertEqual(sent.timestamp, 46)
            XCTAssertEqual((sent.author as? TelegramUser)?.firstName, "Log author")
            XCTAssertEqual((sent.peers[channel.id] as? TelegramChannel)?.title, "Admin log channel")
            XCTAssertEqual(sent.associatedMessages[localId(1)]?.text, "Deleted event copy")
            XCTAssertEqual(deleted.text, "Deleted event copy")
            XCTAssertEqual(before.text, "Before edit")
            XCTAssertEqual(before.associatedMessages[localId(2)]?.text, "Stored reply")
            XCTAssertEqual(after.text, "After edit")
            XCTAssertNil(after.associatedMessages[localId(77)])
            XCTAssertEqual(pin.id, localId(5))
            XCTAssertEqual(stopped.id, localId(6))
            let unchanged = try first(account.postbox.transaction { transaction in
                (transaction.getMessage(localId(1))?.text, transaction.getMessage(localId(3)))
            })
            XCTAssertEqual(unchanged.0, "Stale local copy")
            XCTAssertNil(unchanged.1)
        }
    }

    func testParticipantActionsRequireResponsePeersAndDecodeMembershipChanges() throws {
        try withAccount { account, script in
            let channel = fixtureChannel(131)
            let localOnly = fixtureUser(43)
            try seed([channel, localOnly], in: account)
            let member = participant(42, date: 50, subscription: 90, rank: "Member")
            let extended = participant(42, date: 50, subscription: 150, rank: "Member")
            let admin = wireWords(0x34c3bb53, 5) + wireLong(42) + wireLong(9)
                + wireWords(55, 0x5fb224d5, 8) + tlText("Keeper")
            let banned = wireWords(0xd5f0ad91, 1, 0x59511722) + wireLong(42) + wireLong(9)
                + wireWords(69, 0x9f120418, 1, 200)
            script.enqueue("channels.getAdminLog", [.value(page([
                event(21, at: 91, action: wireWords(0xe31c34d8) + member),
                event(22, at: 92, action: wireWords(0xe31c34d8) + participant(43, date: 51)),
                event(23, at: 93, action: wireWords(0xe6d83d7e) + member + banned),
                event(24, at: 94, action: wireWords(0xd5676710) + member + admin),
                event(25, at: 95, action: wireWords(0x64642db3) + member + extended),
                event(26, at: 96, action: wireWords(0x5806b4ec) + wireLong(42) + tlText("Member") + tlText("Keeper")),
                event(27, at: 97, action: wireWords(0xf89777f2))
            ], users: [userWire(42, firstName: "Participant")]))])
            let result = try value(request(account, channel.id, max: 100, min: 0))
            XCTAssertEqual(result.events.map(\.id), [21, 23, 24, 25, 26, 27])
            let actions = Dictionary(uniqueKeysWithValues: result.events.map { ($0.id, $0.action) })
            guard case let .participantInvite(invite)? = actions[21], case let .participantToggleBan(from, to)? = actions[23],
                  case let .participantToggleAdmin(previous, promoted)? = actions[24],
                  case let .participantSubscriptionExtended(old, new)? = actions[25],
                  case let .editRank(peerId, oldRank, newRank)? = actions[26], case .participantLeave? = actions[27] else {
                return XCTFail("Unexpected participant actions")
            }
            let memberId = PeerId(42)
            XCTAssertEqual(invite.peer.id, memberId)
            XCTAssertEqual(invite.participant, .member(id: memberId, invitedAt: 50, adminInfo: nil, banInfo: nil, rank: "Member", subscriptionUntilDate: 90))
            XCTAssertEqual(from, invite)
            guard case let .member(bannedId, bannedAt, _, .some(ban), _, _) = to.participant,
                  case let .member(adminId, promotedAt, .some(rights), _, rank, _) = promoted.participant else {
                return XCTFail("Expected the banned and promoted member payloads")
            }
            XCTAssertEqual(bannedId, memberId)
            XCTAssertEqual(bannedAt, 69)
            XCTAssertTrue(ban.rights.flags.contains(.banReadMessages))
            XCTAssertEqual(ban.rights.untilDate, 200)
            XCTAssertEqual(ban.restrictedBy, PeerId(9))
            XCTAssertFalse(ban.isMember)
            XCTAssertEqual(previous, invite)
            XCTAssertEqual(adminId, memberId)
            XCTAssertEqual(promotedAt, 55)
            XCTAssertEqual(rank, "Keeper")
            XCTAssertTrue(rights.rights.rights.contains(.canDeleteMessages))
            XCTAssertEqual(rights.promotedBy, PeerId(9))
            XCTAssertTrue(rights.canBeEditedByAccountPeer)
            XCTAssertEqual(old, invite)
            XCTAssertEqual(new.participant, .member(id: memberId, invitedAt: 50, adminInfo: nil, banInfo: nil, rank: "Member", subscriptionUntilDate: 150))
            XCTAssertEqual(peerId, memberId)
            XCTAssertEqual(oldRank, "Member")
            XCTAssertEqual(newRank, "Keeper")
        }
    }

    func testSettingsAndProfileActionsDecodeClearedValuesAndSkipCollectibleNameColors() throws {
        try withAccount { account, script in
            let channel = fixtureChannel(141)
            try seed([channel], in: account)
            let emptyColor = wireWords(0xb54b5acf, 0)
            let color = wireWords(0xb54b5acf, 3, 5) + wireLong(888)
            let collectible = wireWords(0xb9c0639a, 0) + wireLong(11) + wireLong(12) + wireLong(13)
                + wireWords(4) + wireVector([wireWords(99)])
            let emptyWallpaper = wireWords(0xe0804116) + wireLong(0) + wireWords(0)
            let changedWallpaper = wireWords(0xe0804116) + wireLong(1) + wireWords(4, 0x372efcd0, 1, 0x112233)
            let edited = wireWords(0x3ea9feb1, 0x2de11aae, 0xe7ff068a, 1) + wireLong(321) + wireWords(400)
            let sticker = wireWords(0xb1c3caa7, 0xffb62b95, 0x9de7a269) + wireLong(300) + wireLong(900)
            let emoji = wireWords(0x46d840ab, 0x861cc8a0) + tlText("icons") + wireWords(0xffb62b95)
            let names = wireWords(0xf04fb3a9) + wireVector([tlText("one"), tlText("two")]) + wireVector([tlText("new")])
            let reactions = wireWords(0xbe4e0ef8, 0xeafc32bc, 0x661d4037) + wireVector([wireWords(0x1b2286b8) + tlText("👍")])
            let rows: [Data] = [
                event(31, at: 10, action: wireWords(0x53909779, 0, 30)),
                event(32, at: 11, action: wireWords(0x53909779, 60, 0)),
                event(33, at: 12, action: wireWords(0x6e941a38, 0, 3600)),
                event(34, at: 13, action: wireWords(0x5796e780) + emptyColor + color),
                event(35, at: 14, action: wireWords(0x5e477b25) + color + emptyColor),
                event(36, at: 15, action: wireWords(0x5796e780) + collectible + color),
                event(37, at: 16, action: wireWords(0x31bb5d52) + emptyWallpaper + changedWallpaper),
                event(38, at: 17, action: edited),
                event(39, at: 18, action: sticker),
                event(40, at: 19, action: emoji),
                event(41, at: 20, action: names),
                event(42, at: 21, action: reactions)
            ]
            script.enqueue("channels.getAdminLog", [.value(page(rows))])
            let result = try value(request(account, channel.id, max: 500, min: 0))
            XCTAssertEqual(result.events.map(\.id), [31, 32, 33, 34, 35, 37, 38, 39, 40, 41, 42])
            let actions = Dictionary(uniqueKeysWithValues: result.events.map { ($0.id, $0.action) })
            guard case .updateSlowmode(previous: nil, updated: 30)? = actions[31],
                  case .updateSlowmode(previous: 60, updated: nil)? = actions[32],
                  case .changeHistoryTTL(previousValue: 0, updatedValue: 3600)? = actions[33],
                  case let .changeNameColor(old, oldIcon, new, newIcon)? = actions[34],
                  case let .changeProfileColor(profile, profileIcon, cleared, clearedIcon)? = actions[35],
                  case let .changeWallpaper(previousWallpaper, updatedWallpaper)? = actions[37],
                  case let .changeStatus(previousStatus, status)? = actions[38] else {
                return XCTFail("Unexpected decoded settings or profile actions")
            }
            XCTAssertEqual(old, .red)
            XCTAssertNil(oldIcon)
            XCTAssertEqual(new, .blue)
            XCTAssertEqual(newIcon, 888)
            XCTAssertEqual(profile, .blue)
            XCTAssertEqual(profileIcon, 888)
            XCTAssertNil(cleared)
            XCTAssertNil(clearedIcon)
            XCTAssertNil(previousWallpaper)
            XCTAssertEqual(updatedWallpaper, .color(0x112233))
            XCTAssertNil(previousStatus)
            XCTAssertEqual(status?.content, .emoji(fileId: 321))
            XCTAssertEqual(status?.expirationDate, 400)
            guard case let .changeStickerPack(oldSticker, newSticker)? = actions[39],
                  case let .changeEmojiPack(oldEmoji, newEmoji)? = actions[40],
                  case let .changeUsernames(oldNames, newNames)? = actions[41],
                  case let .changeAvailableReactions(oldReactions, newReactions)? = actions[42] else {
                return XCTFail("Unexpected decoded pack, username, or reaction actions")
            }
            XCTAssertNil(oldSticker)
            XCTAssertEqual(newSticker, .id(id: 300, accessHash: 900))
            XCTAssertEqual(oldEmoji, .name("icons"))
            XCTAssertNil(newEmoji)
            XCTAssertEqual(oldNames, ["one", "two"])
            XCTAssertEqual(newNames, ["new"])
            XCTAssertEqual(oldReactions, .empty)
            XCTAssertEqual(newReactions, .limited([.builtin("👍")]))
        }
    }

    func testTopicAndModerationActionsPreserveForumMetadataAndBoolValues() throws {
        try withAccount { account, script in
            let channel = fixtureChannel(151)
            try seed([channel], in: account)
            let topic = forumTopic(channel: 151, title: "Questions", flags: 0, icon: nil)
            let hidden = forumTopic(channel: 151, title: "Staff", flags: 69, icon: 777)
            let deleted = wireWords(0x023f109b, 21)
            let yes: UInt32 = 0x997275b5
            let no: UInt32 = 0xbc799737
            let rows: [Data] = [
                event(51, at: 20, action: wireWords(0x58707d28) + topic),
                event(52, at: 21, action: wireWords(0xae168909) + deleted),
                event(53, at: 22, action: wireWords(0xf06fe208) + topic + hidden),
                event(54, at: 23, action: wireWords(0x5d8d353b, 2) + hidden),
                event(55, at: 24, action: wireWords(0x5d8d353b, 1) + deleted),
                event(56, at: 25, action: wireWords(0x02cc6383, yes)),
                event(57, at: 26, action: wireWords(0x64f36dfc, no)),
                event(58, at: 27, action: wireWords(0xcb2ac766, yes)),
                event(59, at: 28, action: wireWords(0xc517f77e, no)),
                event(60, at: 29, action: wireWords(0x60a79c79, yes)),
                event(61, at: 30, action: wireWords(0x1b7907ae, no)),
                event(62, at: 31, action: wireWords(0x26ae0971, yes)),
                event(63, at: 32, action: wireWords(0x5f5c95f1, no))
            ]
            script.enqueue("channels.getAdminLog", [.value(page(rows))])
            let result = try value(request(account, channel.id, max: 500, min: 0))
            XCTAssertEqual(result.events.map(\.id), Array(51 ... 63))
            let actions = Dictionary(uniqueKeysWithValues: result.events.map { ($0.id, $0.action) })
            guard case let .createTopic(created)? = actions[51], case let .deleteTopic(removed)? = actions[52],
                  case let .editTopic(previous, updated)? = actions[53], case let .pinTopic(before, pinned)? = actions[54],
                  case let .pinTopic(unclear, unpinned)? = actions[55] else {
                return XCTFail("Unexpected topic actions")
            }
            XCTAssertEqual(created.title, "Questions")
            XCTAssertEqual(created.iconColor, 0x44aa66)
            XCTAssertNil(created.icon)
            XCTAssertEqual(removed.title, "")
            XCTAssertEqual(removed.iconColor, 0)
            XCTAssertFalse(previous.isClosed)
            XCTAssertFalse(previous.isHidden)
            XCTAssertEqual(previous.info.title, "Questions")
            XCTAssertTrue(updated.isClosed)
            XCTAssertTrue(updated.isHidden)
            XCTAssertEqual(updated.info.title, "Staff")
            XCTAssertEqual(updated.info.icon, 777)
            XCTAssertNil(before)
            XCTAssertEqual(pinned?.title, "Staff")
            XCTAssertEqual(unclear?.title, "")
            XCTAssertNil(unpinned)
            guard case .toggleForum(isForum: true)? = actions[56], case .toggleAntiSpam(isEnabled: false)? = actions[57],
                  case .toggleCopyProtection(true)? = actions[58], case .toggleAutoTranslation(false)? = actions[59],
                  case .toggleSignatureProfiles(true)? = actions[60], case .toggleInvites(false)? = actions[61],
                  case .toggleSignatures(true)? = actions[62], case .togglePreHistoryHidden(false)? = actions[63] else {
                return XCTFail("Unexpected decoded moderation settings")
            }
        }
    }

    private func loaded(_ context: ChannelAdminEventLogContext, after trigger: @escaping () -> Void) throws -> Snapshot {
        let signal = Signal<Snapshot, NoError> { subscriber in
            let subscription = (context.get() |> filter { snapshot in
                if case .load = snapshot.2 { return snapshot.3 }
                return false
            }).start(next: subscriber.putNext)
            trigger()
            return subscription
        } |> runOn(Queue.mainQueue())
        return try first(signal)
    }

    private func request(_ account: Account, _ peer: PeerId, max: Int64, min: Int64, limit: Int32 = 100,
                         q: String? = nil, filter: AdminLogEventsFlags? = nil, admins: [PeerId]? = nil) -> Signal<AdminLogEventsResult, ChannelAdminLogEventError> {
        channelAdminLogEvents(accountPeerId: account.peerId, postbox: account.postbox, network: account.network,
            peerId: peer, maxId: max, minId: min, limit: limit, query: q, filter: filter, admins: admins)
    }

    private func value(_ signal: Signal<AdminLogEventsResult, ChannelAdminLogEventError>) throws -> AdminLogEventsResult {
        let result = try first(signal |> map(Optional.some) |> `catch` { _ -> Signal<AdminLogEventsResult?, NoError> in .single(nil) })
        return try XCTUnwrap(result)
    }

    private func emissions(_ signal: Signal<AdminLogEventsResult, ChannelAdminLogEventError>) throws -> Int {
        let count = Atomic<Int>(value: 0)
        XCTAssertTrue(try terminal(signal |> beforeNext { _ in _ = count.modify { $0 + 1 } }))
        return count.with { $0 }
    }

    private func seed(_ peers: [Peer], in account: Account) throws {
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
        })
    }

    private func channelId(_ id: Int64) -> PeerId {
        PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id))
    }

    private func fixtureChannel(_ id: Int64) -> TelegramChannel {
        TelegramChannel(
            id: channelId(id), accessHash: .personal(id + 1000), title: "Original \(id)", username: nil,
            photo: [], creationDate: 12, version: 0, participationStatus: .member, info: .group(.init(flags: [])),
            flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil,
            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
            verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil
        )
    }

    private func inputChannel(_ id: Int64) -> Data {
        wireWords(0xf35aec28) + wireLong(id) + wireLong(id + 1000)
    }

    private func inputUser(_ id: Int64) -> Data {
        wireWords(0xf21158c6) + wireLong(id) + wireLong(id + 1000)
    }

    private func bounds(_ max: Int64, _ min: Int64, _ limit: UInt32 = 100) -> Data {
        wireLong(max) + wireLong(min) + wireWords(limit)
    }

    private func channelWire(_ id: Int64, title: String) -> Data {
        wireWords(0x7ad15240, 0x2100, 0) + wireLong(id) + wireLong(id + 1000) + tlText(title) + wireWords(0x37c1011c, 12)
    }

    private func userWire(_ id: Int64, firstName: String) -> Data {
        wireWords(0xb1b8cc83, 3, 0) + wireLong(id) + wireLong(id + 1000) + tlText(firstName)
    }

    private func event(_ id: Int64, at time: UInt32, actor: Int64 = 9, action: Data) -> Data {
        wireWords(0x1fad68cd) + wireLong(id) + wireWords(time) + wireLong(actor) + action
    }

    private func message(_ id: UInt32, channel: Int64, text: String, reply: UInt32? = nil) -> Data {
        let header = wireWords(0xf901a47e, reply == nil ? 256 : 264, 0, id, 0x59511722) + wireLong(9)
            + wireWords(0xa2a5371e) + wireLong(channel)
        let replyHeader = reply.map { wireWords(0xddb5ab75, 16, $0) } ?? Data()
        return header + replyHeader + wireWords(46) + tlText(text)
    }

    private func participant(_ id: Int64, date: UInt32, subscription: UInt32? = nil, rank: String? = nil) -> Data {
        let flags: UInt32 = (subscription == nil ? 0 : 1) + (rank == nil ? 0 : 4)
        return wireWords(0x1bd54456, flags) + wireLong(id) + wireWords(date)
            + (subscription.map { wireWords($0) } ?? Data()) + (rank.map(tlText) ?? Data())
    }

    private func forumTopic(channel: Int64, title: String, flags: UInt32, icon: Int64?) -> Data {
        let prefix = wireWords(0xfcdad815, flags, 21, 97, 0xa2a5371e) + wireLong(channel)
        let metadata = tlText(title) + wireWords(0x44aa66) + (icon.map(wireLong) ?? Data())
        let counts = wireWords(25, 24, 23, 2, 0, 0, 0, 0x59511722)
        return prefix + metadata + counts + wireLong(9) + wireWords(0x99622c0c, 0)
    }

    private func page(_ events: [Data], chats: [Data] = [], users: [Data] = []) -> Data {
        wireWords(0xed8af74d) + wireVector(events) + wireVector(chats) + wireVector(users)
    }

    private func tlText(_ value: String) -> Data {
        let bytes = Data(value.utf8)
        return Data([UInt8(bytes.count)]) + bytes + Data(count: (4 - (bytes.count + 1) % 4) % 4)
    }
}
