import XCTest
import Postbox
@testable import TelegramCore

final class ReactionContractTests: XCTestCase {
    func testReactionVariantsUseDistinctKeysInBothCodecs() throws {
        let variants: [(MessageReaction.Reaction, String?, Int64?, Int64?)] = [
            (.builtin("👍"), "👍", nil, nil),
            (.custom(9007199254740993), nil, 9007199254740993, nil),
            (.stars, nil, nil, 0)
        ]
        for (reaction, builtin, custom, stars) in variants {
            let encoder = PostboxEncoder()
            reaction.encode(encoder)
            let fields = decoder(encoder)
            XCTAssertEqual(fields.decodeOptionalStringForKey("v"), builtin)
            XCTAssertEqual(fields.decodeOptionalInt64ForKey("cfid"), custom)
            XCTAssertEqual(fields.decodeOptionalInt64ForKey("star"), stars)
            XCTAssertEqual(MessageReaction.Reaction(decoder: decoder(encoder)), reaction)

            let data = try JSONEncoder().encode(reaction)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(json.count, 1)
            XCTAssertEqual(json["v"] as? String, builtin)
            XCTAssertEqual(json["cfid"] as? Int64, custom)
            XCTAssertEqual(json["star"] as? Int64, stars)
            XCTAssertEqual(try JSONDecoder().decode(MessageReaction.Reaction.self, from: data), reaction)
        }
    }

    func testReactionPrecedenceAndMissingDiscriminator() throws {
        let encoder = PostboxEncoder()
        encoder.encodeInt64(99, forKey: "cfid")
        encoder.encodeInt64(-1, forKey: "star")
        encoder.encodeString("", forKey: "v")
        XCTAssertEqual(MessageReaction.Reaction(decoder: decoder(encoder)), .builtin(""))
        XCTAssertEqual(MessageReaction.Reaction(decoder: decoder(PostboxEncoder())), .custom(0))

        let builtin = Data(#"{"cfid":99,"star":-1,"v":""}"#.utf8)
        let stars = Data(#"{"cfid":99,"star":-1,"v":null}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(MessageReaction.Reaction.self, from: builtin), .builtin(""))
        XCTAssertEqual(try JSONDecoder().decode(MessageReaction.Reaction.self, from: stars), .stars)
        XCTAssertThrowsError(try JSONDecoder().decode(MessageReaction.Reaction.self, from: Data("{}".utf8)))
    }

    func testReactionOrderingCoversEveryVariantPair() {
        let ordered: [MessageReaction.Reaction] = [.stars, .builtin("a"), .builtin("z"), .custom(-7), .custom(9)]
        let scrambled: [MessageReaction.Reaction] = [.builtin("z"), .custom(9), .stars, .builtin("a"), .custom(-7)]
        for (leftIndex, left) in ordered.enumerated() {
            for (rightIndex, right) in ordered.enumerated() {
                XCTAssertEqual(left < right, leftIndex < rightIndex)
            }
        }
        XCTAssertEqual(scrambled.sorted(), ordered)
    }

    func testMessageReactionCodecsCanonicalizeLegacySelection() throws {
        let legacy = PostboxEncoder()
        legacy.encodeString("👍", forKey: "v")
        legacy.encodeInt32(8, forKey: "c")
        legacy.encodeInt32(-1, forKey: "s")
        let decoded = MessageReaction(decoder: decoder(legacy))
        XCTAssertEqual(decoded, MessageReaction(value: .builtin("👍"), count: 8, chosenOrder: 0))
        XCTAssertTrue(decoded.isSelected)

        let current = PostboxEncoder()
        current.encodeInt64(9007199254740993, forKey: "cfid")
        current.encodeInt32(Int32.min, forKey: "cord")
        current.encodeInt32(1, forKey: "s")
        XCTAssertEqual(MessageReaction(decoder: decoder(current)), MessageReaction(value: .custom(9007199254740993), count: 0, chosenOrder: Int(Int32.min)))
        XCTAssertFalse(MessageReaction(decoder: decoder(PostboxEncoder())).isSelected)

        let fixtures: [(String, MessageReaction.Reaction, Int32, Int?)] = [
            (#"{"v":"👍","c":8,"s":-1}"#, .builtin("👍"), 8, 0),
            (#"{"cfid":9007199254740993,"c":9,"cord":-2,"s":1}"#, .custom(9007199254740993), 9, -2),
            (#"{"star":99,"c":3,"s":0}"#, .stars, 3, nil)
        ]
        for (input, value, count, chosenOrder) in fixtures {
            let reaction = try JSONDecoder().decode(MessageReaction.self, from: Data(input.utf8))
            XCTAssertEqual(reaction.value, value)
            XCTAssertEqual(reaction.count, count)
            XCTAssertEqual(reaction.chosenOrder, chosenOrder)

            let encoder = PostboxEncoder()
            reaction.encode(encoder)
            let fields = decoder(encoder)
            XCTAssertEqual(fields.decodeOptionalInt32ForKey("c"), count)
            XCTAssertEqual(fields.decodeOptionalInt32ForKey("cord"), chosenOrder.map { Int32($0) })
            XCTAssertEqual(fields.decodeNilForKey("cord"), chosenOrder == nil)
            XCTAssertFalse(fields.containsKey("s"))
            XCTAssertEqual(MessageReaction(decoder: decoder(encoder)), reaction)

            let data = try JSONEncoder().encode(reaction)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(json["c"] as? Int32, count)
            XCTAssertEqual(json["cord"] as? Int, chosenOrder)
            XCTAssertEqual(json.keys.contains("cord"), chosenOrder != nil)
            XCTAssertNil(json["s"])
            switch value {
            case let .builtin(value): XCTAssertEqual(json["v"] as? String, value)
            case let .custom(id): XCTAssertEqual(json["cfid"] as? Int64, id)
            case .stars: XCTAssertEqual(json["star"] as? Int64, 0)
            }
        }
    }

    func testMessageTagsHaveStableBytesAndLength() {
        let fixtures: [(MessageReaction.Reaction, [UInt8])] = [
            (.builtin("👍"), [0, 0, 4, 0xf0, 0x9f, 0x91, 0x8d]),
            (.custom(0x0102_0304_0506_0708), [0, 1, 8, 7, 6, 5, 4, 3, 2, 1]),
            (.stars, [0, 2])
        ]
        for (reaction, bytes) in fixtures {
            XCTAssertEqual(ReactionsMessageAttribute.messageTag(reaction: reaction).makeData(), Data(bytes))
            XCTAssertEqual(ReactionsMessageAttribute.reactionFromMessageTag(tag: MemoryBuffer(data: Data(bytes))), reaction)
        }

        let longer = ReactionsMessageAttribute.messageTag(reaction: .builtin(String(repeating: "x", count: 256)))
        XCTAssertEqual(longer.makeData(), Data([0, 0, 255] + Array(repeating: 120, count: 255)))
        XCTAssertEqual(ReactionsMessageAttribute.reactionFromMessageTag(tag: longer), .builtin(String(repeating: "x", count: 255)))

        let rejected: [[UInt8]] = [[0], [1, 2], [0, 3], [0, 0, 1, 0xff], [0, 0, 2, 0x41], [0, 1, 0, 0]]
        for bytes in rejected {
            XCTAssertNil(ReactionsMessageAttribute.reactionFromMessageTag(tag: MemoryBuffer(data: Data(bytes))))
        }
    }

    func testReactionAttributeCodecDependenciesAndSeenUpdate() {
        let original = ReactionsMessageAttribute(
            canViewList: false, isTags: true,
            reactions: [
                .init(value: .builtin("👍"), count: 1, chosenOrder: 2),
                .init(value: .custom(55), count: 4, chosenOrder: nil),
                .init(value: .stars, count: 9, chosenOrder: -1),
                .init(value: .custom(55), count: 2, chosenOrder: nil),
                .init(value: .custom(56), count: 1, chosenOrder: nil)
            ],
            recentPeers: [
                .init(value: .builtin("👍"), isLarge: true, isUnseen: true, isMy: false, peerId: PeerId(20), timestamp: 44),
                .init(value: .custom(99), isLarge: false, isUnseen: false, isMy: true, peerId: PeerId(21), timestamp: nil),
                .init(value: .stars, isLarge: false, isUnseen: true, isMy: false, peerId: PeerId(20), timestamp: Int32.max)
            ],
            topPeers: [
                .init(peerId: nil, count: 7, isTop: true, isMy: false, isAnonymous: true),
                .init(peerId: PeerId(22), count: 2, isTop: false, isMy: true, isAnonymous: false)
            ]
        )
        let encoder = PostboxEncoder()
        original.encode(encoder)
        let fields = decoder(encoder)
        XCTAssertEqual(fields.decodeOptionalBoolForKey("vl"), false)
        XCTAssertEqual(fields.decodeOptionalBoolForKey("tg"), true)

        let restored = ReactionsMessageAttribute(decoder: decoder(encoder))
        XCTAssertEqual(restored, original)
        XCTAssertEqual(restored.recentPeers.map(\.timestamp), [44, nil, Int32.max])
        XCTAssertEqual(restored.topPeers.map(\.peerId), [nil, PeerId(22)])
        XCTAssertEqual(restored.topPeers.map(\.isAnonymous), [true, false])
        XCTAssertEqual(restored.associatedPeerIds, [PeerId(20), PeerId(21), PeerId(20)])
        XCTAssertEqual(restored.associatedMediaIds, [MediaId(namespace: Namespaces.Media.CloudFile, id: 55), MediaId(namespace: Namespaces.Media.CloudFile, id: 56)])
        XCTAssertTrue(restored.hasUnseen)

        let seen = restored.withAllSeen()
        XCTAssertFalse(seen.hasUnseen)
        XCTAssertEqual(seen.recentPeers.map(\.isUnseen), [false, false, false])
        XCTAssertEqual(seen.recentPeers.map(\.timestamp), [44, nil, Int32.max])
        XCTAssertEqual(seen.recentPeers.map(\.isLarge), [true, false, false])
        XCTAssertEqual(seen.recentPeers.map(\.isMy), [false, true, false])
        XCTAssertEqual(seen.reactions.map(\.count), [1, 4, 9, 2, 1])
        XCTAssertEqual(seen.topPeers.map(\.count), [7, 2])
        XCTAssertTrue(restored.hasUnseen)
        XCTAssertNotEqual(restored, seen)

        let legacy = ReactionsMessageAttribute(decoder: decoder(PostboxEncoder()))
        XCTAssertTrue(legacy.canViewList)
        XCTAssertFalse(legacy.isTags)
        XCTAssertFalse(legacy.hasUnseen)
        XCTAssertEqual(legacy.reactions, [])
        XCTAssertEqual(legacy.topPeers, [])
    }

    func testAttributeEqualityChecksFlagsAndEveryCollection() {
        let base = ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: [], recentPeers: [], topPeers: [])
        let peer = ReactionsMessageAttribute.RecentPeer(value: .stars, isLarge: false, isUnseen: false, isMy: false, peerId: PeerId(19), timestamp: nil)
        let top = ReactionsMessageAttribute.TopPeer(peerId: nil, count: 2, isTop: true, isMy: false, isAnonymous: true)
        let variations = [
            ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [], recentPeers: [], topPeers: []),
            ReactionsMessageAttribute(canViewList: false, isTags: true, reactions: [], recentPeers: [], topPeers: []),
            ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: [.init(value: .stars, count: 1, chosenOrder: nil)], recentPeers: [], topPeers: []),
            ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: [], recentPeers: [peer], topPeers: []),
            ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: [], recentPeers: [], topPeers: [top])
        ]
        for variation in variations {
            XCTAssertNotEqual(base, variation)
        }
        XCTAssertEqual(base, base.withAllSeen())
    }

    func testPendingReactionCodecDeduplicatesDependencies() {
        let pending = PendingReactionsMessageAttribute(
            accountPeerId: PeerId(30), reactions: [
                .init(value: .custom(44), sendAsPeerId: PeerId(30)),
                .init(value: .builtin("⭐"), sendAsPeerId: PeerId(31)),
                .init(value: .custom(44), sendAsPeerId: PeerId(31)),
                .init(value: .stars, sendAsPeerId: nil),
                .init(value: .custom(45), sendAsPeerId: nil)
            ], isLarge: true, storeAsRecentlyUsed: true, isTags: true
        )
        let encoder = PostboxEncoder()
        pending.encode(encoder)
        let fields = decoder(encoder)
        XCTAssertEqual(fields.decodeOptionalInt64ForKey("ap"), 30)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("l"), 1)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("used"), 1)
        XCTAssertEqual(fields.decodeOptionalBoolForKey("itag"), true)

        let restored = PendingReactionsMessageAttribute(decoder: decoder(encoder))
        XCTAssertEqual(restored.reactions.map(\.value), [.custom(44), .builtin("⭐"), .custom(44), .stars, .custom(45)])
        XCTAssertEqual(restored.reactions.map(\.sendAsPeerId), [PeerId(30), PeerId(31), PeerId(31), nil, nil])
        XCTAssertEqual(restored.associatedPeerIds, [PeerId(30), PeerId(31)])
        XCTAssertEqual(restored.associatedMediaIds, [MediaId(namespace: Namespaces.Media.CloudFile, id: 44), MediaId(namespace: Namespaces.Media.CloudFile, id: 45)])

        let legacy = PendingReactionsMessageAttribute(decoder: decoder(PostboxEncoder()))
        let canonical = PostboxEncoder()
        legacy.encode(canonical)
        XCTAssertTrue(decoder(canonical).decodeNilForKey("ap"))
        XCTAssertEqual(legacy.reactions, [])
        XCTAssertEqual(legacy.associatedPeerIds, [])
        XCTAssertFalse(legacy.isLarge)
        XCTAssertFalse(legacy.storeAsRecentlyUsed)
        XCTAssertFalse(legacy.isTags)
    }

    func testPaidReactionCodecPrefersCurrentPrivacyAndReadsLegacyAnonymity() {
        let legacy = PostboxEncoder()
        legacy.encodeBool(true, forKey: "anon")
        let restoredLegacy = PendingStarsReactionsMessageAttribute(decoder: decoder(legacy))
        XCTAssertEqual(restoredLegacy.privacy, .anonymous)
        XCTAssertEqual(restoredLegacy.count, 1)
        XCTAssertEqual(restoredLegacy.associatedPeerIds, [])
        XCTAssertEqual(PendingStarsReactionsMessageAttribute(decoder: decoder(PostboxEncoder())).privacy, .default)

        let current = PendingStarsReactionsMessageAttribute(accountPeerId: PeerId(77), count: 12, privacy: .peer(PeerId(78)))
        let encoder = PostboxEncoder()
        current.encode(encoder)
        encoder.encodeBool(true, forKey: "anon")
        let fields = decoder(encoder)
        XCTAssertEqual(fields.decodeOptionalInt64ForKey("ap"), 77)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("cnt"), 12)
        XCTAssertEqual(fields.decode(TelegramPaidReactionPrivacy.self, forKey: "priv"), .peer(PeerId(78)))
        let restoredCurrent = PendingStarsReactionsMessageAttribute(decoder: decoder(encoder))
        XCTAssertEqual(restoredCurrent.privacy, .peer(PeerId(78)))
        XCTAssertEqual(restoredCurrent.associatedPeerIds, [PeerId(77)])

        let canonical = PostboxEncoder()
        restoredLegacy.encode(canonical)
        XCTAssertTrue(decoder(canonical).decodeNilForKey("ap"))
        XCTAssertFalse(decoder(canonical).containsKey("anon"))
        XCTAssertEqual(PendingStarsReactionsMessageAttribute(decoder: decoder(canonical)).privacy, .anonymous)
    }

    func testPaidReactionUpdateAggregatesCountsWithoutDroppingOtherReactions() throws {
        let current = ReactionsMessageAttribute(
            canViewList: true, isTags: false,
            reactions: [.init(value: .builtin("👍"), count: 2, chosenOrder: nil), .init(value: .stars, count: 8, chosenOrder: nil)],
            recentPeers: [], topPeers: [.init(peerId: PeerId(40), count: 3, isTop: true, isMy: true, isAnonymous: false)]
        )
        let pending = PendingStarsReactionsMessageAttribute(accountPeerId: PeerId(40), count: 4, privacy: .default)

        let merged = try XCTUnwrap(mergedMessageReactions(attributes: [current, pending], isTags: true))

        XCTAssertEqual(merged.reactions.map(\.value), [.stars, .builtin("👍")])
        XCTAssertEqual(merged.reactions.map(\.count), [12, 2])
        XCTAssertEqual(merged.reactions.map(\.chosenOrder), [-1, nil])
        XCTAssertEqual(merged.topPeers.map(\.count), [7])
        XCTAssertTrue(merged.canViewList)
        XCTAssertFalse(merged.isTags)
        XCTAssertEqual(current.reactions.map(\.count), [2, 8])
    }

    func testPendingUpdateReplacesOwnSelectionAndKeepsOtherPeers() throws {
        let current = ReactionsMessageAttribute(
            canViewList: true, isTags: false,
            reactions: [
                .init(value: .builtin("old"), count: 2, chosenOrder: 0),
                .init(value: .custom(70), count: 4, chosenOrder: nil),
                .init(value: .stars, count: 8, chosenOrder: -1)
            ], recentPeers: [
                .init(value: .builtin("old"), isLarge: false, isUnseen: false, isMy: true, peerId: PeerId(71), timestamp: 30),
                .init(value: .custom(70), isLarge: false, isUnseen: false, isMy: true, peerId: PeerId(74), timestamp: 31),
                .init(value: .builtin("kept"), isLarge: false, isUnseen: true, isMy: false, peerId: PeerId(80), timestamp: 32)
            ], topPeers: []
        )
        let pending = PendingReactionsMessageAttribute(accountPeerId: PeerId(71), reactions: [
            .init(value: .custom(70), sendAsPeerId: PeerId(72)),
            .init(value: .builtin("new"), sendAsPeerId: nil)
        ], isLarge: false, storeAsRecentlyUsed: false, isTags: false)

        let merged = try XCTUnwrap(mergedMessageReactions(attributes: [current, pending], isTags: false))

        XCTAssertEqual(merged.reactions.map(\.value), [.builtin("old"), .custom(70), .stars, .builtin("new")])
        XCTAssertEqual(merged.reactions.map(\.count), [1, 5, 8, 1])
        XCTAssertEqual(merged.reactions.map(\.chosenOrder), [nil, 2147483547, -1, 2147483548])
        XCTAssertEqual(merged.recentPeers.map(\.peerId), [PeerId(80), PeerId(72), PeerId(71)])
        XCTAssertEqual(merged.recentPeers.map(\.isMy), [false, true, true])
        XCTAssertEqual(merged.recentPeers.map(\.isUnseen), [true, false, false])
    }

    private func decoder(_ encoder: PostboxEncoder) -> PostboxDecoder {
        PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))
    }
}
