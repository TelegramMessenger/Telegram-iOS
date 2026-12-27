import Postbox
import XCTest
@testable import TelegramCore

final class CachedGroupContractTests: XCTestCase {
    private let owner = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(10))
    private let member = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(20))
    private let inviter = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(30))
    private let bot = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(40))
    private let joinPeer = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(50))
    private let pinned = MessageId(
        peerId: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(60)),
        namespace: Namespaces.Message.Cloud, id: 17
    )

    private func populated() -> CachedGroupData {
        let participants = CachedGroupParticipants(participants: [
            .creator(id: owner, rank: "Owner"),
            .member(id: member, invitedBy: owner, invitedAt: 75, rank: nil)
        ], version: 42)
        let botInfo = BotInfo(
            description: "Helper", photo: nil, video: nil, commands: [], menuButton: .commands,
            privacyPolicyUrl: nil, appSettings: nil, verifierSettings: nil
        )
        let image = TelegramMediaImage(
            imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 80), representations: [],
            immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []
        )
        let call = CachedChannelData.ActiveCall(
            id: 9_007_199_254_740_993, accessHash: -9_007_199_254_740_995, title: "Town hall",
            scheduleTimestamp: 1250, subscribedToScheduled: true, isStream: true
        )
        return CachedGroupData(
            participants: participants, exportedInvitation: .publicJoinRequest,
            botInfos: [CachedPeerBotInfo(peerId: owner, botInfo: botInfo), CachedPeerBotInfo(peerId: bot, botInfo: botInfo)],
            peerStatusSettings: PeerStatusSettings(flags: [.canReport, .suggestAddMembers], requestChatTitle: "Review"),
            pinnedMessageId: pinned, about: "Garden chat 🌱", flags: [.canChangeUsername, .hasWelcomeMessages],
            hasScheduledMessages: true, invitedBy: inviter, photo: image,
            activeCall: call, autoremoveTimeout: .known(.init(peerValue: 3600)), callJoinPeerId: joinPeer,
            chatTheme: .emoticon("🌙"), inviteRequestsPending: 0,
            reactionSettings: .known(PeerReactionSettings(
                allowedReactions: .limited([.builtin("👍"), .custom(9_007_199_254_740_994)]),
                maxReactionCount: 3, starsAllowed: false
            ))
        )
    }

    private func decode(_ encoder: PostboxEncoder) -> CachedGroupData {
        return CachedGroupData(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
    }

    func testNewAndMissingRecordsUseUnknownDefaultsAndNoReferences() {
        let fresh = CachedGroupData()
        let missing = decode(PostboxEncoder())

        for value in [fresh, missing] {
            XCTAssertNil(value.participants)
            XCTAssertNil(value.exportedInvitation)
            XCTAssertTrue(value.botInfos.isEmpty)
            XCTAssertNil(value.peerStatusSettings)
            XCTAssertNil(value.pinnedMessageId)
            XCTAssertNil(value.about)
            XCTAssertEqual(value.flags.rawValue, 0)
            XCTAssertFalse(value.hasScheduledMessages)
            XCTAssertNil(value.invitedBy)
            XCTAssertNil(value.photo)
            XCTAssertEqual(value.autoremoveTimeout, .unknown)
            XCTAssertNil(value.activeCall)
            XCTAssertNil(value.callJoinPeerId)
            XCTAssertNil(value.chatTheme)
            XCTAssertNil(value.inviteRequestsPending)
            XCTAssertNil(value.reactionSettings.knownValue)
            XCTAssertNil(value.associatedHistoryMessageId)
            XCTAssertTrue(value.peerIds.isEmpty)
            XCTAssertTrue(value.messageIds.isEmpty)
        }

        let encoder = PostboxEncoder()
        fresh.encode(encoder)
        let wire = PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))
        for key in ["p", "i", "pss", "pm.p", "pm.n", "pm.i", "ab", "invBy", "ph", "activeCall", "callJoinPeerId", "ct", "irp", "reactionSettings"] {
            XCTAssertTrue(wire.decodeNilForKey(key), key)
        }
        XCTAssertTrue(decode(encoder).isEqual(to: fresh))
    }

    func testPopulatedRecordEmitsStableKeysAndKeepsTypedValues() throws {
        let original = populated()
        let encoder = PostboxEncoder()
        original.encode(encoder)
        let wire = PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))
        let stored = decode(encoder)

        XCTAssertEqual(CachedGroupFlags.canChangeUsername.rawValue, 1)
        XCTAssertEqual(CachedGroupFlags.translationHidden.rawValue, 2)
        XCTAssertEqual(CachedGroupFlags.hasWelcomeMessages.rawValue, 4)
        XCTAssertEqual(wire.decodeInt64ForKey("pm.p", orElse: 0), 4_294_967_356)
        XCTAssertEqual(wire.decodeOptionalInt32ForKey("pm.n"), 0)
        XCTAssertEqual(wire.decodeOptionalInt32ForKey("pm.i"), 17)
        XCTAssertEqual(wire.decodeOptionalStringForKey("ab"), "Garden chat 🌱")
        XCTAssertEqual(wire.decodeInt32ForKey("fl", orElse: -1), 5)
        XCTAssertTrue(wire.decodeBoolForKey("hsm", orElse: false))
        XCTAssertEqual(wire.decodeOptionalInt64ForKey("invBy"), 30)
        XCTAssertEqual(wire.decodeOptionalInt64ForKey("callJoinPeerId"), 8_589_934_642)
        XCTAssertEqual(wire.decodeOptionalInt32ForKey("irp"), 0)
        let themeBytes = try XCTUnwrap(wire.decodeDataForKey("ct"))
        XCTAssertEqual(try AdaptedPostboxDecoder().decode(ChatTheme.self, from: themeBytes), .emoticon("🌙"))
        XCTAssertTrue(stored.isEqual(to: original))
        XCTAssertEqual(stored.participants?.version, 42)
        XCTAssertEqual(stored.botInfos.map(\.peerId), [owner, bot])
        XCTAssertEqual(stored.botInfos.map { $0.botInfo.description }, ["Helper", "Helper"])
        XCTAssertEqual(stored.exportedInvitation, .publicJoinRequest)
        XCTAssertEqual(stored.photo?.imageId.id, 80)
        XCTAssertEqual(stored.autoremoveTimeout, .known(.init(peerValue: 3600)))
        XCTAssertEqual(stored.activeCall?.id, 9_007_199_254_740_993)
        XCTAssertEqual(stored.activeCall?.isStream, true)
        XCTAssertEqual(stored.reactionSettings.knownValue, PeerReactionSettings(
            allowedReactions: .limited([.builtin("👍"), .custom(9_007_199_254_740_994)]), maxReactionCount: 3, starsAllowed: false
        ))
        XCTAssertEqual(stored.messageIds, Set([pinned]))
        XCTAssertEqual(original.peerIds, Set([owner, member, inviter, bot]))
        XCTAssertEqual(stored.peerIds, Set([owner, member, bot]))
        XCTAssertEqual(stored.invitedBy, inviter)
    }

    func testCopyMethodsRecomputeReferencesAndPreserveOtherFields() {
        let original = populated()
        let roster = original.withUpdatedParticipants(CachedGroupParticipants(participants: [.creator(id: inviter, rank: nil)], version: 43))
        let noBots = roster.withUpdatedBotInfos([])
        let newInviter = noBots.withUpdatedInvitedBy(member)
        let unpinned = newInviter.withUpdatedPinnedMessageId(nil)

        XCTAssertEqual(roster.peerIds, Set([owner, inviter, bot]))
        XCTAssertEqual(roster.participants?.version, 43)
        XCTAssertEqual(noBots.peerIds, Set([inviter]))
        XCTAssertEqual(newInviter.peerIds, Set([inviter, member]))
        XCTAssertEqual(unpinned.peerIds, Set([inviter, member]))
        XCTAssertTrue(unpinned.messageIds.isEmpty)
        XCTAssertNil(unpinned.pinnedMessageId)
        XCTAssertEqual(unpinned.activeCall, original.activeCall)
        XCTAssertEqual(unpinned.about, "Garden chat 🌱")
        XCTAssertEqual(unpinned.photo?.imageId.id, 80)
        XCTAssertEqual(unpinned.reactionSettings, original.reactionSettings)
        XCTAssertEqual(original.peerIds, Set([owner, member, inviter, bot]))
        XCTAssertEqual(original.messageIds, Set([pinned]))

        let cleared = unpinned.withUpdatedParticipants(nil).withUpdatedExportedInvitation(nil)
            .withUpdatedPeerStatusSettings(nil).withUpdatedAbout(nil).withUpdatedFlags([])
            .withUpdatedHasScheduledMessages(false).withUpdatedInvitedBy(nil).withUpdatedPhoto(nil)
            .withUpdatedActiveCall(nil).withUpdatedAutoremoveTimeout(.unknown).withUpdatedCallJoinPeerId(nil)
            .withUpdatedChatTheme(nil).withUpdatedInviteRequestsPending(nil).withUpdatedReactionSettings(.unknown)

        XCTAssertTrue(cleared.isEqual(to: CachedGroupData()))
        XCTAssertTrue(cleared.peerIds.isEmpty)
        XCTAssertNil(cleared.photo)
        XCTAssertFalse(original.isEqual(to: CachedUserData()))
        XCTAssertFalse(original.isEqual(to: original.withUpdatedActiveCall(nil)))
        XCTAssertFalse(original.isEqual(to: original.withUpdatedCallJoinPeerId(nil)))
        XCTAssertFalse(original.isEqual(to: original.withUpdatedReactionSettings(.unknown)))
    }

    func testLegacyFieldsFallbackAndPrecedence() throws {
        let legacy = PostboxEncoder()
        legacy.encodeInt32(2, forKey: "pcs")
        legacy.encodeObject(PeerStatusSettings(flags: [.spam], requestChatTitle: "Current"), forKey: "pss")
        legacy.encodeInt64(pinned.peerId.toInt64(), forKey: "pm.p")
        legacy.encodeInt32(17, forKey: "pm.i")
        legacy.encodeData(try AdaptedPostboxEncoder().encode(PeerAllowedReactions.all), forKey: "ct")
        legacy.encodeString("☀️", forKey: "te")
        legacy.encodeStringArray(["❤️", "👍"], forKey: "allowedReactions")
        legacy.encode(PeerAllowedReactions.empty, forKey: "allowedReactionSet")
        let recovered = decode(legacy)

        XCTAssertEqual(recovered.peerStatusSettings?.flags, [.canReport])
        XCTAssertNil(recovered.peerStatusSettings?.requestChatTitle)
        XCTAssertNil(recovered.pinnedMessageId)
        XCTAssertTrue(recovered.messageIds.isEmpty)
        XCTAssertEqual(recovered.chatTheme, .emoticon("☀️"))
        XCTAssertEqual(recovered.reactionSettings.knownValue, PeerReactionSettings(
            allowedReactions: .limited([.builtin("❤️"), .builtin("👍")]), maxReactionCount: nil, starsAllowed: nil
        ))

        let typed = PostboxEncoder()
        typed.encode(PeerAllowedReactions.all, forKey: "allowedReactionSet")
        XCTAssertEqual(decode(typed).reactionSettings.knownValue?.allowedReactions, .all)

        let modern = PostboxEncoder()
        modern.encode(PeerReactionSettings(allowedReactions: .empty, maxReactionCount: 0, starsAllowed: true), forKey: "reactionSettings")
        modern.encodeStringArray(["👍"], forKey: "allowedReactions")
        modern.encode(PeerAllowedReactions.all, forKey: "allowedReactionSet")
        modern.encodeObject(CachedPeerAutoremoveTimeout.known(nil), forKey: "artv")
        let current = decode(modern)
        XCTAssertEqual(current.reactionSettings.knownValue, PeerReactionSettings(allowedReactions: .empty, maxReactionCount: 0, starsAllowed: true))
        XCTAssertEqual(current.autoremoveTimeout, .known(nil))
    }

    func testReactionSettingsDiscriminantsAndEquality() throws {
        let reactions: [(value: PeerAllowedReactions, tag: Int)] = [
            (.all, 0), (.limited([.builtin("👍")]), 1), (.empty, 2)
        ]
        for fixture in reactions {
            let data = try JSONEncoder().encode(fixture.value)
            let wire = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

            XCTAssertEqual(wire["_d"] as? Int, fixture.tag)
            XCTAssertEqual(wire["r"] != nil, fixture.tag == 1)
            XCTAssertEqual(try JSONDecoder().decode(PeerAllowedReactions.self, from: data), fixture.value)
        }

        let settings = PeerReactionSettings(allowedReactions: .all, maxReactionCount: 2, starsAllowed: false)
        XCTAssertEqual(settings, settings)
        XCTAssertEqual(settings, PeerReactionSettings(allowedReactions: .all, maxReactionCount: 2, starsAllowed: false))
        XCTAssertNotEqual(settings, PeerReactionSettings(allowedReactions: .empty, maxReactionCount: 2, starsAllowed: false))
        XCTAssertNotEqual(settings, PeerReactionSettings(allowedReactions: .all, maxReactionCount: nil, starsAllowed: false))
        XCTAssertNotEqual(settings, PeerReactionSettings(allowedReactions: .all, maxReactionCount: 2, starsAllowed: nil))
    }
}
