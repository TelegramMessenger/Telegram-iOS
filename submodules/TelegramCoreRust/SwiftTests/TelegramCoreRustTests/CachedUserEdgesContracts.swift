import Foundation
import FlatBuffers
import FlatSerialization
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

final class CachedUserEdgesContracts: OfflineAccountCase {
    func testSparseLegacyFieldsAndModernChatThemePrecedence() throws {
        let fresh = CachedUserData()
        XCTAssertTrue(fresh.voiceCallsAvailable)
        XCTAssertTrue(fresh.videoCallsAvailable)
        XCTAssertTrue(fresh.voiceMessagesAvailable)
        let sparse = self.decode { _ in }
        XCTAssertFalse(sparse.voiceCallsAvailable)
        XCTAssertFalse(sparse.videoCallsAvailable)
        XCTAssertFalse(sparse.voiceMessagesAvailable)
        XCTAssertEqual(sparse.photo, .unknown)
        XCTAssertEqual(sparse.personalPhoto, .unknown)
        XCTAssertEqual(sparse.fallbackPhoto, .unknown)
        XCTAssertEqual(sparse.businessIntro, .unknown)
        XCTAssertEqual(sparse.personalChannel, .unknown)
        XCTAssertNil(sparse.associatedHistoryMessageId)
        XCTAssertTrue(sparse.messageIds.isEmpty)
        XCTAssertTrue(sparse.peerIds.isEmpty)
        XCTAssertFalse(sparse.isEqual(to: CachedGroupData()))

        let peer = PeerId(54)
        let modern = try AdaptedPostboxEncoder().encode(ChatTheme.emoticon("🎈"))
        let legacy = self.decode {
            $0.encodeInt32(0x83, forKey: "pcs")
            $0.encodeObject(PeerStatusSettings(flags: [], botInviterId: PeerId(808)), forKey: "pss")
            $0.encodeInt64(peer.toInt64(), forKey: "pm.p")
            $0.encodeInt32(0, forKey: "pm.n")
            $0.encodeInt32(-17, forKey: "pm.i")
            $0.encodeInt32(-1, forKey: "ca")
            $0.encodeString("⛅", forKey: "te")
            $0.encodeData(modern, forKey: "ct")
        }
        XCTAssertEqual(legacy.peerStatusSettings?.flags.rawValue, 0x83)
        XCTAssertNil(legacy.peerStatusSettings?.botInviterId)
        XCTAssertTrue(legacy.voiceCallsAvailable)
        XCTAssertEqual(legacy.chatTheme, .emoticon("🎈"))
        let message = MessageId(peerId: peer, namespace: 0, id: -17)
        XCTAssertEqual(legacy.pinnedMessageId, message)
        XCTAssertEqual(legacy.messageIds, [message])
        let old = self.decode {
            $0.encodeString("⛅", forKey: "te")
            $0.encodeInt64(peer.toInt64(), forKey: "pm.p")
            $0.encodeInt32(1, forKey: "pm.n")
        }
        XCTAssertEqual(old.chatTheme, .emoticon("⛅"))
        XCTAssertNil(old.pinnedMessageId)
        XCTAssertTrue(old.messageIds.isEmpty)
    }

    func testCoreUserCopyHelpersPreserveReferencesAndEncodeExactFields() {
        initializeAccountManagement()
        let peer = PeerId(51)
        let pin = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 194)
        let status = PeerStatusSettings(flags: [.canReport], requestChatTitle: "Pending", botInviterId: PeerId(41), botOwnerId: PeerId(42))
        let bot = BotInfo(description: "Help", photo: nil, video: nil, commands: [], menuButton: .commands, privacyPolicyUrl: nil, appSettings: nil, verifierSettings: nil)
        let edit = EditableBotInfo(name: "Initial", about: "About", description: "Description")
        let changed = edit.withUpdatedName("New").withUpdatedAbout("").withUpdatedDescription("New description")
        let changedRaw = self.fields(self.postbox(changed))
        XCTAssertEqual(changedRaw.decodeOptionalStringForKey("n"), "New")
        XCTAssertEqual(changedRaw.decodeOptionalStringForKey("a"), "")
        XCTAssertEqual(changedRaw.decodeOptionalStringForKey("d"), "New description")
        XCTAssertEqual(edit.name, "Initial")
        XCTAssertEqual(edit.about, "About")
        XCTAssertEqual(edit.description, "Description")

        let primary = self.photo(61)
        let fallback = self.photo(62)
        let base = CachedUserData()
        let pinned = base.withUpdatedPinnedMessageId(pin).withUpdatedCanPinMessages(true).withUpdatedPeerStatusSettings(status).withUpdatedBotManagerId(PeerId(42))
        let calls = pinned.withUpdatedVoiceCallsAvailable(false).withUpdatedVideoCallsAvailable(false).withUpdatedCallsPrivate(true).withUpdatedVoiceMessagesAvailable(false)
        let photos = calls.withUpdatedPhoto(.known(primary)).withUpdatedPersonalPhoto(.known(nil)).withUpdatedFallbackPhoto(.known(fallback))
        let completed = photos.withUpdatedAbout("Cached").withUpdatedBotInfo(bot).withUpdatedEditableBotInfo(changed).withUpdatedIsBlocked(true).withUpdatedCommonGroupCount(13).withUpdatedHasScheduledMessages(true)
        let timeout = CachedPeerAutoremoveTimeout.known(.init(peerValue: 86_400))
        let rich = completed.withUpdatedAutoremoveTimeout(timeout).withUpdatedChatTheme(.emoticon("🐱")).withUpdatedWallpaper(.color(0xfedcba)).withUpdatedFlags([.adsEnabled, .myCopyProtectionEnabled])
        XCTAssertNil(base.about)
        XCTAssertTrue(base.voiceCallsAvailable)
        XCTAssertEqual(base.photo, .unknown)
        XCTAssertNil(base.pinnedMessageId)
        let data = self.postbox(rich)
        let raw = self.fields(data)
        XCTAssertEqual(raw.decodeOptionalStringForKey("a"), "Cached")
        XCTAssertEqual(raw.decodeOptionalInt64ForKey("pm.p"), peer.toInt64())
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("pm.n"), Namespaces.Message.Cloud)
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("pm.i"), 194)
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("b"), 1)
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("cg"), 13)
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("ca"), 0)
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("vca"), 0)
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("vma"), 0)
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("cp"), 1)
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("cpm"), 1)
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("fl"), 272)
        XCTAssertFalse(raw.containsKey("pcs"))

        let decoded = CachedUserData(decoder: self.fields(data))
        XCTAssertEqual(rich.editableBotInfo, changed)
        let nestedEditable = raw.decodeObjectForKey("ebi", decoder: { EditableBotInfo(decoder: $0) }) as? EditableBotInfo
        XCTAssertEqual(nestedEditable, changed)
        XCTAssertTrue(decoded.isEqual(to: rich.withUpdatedEditableBotInfo(nil)))
        XCTAssertEqual(decoded.peerIds, [PeerId(41), PeerId(42)])
        XCTAssertEqual(decoded.messageIds, [pin])
        XCTAssertEqual(decoded.botInfo?.description, "Help")
        XCTAssertNil(decoded.editableBotInfo)
        XCTAssertEqual(decoded.photo, .known(primary))
        XCTAssertEqual(decoded.personalPhoto, .known(nil))
        XCTAssertEqual(decoded.fallbackPhoto, .known(fallback))
        XCTAssertEqual(decoded.autoremoveTimeout, timeout)
        XCTAssertEqual(decoded.chatTheme, .emoticon("🐱"))
        XCTAssertEqual(decoded.wallpaper, .color(0xfedcba))
        XCTAssertTrue(decoded.hasScheduledMessages)

        let cleared = decoded.withUpdatedPinnedMessageId(nil).withUpdatedBotManagerId(nil)
        XCTAssertTrue(cleared.messageIds.isEmpty)
        XCTAssertEqual(cleared.peerIds, [PeerId(41), PeerId(42)])
        XCTAssertEqual(cleared.photo, .known(primary))
        XCTAssertFalse(decoded.isEqual(to: cleared))
        let noPinPermission = decoded.withUpdatedCanPinMessages(false)
        XCTAssertFalse(decoded.isEqual(to: noPinPermission))
        XCTAssertEqual(noPinPermission.pinnedMessageId, pin)
    }

    func testBusinessAndProfileCopyHelpersRoundTripAndCanBeClearedIndependently() throws {
        initializeAccountManagement()
        let office = TelegramBusinessHours(timezoneId: "Asia/Dubai", weeklyTimeIntervals: [.init(startMinute: 10, endMinute: 90)])
        let officeLocation = TelegramBusinessLocation(address: "Offline office", coordinates: .init(latitude: 25.25, longitude: 55.75))
        let audience = TelegramBusinessRecipients(categories: [], additionalPeers: [PeerId(25)], excludePeers: [PeerId(26)], exclude: false)
        let greeting = TelegramBusinessGreetingMessage(shortcutId: 71, recipients: audience, inactivityDays: 14)
        let away = TelegramBusinessAwayMessage(shortcutId: 72, recipients: audience, schedule: .outsideWorkingHours, sendWhenOffline: true)
        let connected = TelegramAccountConnectedBot(id: PeerId(87), recipients: audience, rights: .init(rawValue: 5), device: "Fixture", date: 72, location: "Offline")
        let intro = TelegramBusinessIntro(title: "Hello", text: "A test profile", stickerFile: nil)
        let channel = TelegramPersonalChannel(peerId: PeerId(85), subscriberCount: 320, topMessageId: 940)
        let appointment = TelegramBirthday(day: 29, month: 2, year: 2000)
        let music = self.file(97)
        let preview = CachedUserData.BotPreview(items: [.init(media: music, timestamp: 7201)], alternativeLanguageCodes: ["en", "es"])
        let stars = StarsAmount(value: 9_007_199_254_740_993, nanos: 27)
        let program = TelegramStarRefProgram(botId: PeerId(86), commissionPermille: 23, durationMonths: 6, endDate: 9700, dailyRevenuePerUser: stars)
        let rating = TelegramStarRating(level: 4, currentLevelStars: 100, stars: 221, nextLevelStars: 300)
        let pending = TelegramStarPendingRating(rating: rating, timestamp: 178)
        let verification = PeerVerification(botId: PeerId(88), iconFileId: 901, description: "Verified", descriptionEntities: [])
        let groupRights = TelegramChatAdminRights(rights: .init(rawValue: 17))
        let channelRights = TelegramChatAdminRights(rights: .init(rawValue: 67))
        let wallet = WalletCard(address: "wallet-fixture", balance: 140, stickers: [], stakedBalance: 14, monthlyProfit: -2)
        let widget = BotProfileWidget(canQuery: true, backgroundQuery: false, payload: Data([3, 0, 255]), publicData: Data([4]), publicDataHash: -9, chatData: nil)
        let share = TelegramShareTheme.emojiBackdrop(emojis: [.builtin("💡")], backdropId: 24)
        let note = CachedUserData.Note(text: "Contact", entities: [.init(range: 0 ..< 4, type: .Bold)])
        let business = CachedUserData().withUpdatedBusinessHours(office).withUpdatedBusinessLocation(officeLocation)
            .withUpdatedGreetingMessage(greeting).withUpdatedAwayMessage(away).withUpdatedConnectedBot(connected).withUpdatedBusinessIntro(intro)
        let profile = business.withUpdatedBirthday(appointment).withUpdatedPersonalChannel(channel).withUpdatedBotPreview(preview)
            .withUpdatedStarGiftsCount(0).withUpdatedStarRefProgram(program).withUpdatedVerification(verification).withUpdatedSendPaidMessageStars(stars)
        let permissions = profile.withUpdatedDisallowedGifts([.limited, .channel]).withUpdatedBotGroupAdminRights(groupRights)
            .withUpdatedBotChannelAdminRights(channelRights).withUpdatedStarRating(rating).withUpdatedPendingStarRating(pending)
            .withUpdatedMainProfileTab(.music).withUpdatedSavedMusic(music).withUpdatedNote(note)
        let all = permissions.withUpdatedMyCopyProtectionEnableDate(17).withUpdatedGramAddress("gram-fixture").withUpdatedWalletCard(wallet)
            .withUpdatedShareTheme(share).withUpdatedBotProfileWidget(widget).withUpdatedAbout("Original")
        let data = self.postbox(all)
        let restored = CachedUserData(decoder: self.fields(data))
        XCTAssertTrue(restored.isEqual(to: all))
        XCTAssertEqual(restored.businessHours, office)
        XCTAssertEqual(restored.businessLocation, officeLocation)
        XCTAssertEqual(restored.greetingMessage, greeting)
        XCTAssertEqual(restored.awayMessage, away)
        XCTAssertEqual(restored.connectedBot, connected)
        XCTAssertEqual(restored.businessIntro, .known(intro))
        XCTAssertEqual(restored.birthday, appointment)
        XCTAssertEqual(restored.personalChannel, .known(channel))
        XCTAssertEqual(restored.botPreview?.items.first?.timestamp, 7201)
        XCTAssertEqual(restored.botPreview?.alternativeLanguageCodes, ["en", "es"])
        XCTAssertEqual(restored.starRefProgram?.dailyRevenuePerUser, stars)
        XCTAssertEqual(restored.starRating?.nextLevelStars, 300)
        XCTAssertEqual(restored.pendingStarRating?.timestamp, 178)
        XCTAssertEqual(restored.savedMusic?.fileId.id, 97)
        XCTAssertEqual(restored.note?.entities.first?.range, 0 ..< 4)
        XCTAssertEqual(restored.walletCard?.monthlyProfit, -2)
        XCTAssertEqual(restored.shareTheme, share)
        XCTAssertEqual(restored.botProfileWidget?.payload, Data([3, 0, 255]))
        XCTAssertEqual(restored.botProfileWidget?.publicDataHash, -9)
        let wire = self.fields(data)
        XCTAssertEqual(wire.decodeOptionalInt32ForKey("starGiftsCount"), 0)
        XCTAssertEqual(wire.decodeOptionalInt32ForKey("disallowedGifts"), 18)
        XCTAssertEqual(wire.decodeOptionalInt32ForKey("myCopyProtectionEnableDate"), 17)
        XCTAssertEqual(wire.decodeOptionalStringForKey("gramAddress"), "gram-fixture")
        XCTAssertEqual(wire.decodeCodable(TelegramProfileTab.self, forKey: "mainProfileTab"), .music)

        let variants = [
            all.withUpdatedBusinessHours(nil), all.withUpdatedBusinessLocation(nil), all.withUpdatedGreetingMessage(nil),
            all.withUpdatedAwayMessage(nil), all.withUpdatedConnectedBot(nil), all.withUpdatedBusinessIntro(nil),
            all.withUpdatedBirthday(nil), all.withUpdatedPersonalChannel(nil), all.withUpdatedBotPreview(nil), all.withUpdatedStarGiftsCount(nil),
            all.withUpdatedStarRefProgram(nil), all.withUpdatedVerification(nil), all.withUpdatedSendPaidMessageStars(nil),
            all.withUpdatedDisallowedGifts([]), all.withUpdatedBotGroupAdminRights(nil), all.withUpdatedBotChannelAdminRights(nil),
            all.withUpdatedStarRating(nil), all.withUpdatedPendingStarRating(nil), all.withUpdatedMainProfileTab(nil),
            all.withUpdatedSavedMusic(nil), all.withUpdatedNote(nil), all.withUpdatedMyCopyProtectionEnableDate(nil),
            all.withUpdatedGramAddress(nil), all.withUpdatedWalletCard(nil), all.withUpdatedShareTheme(nil), all.withUpdatedBotProfileWidget(nil)
        ]
        for variant in variants {
            XCTAssertFalse(all.isEqual(to: variant))
            XCTAssertEqual(variant.about, "Original")
            XCTAssertTrue(CachedUserData(decoder: self.fields(self.postbox(variant))).isEqual(to: variant))
        }
        XCTAssertEqual(all.withUpdatedBusinessIntro(nil).businessIntro, .known(nil))
        XCTAssertEqual(all.withUpdatedPersonalChannel(nil).personalChannel, .known(nil))
        XCTAssertEqual(all.withUpdatedBotProfileWidget(nil).walletCard, wallet)
        XCTAssertEqual(all.withUpdatedWalletCard(nil).botProfileWidget, widget)
    }

    func testPersonalChannelGiftOptionAndBotPreviewCodecsKeepTheirPayloads() throws {
        initializeAccountManagement()
        let missing = try JSONDecoder().decode(CachedTelegramPersonalChannel.self, from: Data("{\"d\":44}".utf8))
        XCTAssertEqual(missing, .unknown)
        let channel = TelegramPersonalChannel(peerId: PeerId(96), subscriberCount: 0, topMessageId: -4)
        let variants: [CachedTelegramPersonalChannel] = [.unknown, .known(nil), .known(channel)]
        for (index, variant) in variants.enumerated() {
            let bytes = try JSONEncoder().encode(variant)
            let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            XCTAssertEqual(fields["d"] as? Int, index == 0 ? 0 : 1)
            XCTAssertEqual(fields["v"] != nil, index == 2)
            XCTAssertEqual(try JSONDecoder().decode(CachedTelegramPersonalChannel.self, from: bytes), variant)
        }
        XCTAssertNotEqual(channel, .init(peerId: PeerId(97), subscriberCount: 0, topMessageId: -4))
        XCTAssertNotEqual(channel, .init(peerId: PeerId(96), subscriberCount: nil, topMessageId: -4))
        XCTAssertNotEqual(channel, .init(peerId: PeerId(96), subscriberCount: 0, topMessageId: nil))

        let option = CachedPremiumGiftOption(months: 3, currency: "AED", amount: 9_007_199_254_740_993, botUrl: "https://offline.invalid/gift", storeProductId: "fixture.sku")
        let record = self.fields(self.postbox(option))
        XCTAssertEqual(record.decodeOptionalInt32ForKey("months"), 3)
        XCTAssertEqual(record.decodeOptionalStringForKey("currency"), "AED")
        XCTAssertEqual(record.decodeOptionalInt64ForKey("amount"), 9_007_199_254_740_993)
        XCTAssertEqual(record.decodeOptionalStringForKey("botUrl"), "https://offline.invalid/gift")
        XCTAssertEqual(record.decodeOptionalStringForKey("storeProductId"), "fixture.sku")
        XCTAssertEqual(CachedPremiumGiftOption(decoder: self.fields(self.postbox(option))), option)
        let giftWithoutLinks = CachedPremiumGiftOption(months: 6, currency: "EUR", amount: 54, botUrl: nil, storeProductId: nil)
        let sparseGift = self.fields(self.postbox(giftWithoutLinks))
        XCTAssertTrue(sparseGift.decodeNilForKey("botUrl"))
        XCTAssertTrue(sparseGift.decodeNilForKey("storeProductId"))

        let item = CachedUserData.BotPreview.Item(media: self.file(81), timestamp: 48)
        let changedTime = CachedUserData.BotPreview.Item(media: self.file(81), timestamp: 49)
        XCTAssertEqual(item, changedTime)
        XCTAssertNotEqual(item, CachedUserData.BotPreview.Item(media: self.file(82), timestamp: 48))
        XCTAssertNotEqual(try JSONEncoder().encode(item), try JSONEncoder().encode(changedTime))
        let decoded = try JSONDecoder().decode(CachedUserData.BotPreview.Item.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(decoded.timestamp, 48)
        XCTAssertEqual(decoded.media.id?.id, 81)
        let original = CachedUserData.BotPreview(items: [item], alternativeLanguageCodes: ["en", "ar"])
        XCTAssertNotEqual(original, .init(items: [], alternativeLanguageCodes: ["en", "ar"]))
        XCTAssertNotEqual(original, .init(items: [item], alternativeLanguageCodes: ["ar", "en"]))
        let note = CachedUserData.Note(text: "First", entities: [])
        XCTAssertNotEqual(note, .init(text: "Other", entities: []))
        XCTAssertNotEqual(note, .init(text: "First", entities: [.init(range: 0 ..< 4, type: .Bold)]))
    }

    func testCollectibleColorAndEmojiStatusKeepSignedColorsAndOptionalFields() throws {
        let names: [PeerNameColor] = [.red, .orange, .violet, .green, .cyan, .blue, .pink, .other(-11)]
        let values: [Int32] = [0, 1, 2, 3, 4, 5, 6, -11]
        for (name, value) in zip(names, values) {
            XCTAssertEqual(name.rawValue, value)
            XCTAssertEqual(PeerNameColor(rawValue: value), name)
            var builder = FlatBufferBuilder(initialSize: 128)
            let offset = name.encodeToFlatBuffers(builder: &builder)
            builder.finish(offset: offset)
            var data = ByteBuffer(data: builder.data)
            let record: TelegramCore_PeerNameColor = FlatBuffers_getRoot(byteBuffer: &data)
            XCTAssertEqual(record.value, value)
            XCTAssertEqual(try PeerNameColor(flatBuffersObject: record), name)
        }

        let color = PeerCollectibleColor(collectibleId: 9_007_199_254_740_993, giftEmojiFileId: 87, backgroundEmojiId: 91, accentColor: 0x80000000, colors: [0xffffffff, 1], darkAccentColor: 0xabcdef01, darkColors: [0xf0000002, 3])
        let json = try JSONEncoder().encode(color)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
        XCTAssertEqual(fields["accentColor"] as? Int32, Int32.min)
        XCTAssertEqual(fields["colors"] as? [Int32], [-1, 1])
        XCTAssertEqual(fields["darkColors"] as? [Int32], [-268_435_454, 3])
        XCTAssertEqual(try JSONDecoder().decode(PeerCollectibleColor.self, from: json), color)
        XCTAssertEqual(try self.flatColor(color), color)
        let empty = PeerCollectibleColor(collectibleId: 11, giftEmojiFileId: 12, backgroundEmojiId: 13, accentColor: 0, colors: [], darkAccentColor: nil, darkColors: nil)
        let emptyFlat = try self.flatColor(empty)
        XCTAssertEqual(emptyFlat.colors, [])
        XCTAssertNil(emptyFlat.darkColors)
        XCTAssertNil(emptyFlat.darkAccentColor)
        XCTAssertEqual(try JSONDecoder().decode(PeerCollectibleColor.self, from: JSONEncoder().encode(empty)), empty)

        let legacy = try JSONDecoder().decode(PeerEmojiStatus.self, from: Data("{\"fileId\":971,\"expirationDate\":0}".utf8))
        XCTAssertEqual(legacy.content, .emoji(fileId: 971))
        XCTAssertEqual(legacy.expirationDate, 0)
        XCTAssertEqual(legacy.emojiFileId, 971)
        XCTAssertEqual(legacy.associatedFileIds, [971])
        XCTAssertNil(legacy.color)
        let fallback = try JSONDecoder().decode(PeerEmojiStatus.self, from: Data("{}".utf8))
        XCTAssertEqual(fallback.content, .emoji(fileId: 0))
        XCTAssertNil(fallback.expirationDate)
        let gift = PeerEmojiStatus(content: .starGift(id: 199, fileId: 123, title: "Ceramic", slug: "ceramic-4", patternFileId: 989, innerColor: -11, outerColor: 12, patternColor: 13, textColor: 14), expirationDate: nil)
        XCTAssertNil(gift.emojiFileId)
        XCTAssertEqual(gift.fileId, 123)
        XCTAssertEqual(gift.associatedFileIds, [123, 989])
        XCTAssertEqual(gift.color, -11)
        for value in [legacy, gift] {
            XCTAssertEqual(try JSONDecoder().decode(PeerEmojiStatus.self, from: JSONEncoder().encode(value)), value)
            var builder = FlatBufferBuilder(initialSize: 256)
            let offset = value.encodeToFlatBuffers(builder: &builder)
            builder.finish(offset: offset)
            var bytes = ByteBuffer(data: builder.data)
            let record: TelegramCore_PeerEmojiStatus = FlatBuffers_getRoot(byteBuffer: &bytes)
            XCTAssertEqual(record.expirationDate, value.expirationDate ?? Int32.min)
            XCTAssertEqual(try PeerEmojiStatus(flatBuffersObject: record), value)
        }
        XCTAssertThrowsError(try JSONDecoder().decode(PeerEmojiStatus.self, from: Data("{\"content\":{\"discriminator\":99}}".utf8)))
    }

    func testBusinessHoursSplitOvernightAndRecognizeNearlyFullDays() throws {
        let hours = TelegramBusinessHours(timezoneId: "Asia/Dubai", weeklyTimeIntervals: [
            .init(startMinute: 8 * 60, endMinute: 9 * 60),
            .init(startMinute: 510, endMinute: 570),
            .init(startMinute: 23 * 60, endMinute: 26 * 60),
            .init(startMinute: 2_880, endMinute: 4_319),
            .init(startMinute: 5_000, endMinute: 4_999)
        ])
        let week = hours.weekMinuteSet()
        XCTAssertEqual(week.count, 1_709)
        XCTAssertTrue(week.contains(1_440))
        XCTAssertFalse(week.contains(1_560))
        XCTAssertFalse(week.contains(4_319))
        let days = hours.splitIntoWeekDays().map { day in
            switch day {
            case .closed: return "closed"
            case .open: return "open"
            case let .intervals(intervals):
                return intervals.map { "\($0.startMinute)-\($0.endMinute)" }.joined(separator: ",")
            }
        }
        XCTAssertEqual(days, ["480-570,1380-1560", "closed", "open", "closed", "closed", "closed", "closed"])
        XCTAssertEqual(try JSONDecoder().decode(TelegramBusinessHours.self, from: JSONEncoder().encode(hours)), hours)
        let boundary = TelegramBusinessHours.WorkingTimeInterval(startMinute: Int(Int32.min) - 1, endMinute: Int(Int32.max) + 1)
        let clipped = try JSONDecoder().decode(TelegramBusinessHours.WorkingTimeInterval.self, from: JSONEncoder().encode(boundary))
        XCTAssertEqual(clipped.startMinute, Int(Int32.min))
        XCTAssertEqual(clipped.endMinute, Int(Int32.max))
    }

    func testBusinessLinkRPCsReplaceEditDeleteAndRefreshPreferences() throws {
        try withAccount { account, engine in
            let first = "https://offline.invalid/first"
            let second = "https://offline.invalid/second"
            let bold = MessageTextEntity(range: 0 ..< 4, type: .Bold)
            let entity = wireWords(0xbd610bc9, 0, 4)
            engine.enqueue("account.createBusinessChatLink", [
                .value(self.link(first, message: "Talk", title: "Sales", entities: [entity], views: 2)),
                .value(self.link(second, message: "Inbox", views: 4)),
                .value(self.link(first, message: "Again", views: 9)),
                .error("CHATLINKS_TOO_MUCH"), .error("OTHER")
            ])
            engine.enqueue("account.editBusinessChatLink", [
                .value(self.link(second, message: "Edited", title: "New", views: 10)),
                .value(self.link("https://offline.invalid/third", message: "Added", views: 11)),
                .error("CHATLINKS_TOO_MUCH"), .error("OTHER")
            ])
            engine.enqueue("account.deleteBusinessChatLink", [.error("DELETE_REJECTED"), .value(wireWords(0x997275b5))])
            let remote = self.link(first, message: "Remote", views: 31)
            engine.enqueue("account.getBusinessChatLinks", [
                .error("REFRESH_REJECTED"),
                .value(wireWords(0xec43a2d1) + wireVector([remote]) + wireVector([]) + wireVector([]))
            ])

            let created = try self.linkResult(_internal_createBusinessChatLink(account: account, message: "Talk", entities: [bold], title: "Sales"))
            XCTAssertEqual(created.url, first)
            XCTAssertEqual(created.message, "Talk")
            XCTAssertEqual(created.entities, [bold])
            XCTAssertEqual(created.title, "Sales")
            XCTAssertEqual(created.viewCount, 2)
            _ = try self.linkResult(_internal_createBusinessChatLink(account: account, message: "Inbox", entities: [], title: nil))
            _ = try self.linkResult(_internal_createBusinessChatLink(account: account, message: "Again", entities: [], title: nil))
            XCTAssertEqual(try self.links(account).map(\.url), [second, first])
            XCTAssertEqual(try self.links(account).map(\.viewCount), [4, 9])
            XCTAssertEqual(try self.linkError(_internal_createBusinessChatLink(account: account, message: "Limited", entities: [], title: nil)), .tooManyLinks)
            XCTAssertEqual(try self.linkError(_internal_createBusinessChatLink(account: account, message: "Error", entities: [], title: nil)), .generic)

            _ = try self.linkResult(_internal_editBusinessChatLink(account: account, url: second, message: "Edited", entities: [], title: "New"))
            _ = try self.linkResult(_internal_editBusinessChatLink(account: account, url: "new-slug", message: "Added", entities: [], title: nil))
            XCTAssertEqual(try self.links(account).map(\.message), ["Edited", "Again", "Added"])
            XCTAssertEqual(try self.linkError(_internal_editBusinessChatLink(account: account, url: second, message: "Limited", entities: [], title: nil)), .generic)
            XCTAssertEqual(try self.linkError(_internal_editBusinessChatLink(account: account, url: second, message: "Error", entities: [], title: nil)), .generic)
            XCTAssertTrue(try self.terminal(_internal_deleteBusinessChatLink(account: account, url: second)))
            XCTAssertTrue(try self.terminal(_internal_deleteBusinessChatLink(account: account, url: first)))
            XCTAssertEqual(try self.links(account).map(\.message), ["Added"])
            let refresh = _internal_refreshBusinessChatLinks(postbox: account.postbox, network: account.network, accountPeerId: account.peerId)
            XCTAssertTrue(try self.terminal(refresh))
            XCTAssertEqual(try self.links(account).map(\.message), ["Added"])
            XCTAssertTrue(try self.terminal(refresh))
            XCTAssertEqual(try self.links(account).map(\.message), ["Remote"])

            let titled = wireWords(0x8851e68e, 0x11679fa7, 3) + self.string("Talk") + wireVector([entity]) + self.string("Sales")
            let create: [Data] = [titled] + ["Inbox", "Again", "Limited", "Error"].map {
                wireWords(0x8851e68e, 0x11679fa7, 0) + self.string($0)
            }
            let edited = wireWords(0x8c3410af) + self.string(second) + wireWords(0x11679fa7, 2) + self.string("Edited") + self.string("New")
            let edit: [Data] = [edited] + [("new-slug", "Added"), (second, "Limited"), (second, "Error")].map {
                wireWords(0x8c3410af) + self.string($0.0) + wireWords(0x11679fa7, 0) + self.string($0.1)
            }
            let delete: [Data] = [second, first].map { wireWords(0x60073674) + self.string($0) }
            let refreshes: [Data] = [wireWords(0x6f70dde1), wireWords(0x6f70dde1)]
            XCTAssertEqual(engine.payloads("account.createBusinessChatLink"), create)
            XCTAssertEqual(engine.payloads("account.editBusinessChatLink"), edit)
            XCTAssertEqual(engine.payloads("account.deleteBusinessChatLink"), delete)
            XCTAssertEqual(engine.payloads("account.getBusinessChatLinks"), refreshes)
        }
    }

    func testApiModelAdaptersPreserveProfilesGeoPointsAndRatingBoundaries() {
        let tabs: [TelegramProfileTab] = [.files, .gifs, .gifts, .links, .media, .music, .posts, .voice]
        for (index, tab) in tabs.enumerated() {
            XCTAssertEqual(tab.rawValue, Int32(index))
            XCTAssertEqual(TelegramProfileTab(apiTab: tab.apiTab), tab)
        }
        let standard = PeerEmojiStatus(apiStatus: .emojiStatus(.init(flags: 1, documentId: 345, until: 3200)))
        XCTAssertEqual(standard?.content, .emoji(fileId: 345))
        XCTAssertEqual(standard?.expirationDate, 3200)
        let collectible = PeerEmojiStatus(apiStatus: .emojiStatusCollectible(.init(flags: 0, collectibleId: 48, documentId: 99, title: "Star", slug: "star-48", patternDocumentId: 199, centerColor: -18, edgeColor: 27, patternColor: 45, textColor: 54, until: nil)))
        XCTAssertEqual(collectible?.content, .starGift(id: 48, fileId: 99, title: "Star", slug: "star-48", patternFileId: 199, innerColor: -18, outerColor: 27, patternColor: 45, textColor: 54))
        XCTAssertNil(collectible?.expirationDate)
        XCTAssertNil(PeerEmojiStatus(apiStatus: .emojiStatusEmpty))
        XCTAssertNil(PeerEmojiStatus(apiStatus: .inputEmojiStatusCollectible(.init(flags: 0, collectibleId: 48, until: nil))))

        let coordinates = TelegramBusinessLocation.Coordinates(latitude: 1.5, longitude: -67.5)
        let location = TelegramBusinessLocation(apiLocation: .businessLocation(.init(flags: 1, geoPoint: .geoPoint(.init(flags: 1, long: -67.5, lat: 1.5, accessHash: 10, accuracyRadius: 40)), address: "On map")))
        XCTAssertEqual(location.address, "On map")
        XCTAssertEqual(location.coordinates, coordinates)
        guard case let .inputGeoPoint(point) = coordinates.apiInputGeoPoint else { return XCTFail("Expected geographic input") }
        XCTAssertEqual(point.flags, 0)
        XCTAssertEqual(point.lat, 1.5)
        XCTAssertEqual(point.long, -67.5)
        XCTAssertNil(point.accuracyRadius)
        XCTAssertNil(TelegramBusinessLocation.Coordinates(apiGeoPoint: .geoPointEmpty))

        let interval = TelegramBusinessHours.WorkingTimeInterval(startMinute: 70, endMinute: 190)
        let businessHours = TelegramBusinessHours(apiWorkingHours: .businessWorkHours(.init(flags: 1, timezoneId: "UTC", weeklyOpen: [interval.apiInterval])))
        XCTAssertEqual(businessHours.timezoneId, "UTC")
        XCTAssertEqual(businessHours.weeklyTimeIntervals, [interval])
        let output = TelegramBusinessHours(apiWorkingHours: businessHours.apiBusinessHours)
        XCTAssertEqual(output, businessHours)
        let rating = TelegramStarRating(apiRating: .starsRating(.init(flags: 1, level: -2, currentLevelStars: 10, stars: 14, nextLevelStars: 19)))
        XCTAssertEqual(rating.level, -2)
        XCTAssertEqual(rating.currentLevelStars, 10)
        XCTAssertEqual(rating.stars, 14)
        XCTAssertEqual(rating.nextLevelStars, 19)
        let program = TelegramStarRefProgram(apiStarRefProgram: .starRefProgram(.init(flags: 3, botId: 109, commissionPermille: 17, durationMonths: 9, endDate: 3100, dailyRevenuePerUser: nil)))
        XCTAssertEqual(program.botId, PeerId(109))
        XCTAssertEqual(program.commissionPermille, 17)
        XCTAssertEqual(program.durationMonths, 9)
        XCTAssertEqual(program.endDate, 3100)
        XCTAssertNil(program.dailyRevenuePerUser)
    }

    private func decode(_ write: (PostboxEncoder) -> Void) -> CachedUserData {
        let encoder = PostboxEncoder()
        write(encoder)
        return CachedUserData(decoder: self.fields(encoder.makeData()))
    }

    private func postbox(_ value: PostboxCoding) -> Data {
        let encoder = PostboxEncoder()
        value.encode(encoder)
        return encoder.makeData()
    }

    private func fields(_ data: Data) -> PostboxDecoder {
        return PostboxDecoder(buffer: MemoryBuffer(data: data))
    }

    private func photo(_ id: Int64) -> TelegramMediaImage {
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func file(_ id: Int64) -> TelegramMediaFile {
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
            resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
            mimeType: "audio/mp4", size: 80, attributes: [.FileName(fileName: "fixture.m4a")], alternativeRepresentations: [])
    }

    private func flatColor(_ color: PeerCollectibleColor) throws -> PeerCollectibleColor {
        var builder = FlatBufferBuilder(initialSize: 128)
        let offset = color.encodeToFlatBuffers(builder: &builder)
        builder.finish(offset: offset)
        var bytes = ByteBuffer(data: builder.data)
        let record: TelegramCore_PeerCollectibleColor = FlatBuffers_getRoot(byteBuffer: &bytes)
        return try PeerCollectibleColor(flatBuffersObject: record)
    }

    private func linkResult(_ signal: Signal<TelegramBusinessChatLinks.Link, AddBusinessChatLinkError>) throws -> TelegramBusinessChatLinks.Link {
        let result = signal |> map(Optional.init) |> `catch` { _ -> Signal<TelegramBusinessChatLinks.Link?, NoError> in .single(nil) }
        return try XCTUnwrap(try self.first(result))
    }

    private func linkError(_ signal: Signal<TelegramBusinessChatLinks.Link, AddBusinessChatLinkError>) throws -> AddBusinessChatLinkError {
        let result = signal |> map { _ -> AddBusinessChatLinkError? in nil }
            |> `catch` { error -> Signal<AddBusinessChatLinkError?, NoError> in .single(error) }
        return try XCTUnwrap(try self.first(result))
    }

    private func links(_ account: Account) throws -> [TelegramBusinessChatLinks.Link] {
        return try self.first(account.postbox.transaction {
            $0.getPreferencesEntry(key: PreferencesKeys.businessLinks())?.get(TelegramBusinessChatLinks.self)?.links ?? []
        })
    }

    private func link(_ url: String, message: String, title: String? = nil, entities: [Data] = [], views: UInt32) -> Data {
        var flags: UInt32 = title == nil ? 0 : 2
        if !entities.isEmpty { flags |= 1 }
        var result = wireWords(0xb4ae666f, flags) + self.string(url) + self.string(message)
        if !entities.isEmpty { result += wireVector(entities) }
        if let title { result += self.string(title) }
        return result + wireWords(views)
    }

    private func string(_ value: String) -> Data {
        let bytes = Data(value.utf8)
        var data = Data([UInt8(bytes.count)])
        data += bytes
        data += Data(count: (4 - data.count % 4) % 4)
        return data
    }
}
