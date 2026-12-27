import Foundation
import XCTest
import Postbox
@testable import TelegramCore

final class CachedUserContractTests: XCTestCase {
    func testFreshCacheAndLegacyMissingFieldsHaveDistinctCallDefaults() {
        let fresh = CachedUserData()
        let missing = CachedUserData(decoder: PostboxDecoder(buffer: PostboxEncoder().makeReadBufferAndReset()))

        XCTAssertTrue(fresh.voiceCallsAvailable)
        XCTAssertTrue(fresh.videoCallsAvailable)
        XCTAssertTrue(fresh.voiceMessagesAvailable)
        XCTAssertFalse(missing.voiceCallsAvailable)
        XCTAssertFalse(missing.videoCallsAvailable)
        XCTAssertFalse(missing.voiceMessagesAvailable)
        for value in [fresh, missing] {
            XCTAssertFalse(value.isBlocked)
            XCTAssertFalse(value.canPinMessages)
            XCTAssertEqual(value.commonGroupCount, 0)
            XCTAssertEqual(value.flags.rawValue, 0)
            XCTAssertEqual(value.autoremoveTimeout, .unknown)
            XCTAssertEqual(value.photo, .unknown)
            XCTAssertEqual(value.personalPhoto, .unknown)
            XCTAssertEqual(value.fallbackPhoto, .unknown)
            XCTAssertEqual(value.businessIntro, .unknown)
            XCTAssertEqual(value.personalChannel, .unknown)
            XCTAssertTrue(value.peerIds.isEmpty)
            XCTAssertTrue(value.messageIds.isEmpty)
        }
        let encoded = PostboxEncoder()
        fresh.encode(encoded)
        let stored = PostboxDecoder(buffer: encoded.makeReadBufferAndReset())
        XCTAssertEqual(stored.decodeOptionalInt32ForKey("ca"), 1)
        XCTAssertEqual(stored.decodeOptionalInt32ForKey("vca"), 1)
        XCTAssertEqual(stored.decodeOptionalInt32ForKey("vma"), 1)
        XCTAssertNil(stored.decodeOptionalInt64ForKey("pm.p"))
        XCTAssertNil(stored.decodeOptionalInt32ForKey("starGiftsCount"))
    }

    func testLegacyStatusAndThemeKeysDecodeAndIncompletePinDoesNotCreateDependency() {
        let encoder = PostboxEncoder()
        encoder.encodeInt32(520, forKey: "pcs")
        encoder.encodeObject(PeerStatusSettings(flags: [.canShareContact]), forKey: "pss")
        encoder.encodeString("🌙", forKey: "te")
        encoder.encodeInt64(700, forKey: "pm.p")
        encoder.encodeInt32(2, forKey: "pm.n")
        encoder.encodeInt32(-1, forKey: "b")
        encoder.encodeInt32(7, forKey: "cg")

        let decoded = CachedUserData(decoder: PostboxDecoder(buffer: encoder.makeReadBufferAndReset()))

        XCTAssertEqual(decoded.peerStatusSettings?.flags.rawValue, 520)
        XCTAssertNil(decoded.peerStatusSettings?.managingBot)
        XCTAssertEqual(decoded.chatTheme, .emoticon("🌙"))
        XCTAssertNil(decoded.pinnedMessageId)
        XCTAssertTrue(decoded.messageIds.isEmpty)
        XCTAssertTrue(decoded.isBlocked)
        XCTAssertEqual(decoded.commonGroupCount, 7)
        let newEncoder = PostboxEncoder()
        decoded.encode(newEncoder)
        let migrated = PostboxDecoder(buffer: newEncoder.makeReadBufferAndReset())
        XCTAssertNil(migrated.decodeOptionalInt32ForKey("pcs"))
        XCTAssertNil(migrated.decodeOptionalStringForKey("te"))
        XCTAssertNotNil(migrated.decodeDataForKey("ct"))
        XCTAssertEqual(migrated.decodeOptionalInt32ForKey("b"), 1)
    }

    func testCopyUpdatesDeriveDependenciesAndPreserveIndependentFields() {
        let original = CachedUserData()
        let pinned = MessageId(peerId: PeerId(700), namespace: 2, id: 41)
        let peerSettings = PeerStatusSettings(flags: [.canReport], botInviterId: PeerId(701), botOwnerId: PeerId(702))
        let updated = original.withUpdatedAbout("Profile")
            .withUpdatedPinnedMessageId(pinned)
            .withUpdatedPeerStatusSettings(peerSettings)
            .withUpdatedBotManagerId(PeerId(702))
            .withUpdatedFlags([.readDatesPrivate, .myCopyProtectionEnabled])
            .withUpdatedCanPinMessages(true)
            .withUpdatedMyCopyProtectionEnableDate(1234)
        let cleared = updated.withUpdatedPinnedMessageId(nil).withUpdatedBotManagerId(nil).withUpdatedAbout(nil)

        XCTAssertFalse(original === updated)
        XCTAssertEqual(updated.about, "Profile")
        XCTAssertEqual(updated.messageIds, [MessageId(peerId: PeerId(700), namespace: 2, id: 41)])
        XCTAssertEqual(updated.peerIds, [PeerId(701), PeerId(702)])
        XCTAssertEqual(updated.flags.rawValue, 260)
        XCTAssertTrue(updated.canPinMessages)
        XCTAssertEqual(updated.myCopyProtectionEnableDate, 1234)
        XCTAssertNil(cleared.pinnedMessageId)
        XCTAssertNil(cleared.botManagerId)
        XCTAssertNil(cleared.about)
        XCTAssertTrue(cleared.messageIds.isEmpty)
        XCTAssertEqual(cleared.peerIds, [PeerId(701), PeerId(702)])
        XCTAssertEqual(cleared.flags.rawValue, 260)
        XCTAssertTrue(cleared.canPinMessages)
        XCTAssertNil(original.about)
        XCTAssertTrue(original.messageIds.isEmpty)
        XCTAssertTrue(original.peerIds.isEmpty)
        XCTAssertFalse(original.canPinMessages)
    }

    func testRichCacheRoundTripPreservesGoldenStorageFields() {
        initializeAccountManagement()
        let original = richUser()
        let encoder = PostboxEncoder()
        original.encode(encoder)
        let buffer = encoder.makeReadBufferAndReset()
        let fields = PostboxDecoder(buffer: buffer)
        let decoded = CachedUserData(decoder: PostboxDecoder(buffer: buffer))

        XCTAssertEqual(fields.decodeOptionalStringForKey("a"), "Sample profile")
        XCTAssertEqual(fields.decodeOptionalInt64ForKey("pm.p"), 700)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("pm.n"), 2)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("pm.i"), 41)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("b"), 1)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("cg"), 3)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("ca"), 0)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("vca"), 0)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("cp"), 1)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("cpm"), 1)
        XCTAssertEqual(fields.decodeOptionalBoolForKey("hsm"), true)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("vma"), 0)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("fl"), 0x4000_0104)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("starGiftsCount"), 9)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("disallowedGifts"), 20)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("myCopyProtectionEnableDate"), 1234)
        XCTAssertEqual(fields.decodeOptionalInt64ForKey("botManagerId"), 703)
        XCTAssertEqual(fields.decodeOptionalStringForKey("gramAddress"), "test-wallet")
        XCTAssertNil(fields.decodeOptionalInt32ForKey("pcs"))
        XCTAssertEqual(decoded.messageIds, [MessageId(peerId: PeerId(700), namespace: 2, id: 41)])
        XCTAssertEqual(decoded.peerIds, [PeerId(701), PeerId(702), PeerId(703)])
        XCTAssertEqual(decoded.autoremoveTimeout, .known(.init(peerValue: 900)))
        XCTAssertEqual(decoded.chatTheme, .emoticon("🌙"))
        XCTAssertEqual(decoded.photo, .known(makeImage()))
        XCTAssertEqual(decoded.personalPhoto, .known(nil))
        XCTAssertEqual(decoded.fallbackPhoto, .known(nil))
        XCTAssertEqual(decoded.wallpaper, .color(0x123456))
        XCTAssertEqual(decoded.businessHours?.timezoneId, "UTC")
        XCTAssertEqual(decoded.businessLocation?.coordinates?.longitude, 2.25)
        XCTAssertEqual(decoded.greetingMessage?.inactivityDays, 7)
        XCTAssertEqual(decoded.awayMessage?.schedule, .outsideWorkingHours)
        XCTAssertEqual(decoded.connectedBot?.id, PeerId(704))
        XCTAssertEqual(decoded.businessIntro, .known(TelegramBusinessIntro(title: "Hello", text: "Welcome", stickerFile: nil)))
        XCTAssertEqual(decoded.birthday?.day, 29)
        XCTAssertNil(decoded.birthday?.year)
        XCTAssertEqual(decoded.personalChannel, .known(TelegramPersonalChannel(peerId: PeerId(8_589_934_673), subscriberCount: 42, topMessageId: 17)))
        XCTAssertEqual(decoded.botPreview?.items.first?.timestamp, 99)
        XCTAssertEqual(decoded.botPreview?.alternativeLanguageCodes, ["ja", "tr"])
        XCTAssertEqual(decoded.starRefProgram?.commissionPermille, 125)
        XCTAssertEqual(decoded.sendPaidMessageStars, StarsAmount(value: 40, nanos: 500))
        XCTAssertEqual(decoded.verification?.iconFileId, 808)
        XCTAssertEqual(decoded.starRating?.nextLevelStars, 5_000)
        XCTAssertEqual(decoded.pendingStarRating?.timestamp, 3_000)
        XCTAssertEqual(decoded.mainProfileTab, .music)
        XCTAssertEqual(decoded.note?.text, "Private note")
        XCTAssertEqual(decoded.walletCard?.stakedBalance, 200)
        XCTAssertEqual(decoded.walletCard?.balance, 9_007_199_254_740_993)
        XCTAssertEqual(decoded.shareTheme, .emojiBackdrop(emojis: [.builtin("⭐")], backdropId: 2))
        XCTAssertEqual(decoded.botProfileWidget?.publicDataHash, 9_007_199_254_740_995)
        XCTAssertTrue(original.isEqual(to: decoded))
    }

    func testEqualityDetectsChangesToEachIndependentBusinessAndProfileField() {
        let user = richUser()
        let variants: [(String, CachedUserData)] = [
            ("pin", user.withUpdatedPinnedMessageId(nil)), ("can pin", user.withUpdatedCanPinMessages(false)),
            ("hours", user.withUpdatedBusinessHours(nil)), ("location", user.withUpdatedBusinessLocation(nil)),
            ("greeting", user.withUpdatedGreetingMessage(nil)), ("away", user.withUpdatedAwayMessage(nil)),
            ("connected bot", user.withUpdatedConnectedBot(nil)), ("intro", user.withUpdatedBusinessIntro(nil)),
            ("birthday", user.withUpdatedBirthday(nil)), ("channel", user.withUpdatedPersonalChannel(nil)),
            ("preview", user.withUpdatedBotPreview(nil)), ("gift count", user.withUpdatedStarGiftsCount(nil)),
            ("referral", user.withUpdatedStarRefProgram(nil)), ("verification", user.withUpdatedVerification(nil)),
            ("message price", user.withUpdatedSendPaidMessageStars(nil)), ("gift types", user.withUpdatedDisallowedGifts([])),
            ("group rights", user.withUpdatedBotGroupAdminRights(nil)), ("channel rights", user.withUpdatedBotChannelAdminRights(nil)),
            ("rating", user.withUpdatedStarRating(nil)), ("pending rating", user.withUpdatedPendingStarRating(nil)),
            ("profile tab", user.withUpdatedMainProfileTab(nil)), ("music", user.withUpdatedSavedMusic(nil)),
            ("note", user.withUpdatedNote(nil)), ("protection date", user.withUpdatedMyCopyProtectionEnableDate(nil)),
            ("manager", user.withUpdatedBotManagerId(nil)), ("address", user.withUpdatedGramAddress(nil)),
            ("wallet", user.withUpdatedWalletCard(nil)), ("share theme", user.withUpdatedShareTheme(nil)),
            ("widget", user.withUpdatedBotProfileWidget(nil))
        ]
        XCTAssertTrue(user.isEqual(to: richUser()))
        for (field, variant) in variants {
            XCTAssertFalse(user.isEqual(to: variant), field)
            XCTAssertFalse(variant.isEqual(to: user), field)
        }
        XCTAssertEqual(user.businessIntro, .known(TelegramBusinessIntro(title: "Hello", text: "Welcome", stickerFile: nil)))
        XCTAssertEqual(user.withUpdatedBusinessIntro(nil).businessIntro, .known(nil))
        XCTAssertEqual(user.withUpdatedPersonalChannel(nil).personalChannel, .known(nil))
    }

    func testKnownEmptyValuesHaveDistinctStorageFromUnknownValues() throws {
        let empty = CachedUserData().withUpdatedAutoremoveTimeout(.known(nil)).withUpdatedPhoto(.known(nil))
            .withUpdatedBusinessIntro(nil).withUpdatedPersonalChannel(nil)
        let encoded = PostboxEncoder()
        empty.encode(encoded)
        let decoded = CachedUserData(decoder: PostboxDecoder(buffer: encoded.makeReadBufferAndReset()))

        XCTAssertEqual(decoded.autoremoveTimeout, .known(nil))
        XCTAssertEqual(decoded.photo, .known(nil))
        XCTAssertEqual(decoded.businessIntro, .known(nil))
        XCTAssertEqual(decoded.personalChannel, .known(nil))
        let invalid = PostboxEncoder()
        invalid.encodeInt32(9, forKey: "_v")
        let buffer = invalid.makeReadBufferAndReset()
        XCTAssertEqual(CachedPeerAutoremoveTimeout(decoder: PostboxDecoder(buffer: buffer)), .unknown)
        XCTAssertEqual(CachedPeerProfilePhoto(decoder: PostboxDecoder(buffer: buffer)), .unknown)
        XCTAssertEqual(CachedTelegramBusinessIntro(decoder: PostboxDecoder(buffer: buffer)), .unknown)
        let bytes = try JSONEncoder().encode(CachedTelegramPersonalChannel.known(nil))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertEqual(object["d"] as? Int, 1)
        XCTAssertNil(object["v"])
        XCTAssertEqual(try JSONDecoder().decode(CachedTelegramPersonalChannel.self, from: Data(#"{"d":99}"#.utf8)), .unknown)
    }

    func testBusinessHoursMergeIntervalsAndRetainAShortOvernightSpan() throws {
        let hours = TelegramBusinessHours(timezoneId: "UTC", weeklyTimeIntervals: [
            .init(startMinute: 0, endMinute: 1000), .init(startMinute: 900, endMinute: 1440),
            .init(startMinute: 2820, endMinute: 2940), .init(startMinute: 3120, endMinute: 3180),
            .init(startMinute: 5760, endMinute: 7199), .init(startMinute: 9000, endMinute: 8900)
        ])
        let days = hours.splitIntoWeekDays().map { day -> [Int] in
            switch day {
            case .closed: return []
            case .open: return [0, 1440]
            case let .intervals(intervals): return intervals.flatMap { [$0.startMinute, $0.endMinute] }
            }
        }
        XCTAssertEqual(days, [[0, 1440], [1380, 1500], [240, 300], [], [0, 1440], [], []])
        let minutes = hours.weekMinuteSet()
        XCTAssertEqual(minutes.count, 3059)
        XCTAssertTrue(minutes.contains(2939))
        XCTAssertFalse(minutes.contains(2940))
        let wide = TelegramBusinessHours.WorkingTimeInterval(startMinute: Int.min, endMinute: Int.max)
        let bytes = try JSONEncoder().encode(wide)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Int])
        XCTAssertEqual(fields, ["startMinute": -2147483648, "endMinute": 2147483647])
        let clipped = try JSONDecoder().decode(TelegramBusinessHours.WorkingTimeInterval.self, from: bytes)
        XCTAssertEqual(clipped.startMinute, -2147483648)
        XCTAssertEqual(clipped.endMinute, 2147483647)
    }

    func testEditableBotCopiesAndCompactStorageFields() {
        let original = EditableBotInfo(name: "Old name", about: "Old about", description: "Old description")
        let updated = original.withUpdatedName("New name").withUpdatedAbout("New about").withUpdatedDescription("")
        let encoder = PostboxEncoder()
        updated.encode(encoder)
        let buffer = encoder.makeReadBufferAndReset()
        let fields = PostboxDecoder(buffer: buffer)
        let decoded = EditableBotInfo(decoder: PostboxDecoder(buffer: buffer))

        XCTAssertEqual(original.name, "Old name")
        XCTAssertEqual(original.about, "Old about")
        XCTAssertEqual(original.description, "Old description")
        XCTAssertEqual(fields.decodeOptionalStringForKey("n"), "New name")
        XCTAssertEqual(fields.decodeOptionalStringForKey("a"), "New about")
        XCTAssertEqual(fields.decodeOptionalStringForKey("d"), "")
        XCTAssertEqual(decoded, EditableBotInfo(name: "New name", about: "New about", description: ""))
        XCTAssertEqual(CachedUserData().withUpdatedEditableBotInfo(decoded).editableBotInfo?.name, "New name")
    }

    private func makeImage() -> TelegramMediaImage {
        TelegramMediaImage(imageId: MediaId(namespace: 0, id: 81), representations: [], immediateThumbnailData: nil,
                           reference: nil, partialReference: nil, flags: [])
    }

    private func richUser() -> CachedUserData {
        let recipients = TelegramBusinessRecipients(categories: [.contacts], additionalPeers: [], excludePeers: [], exclude: false)
        let rating = TelegramStarRating(level: 2, currentLevelStars: 1_000, stars: 3_000, nextLevelStars: 5_000)
        let image = makeImage()
        let music = TelegramMediaFile(fileId: MediaId(namespace: 5, id: 82), partialReference: nil, resource: EmptyMediaResource(),
                                      previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                                      mimeType: "audio/mpeg", size: 100, attributes: [], alternativeRepresentations: [])
        let profile = CachedUserData()
            .withUpdatedAbout("Sample profile")
            .withUpdatedBotInfo(BotInfo(description: "Helper", photo: nil, video: nil, commands: [], menuButton: .commands,
                                        privacyPolicyUrl: nil, appSettings: nil, verifierSettings: nil))
            .withUpdatedPeerStatusSettings(PeerStatusSettings(flags: [.canReport], botInviterId: PeerId(701), botOwnerId: PeerId(702)))
            .withUpdatedPinnedMessageId(MessageId(peerId: PeerId(700), namespace: 2, id: 41))
            .withUpdatedIsBlocked(true).withUpdatedCommonGroupCount(3).withUpdatedVoiceCallsAvailable(false)
            .withUpdatedVideoCallsAvailable(false).withUpdatedCallsPrivate(true).withUpdatedCanPinMessages(true)
            .withUpdatedHasScheduledMessages(true).withUpdatedVoiceMessagesAvailable(false)
            .withUpdatedAutoremoveTimeout(.known(.init(peerValue: 900))).withUpdatedChatTheme(.emoticon("🌙"))
            .withUpdatedPhoto(.known(image)).withUpdatedPersonalPhoto(.known(nil)).withUpdatedFallbackPhoto(.known(nil))
            .withUpdatedWallpaper(.color(0x123456)).withUpdatedFlags(CachedUserFlags(rawValue: 0x4000_0104))
        let business = profile
            .withUpdatedBusinessHours(TelegramBusinessHours(timezoneId: "UTC", weeklyTimeIntervals: [.init(startMinute: 540, endMinute: 1020)]))
            .withUpdatedBusinessLocation(TelegramBusinessLocation(address: "Test address", coordinates: .init(latitude: 48.75, longitude: 2.25)))
            .withUpdatedGreetingMessage(TelegramBusinessGreetingMessage(shortcutId: 1, recipients: recipients, inactivityDays: 7))
            .withUpdatedAwayMessage(TelegramBusinessAwayMessage(shortcutId: 2, recipients: recipients, schedule: .outsideWorkingHours, sendWhenOffline: true))
            .withUpdatedConnectedBot(TelegramAccountConnectedBot(id: PeerId(704), recipients: recipients, rights: []))
            .withUpdatedBusinessIntro(TelegramBusinessIntro(title: "Hello", text: "Welcome", stickerFile: nil))
            .withUpdatedBirthday(TelegramBirthday(day: 29, month: 2, year: nil))
            .withUpdatedPersonalChannel(TelegramPersonalChannel(peerId: PeerId(8_589_934_673), subscriberCount: 42, topMessageId: 17))
            .withUpdatedBotPreview(CachedUserData.BotPreview(items: [.init(media: image, timestamp: 99)], alternativeLanguageCodes: ["ja", "tr"]))
        return business
            .withUpdatedStarGiftsCount(9)
            .withUpdatedStarRefProgram(TelegramStarRefProgram(botId: PeerId(705), commissionPermille: 125, durationMonths: 6,
                                                            endDate: nil, dailyRevenuePerUser: nil))
            .withUpdatedVerification(PeerVerification(botId: PeerId(706), iconFileId: 808, description: "Verified", descriptionEntities: []))
            .withUpdatedSendPaidMessageStars(StarsAmount(value: 40, nanos: 500)).withUpdatedDisallowedGifts([.unique, .channel])
            .withUpdatedBotGroupAdminRights(TelegramChatAdminRights(rights: .canDeleteMessages))
            .withUpdatedBotChannelAdminRights(TelegramChatAdminRights(rights: .canPostMessages))
            .withUpdatedStarRating(rating).withUpdatedPendingStarRating(TelegramStarPendingRating(rating: rating, timestamp: 3_000))
            .withUpdatedMainProfileTab(.music).withUpdatedSavedMusic(music).withUpdatedNote(.init(text: "Private note", entities: []))
            .withUpdatedMyCopyProtectionEnableDate(1234).withUpdatedBotManagerId(PeerId(703)).withUpdatedGramAddress("test-wallet")
            .withUpdatedWalletCard(WalletCard(address: "sample", balance: 9_007_199_254_740_993, stickers: [], stakedBalance: 200))
            .withUpdatedShareTheme(.emojiBackdrop(emojis: [.builtin("⭐")], backdropId: 2))
            .withUpdatedBotProfileWidget(BotProfileWidget(canQuery: true, backgroundQuery: false, payload: Data([7, 8]),
                                                          publicData: nil, publicDataHash: 9_007_199_254_740_995, chatData: nil))
    }
}
