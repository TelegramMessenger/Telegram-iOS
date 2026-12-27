import XCTest
import Postbox
@testable import TelegramCore

final class MarkupContractTests: XCTestCase {
    private typealias Action = ReplyMarkupButtonAction
    private typealias Request = ReplyMarkupButtonRequestPeerType
    private typealias Style = ReplyMarkupButton.Style

    private func stored(_ value: PostboxCoding) -> PostboxDecoder {
        let encoder = PostboxEncoder()
        value.encode(encoder)
        return PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))
    }

    private func legacy(_ fields: [String: Int32]) -> PostboxDecoder {
        let encoder = PostboxEncoder()
        for (key, value) in fields { encoder.encodeInt32(value, forKey: key) }
        return PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))
    }

    func testButtonActionTagsAndPayloads() {
        let bytes = Data([0, 128, 255, 0])
        let request = Request.user(.init(isBot: false, isPremium: true))
        let cases: [(Int32, Action)] = [
            (0, .text), (1, .url("https://t.me")),
            (2, .callback(requiresPassword: true, data: MemoryBuffer(data: bytes))),
            (2, .callback(requiresPassword: false, data: MemoryBuffer())),
            (3, .requestPhone), (4, .requestMap),
            (5, .switchInline(samePeer: true, query: "cat", peerTypes: [.bots, .groups])),
            (5, .switchInline(samePeer: false, query: "", peerTypes: [])),
            (6, .openWebApp), (7, .payment),
            (8, .urlAuth(url: "https://example.org", buttonId: -42)),
            (9, .setupPoll(isQuiz: nil)), (9, .setupPoll(isQuiz: true)), (9, .setupPoll(isQuiz: false)),
            (10, .openUserProfile(peerId: PeerId(42))),
            (11, .openWebView(url: "app", simple: true)), (11, .openWebView(url: "site", simple: false)),
            (12, .requestPeer(peerType: request, buttonId: 9, maxQuantity: 4)),
            (13, .copyText(payload: "🗺\n東京")), (14, .disabled)
        ]
        for (tag, action) in cases {
            XCTAssertEqual(stored(action).decodeOptionalInt32ForKey("v"), tag)
            XCTAssertEqual(Action(decoder: stored(action)), action)
        }
        let callback = stored(Action.callback(requiresPassword: true, data: MemoryBuffer(data: bytes)))
        XCTAssertEqual(callback.decodeOptionalInt32ForKey("p"), 1)
        XCTAssertEqual(callback.decodeBytesForKey("d")?.makeData(), bytes)
        let inline = stored(Action.switchInline(samePeer: true, query: "cat", peerTypes: [.bots, .groups]))
        XCTAssertEqual(inline.decodeOptionalInt32ForKey("s"), 1)
        XCTAssertEqual(inline.decodeOptionalStringForKey("q"), "cat")
        XCTAssertEqual(inline.decodeOptionalInt32ForKey("pt"), 10)
        let auth = stored(Action.urlAuth(url: "auth", buttonId: -42))
        XCTAssertEqual(auth.decodeOptionalStringForKey("u"), "auth")
        XCTAssertEqual(auth.decodeOptionalInt32ForKey("b"), -42)
        XCTAssertEqual(stored(Action.openUserProfile(peerId: PeerId(42))).decodeOptionalInt64ForKey("peerId"), 42)
        XCTAssertEqual(stored(Action.copyText(payload: "001")).decodeOptionalStringForKey("p"), "001")
        XCTAssertTrue(stored(Action.setupPoll(isQuiz: nil)).decodeNilForKey("isq"))
        XCTAssertEqual(stored(Action.setupPoll(isQuiz: false)).decodeOptionalInt32ForKey("isq"), 0)
        XCTAssertEqual(stored(Action.setupPoll(isQuiz: true)).decodeOptionalInt32ForKey("isq"), 1)
    }

    func testLegacyActionsWithoutOptionalFields() {
        XCTAssertEqual(Action(decoder: legacy([:])), .text)
        let cases: [(Int32, Action)] = [
            (-1, .text), (15, .text), (1, .url("")),
            (2, .callback(requiresPassword: false, data: MemoryBuffer())),
            (5, .switchInline(samePeer: false, query: "", peerTypes: [])),
            (8, .urlAuth(url: "", buttonId: 0)), (9, .setupPoll(isQuiz: nil)),
            (10, .openUserProfile(peerId: PeerId(0))), (11, .openWebView(url: "", simple: false)),
            (12, .requestPeer(peerType: .user(.init(isBot: nil, isPremium: nil)), buttonId: 0, maxQuantity: 1)),
            (13, .copyText(payload: ""))
        ]
        for (tag, expected) in cases {
            XCTAssertEqual(Action(decoder: legacy(["v": tag])), expected)
        }
        XCTAssertEqual(Action(decoder: legacy(["v": 9, "isq": -1])), .setupPoll(isQuiz: true))
        XCTAssertEqual(Action(decoder: legacy(["v": 5, "s": 2, "pt": 4])), .switchInline(samePeer: true, query: "", peerTypes: [.channels]))
    }

    func testRequestedPeerCodableKeysAndEmbeddedRequests() throws {
        let user = TelegramChatAdminRights(rights: .init(rawValue: 17))
        let bot = TelegramChatAdminRights(rights: .init(rawValue: 4))
        let group = Request.Group(isCreator: true, hasUsername: false, isForum: true, botParticipant: false, userAdminRights: user, botAdminRights: bot)
        let channel = Request.Channel(isCreator: false, hasUsername: true, userAdminRights: bot, botAdminRights: user)
        let cases: [(Request, String)] = [
            (.user(.init(isBot: nil, isPremium: nil)), #"{"d":0,"u":{}}"#),
            (.user(.init(isBot: false, isPremium: true)), #"{"d":0,"u":{"b":false,"p":true}}"#),
            (.group(group), #"{"d":1,"g":{"cr":true,"un":false,"fo":true,"bo":false,"ur":{"f":17},"br":{"f":4}}}"#),
            (.channel(channel), #"{"d":2,"c":{"cr":false,"un":true,"ur":{"f":4},"br":{"f":17}}}"#),
            (.createBot(.init(suggestedName: "Helper", suggestedUsername: "helper_bot")), #"{"d":3,"cb":{"sn":"Helper","su":"helper_bot"}}"#)
        ]
        for (request, json) in cases {
            let expected = Data(json.utf8)
            XCTAssertEqual(try JSONDecoder().decode(Request.self, from: expected), request)
            let actual = try JSONEncoder().encode(request)
            XCTAssertEqual(try JSONSerialization.jsonObject(with: actual) as? NSDictionary, try JSONSerialization.jsonObject(with: expected) as? NSDictionary)
            let action = Action.requestPeer(peerType: request, buttonId: -9, maxQuantity: 4)
            let fields = stored(action)
            XCTAssertEqual(fields.decodeOptionalInt32ForKey("b"), -9)
            XCTAssertEqual(fields.decodeOptionalInt32ForKey("q"), 4)
            XCTAssertEqual(fields.decode(Request.self, forKey: "pt"), request)
            XCTAssertEqual(Action(decoder: stored(action)), action)
        }
        for json in [#"{"d":1,"g":{"cr":true}}"#, #"{"d":2,"c":{}}"#, #"{"d":3,"u":{}}"#] {
            XCTAssertThrowsError(try JSONDecoder().decode(Request.self, from: Data(json.utf8)))
        }
    }

    func testInlinePeerMaskPreservesOrderAndUnrestrictedSelection() {
        let types: Action.PeerTypes = [.users, .bots, .channels, .groups]
        XCTAssertEqual(types.rawValue, 15)
        XCTAssertNil(Action.PeerTypes().requestPeerTypes)
        XCTAssertEqual(Action.PeerTypes(rawValue: 16).requestPeerTypes, [])
        let expected: [Request] = [
            .user(.init(isBot: false, isPremium: nil)),
            .user(.init(isBot: true, isPremium: nil)),
            .channel(.init(isCreator: false, hasUsername: nil, userAdminRights: nil, botAdminRights: nil)),
            .group(.init(isCreator: false, hasUsername: nil, isForum: nil, botParticipant: false, userAdminRights: nil, botAdminRights: nil))
        ]
        XCTAssertEqual(types.requestPeerTypes, expected)
        for (index, request) in expected.enumerated() {
            XCTAssertEqual(Action.PeerTypes(rawValue: 1 << index).requestPeerTypes, [request])
        }
    }

    func testStyleTagsAndForwardedTitle() {
        let colors: [(Int32, Style.Color?)] = [(-1, nil), (0, .primary), (1, .danger), (2, .success)]
        for (tag, color) in colors {
            let style = Style(color: color, iconFileId: Int64.max)
            XCTAssertEqual(stored(style).decodeOptionalInt32ForKey("c"), tag)
            XCTAssertEqual(stored(style).decodeOptionalInt64ForKey("i"), Int64.max)
            XCTAssertEqual(Style(decoder: stored(style)), style)
        }
        XCTAssertEqual(Style(decoder: legacy(["c": 99])), Style(color: nil, iconFileId: nil))
        XCTAssertTrue(stored(Style(color: .primary, iconFileId: nil)).decodeNilForKey("i"))
        let button = ReplyMarkupButton(title: "Pay", titleWhenForwarded: "Unavailable", action: .disabled, style: nil)
        let raw = stored(button)
        XCTAssertEqual(raw.decodeOptionalStringForKey(".t"), "Pay")
        XCTAssertEqual(raw.decodeOptionalStringForKey(".tf"), "Unavailable")
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("v"), 14)
        let decoded = ReplyMarkupButton(decoder: stored(button))
        XCTAssertEqual(decoded.titleWhenForwarded, "Unavailable")
        XCTAssertEqual(decoded, ReplyMarkupButton(title: "Pay", titleWhenForwarded: nil, action: .disabled, style: nil))
        XCTAssertNotEqual(decoded, ReplyMarkupButton(title: "Pay", titleWhenForwarded: nil, action: .text, style: nil))
        XCTAssertEqual(ReplyMarkupButton(decoder: legacy([:])), ReplyMarkupButton(title: "", titleWhenForwarded: nil, action: .text, style: nil))
    }

    func testMarkupRowsFlagsAndUniqueIconsInFirstSeenOrder() {
        let flags: [ReplyMarkupMessageFlags] = [.once, .personal, .setupReply, .inline, .fit, .persistent]
        XCTAssertEqual(flags.map { $0.rawValue }, [1, 2, 4, 8, 16, 32])
        func button(_ id: Int64?) -> ReplyMarkupButton {
            ReplyMarkupButton(title: "Open", titleWhenForwarded: nil, action: .openWebApp, style: .init(color: .success, iconFileId: id))
        }
        let rows = [ReplyMarkupRow(buttons: [button(99), button(nil)]), ReplyMarkupRow(buttons: [button(8), button(99)])]
        let markup = ReplyMarkupMessageAttribute(rows: rows, flags: [.inline, .personal, .persistent], placeholder: "Choose")
        let raw = stored(markup)
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("f"), 42)
        XCTAssertEqual(raw.decodeOptionalStringForKey("pl"), "Choose")
        let decoded = ReplyMarkupMessageAttribute(decoder: stored(markup))
        XCTAssertEqual(decoded, markup)
        XCTAssertEqual(decoded.associatedMediaIds, [MediaId(namespace: Namespaces.Media.CloudFile, id: 99), MediaId(namespace: Namespaces.Media.CloudFile, id: 8)])
        XCTAssertNotEqual(decoded, ReplyMarkupMessageAttribute(rows: rows.reversed(), flags: markup.flags, placeholder: "Choose"))
        XCTAssertNotEqual(decoded, ReplyMarkupMessageAttribute(rows: rows, flags: markup.flags, placeholder: nil))
        let empty = ReplyMarkupMessageAttribute(rows: [], flags: .init(), placeholder: nil)
        XCTAssertEqual(ReplyMarkupMessageAttribute(decoder: legacy([:])), empty)
        XCTAssertEqual(ReplyMarkupMessageAttribute(decoder: stored(empty)), empty)
        XCTAssertTrue(stored(empty).decodeNilForKey("pl"))
        XCTAssertTrue(empty.associatedMediaIds.isEmpty)
    }
}
