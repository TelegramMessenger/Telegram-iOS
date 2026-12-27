import Postbox
import XCTest
@testable import TelegramCore

final class EnqueueNetworkContracts: OfflineAccountCase {
    func testScheduledAndOnlineDeliveryUseDistinctNamespacesAndPreserveReportFlags() throws {
        try withAccount { account, _ in
            let peer = PeerId(11)
            try seedUsers([1000, 11], in: account)
            let initialFlags: PeerStatusSettings.Flags = [.canReport, .canBlock, .canAddContact]
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [peer], update: { _, _ in
                    CachedUserData().withUpdatedPeerStatusSettings(PeerStatusSettings(flags: initialFlags))
                        .withUpdatedAutoremoveTimeout(.known(.init(peerValue: 60)))
                })
            })

            let scheduled = try enqueue([outgoing("Scheduled", attributes: [
                OutgoingScheduleInfoMessageAttribute(scheduleTime: 2_100_000_000, repeatPeriod: 1800)
            ])], to: peer, account: account)[0]
            XCTAssertEqual(scheduled.id.namespace, Namespaces.Message.ScheduledLocal)
            XCTAssertEqual(scheduled.timestamp, 2_100_000_000)
            XCTAssertEqual(attribute(OutgoingScheduleInfoMessageAttribute.self, in: scheduled)?.repeatPeriod, 1800)
            XCTAssertNil(attribute(AutoremoveTimeoutMessageAttribute.self, in: scheduled))
            XCTAssertEqual(try reportFlags(peer, account: account), initialFlags)

            let waiting = try enqueue([outgoing("Wait for presence", attributes: [
                OutgoingScheduleInfoMessageAttribute(scheduleTime: scheduleWhenOnlineTimestamp, repeatPeriod: nil)
            ])], to: peer, account: account)[0]
            XCTAssertEqual(waiting.id.namespace, Namespaces.Message.ScheduledLocal)
            XCTAssertEqual(waiting.timestamp, scheduleWhenOnlineTimestamp)

            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerPresencesInternal(presences: [peer: TelegramUserPresence(status: .present(until: .max), lastActivity: 7200)], merge: { _, new in new })
            })
            let sent = try enqueue([
                outgoing("Send while online", attributes: [OutgoingScheduleInfoMessageAttribute(scheduleTime: scheduleWhenOnlineTimestamp, repeatPeriod: nil)]),
                outgoing("Hi #garden", attributes: [
                    TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 3..<10, type: .Hashtag)]),
                    AutoremoveTimeoutMessageAttribute(timeout: 5, countdownBeginTime: 10)
                ], correlation: 41),
                outgoing("Saved answer", attributes: [OutgoingQuickReplyMessageAttribute(shortcut: "hello")])
            ], to: peer, account: account)

            XCTAssertEqual(sent.map(\.id.namespace), [Namespaces.Message.Local, Namespaces.Message.Local, Namespaces.Message.QuickReplyLocal])
            XCTAssertNil(attribute(OutgoingScheduleInfoMessageAttribute.self, in: sent[0]))
            XCTAssertNil(attribute(AutoremoveTimeoutMessageAttribute.self, in: sent[0]))
            XCTAssertEqual(try reportFlags(peer, account: account), [.canAddContact])
            XCTAssertEqual(attribute(AutoclearTimeoutMessageAttribute.self, in: sent[1])?.timeout, 5)
            XCTAssertNil(attribute(AutoclearTimeoutMessageAttribute.self, in: sent[1])?.countdownBeginTime)
            XCTAssertEqual(attribute(AutoremoveTimeoutMessageAttribute.self, in: sent[1])?.timeout, 60)
            XCTAssertEqual(attribute(OutgoingMessageInfoAttribute.self, in: sent[1])?.correlationId, 41)
            XCTAssertEqual(try first(_internal_recentlyUsedHashtags(postbox: account.postbox)), ["garden"])
            XCTAssertEqual(sent[2].timestamp, 0)
            XCTAssertEqual(attribute(OutgoingQuickReplyMessageAttribute.self, in: sent[2])?.shortcut, "hello")
        }
    }

    func testCrossPeerRepliesStoreDisplayQuotesAndKeepRequestedQuotesAndStoryIds() throws {
        try withAccount { account, _ in
            let source = PeerId(21)
            let destination = PeerId(22)
            try seedUsers([1000, 21, 22], in: account)
            let flat = MessageId(peerId: source, namespace: Namespaces.Message.Cloud, id: 81)
            let rich = MessageId(peerId: source, namespace: Namespaces.Message.Cloud, id: 82)
            let retained = MessageTextEntity(range: 0..<2, type: .Bold)
            let page = InstantPage(blocks: [.paragraph(.italic(.plain("Quoted title")))], media: [:], isComplete: true, rtl: false, url: "", views: nil)
            try store([
                stored(flat, author: source, text: "Hi link", attributes: [TextEntitiesMessageAttribute(entities: [retained, MessageTextEntity(range: 3..<7, type: .Url)])], media: [image(300)]),
                stored(rich, author: source, text: "", attributes: [RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)])
            ], account: account)
            let explicit = EngineMessageReplyQuote(text: "Hi", offset: 0, entities: [retained], media: nil)
            let story = StoryId(peerId: source, id: 60)

            let messages = try enqueue([
                outgoing("Flat", reply: .init(messageId: flat, quote: nil, innerSubject: .todoItem(7))),
                outgoing("Rich", reply: .init(messageId: rich, quote: nil, innerSubject: nil)),
                outgoing("Selected", reply: .init(messageId: flat, quote: explicit, innerSubject: .pollOption(Data([3]))), story: story)
            ], to: destination, account: account)

            let flatReply = try XCTUnwrap(attribute(ReplyMessageAttribute.self, in: messages[0]))
            XCTAssertEqual(flatReply.messageId, flat)
            XCTAssertEqual(flatReply.quote?.text, "Hi link")
            XCTAssertEqual(flatReply.quote?.entities, [retained])
            XCTAssertEqual((flatReply.quote?.media as? TelegramMediaImage)?.imageId.id, 300)
            XCTAssertEqual(flatReply.innerSubject, .todoItem(7))
            XCTAssertFalse(flatReply.isQuote)
            let richReply = try XCTUnwrap(attribute(ReplyMessageAttribute.self, in: messages[1]))
            XCTAssertEqual(richReply.quote?.text, "Quoted title")
            XCTAssertEqual(richReply.quote?.entities, [MessageTextEntity(range: 0..<12, type: .Italic)])
            XCTAssertFalse(richReply.isQuote)
            let selected = try XCTUnwrap(attribute(ReplyMessageAttribute.self, in: messages[2]))
            XCTAssertEqual(selected.quote, explicit)
            XCTAssertEqual(selected.innerSubject, .pollOption(Data([3])))
            XCTAssertTrue(selected.isQuote)
            XCTAssertEqual(attribute(ReplyStoryAttribute.self, in: messages[2])?.storyId, story)
        }
    }

    func testForwardAlbumsKeepLocalGroupingAndUseTheServerIdentityOfDeferredCopies() throws {
        try withAccount { account, _ in
            let source = PeerId(31)
            let destination = PeerId(32)
            try seedUsers([1000, 31, 32], in: account)
            let firstId = MessageId(peerId: source, namespace: Namespaces.Message.Cloud, id: 101)
            let secondId = MessageId(peerId: source, namespace: Namespaces.Message.Cloud, id: 102)
            let deferred = MessageId(peerId: source, namespace: Namespaces.Message.Local, id: 70)
            let copyOnly = MessageId(peerId: source, namespace: Namespaces.Message.Local, id: 71)
            let sourcePrice = PaidStarsMessageAttribute(stars: .init(value: 4, nanos: 0), postponeSending: true)
            let wire = CodableEntry(data: Data([1, 2]))
            let derived = DerivedDataMessageAttribute(data: ["dualRoundVideo": wire, "transcript": wire])
            try store([
                stored(firstId, author: source, text: "Photo caption", grouping: 988, attributes: [sourcePrice, derived], media: [image(301)]),
                stored(secondId, author: source, text: "Second title", grouping: 988),
                stored(deferred, author: source, text: "Already sent", attributes: [DeferredCloudIdMessageAttribute(id: 777, pts: nil)]),
                stored(copyOnly, author: source, text: "Send as copy", attributes: [sourcePrice, derived])
            ], account: account)
            let requestedPrice = PaidStarsMessageAttribute(stars: .init(value: 15, nanos: 0), postponeSending: false)

            let messages = try enqueue([
                .forward(source: firstId, threadId: nil, grouping: .auto, attributes: [requestedPrice, ForwardOptionsMessageAttribute(hideNames: true, hideCaptions: true), ForwardVideoTimestampAttribute(timestamp: 7)], correlationId: 33),
                .forward(source: secondId, threadId: nil, grouping: .auto, attributes: [], correlationId: nil),
                .forward(source: secondId, threadId: nil, grouping: .none, attributes: [], correlationId: nil),
                .forward(source: deferred, threadId: nil, grouping: .none, attributes: [], correlationId: nil),
                .forward(source: copyOnly, threadId: nil, grouping: .none, attributes: [], correlationId: nil)
            ], to: destination, account: account)

            XCTAssertEqual(messages.map(\.text), ["", "Second title", "Second title", "Already sent", "Send as copy"])
            let grouping = try XCTUnwrap(messages[0].groupingKey)
            XCTAssertEqual(messages[1].groupingKey, grouping)
            XCTAssertNil(messages[2].groupingKey)
            XCTAssertNil(messages[0].forwardInfo)
            XCTAssertEqual(messages[1].forwardInfo?.author?.id, source)
            XCTAssertEqual(messages[0].media.first?.id, MediaId(namespace: Namespaces.Media.CloudImage, id: 301))
            XCTAssertEqual(messages[0].attributes.compactMap { $0 as? PaidStarsMessageAttribute }, [requestedPrice])
            XCTAssertEqual(attribute(ForwardVideoTimestampAttribute.self, in: messages[0])?.timestamp, 7)
            XCTAssertEqual(attribute(OutgoingMessageInfoAttribute.self, in: messages[0])?.correlationId, 33)
            XCTAssertEqual(attribute(ForwardSourceInfoAttribute.self, in: messages[3])?.messageId, MessageId(peerId: source, namespace: Namespaces.Message.Cloud, id: 777))
            XCTAssertNil(attribute(ForwardSourceInfoAttribute.self, in: messages[4]))
            XCTAssertNil(attribute(PaidStarsMessageAttribute.self, in: messages[4]))
            XCTAssertEqual(attribute(DerivedDataMessageAttribute.self, in: messages[4])?.data, ["dualRoundVideo": wire])

            let saved = try enqueue([.forward(source: secondId, threadId: nil, grouping: .none, attributes: [], correlationId: nil)], to: account.peerId, account: account)[0]
            XCTAssertEqual(attribute(SourceReferenceMessageAttribute.self, in: saved)?.messageId, secondId)
        }
    }

    func testResendReplacesFailedLocalMessageAndRecomputesChatTimerAndPayment() throws {
        try withAccount { account, _ in
            let peer = PeerId(41)
            try seedUsers([1000, 41], in: account)
            let failed = MessageId(peerId: peer, namespace: Namespaces.Message.Local, id: 90)
            let incoming = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 91)
            let story = StoryId(peerId: peer, id: 17)
            let countdownBeginTime: Int32 = .max - 8
            try store([
                stored(failed, author: account.peerId, text: "Retry me", grouping: 42, flags: [.Failed], attributes: [
                    AutoclearTimeoutMessageAttribute(timeout: 8, countdownBeginTime: countdownBeginTime),
                    AutoremoveTimeoutMessageAttribute(timeout: 60, countdownBeginTime: nil),
                    PaidStarsMessageAttribute(stars: .init(value: 9, nanos: 0), postponeSending: true),
                    ReplyStoryAttribute(storyId: story)
                ]),
                stored(incoming, author: peer, text: "Leave incoming alone")
            ], account: account)
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [peer], update: { _, _ in
                    CachedUserData().withUpdatedAutoremoveTimeout(.known(.init(peerValue: 90)))
                })
            })
            let original = try first(account.postbox.transaction { $0.getMessage(failed) })
            let originalTimer = try XCTUnwrap(original.flatMap { attribute(AutoclearTimeoutMessageAttribute.self, in: $0) })
            XCTAssertEqual(originalTimer.countdownBeginTime, countdownBeginTime)

            XCTAssertTrue(try terminal(resendMessages(account: account, messageIds: [failed, incoming])))
            let result = try first(account.postbox.transaction { transaction in
                let replacement = transaction.getTopPeerMessageIndex(peerId: peer, namespace: Namespaces.Message.Local)
                    .flatMap { transaction.getMessage($0.id) }
                return (transaction.getMessage(failed), transaction.getMessage(incoming), replacement)
            })

            XCTAssertNil(result.0)
            XCTAssertEqual(result.1?.text, "Leave incoming alone")
            let new = try XCTUnwrap(result.2)
            XCTAssertNotEqual(new.id, failed)
            XCTAssertEqual(new.text, "Retry me")
            XCTAssertEqual(new.groupingKey, 42)
            XCTAssertEqual(attribute(ReplyStoryAttribute.self, in: new)?.storyId, story)
            XCTAssertEqual(attribute(AutoclearTimeoutMessageAttribute.self, in: new)?.timeout, 8)
            XCTAssertNil(attribute(AutoclearTimeoutMessageAttribute.self, in: new)?.countdownBeginTime)
            XCTAssertEqual(attribute(AutoremoveTimeoutMessageAttribute.self, in: new)?.timeout, 90)
            XCTAssertNil(attribute(PaidStarsMessageAttribute.self, in: new))
        }
    }

    func testEphemeralAndMissingTargetsKeepBatchOrderAndOnlyPersistRoutableMessages() throws {
        try withAccount { account, _ in
            let peer = PeerId(51)
            let bot = PeerId(52)
            try seedUsers([1000, 51, 52], in: account)
            let absent = MessageId(peerId: peer, namespace: Namespaces.Message.EphemeralLocal, id: 99)
            let ephemeral = EphemeralOutgoingMessageAttribute(botPeerId: bot, randomId: 0, state: .sending)
            let ids = try first(enqueueMessages(account: account, peerId: peer, messages: [
                outgoing("Unroutable reply", reply: .init(messageId: absent, quote: nil, innerSubject: nil)),
                outgoing("Ordinary message"),
                outgoing("Only the bot", attributes: [ephemeral, OutgoingQuickReplyMessageAttribute(shortcut: "removed"), MediaSpoilerMessageAttribute()], thread: 23, correlation: 77)
            ]))

            XCTAssertEqual(ids.count, 3)
            XCTAssertNil(ids[0])
            let normal = try XCTUnwrap(ids[1])
            let botOnly = try XCTUnwrap(ids[2])
            XCTAssertEqual(normal.namespace, Namespaces.Message.Local)
            XCTAssertEqual(botOnly.namespace, Namespaces.Message.EphemeralLocal)
            let rows = try first(account.postbox.transaction { ($0.getMessage(normal), $0.getMessage(botOnly)) })
            XCTAssertEqual(rows.0?.text, "Ordinary message")
            let row = try XCTUnwrap(rows.1)
            XCTAssertEqual(row.text, "Only the bot")
            XCTAssertEqual(row.threadId, 23)
            XCTAssertNil(attribute(OutgoingQuickReplyMessageAttribute.self, in: row))
            XCTAssertNotNil(attribute(MediaSpoilerMessageAttribute.self, in: row))
            let storedEphemeral = try XCTUnwrap(attribute(EphemeralOutgoingMessageAttribute.self, in: row))
            XCTAssertEqual(storedEphemeral.botPeerId, bot)
            XCTAssertNotEqual(storedEphemeral.randomId, 0)
            XCTAssertEqual(attribute(OutgoingMessageInfoAttribute.self, in: row)?.uniqueId, storedEphemeral.randomId)
            XCTAssertEqual(attribute(OutgoingMessageInfoAttribute.self, in: row)?.correlationId, 77)
            XCTAssertFalse(storedEphemeral.isWelcomeTemplate)
        }
    }

    func testWelcomeTemplateIsIncomingAndRejectsForwardEntries() throws {
        try withAccount { account, _ in
            let id = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(61))
            let group = TelegramGroup(id: id, title: "Welcome fixture", photo: [], participantCount: 2, role: .creator(rank: nil), membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 1)
            try seedUsers([1000], in: account)
            _ = try first(account.postbox.transaction { transaction in
                updatePeersCustom(transaction: transaction, peers: [group], update: { _, new in new })
            })
            let source = MessageId(peerId: id, namespace: Namespaces.Message.Cloud, id: 21)
            let ids = try first(enqueueWelcomeMessages(account: account, peerId: id, messages: [
                .forward(source: source, threadId: nil, grouping: .none, attributes: [], correlationId: nil),
                outgoing("Welcome", grouping: 13, correlation: 18)
            ]))

            XCTAssertEqual(ids.count, 2)
            XCTAssertNil(ids[0])
            let local = try XCTUnwrap(ids[1])
            XCTAssertEqual(local.namespace, Namespaces.Message.WelcomeMessageLocal)
            let value = try first(account.postbox.transaction { $0.getMessage(local) })
            let message = try XCTUnwrap(value)
            XCTAssertEqual(message.author?.id, id)
            XCTAssertEqual(message.text, "Welcome")
            XCTAssertTrue(message.flags.contains(.Incoming))
            XCTAssertNil(message.groupingKey)
            XCTAssertEqual(attribute(OutgoingMessageInfoAttribute.self, in: message)?.correlationId, 18)
            let marker = try XCTUnwrap(attribute(EphemeralOutgoingMessageAttribute.self, in: message))
            XCTAssertEqual(marker.botPeerId, id)
            XCTAssertTrue(marker.isWelcomeTemplate)
        }
    }

    func testBroadcastAuthorAndSignatureFollowProfileSettingsAndScheduledCounts() throws {
        try withAccount { account, _ in
            let alternate = PeerId(72)
            let plain = channel(73, info: .broadcast(.init(flags: [.messagesShouldHaveSignatures])))
            let profiled = channel(74, info: .broadcast(.init(flags: [.messagesShouldHaveSignatures, .messagesShouldHaveProfiles])))
            try seedUsers([1000, 72], in: account)
            _ = try first(account.postbox.transaction { transaction in
                updatePeersCustom(transaction: transaction, peers: [plain, profiled], update: { _, new in new })
            })
            let alias = SendAsMessageAttribute(peerId: alternate)

            let plainPosts = try enqueue([
                outgoing("Default"), outgoing("Alias", attributes: [alias]),
                outgoing("As channel", attributes: [SendAsMessageAttribute(peerId: plain.id)])
            ], to: plain.id, account: account)
            XCTAssertEqual(plainPosts.map { $0.author?.id }, [plain.id, plain.id, plain.id])
            XCTAssertEqual(plainPosts.map { attribute(AuthorSignatureMessageAttribute.self, in: $0)?.signature }, ["Fixture 1000", "Fixture 72", nil])
            XCTAssertEqual(plainPosts.map { attribute(ViewCountMessageAttribute.self, in: $0)?.count }, [1, 1, 1])

            let profiledPosts = try enqueue([
                outgoing("Default profile"), outgoing("Alias profile", attributes: [alias]),
                outgoing("Scheduled alias", attributes: [alias, OutgoingScheduleInfoMessageAttribute(scheduleTime: 2_100_000_200, repeatPeriod: nil)])
            ], to: profiled.id, account: account)
            XCTAssertEqual(profiledPosts.map { $0.author?.id }, [account.peerId, alternate, alternate])
            XCTAssertEqual(profiledPosts.map { attribute(AuthorSignatureMessageAttribute.self, in: $0)?.signature }, ["Fixture 1000", "Fixture 72", "Fixture 72"])
            XCTAssertEqual(profiledPosts.map { attribute(ViewCountMessageAttribute.self, in: $0)?.count }, [1, 1, nil])
            XCTAssertEqual(profiledPosts[2].id.namespace, Namespaces.Message.ScheduledLocal)
        }
    }

    func testForumEnqueueDefaultsToGeneralAndKeepsAnExplicitDestinationThread() throws {
        try withAccount { account, _ in
            let forum = channel(81, info: .group(.init(flags: [])), flags: [.isForum])
            let author = PeerId(82)
            try seedUsers([1000, 82], in: account)
            _ = try first(account.postbox.transaction { transaction in
                updatePeersCustom(transaction: transaction, peers: [forum], update: { _, new in new })
            })
            let anchor = MessageId(peerId: forum.id, namespace: Namespaces.Message.Cloud, id: 78)
            try store([stored(anchor, author: author, text: "Thread source", thread: 33)], account: account)
            let reply = EngineMessageReplySubject(messageId: anchor, quote: nil, innerSubject: nil)

            let messages = try enqueue([
                outgoing("General"), outgoing("Inherit source topic", reply: reply),
                outgoing("Explicit topic", thread: 45, reply: reply)
            ], to: forum.id, account: account)

            XCTAssertEqual(messages.map(\.threadId), [1, 33, 45])
            XCTAssertNil(attribute(ReplyMessageAttribute.self, in: messages[0]))
            for message in messages.dropFirst() {
                let storedReply = try XCTUnwrap(attribute(ReplyMessageAttribute.self, in: message))
                XCTAssertEqual(storedReply.threadMessageId, MessageId(peerId: forum.id, namespace: Namespaces.Message.Cloud, id: 33))
                XCTAssertEqual(storedReply.messageId, anchor)
                XCTAssertNil(storedReply.quote)
            }
        }
    }

    private func enqueue(_ messages: [EnqueueMessage], to peer: PeerId, account: Account) throws -> [Message] {
        let enqueued = try first(enqueueMessages(account: account, peerId: peer, messages: messages))
        XCTAssertEqual(enqueued.count, messages.count)
        let ids = try enqueued.map { try XCTUnwrap($0) }
        let stored = try first(account.postbox.transaction { transaction in ids.map { transaction.getMessage($0) } })
        return try stored.map { try XCTUnwrap($0) }
    }

    private func store(_ messages: [StoreMessage], account: Account) throws {
        _ = try first(account.postbox.transaction { $0.addMessages(messages, location: .Random) })
    }

    private func reportFlags(_ peer: PeerId, account: Account) throws -> PeerStatusSettings.Flags? {
        return try first(account.postbox.transaction { ($0.getPeerCachedData(peerId: peer) as? CachedUserData)?.peerStatusSettings?.flags })
    }

    private func attribute<T: MessageAttribute>(_ type: T.Type, in message: Message) -> T? {
        return message.attributes.lazy.compactMap { $0 as? T }.first
    }

    private func outgoing(_ text: String, attributes: [MessageAttribute] = [], thread: Int64? = nil, reply: EngineMessageReplySubject? = nil, story: StoryId? = nil, grouping: Int64? = nil, correlation: Int64? = nil) -> EnqueueMessage {
        return .message(text: text, attributes: attributes, inlineStickers: [:], mediaReference: nil, threadId: thread, replyToMessageId: reply, replyToStoryId: story, localGroupingKey: grouping, correlationId: correlation, bubbleUpEmojiOrStickersets: [])
    }

    private func stored(_ id: MessageId, author: PeerId, text: String, grouping: Int64? = nil, thread: Int64? = nil, flags: StoreMessageFlags = [.Incoming], attributes: [MessageAttribute] = [], media: [Media] = []) -> StoreMessage {
        return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: grouping, threadId: thread,
                            timestamp: 7000, flags: flags, tags: [], globalTags: [], localTags: [], forwardInfo: nil,
                            authorId: author, text: text, attributes: attributes, media: media)
    }

    private func image(_ id: Int64) -> TelegramMediaImage {
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [],
                                  immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func channel(_ id: Int64, info: TelegramChannelInfo, flags: TelegramChannelFlags = []) -> TelegramChannel {
        return TelegramChannel(
            id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)),
            accessHash: .personal(id + 1000), title: "Channel \(id)", username: nil, photo: [], creationDate: 0,
            version: 0, participationStatus: .member, info: info, flags: flags, restrictionInfo: nil, adminRights: nil,
            bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil,
            backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
            approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
            linkedMonoforumId: nil
        )
    }
}
