import XCTest
import Postbox
@testable import TelegramCore

final class ActionContractTests: XCTestCase {
    private let a = PeerId(101), b = PeerId(202), c = PeerId(303)
    private let large: Int64 = 9_007_199_254_740_993

    @discardableResult
    private func check(_ tag: Int32, _ action: TelegramMediaActionType, peers: [PeerId] = [], decoded: TelegramMediaActionType? = nil, file: StaticString = #filePath, line: UInt = #line) -> PostboxDecoder {
        let media = TelegramMediaAction(action: action)
        let encoder = PostboxEncoder()
        media.encode(encoder)
        let bytes = MemoryBuffer(data: encoder.makeData())
        let fields = PostboxDecoder(buffer: bytes)
        let restored = TelegramMediaAction(decoder: PostboxDecoder(buffer: bytes))
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("_rawValue"), tag, file: file, line: line)
        XCTAssertNil(media.id, file: file, line: line)
        XCTAssertEqual(media.peerIds, peers, file: file, line: line)
        XCTAssertEqual(restored.peerIds, peers, file: file, line: line)
        XCTAssertEqual(restored.action, decoded ?? action, file: file, line: line)
        XCTAssertEqual(media.preventsAutomaticMessageSendingFailure(), tag == 11, file: file, line: line)
        XCTAssertEqual(media.isSemanticallyEqual(to: restored), decoded == nil, file: file, line: line)
        return fields
    }

    private func read(_ tag: Int32, _ fields: (PostboxEncoder) -> Void = { _ in }) -> TelegramMediaActionType {
        let encoder = PostboxEncoder()
        encoder.encodeInt32(tag, forKey: "_rawValue")
        fields(encoder)
        return TelegramMediaActionType(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
    }

    func testServiceEventsAndUnrecognizedTags() {
        check(6, .pinnedMessageUpdated)
        check(10, .historyCleared)
        check(11, .historyScreenshot)
        check(19, .peerJoined)
        check(20, .phoneNumberRequest)
        check(25, .joinedByRequest)
        check(31, .attachMenuBotAllowed)
        check(38, .joinedChannel)
        check(69, .noPaidMessagesTokenUsed)
        for tag: Int32 in [-1, 0, 33, 34, 58, 70, 71, .max] {
            XCTAssertEqual(read(tag), .unknown)
        }
        let encoder = PostboxEncoder()
        TelegramMediaActionType.unknown.encode(encoder)
        XCTAssertTrue(encoder.makeData().isEmpty)
    }

    func testMembersMigrationAndOwnership() {
        XCTAssertEqual(check(1, .groupCreated(title: "Café")).decodeOptionalStringForKey("title"), "Café")
        check(2, .addedMembers(peerIds: [b, a, b]), peers: [b, a, b])
        check(3, .removedMembers(peerIds: [b, a]), peers: [b, a])
        check(4, .photoUpdated(image: nil))
        XCTAssertEqual(check(5, .titleUpdated(title: "New")).decodeOptionalStringForKey("title"), "New")
        XCTAssertEqual(check(7, .joinedByLink(inviter: a), peers: [a]).decodeOptionalInt64ForKey("inviter"), 101)
        let group = check(8, .channelMigratedFromGroup(title: "Old", groupId: b), peers: [b])
        XCTAssertEqual(group.decodeOptionalStringForKey("title"), "Old")
        XCTAssertEqual(group.decodeOptionalInt64ForKey("groupId"), 202)
        XCTAssertEqual(check(9, .groupMigratedToChannel(channelId: c), peers: [c]).decodeOptionalInt64ForKey("channelId"), 303)
        let ttl = check(12, .messageAutoremoveTimeoutUpdated(period: 600, autoSettingSource: a))
        XCTAssertEqual(ttl.decodeOptionalInt32ForKey("t"), 600)
        XCTAssertEqual(ttl.decodeOptionalInt64ForKey("src"), 101)
        XCTAssertTrue(check(12, .messageAutoremoveTimeoutUpdated(period: 0, autoSettingSource: nil)).decodeNilForKey("src"))
        check(59, .groupCreatorChange(.init(kind: .applied, targetPeerId: b)), peers: [b])
        check(60, .copyProtectionToggle(previousValue: false, newValue: true))
        let request = check(61, .copyProtectionRequest(hasExpired: true, previousValue: true, newValue: false))
        XCTAssertEqual(request.decodeOptionalBoolForKey("hasExpired"), true)
        XCTAssertEqual(request.decodeOptionalBoolForKey("newValue"), false)
        XCTAssertTrue(check(65, .communityChanged(communityId: nil)).decodeNilForKey("communityId"))
        check(65, .communityChanged(communityId: c), peers: [c])
        check(66, .joinedViaCommunity(communityId: b), peers: [b])
    }

    func testCallsAndLocations() {
        let call = check(14, .phoneCall(callId: large, discardReason: .busy, duration: 70, isVideo: true))
        XCTAssertEqual(call.decodeOptionalInt64ForKey("i"), large)
        XCTAssertEqual(call.decodeOptionalInt32ForKey("dr"), 3)
        XCTAssertEqual(call.decodeOptionalInt32ForKey("d"), 70)
        XCTAssertEqual(call.decodeOptionalInt32ForKey("vc"), 1)
        let unanswered = check(14, .phoneCall(callId: 5, discardReason: nil, duration: nil, isVideo: false), decoded: .phoneCall(callId: 5, discardReason: nil, duration: 0, isVideo: false))
        XCTAssertTrue(unanswered.decodeNilForKey("dr"))
        XCTAssertTrue(unanswered.decodeNilForKey("d"))
        let near = check(21, .geoProximityReached(from: b, to: a, distance: 76), peers: [b, a])
        XCTAssertEqual(near.decodeOptionalInt64ForKey("fromId"), 202)
        XCTAssertEqual(near.decodeOptionalInt64ForKey("toId"), 101)
        XCTAssertEqual(near.decodeOptionalInt32ForKey("dst"), 76)
        check(22, .groupPhoneCall(callId: large, accessHash: -2, scheduleDate: 100, duration: nil))
        check(22, .groupPhoneCall(callId: 7, accessHash: -5, scheduleDate: nil, duration: 18))
        let invite = check(23, .inviteToGroupPhoneCall(callId: 16, accessHash: -3, peerIds: [a, c]), peers: [a, c])
        XCTAssertEqual(invite.decodeInt64ArrayForKey("peerIds"), [101, 303])
        XCTAssertEqual(read(23) {
            $0.encodeInt64(202, forKey: "peerId")
            $0.encodeInt64Array([101, 303], forKey: "peerIds")
        }, .inviteToGroupPhoneCall(callId: 0, accessHash: 0, peerIds: [b]))
        let conference = check(48, .conferenceCall(.init(callId: large, duration: 41, flags: [.isVideo, .isActive], otherParticipants: [c, b])), peers: [c, b])
        XCTAssertEqual(conference.decodeOptionalInt32ForKey("flags"), 3)
        XCTAssertEqual(conference.decodeInt64ArrayForKey("part"), [303, 202])
        check(48, .conferenceCall(.init(callId: 1, duration: nil, flags: .isMissed, otherParticipants: [])))
    }

    func testBotGrantsAndLegacyPeerRequest() {
        let score = check(13, .gameScore(gameId: large, score: 81))
        XCTAssertEqual(score.decodeOptionalInt64ForKey("i"), large)
        XCTAssertEqual(score.decodeOptionalInt32ForKey("s"), 81)
        check(16, .customText(text: "hello", entities: [], additionalAttributes: nil))
        XCTAssertEqual(check(17, .botDomainAccessGranted(domain: "example.org")).decodeOptionalStringForKey("do"), "example.org")
        let grants = check(18, .botSentSecureValues(types: [.passport, .email, .temporaryRegistration]))
        XCTAssertEqual(grants.decodeInt32ArrayForKey("ty"), [1, 9, 12])
        XCTAssertEqual(read(18) { $0.encodeInt32Array([8, 99], forKey: "ty") }, .botSentSecureValues(types: [.phone, .personalDetails]))
        check(26, .webViewData("ok"))
        let requested = check(32, .requestedPeer(buttonId: 4, peerIds: [a, b]), peers: [a, b])
        XCTAssertEqual(requested.decodeOptionalInt32ForKey("b"), 4)
        XCTAssertEqual(requested.decodeInt64ArrayForKey("pis"), [101, 202])
        XCTAssertEqual(read(32) { $0.encodeInt64(303, forKey: "pi") }, .requestedPeer(buttonId: 0, peerIds: [c]))
        XCTAssertEqual(check(35, .botAppAccessGranted(appName: "app", type: .request)).decodeOptionalInt32ForKey("atp"), 1)
        check(35, .botAppAccessGranted(appName: nil, type: nil))
        XCTAssertEqual(check(62, .managedBotCreated(botId: a), peers: [a]).decodeOptionalInt64ForKey("botId"), 101)
        XCTAssertEqual(check(71, .botInvite(inviterId: b), peers: [b]).decodeOptionalInt64ForKey("inviterId"), 202)
    }

    func testThemesForumPollsAndTasks() {
        check(24, .setChatTheme(chatTheme: .emoticon("🌙")))
        XCTAssertEqual(read(24) { $0.encodeString("⭐", forKey: "emoji") }, .setChatTheme(chatTheme: .emoticon("⭐")))
        XCTAssertEqual(read(24), .setChatTheme(chatTheme: .emoticon("")))
        let topic = check(28, .topicCreated(title: "News", iconColor: 0x123456, iconFileId: large))
        XCTAssertEqual(topic.decodeOptionalInt32ForKey("iconColor"), 0x123456)
        XCTAssertEqual(topic.decodeOptionalInt64ForKey("iconFileId"), large)
        check(28, .topicCreated(title: "General", iconColor: 0, iconFileId: nil))
        check(29, .topicEdited(components: [.title("Forum"), .iconFileId(large), .iconFileId(nil), .isClosed(true), .isHidden(false)]))
        check(30, .suggestedProfilePhoto(image: nil))
        check(33, .setChatWallpaper(wallpaper: .color(0x345678), forBoth: true))
        check(34, .setSameChatWallpaper(wallpaper: .color(0x102030)))
        let tasks = check(49, .todoCompletions(completed: [9, 3], incompleted: [7]))
        XCTAssertEqual(tasks.decodeInt32ArrayForKey("completed"), [9, 3])
        XCTAssertEqual(tasks.decodeInt32ArrayForKey("incompleted"), [7])
        check(50, .todoAppendTasks([.init(text: "Buy milk", entities: [], id: 12)]))
        let option = TelegramMediaPollOption(text: "Maybe", entities: [], opaqueIdentifier: Data([0, 128]), date: 100, addedBy: a)
        check(63, .pollOptionAppended(option))
        check(64, .pollOptionDeleted(option))
    }

    func testPaymentsAndWalletFields() {
        let payment = check(15, .paymentSent(currency: "USD", totalAmount: large, invoiceSlug: "order", isRecurringInit: true, isRecurringUsed: false))
        XCTAssertEqual(payment.decodeOptionalInt64ForKey("ta"), large)
        XCTAssertEqual(payment.decodeOptionalBoolForKey("isRecurringInit"), true)
        XCTAssertEqual(payment.decodeOptionalBoolForKey("isRecurringUsed"), false)
        check(15, .paymentSent(currency: "EUR", totalAmount: 2, invoiceSlug: nil, isRecurringInit: false, isRecurringUsed: true))
        let refund = check(41, .paymentRefunded(peerId: b, currency: "XTR", totalAmount: 34, payload: Data([0, 255]), transactionId: "txn"), peers: [b])
        XCTAssertEqual(refund.decodeOptionalInt64ForKey("pi"), 202)
        XCTAssertEqual(refund.decodeDataForKey("payload"), Data([0, 255]))
        check(41, .paymentRefunded(peerId: a, currency: "USD", totalAmount: 90, payload: nil, transactionId: "refund"), peers: [a])
        check(46, .paidMessagesRefunded(count: 3, stars: large))
        XCTAssertEqual(check(47, .paidMessagesPriceEdited(stars: 32, broadcastMessagesAllowed: true)).decodeOptionalBoolForKey("brmsg"), true)
        let transfer = check(67, .gramTransfer(amount: large, peerAddress: "wallet", transactionId: "T", comment: "memo", commentEncrypted: true, onrampProviderName: "provider"))
        XCTAssertEqual(transfer.decodeOptionalInt64ForKey("amount"), large)
        XCTAssertEqual(transfer.decodeOptionalBoolForKey("commentEncrypted"), true)
        XCTAssertEqual(transfer.decodeOptionalStringForKey("onrampProviderName"), "provider")
        check(67, .gramTransfer(amount: 1, peerAddress: "dest", transactionId: "id", comment: nil, commentEncrypted: false))
        let session = check(68, .walletTonConnectRequest(flags: 3, sessionId: large, expires: 1000, topic: "topic", traceId: "trace", dappName: "app"))
        XCTAssertEqual(session.decodeOptionalStringForKey("dappName"), "app")
        XCTAssertEqual(session.decodeOptionalInt64ForKey("sessionId"), large)
        check(68, .walletTonConnectRequest(flags: 0, sessionId: 1, expires: 0, topic: nil, traceId: nil, dappName: nil))
    }

    func testPremiumAndGiveaways() {
        let legacy = read(27) { $0.encodeInt32(3, forKey: "months") }
        XCTAssertEqual(legacy, .giftPremium(currency: "", amount: 0, days: 90, cryptoCurrency: nil, cryptoAmount: nil, text: nil, entities: nil))
        let premium = check(27, .giftPremium(currency: "USD", amount: 100, days: 91, cryptoCurrency: "TON", cryptoAmount: large, text: "Enjoy", entities: []))
        XCTAssertEqual(premium.decodeOptionalInt32ForKey("days"), 91)
        XCTAssertEqual(premium.decodeOptionalInt64ForKey("cryptoAmount"), large)
        check(27, .giftPremium(currency: "EUR", amount: 3, days: 30, cryptoCurrency: nil, cryptoAmount: nil, text: nil, entities: nil))
        check(36, .giftCode(slug: "gift", fromGiveaway: true, isUnclaimed: false, boostPeerId: a, months: 3, currency: "USD", amount: 120, cryptoCurrency: "TON", cryptoAmount: large, text: "Hi", entities: []), peers: [a])
        check(36, .giftCode(slug: "x", fromGiveaway: false, isUnclaimed: true, boostPeerId: nil, months: 1, currency: nil, amount: nil, cryptoCurrency: nil, cryptoAmount: nil, text: nil, entities: nil))
        check(37, .giveawayLaunched(stars: nil))
        check(37, .giveawayLaunched(stars: large))
        check(39, .giveawayResults(winners: 7, unclaimed: 2, stars: true))
        check(40, .boostsApplied(boosts: 4))
        check(42, .giftStars(currency: "EUR", amount: 7, count: 44, cryptoCurrency: "TON", cryptoAmount: large, transactionId: "id"))
        check(42, .giftStars(currency: "USD", amount: 4, count: 5, cryptoCurrency: nil, cryptoAmount: nil, transactionId: nil))
        let prize = check(43, .prizeStars(amount: 17, isUnclaimed: false, boostPeerId: c, transactionId: "pay", giveawayMessageId: MessageId(peerId: c, namespace: Namespaces.Message.Cloud, id: 45)), peers: [c])
        XCTAssertEqual(prize.decodeOptionalInt32ForKey("giveawayMsgId"), 45)
        check(43, .prizeStars(amount: large, isUnclaimed: true, boostPeerId: nil, transactionId: nil, giveawayMessageId: nil))
        check(52, .giftTon(currency: "USD", amount: 19, cryptoCurrency: "TON", cryptoAmount: 700, transactionId: "tx"))
        check(52, .giftTon(currency: "EUR", amount: 7, cryptoCurrency: nil, cryptoAmount: nil, transactionId: nil))
    }

    func testSuggestedPostsAndBirthdayFallback() {
        let price = CurrencyAmount(amount: StarsAmount(value: 30, nanos: 0), currency: .stars)
        check(51, .suggestedPostApprovalStatus(status: .approved(timestamp: 123, amount: price)))
        check(51, .suggestedPostApprovalStatus(status: .approved(timestamp: nil, amount: nil)))
        check(51, .suggestedPostApprovalStatus(status: .rejected(reason: .lowBalance(balanceNeeded: price), comment: "retry")))
        check(51, .suggestedPostApprovalStatus(status: .rejected(reason: .generic, comment: nil)))
        XCTAssertEqual(read(51), .suggestedPostApprovalStatus(status: .rejected(reason: .generic, comment: nil)))
        check(53, .suggestedPostSuccess(amount: price))
        check(54, .suggestedPostRefund(.init(isUserInitiated: false)))
        check(55, .suggestedBirthday(TelegramBirthday(day: 29, month: 2, year: 2000)))
        XCTAssertEqual(read(55), .suggestedBirthday(TelegramBirthday(day: 1, month: 1, year: nil)))
    }

    func testGiftParticipantsAndOfferOwnership() {
        let gift = StarGift.unique(.init(id: 9, giftId: 5, title: "Gem", number: 1, slug: "Gem-1", owner: .peerId(a), attributes: [], availability: .init(issued: 1, total: 2), giftAddress: nil, resellAmounts: nil, resellForTonOnly: false, releasedBy: c, valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil, hostPeerId: a, minOfferStars: nil, craftChancePermille: nil))
        let price = CurrencyAmount(amount: StarsAmount(value: 30, nanos: 0), currency: .stars)
        check(44, .starGift(gift: gift, convertStars: 5, text: "hello", entities: [], nameHidden: false, savedToProfile: true, converted: false, upgraded: false, canUpgrade: true, upgradeStars: 77, isRefunded: false, isPrepaidUpgrade: true, upgradeMessageId: 4, peerId: a, senderId: b, savedId: 55, prepaidUpgradeHash: "hash", giftMessageId: 12, upgradeSeparate: true, isAuctionAcquired: false, toPeerId: PeerId(404), number: 1), peers: [a, b, c, PeerId(404)])
        for hidden in [false, true] {
            check(45, .starGiftUnique(gift: gift, isUpgrade: true, isTransferred: false, savedToProfile: true, canExportDate: nil, transferStars: nil, isRefunded: false, isPrepaidUpgrade: false, peerId: a, senderId: b, savedId: 4, resaleAmount: price, canTransferDate: nil, canResaleDate: nil, dropOriginalDetailsStars: nil, assigned: true, fromOffer: true, canCraftAt: nil, isCrafted: false, text: nil, entities: nil, nameHidden: hidden), peers: hidden ? [a, c] : [a, b, c])
        }
        check(56, .starGiftPurchaseOffer(gift: gift, amount: price, expireDate: 77, isAccepted: true, isDeclined: false))
        check(57, .starGiftPurchaseOfferDeclined(gift: gift, amount: price, hasExpired: true))
        func offer(_ flags: StarGiftOnchainOffer.Flags, _ fee: Int32) -> StarGiftOnchainOffer {
            .init(flags: flags, offerId: 7, gift: gift, amount: 1001, feeBps: fee, expiresAt: 123, offerAddress: "address", buyerRefund: nil, fine: nil)
        }
        let buyer = offer([.accepted, .buyer], 250)
        XCTAssertTrue(buyer.statusShowsBoughtGift)
        XCTAssertEqual(buyer.ownerAmount, 976)
        XCTAssertEqual(buyer.displayedGift, gift)
        let seller = offer(.settled, 10001)
        XCTAssertFalse(seller.statusShowsBoughtGift)
        XCTAssertEqual(seller.ownerAmount, 0)
        guard case let .unique(displayed) = seller.displayedGift else { return XCTFail() }
        XCTAssertNil(displayed.hostPeerId)
        XCTAssertEqual(offer([], -1).ownerAmount, 1001)
        let wire = read(70) { $0.encodeCodable(buyer, forKey: "offer") }
        guard case let .starGiftOnchainOffer(decoded) = wire else { return XCTFail() }
        XCTAssertEqual(decoded.offerId, 7)
        XCTAssertEqual(decoded.flags.rawValue, 129)
        check(70, wire)
    }
}
