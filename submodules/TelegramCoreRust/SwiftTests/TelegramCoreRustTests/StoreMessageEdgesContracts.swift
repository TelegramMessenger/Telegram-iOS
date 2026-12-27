import Foundation
import Postbox
import TelegramApi
import XCTest
@testable import TelegramCore

final class StoreMessageEdgesContracts: XCTestCase {
    func testMessageFlagsAndPaidDeliveryMetadataBecomeStoredAttributes() throws {
        let media = Api.MessageMedia.messageMediaDocument(.init(flags: 1565, document: self.voice(91), altDocuments: nil,
            videoCover: self.photo(92), videoTimestamp: 12, ttlSeconds: 25))
        let spoiler = Api.MessageEntity.messageEntitySpoiler(.init(offset: 1, length: 3))
        let factCheck = Api.FactCheck.factCheck(.init(flags: 2, country: "AE", text: self.text("Verified", entities: [spoiler]), hash: -8))
        let flags: Int32 = (1 << 4) | (1 << 5) | (1 << 13) | (1 << 18) | (1 << 19) | (1 << 21) | (1 << 24) | (1 << 26) | (1 << 27)
        let flags2: Int32 = (1 << 1) | (1 << 4) | (1 << 8) | (1 << 9)
        let api = self.message(flags: flags, flags2: flags2, from: self.user(12), peer: self.channel(81), media: media,
            entities: [spoiler], views: 800, forwards: 61, boosts: 3, rank: "Moderator", factCheck: factCheck, richMetadata: true)
        let stored = try self.stored(api)
        XCTAssertEqual(self.id(stored), self.messageId(self.channelId(81), 42))
        XCTAssertEqual(stored.authorId, PeerId(12))
        XCTAssertEqual(stored.timestamp, 7000)
        XCTAssertEqual(stored.threadId, 1)
        XCTAssertEqual(stored.groupingKey, 9_007_199_254_740_991)
        XCTAssertEqual(stored.text, "Message fixture")
        XCTAssertEqual(stored.flags, [.Incoming, .TopIndexable, .WasScheduled, .CountedAsIncoming, .CopyProtected, .IsForumTopic, .CanBeGroupedIntoFeed])
        XCTAssertEqual(stored.tags, [.pinned, .voiceOrInstantVideo])
        XCTAssertTrue(stored.globalTags.isEmpty)
        XCTAssertTrue(stored.localTags.isEmpty)
        let file = try XCTUnwrap(stored.media.first as? TelegramMediaFile)
        XCTAssertTrue(file.isVoice)
        XCTAssertEqual(file.fileId.id, 91)
        XCTAssertEqual(file.videoCover?.imageId.id, 92)
        XCTAssertEqual(self.attribute(stored, AutoclearTimeoutMessageAttribute.self)?.timeout, 25)
        XCTAssertEqual(self.attribute(stored, AutoremoveTimeoutMessageAttribute.self)?.countdownBeginTime, 7000)
        XCTAssertEqual(self.attribute(stored, AutoremoveTimeoutMessageAttribute.self)?.timeout, 3600)
        XCTAssertNotNil(self.attribute(stored, MediaSpoilerMessageAttribute.self))
        XCTAssertNotNil(self.attribute(stored, NonPremiumMessageAttribute.self))
        XCTAssertNotNil(self.attribute(stored, InvertMediaMessageAttribute.self))
        XCTAssertNotNil(self.attribute(stored, ContentRequiresValidationMessageAttribute.self))
        XCTAssertEqual(self.attribute(stored, PendingProcessingMessageAttribute.self)?.approximateCompletionTime, 7000)
        XCTAssertEqual(self.attribute(stored, ForwardVideoTimestampAttribute.self)?.timestamp, 12)
        XCTAssertEqual(self.attribute(stored, ConsumableContentMessageAttribute.self)?.consumed, false)
        XCTAssertEqual(self.attribute(stored, ConsumablePersonalMentionMessageAttribute.self)?.consumed, false)
        XCTAssertEqual(self.attribute(stored, NotificationInfoMessageAttribute.self)?.flags, [.personal, .muted, .automaticMessage])
        XCTAssertEqual(self.attribute(stored, ViewCountMessageAttribute.self)?.count, 800)
        XCTAssertEqual(self.attribute(stored, ForwardCountMessageAttribute.self)?.count, 61)
        XCTAssertEqual(self.attribute(stored, BoostCountMessageAttribute.self)?.count, 3)
        XCTAssertEqual(self.attribute(stored, ParticipantRankMessageAttribute.self)?.rank, "Moderator")
        XCTAssertEqual(self.attribute(stored, EditedMessageAttribute.self)?.isHidden, true)
        XCTAssertEqual(self.attribute(stored, EditedMessageAttribute.self)?.date, 7011)
        XCTAssertEqual(self.attribute(stored, AuthorSignatureMessageAttribute.self)?.signature, "Signature")
        XCTAssertEqual(self.attribute(stored, GuestChatMessageAttribute.self)?.peerId, PeerId(21))
        XCTAssertEqual(self.attribute(stored, InlineBotMessageAttribute.self)?.peerId, PeerId(22))
        XCTAssertEqual(self.attribute(stored, InlineBusinessBotMessageAttribute.self)?.peerId, PeerId(23))
        XCTAssertEqual(self.attribute(stored, ScheduledRepeatAttribute.self)?.repeatPeriod, 900)
        XCTAssertEqual(self.attribute(stored, SummarizationMessageAttribute.self)?.fromLang, "ar")
        XCTAssertEqual(self.attribute(stored, ReportDeliveryMessageAttribute.self)?.untilDate, 9001)
        XCTAssertEqual(self.attribute(stored, EffectMessageAttribute.self)?.id, 41)
        XCTAssertEqual(self.attribute(stored, PaidStarsMessageAttribute.self)?.stars, StarsAmount(value: 73, nanos: 0))
        XCTAssertEqual(self.attribute(stored, PublishedSuggestedPostMessageAttribute.self)?.currency, .stars)
        let fact = try XCTUnwrap(self.attribute(stored, FactCheckMessageAttribute.self))
        XCTAssertEqual(fact.hash, -8)
        XCTAssertEqual(fact.content, .Loaded(text: "Verified", entities: [.init(range: 1 ..< 4, type: .Spoiler)], country: "AE"))
    }

    func testThreadResolutionAndForwardReferencesPreserveSourcePeerOrder() throws {
        let peer = self.channel(81)
        let forward = Api.MessageFwdHeader.messageFwdHeader(.init(flags: 3997, fromId: self.channel(30), fromName: nil, date: 99,
            channelPost: 51, postAuthor: "Source", savedFromPeer: self.group(31), savedFromMsgId: 52,
            savedFromId: self.user(32), savedFromName: "Original", savedDate: 100, psaType: nil))
        let reply = self.reply(flags: 3675, id: 53, peer: self.group(33), top: 54, quote: "Quote", todo: 7)
        let api = self.message(from: self.user(12), peer: peer, forward: forward, reply: reply)
        let result = try self.stored(api, forum: true)
        XCTAssertEqual(result.threadId, 54)
        let replyAttribute = try XCTUnwrap(self.attribute(result, ReplyMessageAttribute.self))
        XCTAssertEqual(replyAttribute.messageId, self.messageId(self.groupId(33), 53))
        XCTAssertEqual(replyAttribute.threadMessageId, self.messageId(self.channelId(81), 54))
        XCTAssertEqual(replyAttribute.isQuote, true)
        XCTAssertEqual(replyAttribute.quote?.text, "Quote")
        XCTAssertEqual(replyAttribute.innerSubject, .todoItem(7))
        XCTAssertEqual(result.forwardInfo?.authorId, self.channelId(30))
        XCTAssertEqual(result.forwardInfo?.sourceMessageId, self.messageId(self.channelId(30), 51))
        XCTAssertEqual(result.forwardInfo?.date, 99)
        XCTAssertEqual(result.forwardInfo?.authorSignature, "Source")
        XCTAssertEqual(result.forwardInfo?.flags, [.isImported])
        XCTAssertEqual(self.attribute(result, SourceReferenceMessageAttribute.self)?.messageId, self.messageId(self.groupId(31), 52))
        let author = try XCTUnwrap(self.attribute(result, SourceAuthorInfoMessageAttribute.self))
        XCTAssertEqual(author.originalAuthor, PeerId(32))
        XCTAssertEqual(author.originalAuthorName, "Original")
        XCTAssertEqual(author.orignalDate, 100)
        XCTAssertTrue(author.originalOutgoing)

        XCTAssertEqual(apiMessagePeerId(api), self.channelId(81))
        XCTAssertEqual(apiMessagePeerIds(api), [self.channelId(81), PeerId(12), self.channelId(30), self.groupId(31), PeerId(32)])
        let references = try XCTUnwrap(apiMessageAssociatedMessageIds(api))
        XCTAssertEqual(references.replyIds.targetIdsBySourceId, [self.messageId(self.groupId(33), 53): self.messageId(self.channelId(81), 42)])
        XCTAssertTrue(references.generalIds.isEmpty)
        let nonTopic = self.message(peer: peer, reply: self.reply(flags: 16, id: 72))
        XCTAssertEqual(try self.stored(nonTopic, forum: true).threadId, 1)
        XCTAssertEqual(try self.stored(nonTopic, forum: false).threadId, 72)
        let userTopic = self.message(peer: self.user(18), reply: self.reply(flags: 24, id: 73))
        XCTAssertEqual(try self.stored(userTopic, forum: true).threadId, 73)
        XCTAssertNil(try self.stored(userTopic, forum: false).threadId)
    }

    func testQuickReplySuppressesServerCountersAndContactMediaKeepsMentions() throws {
        let media = Api.MessageMedia.messageMediaContact(.init(phoneNumber: "+100000", firstName: "Ada", lastName: "Fixture", vcard: "CARD", userId: 29))
        let reply = Api.MessageReplyHeader.messageReplyStoryHeader(.init(peer: self.user(33), storyId: 71))
        let replies = Api.MessageReplies.messageReplies(.init(flags: 15, replies: 300, repliesPts: 400, recentRepliers: [self.user(44)], channelId: 66, maxId: 720, readMaxId: 710))
        let mention = Api.MessageEntity.messageEntityMentionName(.init(offset: 0, length: 4, userId: 35))
        let api = self.message(from: self.user(14), peer: self.group(51), saved: self.channel(71), reply: reply, media: media, entities: [mention], views: 21, forwards: 11, replies: replies, boosts: 17, shortcut: 27)
        let result = try self.stored(api)
        XCTAssertEqual(self.id(result), MessageId(peerId: self.groupId(51), namespace: Namespaces.Message.QuickReplyCloud, id: 42))
        XCTAssertEqual(result.threadId, 27)
        XCTAssertNil(self.attribute(result, ViewCountMessageAttribute.self))
        XCTAssertNil(self.attribute(result, ForwardCountMessageAttribute.self))
        XCTAssertNil(self.attribute(result, ReplyThreadMessageAttribute.self))
        XCTAssertNil(self.attribute(result, BoostCountMessageAttribute.self))
        let contact = try XCTUnwrap(result.media.first as? TelegramMediaContact)
        XCTAssertEqual(contact.peerId, PeerId(29))
        XCTAssertEqual(contact.vCardData, "CARD")
        XCTAssertEqual(contact.firstName, "Ada")
        XCTAssertEqual(self.attribute(result, TextEntitiesMessageAttribute.self)?.entities, [.init(range: 0 ..< 4, type: .TextMention(peerId: PeerId(35)))])
        XCTAssertEqual(self.attribute(result, ReplyStoryAttribute.self)?.storyId, StoryId(peerId: PeerId(33), id: 71))
        XCTAssertEqual(apiMessagePeerIds(api), [self.groupId(51), PeerId(14), self.channelId(71), PeerId(29), PeerId(35), PeerId(33)])
        XCTAssertNil(apiMessageAssociatedMessageIds(api))
        let withoutEntities = try self.stored(self.message(media: media))
        XCTAssertNil(self.attribute(withoutEntities, TextEntitiesMessageAttribute.self))
        let regular = try self.stored(self.message(replies: replies))
        let thread = try XCTUnwrap(self.attribute(regular, ReplyThreadMessageAttribute.self))
        XCTAssertEqual(thread.count, 300)
        XCTAssertEqual(thread.latestUsers, [PeerId(44)])
        XCTAssertEqual(thread.commentsPeerId, self.channelId(66))
        XCTAssertEqual(thread.maxMessageId, 720)
        XCTAssertEqual(thread.maxReadMessageId, 710)
    }

    func testServiceActionsStoreThreadIdsAndDistinguishMissedIncomingCalls() throws {
        let call = Api.MessageAction.messageActionPhoneCall(.init(flags: 7, callId: 300, reason: .phoneCallDiscardReasonMissed, duration: 9))
        let incoming = try self.stored(self.service(flags: 16 | 512 | 8192 | 524288, action: call))
        XCTAssertEqual(incoming.flags, [.Incoming, .CanBeGroupedIntoFeed, .ReactionsArePossible])
        XCTAssertEqual(incoming.globalTags, [.Calls, .MissedCalls])
        XCTAssertEqual(self.attribute(incoming, NotificationInfoMessageAttribute.self)?.flags, [.personal, .muted])
        XCTAssertEqual(self.attribute(incoming, ConsumablePersonalMentionMessageAttribute.self)?.consumed, true)
        XCTAssertNotNil(self.attribute(incoming, ContentRequiresValidationMessageAttribute.self))
        guard case let .phoneCall(id, reason, duration, video)? = (incoming.media.first as? TelegramMediaAction)?.action else {
            return XCTFail("Expected phone-call action")
        }
        XCTAssertEqual(id, 300)
        XCTAssertEqual(reason, .missed)
        XCTAssertEqual(duration, 9)
        XCTAssertTrue(video)
        let outgoing = try self.stored(self.service(flags: 2, action: call))
        XCTAssertEqual(outgoing.globalTags, [.Calls])
        XCTAssertFalse(outgoing.flags.contains(.Incoming))

        let conference = Api.MessageAction.messageActionConferenceCall(.init(flags: 29, callId: 73, duration: 11, otherParticipants: [self.user(37), self.group(38)]))
        let conferenceApi = self.service(from: self.user(12), peer: self.channel(81), action: conference)
        let conferenceResult = try self.stored(conferenceApi)
        XCTAssertEqual(conferenceResult.globalTags, [.Calls, .MissedCalls])
        XCTAssertEqual(apiMessagePeerIds(conferenceApi), [self.channelId(81), PeerId(12), PeerId(37), self.groupId(38)])

        let edit = Api.MessageAction.messageActionTopicEdit(.init(flags: 5, title: "Renamed", iconEmojiId: nil, closed: .boolTrue, hidden: nil))
        let topicApi = self.service(peer: self.channel(81), reply: self.reply(flags: 19, id: 98, peer: self.group(39), top: 12), action: edit)
        let updated = try self.stored(topicApi, forum: true)
        XCTAssertEqual(updated.threadId, 98)
        let reply = try XCTUnwrap(self.attribute(updated, ReplyMessageAttribute.self))
        XCTAssertEqual(reply.threadMessageId, self.messageId(self.groupId(39), 12))
        guard case .topicEdited? = (updated.media.first as? TelegramMediaAction)?.action else {
            return XCTFail("Expected topic-edit action")
        }
        let created = try self.stored(self.service(peer: self.channel(81), action: .messageActionTopicCreate(.init(flags: 0, title: "New", iconColor: 0x134567, iconEmojiId: nil))))
        XCTAssertEqual(created.threadId, 43)
        let managed = self.service(from: self.user(12), peer: self.user(15), action: .messageActionManagedBotCreated(.init(botId: 22)))
        XCTAssertEqual(apiMessagePeerIds(managed), [PeerId(15), PeerId(12), PeerId(22)])
        XCTAssertNil(StoreMessage(apiMessage: .messageEmpty(.init(flags: 0, id: 88, peerId: nil)), accountPeerId: PeerId(1000), peerIsForum: false))
    }

    func testEphemeralWelcomeAnchorAndExplicitNamespaceHaveDistinctStorageRules() throws {
        let picture = Api.MessageMedia.messageMediaPhoto(.init(flags: 13, photo: self.photo(100), ttlSeconds: 7, video: nil))
        let reply = self.reply(flags: 8240, id: 77, quote: "Transient")
        let anchored = self.ephemeral(flags: 0x1ace, peer: self.group(50), media: picture, reply: reply, anchor: 71)
        let first = try XCTUnwrap(StoreMessage(apiEphemeralMessage: anchored))
        XCTAssertEqual(self.id(first), MessageId(peerId: self.groupId(50), namespace: Namespaces.Message.EphemeralAnchored, id: 62))
        XCTAssertEqual(first.threadId, 35)
        XCTAssertEqual(first.timestamp, 8001)
        XCTAssertEqual(first.authorId, PeerId(16))
        XCTAssertEqual(first.flags, [.Incoming])
        XCTAssertTrue(first.tags.isEmpty)
        let ephemeral = try XCTUnwrap(self.attribute(first, EphemeralMessageAttribute.self))
        XCTAssertEqual(ephemeral.receiverId, 18)
        XCTAssertFalse(ephemeral.isWelcomeTemplate)
        XCTAssertTrue(ephemeral.isForwardingDisabled)
        XCTAssertEqual(ephemeral.anchorMessageId, self.messageId(self.groupId(50), 71))
        XCTAssertEqual(self.attribute(first, AutoclearTimeoutMessageAttribute.self)?.timeout, 7)
        XCTAssertNotNil(self.attribute(first, MediaSpoilerMessageAttribute.self))
        XCTAssertNotNil(self.attribute(first, InvertMediaMessageAttribute.self))
        XCTAssertEqual(self.attribute(first, ReplyMessageAttribute.self)?.messageId, MessageId(peerId: self.groupId(50), namespace: Namespaces.Message.EphemeralLocal, id: 77))
        XCTAssertEqual(apiEphemeralMessagePeerIds(anchored), [self.groupId(50)])

        let welcome = self.ephemeral(flags: 0xa21, peer: self.channel(61), anchor: 72)
        let template = try XCTUnwrap(StoreMessage(apiEphemeralMessage: welcome))
        XCTAssertEqual(self.id(template), MessageId(peerId: self.channelId(61), namespace: Namespaces.Message.WelcomeMessageCloud, id: 62))
        XCTAssertEqual(template.authorId, self.channelId(61))
        XCTAssertEqual(template.timestamp, 8001)
        XCTAssertEqual(template.flags, [.Incoming])
        XCTAssertEqual(self.attribute(template, EphemeralMessageAttribute.self)?.isWelcomeTemplate, true)
        XCTAssertNil(self.attribute(template, EphemeralMessageAttribute.self)?.anchorMessageId)
        XCTAssertNil(StoreMessage(apiEphemeralMessage: self.ephemeral(flags: 32)))
        let outgoing = self.ephemeral(flags: 1)
        let local = try XCTUnwrap(StoreMessage(apiEphemeralMessage: outgoing))
        XCTAssertEqual(self.id(local), MessageId(peerId: PeerId(18), namespace: Namespaces.Message.EphemeralLocal, id: 62))
        XCTAssertEqual(local.timestamp, 8000)
        XCTAssertTrue(local.flags.isEmpty)
        let override = try XCTUnwrap(StoreMessage(apiEphemeralMessage: outgoing, namespace: Namespaces.Message.Local))
        XCTAssertEqual(self.id(override)?.namespace, Namespaces.Message.Local)
    }

    func testMediaConversionPreservesExpiryLocationsInvoiceAndStreamIdentifiers() throws {
        let peer = self.groupId(15)
        let expired: [(Api.MessageMedia, TelegramMediaExpiredContentData)] = [
            (.messageMediaPhoto(.init(flags: 0, photo: nil, ttlSeconds: nil, video: nil)), .image),
            (self.emptyDocumentMedia(flags: 0), .file),
            (self.emptyDocumentMedia(flags: 128), .videoMessage),
            (self.emptyDocumentMedia(flags: 256), .voiceMessage)
        ]
        for (input, expected) in expired {
            let result = textMediaAndExpirationTimerFromApiMedia(input, peer)
            XCTAssertEqual((result.media as? TelegramMediaExpiredContent)?.data, expected)
            XCTAssertNil(result.expirationTimer)
            XCTAssertNil(result.hasSpoiler)
        }
        XCTAssertNil(textMediaAndExpirationTimerFromApiMedia(nil, peer).media)
        XCTAssertNil(textMediaAndExpirationTimerFromApiMedia(.messageMediaEmpty, peer).media)
        XCTAssertTrue(textMediaAndExpirationTimerFromApiMedia(.messageMediaUnsupported, peer).media is TelegramMediaUnsupported)
        let geo = Api.GeoPoint.geoPoint(.init(flags: 1, long: -55.25, lat: 24.5, accessHash: 100, accuracyRadius: 10))
        let live = Api.MessageMedia.messageMediaGeoLive(.init(flags: 3, geo: geo, heading: 91, period: 600, proximityNotificationRadius: 50))
        let liveMessage = try self.stored(self.message(media: live))
        let map = try XCTUnwrap(liveMessage.media.first as? TelegramMediaMap)
        XCTAssertEqual(map.latitude, 24.5)
        XCTAssertEqual(map.longitude, -55.25)
        XCTAssertEqual(map.heading, 91)
        XCTAssertEqual(map.accuracyRadius, 10)
        XCTAssertEqual(map.liveBroadcastingTimeout, 600)
        XCTAssertEqual(map.liveProximityNotificationRadius, 50)
        XCTAssertEqual(liveMessage.tags, [.liveLocation])
        XCTAssertNil(self.attribute(liveMessage, TextEntitiesMessageAttribute.self))
        let venue = Api.MessageMedia.messageMediaVenue(.init(geo: geo, title: "Cafe", address: "Street", provider: "offline", venueId: "cafe-1", venueType: "branch"))
        let location = try XCTUnwrap(textMediaAndExpirationTimerFromApiMedia(venue, peer).media as? TelegramMediaMap)
        XCTAssertEqual(location.venue?.title, "Cafe")
        XCTAssertEqual(location.venue?.type, "branch")
        XCTAssertNil(location.liveBroadcastingTimeout)

        let preview = Api.MessageExtendedMedia.messageExtendedMediaPreview(.init(flags: 5, w: 19, h: 33, thumb: nil, videoDuration: 21))
        let invoice = Api.MessageMedia.messageMediaInvoice(.init(flags: 30, title: "Order", description: "Receipt", photo: nil, receiptMsgId: 12, currency: "XTR", totalAmount: 9_007_199_254_740_993, startParam: "fixture", extendedMedia: preview))
        let bill = try XCTUnwrap(textMediaAndExpirationTimerFromApiMedia(invoice, peer).media as? TelegramMediaInvoice)
        XCTAssertEqual(bill.flags, [.isTest, .shippingAddressRequested])
        XCTAssertEqual(bill.receiptMessageId, self.messageId(peer, 12))
        XCTAssertEqual(bill.currency, "XTR")
        XCTAssertEqual(bill.totalAmount, 9_007_199_254_740_993)
        XCTAssertEqual(bill.startParam, "fixture")
        guard case let .preview(dimensions, _, duration)? = bill.extendedMedia else { return XCTFail("Expected invoice preview") }
        XCTAssertEqual(dimensions, PixelDimensions(width: 19, height: 33))
        XCTAssertEqual(duration, 21)
        let paid = Api.MessageMedia.messageMediaPaidMedia(.init(starsAmount: 41, extendedMedia: [preview, .messageExtendedMedia(.init(media: .messageMediaEmpty))]))
        let contents = try XCTUnwrap(textMediaAndExpirationTimerFromApiMedia(paid, peer).media as? TelegramMediaPaidContent)
        XCTAssertEqual(contents.amount, 41)
        XCTAssertEqual(contents.extendedMedia.count, 1)

        let stream = Api.MessageMedia.messageMediaVideoStream(.init(flags: 1, call: .inputGroupCall(.init(id: 80, accessHash: 90))))
        let parsedStream = try XCTUnwrap(textMediaAndExpirationTimerFromApiMedia(stream, peer).media as? TelegramMediaLiveStream)
        XCTAssertEqual(parsedStream.call, GroupCallReference(id: 80, accessHash: 90))
        XCTAssertEqual(parsedStream.kind, .rtmp)
        let rtc = Api.MessageMedia.messageMediaVideoStream(.init(flags: 0, call: .inputGroupCall(.init(id: 81, accessHash: 91))))
        XCTAssertEqual((textMediaAndExpirationTimerFromApiMedia(rtc, peer).media as? TelegramMediaLiveStream)?.kind, .rtc)
        let slug = Api.MessageMedia.messageMediaVideoStream(.init(flags: 0, call: .inputGroupCallSlug(.init(slug: "offline"))))
        XCTAssertNil(textMediaAndExpirationTimerFromApiMedia(slug, peer).media)
    }

    func testPollTodoAndGiveawayKeepServerFieldsAndNestedMedia() throws {
        let peer = self.groupId(15)
        let entity = Api.MessageEntity.messageEntityBold(.init(offset: 0, length: 3))
        let content = self.text("One", entities: [entity])
        let answer = Api.PollAnswer.pollAnswer(.init(flags: 0, text: content, option: Buffer(data: Data([7, 9])), media: nil, addedBy: nil, date: nil))
        let poll = Api.Poll.poll(.init(id: 201, flags: 8191, question: self.text("Pick", entities: [entity]), answers: [answer], closePeriod: 500, closeDate: 9500, countriesIso2: ["AE", "GB"], hash: -71))
        let results = Api.PollResults.pollResults(.init(flags: 196, results: nil, totalVoters: 91, recentVoters: nil, solution: nil, solutionEntities: nil, solutionMedia: nil))
        let story = Api.MessageMedia.messageMediaStory(.init(flags: 2, peer: self.user(41), id: 97, story: nil))
        let media = Api.MessageMedia.messageMediaPoll(.init(flags: 1, poll: poll, results: results, attachedMedia: story))
        let message = try self.stored(self.message(media: media))
        let stored = try XCTUnwrap(message.media.first as? TelegramMediaPoll)
        XCTAssertEqual(message.tags, [.polls])
        XCTAssertEqual(stored.pollId, MediaId(namespace: Namespaces.Media.CloudPoll, id: 201))
        XCTAssertEqual(stored.publicity, .public)
        XCTAssertEqual(stored.kind, .quiz(multipleAnswers: true))
        XCTAssertEqual(stored.text, "Pick")
        XCTAssertEqual(stored.textEntities, [.init(range: 0 ..< 3, type: .Bold)])
        XCTAssertEqual(stored.options.map(\.opaqueIdentifier), [Data([7, 9])])
        XCTAssertEqual(stored.options.map(\.text), ["One"])
        XCTAssertEqual(stored.results.totalVoters, 91)
        XCTAssertEqual(stored.deadlineTimeout, 500)
        XCTAssertEqual(stored.deadlineDate, 9500)
        XCTAssertEqual(stored.pollHash, -71)
        XCTAssertEqual(stored.countries, ["AE", "GB"])
        XCTAssertTrue(stored.isClosed && stored.openAnswers && stored.revotingDisabled && stored.shuffleAnswers)
        XCTAssertTrue(stored.hideResultsUntilClose && stored.isCreator && stored.restrictToSubscribers)
        let attached = try XCTUnwrap(stored.attachedMedia as? TelegramMediaStory)
        XCTAssertEqual(attached.storyId, StoryId(peerId: PeerId(41), id: 97))
        XCTAssertTrue(attached.isMention)

        let item = Api.TodoItem.todoItem(.init(id: 18, title: content))
        let list = Api.TodoList.todoList(.init(flags: 3, title: self.text("Tasks"), list: [item]))
        let completion = Api.TodoCompletion.todoCompletion(.init(id: 18, completedBy: self.user(42), date: 7812))
        let todo = Api.MessageMedia.messageMediaToDo(.init(flags: 1, todo: list, completions: [completion]))
        let task = try XCTUnwrap(textMediaAndExpirationTimerFromApiMedia(todo, peer).media as? TelegramMediaTodo)
        XCTAssertEqual(task.flags, [.othersCanAppend, .othersCanComplete])
        XCTAssertEqual(task.text, "Tasks")
        XCTAssertEqual(task.items.map(\.id), [18])
        XCTAssertEqual(task.items.map(\.entities), [[.init(range: 0 ..< 3, type: .Bold)]])
        XCTAssertEqual(task.completions.map(\.completedBy), [PeerId(42)])
        XCTAssertEqual(task.completions.map(\.date), [7812])

        let giveaway = Api.MessageMedia.messageMediaGiveaway(.init(flags: 43, channels: [67, 68], countriesIso2: ["AE"], prizeDescription: "Tokens", quantity: 4, months: nil, stars: 999, untilDate: 9400))
        let storedGiveaway = try XCTUnwrap(textMediaAndExpirationTimerFromApiMedia(giveaway, peer).media as? TelegramMediaGiveaway)
        XCTAssertEqual(storedGiveaway.flags, [.onlyNewSubscribers])
        XCTAssertEqual(storedGiveaway.channelPeerIds, [self.channelId(67), self.channelId(68)])
        XCTAssertEqual(storedGiveaway.prize, .stars(amount: 999))
        XCTAssertEqual(storedGiveaway.quantity, 4)
        XCTAssertEqual(storedGiveaway.prizeDescription, "Tokens")
        let noPrize = Api.MessageMedia.messageMediaGiveaway(.init(flags: 0, channels: [], countriesIso2: nil, prizeDescription: nil, quantity: 0, months: nil, stars: nil, untilDate: 0))
        XCTAssertNil(textMediaAndExpirationTimerFromApiMedia(noPrize, peer).media)
        let result = Api.MessageMedia.messageMediaGiveawayResults(.init(flags: 31, channelId: 71, additionalPeersCount: 5, launchMsgId: 27, winnersCount: 2, unclaimedCount: 1, winners: [51, 52], months: 3, stars: nil, prizeDescription: "Premium", untilDate: 9500))
        let winners = try XCTUnwrap(textMediaAndExpirationTimerFromApiMedia(result, peer).media as? TelegramMediaGiveawayResults)
        XCTAssertEqual(winners.flags, [.onlyNewSubscribers, .refunded])
        XCTAssertEqual(winners.launchMessageId, self.messageId(self.channelId(71), 27))
        XCTAssertEqual(winners.winnersPeerIds, [PeerId(51), PeerId(52)])
        XCTAssertEqual(winners.prize, .premium(months: 3))
        XCTAssertEqual(winners.additionalChannelsCount, 5)
    }

    func testTextEntitiesValidateTonRangesAndResolveDateFlagPrecedence() {
        let entities: [Api.MessageEntity] = [
            .messageEntityUnknown(.init(offset: 0, length: 1)),
            .messageEntityMention(.init(offset: 1, length: 2)),
            .messageEntityHashtag(.init(offset: 3, length: 4)),
            .messageEntityBotCommand(.init(offset: 7, length: 2)),
            .messageEntityEmail(.init(offset: 9, length: 4)),
            .messageEntityItalic(.init(offset: 13, length: 4)),
            .messageEntityCode(.init(offset: 17, length: 4)),
            .messageEntityPre(.init(offset: 21, length: 4, language: "swift")),
            .messageEntityPhone(.init(offset: 25, length: 4)),
            .messageEntityCashtag(.init(offset: 29, length: 4)),
            .messageEntityUnderline(.init(offset: 33, length: 4)),
            .messageEntityStrike(.init(offset: 37, length: 4)),
            .messageEntityBlockquote(.init(flags: 1, offset: 41, length: 4)),
            .messageEntityBankCard(.init(offset: 45, length: 4)),
            .messageEntityTonAddress(.init(offset: -1, length: 10)),
            .messageEntityTonAddress(.init(offset: 10, length: 0)),
            .messageEntityTonAddress(.init(offset: Int32.max, length: 2)),
            .messageEntityTonAddress(.init(offset: 49, length: 4)),
            .messageEntityFormattedDate(.init(flags: 0, offset: 53, length: 2, date: 1300)),
            .messageEntityFormattedDate(.init(flags: 63, offset: 55, length: 3, date: 1400)),
            .messageEntityFormattedDate(.init(flags: 62, offset: 58, length: 4, date: 1500)),
            .messageEntityFormattedDate(.init(flags: 20, offset: 62, length: 4, date: 1600)),
            .messageEntityFormattedDate(.init(flags: 32, offset: 66, length: 4, date: 1700)),
            .messageEntityDiffInsert(.init(offset: 71, length: 2)),
            .messageEntityDiffDelete(.init(offset: 73, length: 2)),
            .messageEntityDiffReplace(.init(offset: 75, length: 2, oldText: "old"))
        ]
        let expected: [MessageTextEntity] = [
            .init(range: 1 ..< 3, type: .Mention), .init(range: 3 ..< 7, type: .Hashtag),
            .init(range: 7 ..< 9, type: .BotCommand), .init(range: 9 ..< 13, type: .Email),
            .init(range: 13 ..< 17, type: .Italic), .init(range: 17 ..< 21, type: .Code),
            .init(range: 21 ..< 25, type: .Pre(language: "swift")), .init(range: 25 ..< 29, type: .PhoneNumber),
            .init(range: 29 ..< 33, type: .Hashtag), .init(range: 33 ..< 37, type: .Underline),
            .init(range: 37 ..< 41, type: .Strikethrough), .init(range: 41 ..< 45, type: .BlockQuote(isCollapsed: true)),
            .init(range: 45 ..< 49, type: .BankCard), .init(range: 49 ..< 53, type: .TonAddress),
            .init(range: 53 ..< 55, type: .FormattedDate(format: nil, date: 1300)),
            .init(range: 55 ..< 58, type: .FormattedDate(format: .relative, date: 1400)),
            .init(range: 58 ..< 62, type: .FormattedDate(format: .full(timeFormat: .short, dateFormat: .short, dayOfWeek: true), date: 1500)),
            .init(range: 62 ..< 66, type: .FormattedDate(format: .full(timeFormat: .long, dateFormat: .long, dayOfWeek: false), date: 1600)),
            .init(range: 66 ..< 70, type: .FormattedDate(format: .full(timeFormat: nil, dateFormat: nil, dayOfWeek: true), date: 1700))
        ]
        XCTAssertEqual(messageTextEntitiesFromApiEntities(entities), expected)
    }

    func testStoryMediaAreasRoundTripCoordinatesAddressAndReactionFlags() throws {
        let coordinates = Api.MediaAreaCoordinates.mediaAreaCoordinates(.init(flags: 1, x: 4.5, y: 10, w: 18, h: 18, rotation: 90, radius: 10))
        let location = Api.GeoPoint.geoPoint(.init(flags: 0, long: 23.5, lat: 54.25, accessHash: 0, accuracyRadius: nil))
        let address = Api.GeoPointAddress.geoPointAddress(.init(flags: 7, countryIso2: "AE", state: "State", city: "City", street: "Street"))
        let entries: [Api.MediaArea] = [
            .mediaAreaGeoPoint(.init(flags: 1, coordinates: coordinates, geo: location, address: address)),
            .mediaAreaVenue(.init(coordinates: coordinates, geo: .geoPointEmpty, title: "Cafe", address: "Corner", provider: "fixture", venueId: "12", venueType: "shop")),
            .mediaAreaSuggestedReaction(.init(flags: 3, coordinates: coordinates, reaction: .reactionEmoji(.init(emoticon: "🌈")))),
            .mediaAreaUrl(.init(coordinates: coordinates, url: "https://offline.invalid/story")),
            .mediaAreaWeather(.init(coordinates: coordinates, emoji: "🌦", temperatureC: -7.5, color: -19)),
            .mediaAreaStarGift(.init(coordinates: coordinates, slug: "paper-1"))
        ]
        let parsed = entries.compactMap(mediaAreaFromApiMediaArea)
        XCTAssertEqual(parsed.count, 6)
        for entry in parsed {
            XCTAssertEqual(entry.coordinates, MediaArea.Coordinates(x: 4.5, y: 10, width: 18, height: 18, rotation: 90, cornerRadius: 10))
        }
        guard case let .venue(_, point) = parsed[0],
              case let .venue(_, venue) = parsed[1],
              case let .reaction(_, reaction, flags) = parsed[2] else {
            return XCTFail("Expected location and reaction areas")
        }
        XCTAssertEqual(point.latitude, 54.25)
        XCTAssertEqual(point.longitude, 23.5)
        XCTAssertEqual(point.address?.country, "AE")
        XCTAssertEqual(point.address?.street, "Street")
        XCTAssertEqual(venue.latitude, 0)
        XCTAssertEqual(venue.longitude, 0)
        XCTAssertEqual(venue.venue?.type, "shop")
        XCTAssertEqual(reaction, .builtin("🌈"))
        XCTAssertEqual(flags, [.isDark, .isFlipped])
        XCTAssertEqual(apiMediaAreasFromMediaAreas(parsed, transaction: nil).compactMap(mediaAreaFromApiMediaArea), parsed)
        XCTAssertNil(mediaAreaFromApiMediaArea(.mediaAreaSuggestedReaction(.init(flags: 0, coordinates: coordinates, reaction: .reactionEmpty))))
        XCTAssertNil(mediaAreaFromApiMediaArea(.inputMediaAreaVenue(.init(coordinates: coordinates, queryId: 22, resultId: "id"))))
        let post = try XCTUnwrap(mediaAreaFromApiMediaArea(.mediaAreaChannelPost(.init(coordinates: coordinates, channelId: 42, msgId: 54))))
        guard case let .channelMessage(_, messageId) = post else { return XCTFail("Expected channel post") }
        XCTAssertEqual(messageId, self.messageId(self.channelId(42), 54))
        XCTAssertTrue(apiMediaAreasFromMediaAreas([post], transaction: nil).isEmpty)
    }

    func testRichTextMediaContributesExactSearchTags() throws {
        let caption = Api.PageCaption.pageCaption(.init(text: .textEmpty, credit: .textEmpty))
        let video = Api.DocumentAttribute.documentAttributeVideo(.init(flags: 2, duration: 2.5, w: 64, h: 48, preloadPrefixSize: nil, videoStartTs: nil, videoCodec: "av01", displayMetadata: nil))
        let clip = Api.Document.document(.init(flags: 0, id: 301, accessHash: 71, fileReference: Buffer(data: Data([1, 2])), date: 7000, mimeType: "video/mp4", size: 72, thumbs: nil, videoThumbs: nil, dcId: 2, attributes: [video]))
        let song = Api.DocumentAttribute.documentAttributeAudio(.init(flags: 0, duration: 27, title: nil, performer: nil, waveform: nil))
        let music = Api.Document.document(.init(flags: 0, id: 302, accessHash: 71, fileReference: Buffer(data: Data([1, 2])), date: 7000, mimeType: "audio/ogg", size: 81, thumbs: nil, videoThumbs: nil, dcId: 2, attributes: [song]))
        let blocks: [Api.PageBlock] = [
            .pageBlockVideo(.init(flags: 0, videoId: 301, caption: caption)),
            .pageBlockAudio(.init(audioId: 302, caption: caption)),
            .pageBlockAudio(.init(audioId: 303, caption: caption)),
            .pageBlockPhoto(.init(flags: 0, photoId: 304, caption: caption, url: nil, webpageId: nil))
        ]
        let rich = Api.RichMessage.richMessage(.init(flags: 0, blocks: blocks, photos: [self.photo(304)], documents: [clip, music]))
        let input = self.message(flags2: 8192, richMessage: rich)
        let converted = try self.stored(input)
        XCTAssertTrue(converted.media.isEmpty)
        XCTAssertEqual(converted.tags, [.photo, .video, .photoOrVideo, .music])
        let attribute = try XCTUnwrap(self.attribute(converted, RichTextMessageAttribute.self))
        XCTAssertEqual(attribute.instantPage.allMedia().compactMap { $0.id?.id }, [301, 302, 304])
        let secret = AutoclearTimeoutMessageAttribute(timeout: 30, countdownBeginTime: nil)
        let protectedTags = tagsForStoreMessage(incoming: true, attributes: [attribute, secret], media: [], textEntities: nil, isPinned: false)
        XCTAssertEqual(protectedTags.0, [.photo, .photoOrVideo, .music])
        XCTAssertTrue(protectedTags.1.isEmpty)
    }

    private func message(
        flags: Int32 = 0, flags2: Int32 = 0, from: Api.Peer? = nil, peer: Api.Peer? = nil,
        saved: Api.Peer? = nil, forward: Api.MessageFwdHeader? = nil, reply: Api.MessageReplyHeader? = nil,
        media: Api.MessageMedia? = nil, entities: [Api.MessageEntity]? = nil, views: Int32? = nil, forwards: Int32? = nil,
        replies: Api.MessageReplies? = nil, boosts: Int32? = nil, rank: String? = nil, shortcut: Int32? = nil,
        factCheck: Api.FactCheck? = nil, richMetadata: Bool = false, richMessage: Api.RichMessage? = nil
    ) -> Api.Message {
        return .message(.init(flags: flags, flags2: flags2, id: 42, fromId: from,
            fromBoostsApplied: boosts, fromRank: rank, peerId: peer ?? self.user(15), savedPeerId: saved,
            fwdFrom: forward, viaBotId: richMetadata ? 22 : nil, viaBusinessBotId: richMetadata ? 23 : nil,
            guestchatViaFrom: richMetadata ? self.user(21) : nil, replyTo: reply, date: 7000,
            message: "Message fixture", transcriptionTimestamps: nil, media: media,
            replyMarkup: richMetadata ? .replyKeyboardHide(.init(flags: 0)) : nil,
            entities: entities, views: views, forwards: forwards, replies: replies, editDate: richMetadata ? 7011 : nil,
            postAuthor: richMetadata ? "Signature" : nil, groupedId: richMetadata ? 9_007_199_254_740_991 : nil,
            reactions: nil, restrictionReason: nil, ttlPeriod: richMetadata ? 3600 : nil, quickReplyShortcutId: shortcut,
            effect: richMetadata ? 41 : nil, factcheck: factCheck, reportDeliveryUntilDate: richMetadata ? 9001 : nil,
            paidMessageStars: richMetadata ? 73 : nil, suggestedPost: nil, scheduleRepeatPeriod: richMetadata ? 900 : nil,
            summaryFromLanguage: richMetadata ? "ar" : nil, richMessage: richMessage))
    }

    private func service(flags: Int32 = 0, from: Api.Peer? = nil, peer: Api.Peer? = nil, reply: Api.MessageReplyHeader? = nil, action: Api.MessageAction) -> Api.Message {
        return .messageService(.init(flags: flags, id: 43, fromId: from, peerId: peer ?? self.user(15),
            savedPeerId: nil, replyTo: reply, date: 7400, action: action, reactions: nil, ttlPeriod: nil))
    }

    private func ephemeral(flags: Int32, peer: Api.Peer? = nil, media: Api.MessageMedia? = nil, reply: Api.MessageReplyHeader? = nil, anchor: Int32? = nil) -> Api.EphemeralMessage {
        return .ephemeralMessage(.init(flags: flags, id: 62, fromId: self.user(16), peerId: peer, receiverId: 18,
            topMsgId: flags & 2 == 0 ? nil : 35, date: 8000, message: "Ephemeral", transcriptionTimestamps: nil,
            entities: nil, media: media, replyMarkup: nil, replyTo: reply, richMessage: nil, chatInstance: nil, anchorMsgId: anchor))
    }

    private func reply(flags: Int32, id: Int32, peer: Api.Peer? = nil, top: Int32? = nil, quote: String? = nil, todo: Int32? = nil) -> Api.MessageReplyHeader {
        return .messageReplyHeader(.init(flags: flags, replyToMsgId: id, replyToPeerId: peer, replyFrom: nil, replyMedia: nil,
            replyToTopId: top, quoteText: quote, quoteEntities: nil, quoteOffset: quote == nil ? nil : 4, todoItemId: todo,
            pollOption: nil, quoteRich: nil))
    }

    private func voice(_ id: Int64) -> Api.Document {
        let audio = Api.DocumentAttribute.documentAttributeAudio(.init(flags: 1024, duration: 14, title: nil, performer: nil, waveform: nil))
        return .document(.init(flags: 0, id: id, accessHash: 71, fileReference: Buffer(data: Data([1, 2])),
            date: 7000, mimeType: "audio/ogg", size: 55, thumbs: nil, videoThumbs: nil, dcId: 2, attributes: [audio]))
    }

    private func photo(_ id: Int64) -> Api.Photo {
        let size = Api.PhotoSize.photoSize(.init(type: "s", w: 80, h: 60, size: 90))
        return .photo(.init(flags: 0, id: id, accessHash: 91, fileReference: Buffer(data: Data([2, 5])),
            date: 7400, sizes: [size], videoSizes: nil, dcId: 2))
    }

    private func emptyDocumentMedia(flags: Int32) -> Api.MessageMedia {
        return .messageMediaDocument(.init(flags: flags, document: nil, altDocuments: nil, videoCover: nil, videoTimestamp: nil, ttlSeconds: nil))
    }

    private func text(_ value: String, entities: [Api.MessageEntity] = []) -> Api.TextWithEntities {
        return .textWithEntities(.init(text: value, entities: entities))
    }

    private func user(_ value: Int64) -> Api.Peer {
        return .peerUser(.init(userId: value))
    }

    private func group(_ value: Int64) -> Api.Peer {
        return .peerChat(.init(chatId: value))
    }

    private func channel(_ value: Int64) -> Api.Peer {
        return .peerChannel(.init(channelId: value))
    }

    private func groupId(_ value: Int64) -> PeerId {
        return PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(value))
    }

    private func channelId(_ value: Int64) -> PeerId {
        return PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(value))
    }

    private func messageId(_ peer: PeerId, _ value: Int32) -> MessageId {
        return MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: value)
    }

    private func id(_ message: StoreMessage) -> MessageId? {
        if case let .Id(id) = message.id { return id }
        return nil
    }

    private func stored(_ message: Api.Message, forum: Bool = false) throws -> StoreMessage {
        return try XCTUnwrap(StoreMessage(apiMessage: message, accountPeerId: PeerId(1000), peerIsForum: forum))
    }

    private func attribute<T: MessageAttribute>(_ message: StoreMessage, _ type: T.Type) -> T? {
        return message.attributes.compactMap { $0 as? T }.first
    }
}
