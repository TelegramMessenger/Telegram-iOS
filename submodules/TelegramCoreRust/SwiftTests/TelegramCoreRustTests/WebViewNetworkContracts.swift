import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func webViewWireString(_ value: String) -> Data {
    let bytes = Data(value.utf8)
    let length = bytes.count
    var result: Data
    if length < 254 {
        result = Data([UInt8(length)])
    } else {
        result = Data([254, UInt8(truncatingIfNeeded: length), UInt8(truncatingIfNeeded: length >> 8), UInt8(truncatingIfNeeded: length >> 16)])
    }
    result.append(bytes)
    result.append(Data(count: (4 - result.count % 4) % 4))
    return result
}

private func webViewWireJSON(_ value: String) -> Data {
    wireWords(0x7d748d04) + webViewWireString(value)
}

private func webViewResult(_ url: String, flags: UInt32 = 0, query: Int64? = nil) -> Data {
    wireWords(0x4d22ff98, flags | (query == nil ? 0 : 1)) + (query.map(wireLong) ?? Data()) + webViewWireString(url)
}

private func webViewInputUser(_ id: Int64) -> Data {
    wireWords(0xf21158c6) + wireLong(id) + wireLong(id + 1000)
}

private func webViewInputPeer(_ id: Int64) -> Data {
    wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
}

private let webViewPlatform = webViewWireString({
    #if os(macOS)
    return "macos"
    #else
    return "ios"
    #endif
}())

private let webViewTheme = webViewWireJSON(##"{"bg_color":"#101010"}"##)
private let webViewEmptyUpdates = wireWords(0x74ae4240) + wireVector([]) + wireVector([]) + wireVector([]) + wireWords(7200, 0)

private func webViewStarRefProgram(commission: UInt32, details: Data = Data()) -> Data {
    wireWords(0xdd0c66f2, details.isEmpty ? 0 : 7) + wireLong(11) + wireWords(commission) + details
}

private func webViewStarRefConnection(bot: Int64 = 11, flags: UInt32 = 1, url: String = "https://example.test/ref") -> Data {
    let duration = flags & 1 == 0 ? Data() : wireWords(12)
    return wireWords(0x19a13f71, flags) + webViewWireString(url) + wireWords(12_345)
        + wireLong(bot) + wireWords(185) + duration + wireLong(4_294_967_300) + wireLong(9_007_199_254_740_993)
}

private func webViewStarRefConnections(_ connections: [Data]) -> Data {
    wireWords(0x98d5ea1d, UInt32(connections.count)) + wireVector(connections) + wireVector([])
}

final class WebViewNetworkContracts: OfflineAccountCase {
    private func value<T, E>(_ signal: Signal<T, E>, file: StaticString = #filePath, line: UInt = #line) throws -> T {
        let result = try first(signal |> map(Optional.init) |> `catch` { _ -> Signal<T?, NoError> in .single(nil) }, file: file, line: line)
        return try XCTUnwrap(result, file: file, line: line)
    }

    private func assertResult(_ result: RequestWebViewResult, url: String, flags: RequestWebViewResult.Flags, query: Int64? = nil, keepsAlive: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(result.url, url, file: file, line: line)
        XCTAssertEqual(result.flags, flags, file: file, line: line)
        XCTAssertEqual(result.queryId, query, file: file, line: line)
        XCTAssertEqual(result.keepAliveSignal != nil, keepsAlive, file: file, line: line)
    }

    func testSimpleWebViewSourcesAndMissingBot() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            let method = "messages.requestSimpleWebView"
            let query: Int64 = 9_007_199_254_740_993
            engine.enqueue(method, [
                .value(webViewResult("https://example.test/generic", flags: 14, query: query)),
                .value(webViewResult("https://example.test/inline", flags: 2)),
                .value(webViewResult("https://example.test/settings", flags: 8)),
                .error("BOT_INVALID")
            ])

            let generic = try value(_internal_requestSimpleWebView(postbox: account.postbox, network: account.network, botId: PeerId(11), url: "https://example.test/app", source: .generic, themeParams: ["bg_color": "#101010"]))
            assertResult(generic, url: "https://example.test/generic", flags: [.fullSize, .fullScreen, .sameOrigin], query: query)
            let inline = try value(_internal_requestSimpleWebView(postbox: account.postbox, network: account.network, botId: PeerId(11), url: nil, source: .inline(startParam: nil), themeParams: nil))
            assertResult(inline, url: "https://example.test/inline", flags: [.fullSize])
            let settings = try value(_internal_requestSimpleWebView(postbox: account.postbox, network: account.network, botId: PeerId(11), url: nil, source: .settings, themeParams: nil))
            assertResult(settings, url: "https://example.test/settings", flags: [.sameOrigin])
            XCTAssertFalse(try terminal(_internal_requestSimpleWebView(postbox: account.postbox, network: account.network, botId: PeerId(11), url: nil, source: .generic, themeParams: nil)))
            XCTAssertFalse(try terminal(_internal_requestSimpleWebView(postbox: account.postbox, network: account.network, botId: PeerId(99), url: nil, source: .generic, themeParams: nil)))

            let expectedPayloads: [Data] = [
                wireWords(0x413a3e73, 9) + webViewInputUser(11) + webViewWireString("https://example.test/app") + webViewTheme + webViewPlatform,
                wireWords(0x413a3e73, 2) + webViewInputUser(11) + webViewPlatform,
                wireWords(0x413a3e73, 4) + webViewInputUser(11) + webViewPlatform,
                wireWords(0x413a3e73, 0) + webViewInputUser(11) + webViewPlatform
            ]
            XCTAssertEqual(engine.payloads(method), expectedPayloads)
        }
    }

    func testMainWebViewSerializesInlineSettingsAndSizingFlags() throws {
        try withAccount { account, engine in
            try seedUsers([11, 12], in: account)
            let method = "messages.requestMainWebView"
            engine.enqueue(method, [
                .value(webViewResult("https://example.test/main", flags: 12, query: -23)),
                .value(webViewResult("https://example.test/settings")),
                .error("BOT_INVALID")
            ])
            func request(_ source: RequestSimpleWebViewSource, peer: Int64 = 12, bot: Int64 = 11, theme: [String: Any]? = nil, compact: Bool = false, fullscreen: Bool = false) -> Signal<RequestWebViewResult, RequestWebViewError> {
                _internal_requestMainWebView(postbox: account.postbox, network: account.network, peerId: PeerId(peer), botId: PeerId(bot), source: source, themeParams: theme, compact: compact, fullscreen: fullscreen)
            }

            let inline = try value(request(.inline(startParam: "start-📌"), theme: ["bg_color": "#101010"], compact: true, fullscreen: true))
            assertResult(inline, url: "https://example.test/main", flags: [.fullScreen, .sameOrigin], query: -23)
            assertResult(try value(request(.settings)), url: "https://example.test/settings", flags: [])
            XCTAssertFalse(try terminal(request(.generic, peer: 99)))
            XCTAssertFalse(try terminal(request(.generic, bot: 99)))
            XCTAssertFalse(try terminal(request(.generic, fullscreen: true)))

            let peers = webViewInputPeer(12) + webViewInputUser(11)
            let expectedPayloads: [Data] = [
                wireWords(0xc9e01e7b, 0x183) + peers + webViewWireString("start-📌") + webViewTheme + webViewPlatform,
                wireWords(0xc9e01e7b, 4) + peers + webViewPlatform,
                wireWords(0xc9e01e7b, 0x100) + peers + webViewPlatform
            ]
            XCTAssertEqual(engine.payloads(method), expectedPayloads)
        }
    }

    func testChatJoinWebViewUsesFullWidthQueriesAndOptionalTheme() throws {
        try withAccount { account, engine in
            let method = "messages.requestChatJoinWebView"
            let requestQuery: Int64 = 9_007_199_254_740_993
            engine.enqueue(method, [
                .value(webViewResult("https://example.test/join", flags: 14, query: Int64.min)),
                .value(webViewResult("https://example.test/plain")),
                .error("QUERY_ID_INVALID")
            ])
            let themed = try value(_internal_requestChatJoinWebView(network: account.network, queryId: requestQuery, themeParams: ["bg_color": "#101010"]))
            assertResult(themed, url: "https://example.test/join", flags: [.fullSize, .fullScreen, .sameOrigin], query: Int64.min)
            let plain = try value(_internal_requestChatJoinWebView(network: account.network, queryId: -1, themeParams: nil))
            assertResult(plain, url: "https://example.test/plain", flags: [])
            XCTAssertFalse(try terminal(_internal_requestChatJoinWebView(network: account.network, queryId: 42, themeParams: nil)))
            let expectedPayloads: [Data] = [
                wireWords(0xba9ee679, 1) + wireLong(requestQuery) + webViewTheme + webViewPlatform,
                wireWords(0xba9ee679, 0) + wireLong(-1) + webViewPlatform,
                wireWords(0xba9ee679, 0) + wireLong(42) + webViewPlatform
            ]
            XCTAssertEqual(engine.payloads(method), expectedPayloads)
        }
    }

    func testRequestWebViewEncodesReplyThreadAndExposesKeepAliveOnlyWithQuery() throws {
        try withAccount { account, engine in
            try seedUsers([11, 12], in: account)
            let method = "messages.requestWebView"
            let query: Int64 = 9_007_199_254_740_993
            let peerId = PeerId(12)
            let reply = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 71)
            engine.enqueue(method, [
                .value(webViewResult("https://example.test/reply", flags: 14, query: query)),
                .value(webViewResult("https://example.test/plain", flags: 4)),
                .value(webViewResult("https://example.test/no-thread")),
                .error("BOT_WEBVIEW_DISABLED")
            ])
            func request(peer: PeerId = PeerId(12), bot: PeerId = PeerId(11), url: String? = nil, payload: String? = nil, theme: [String: Any]? = nil, menu: Bool = false, reply: MessageId? = nil, thread: Int64? = nil) -> Signal<RequestWebViewResult, RequestWebViewError> {
                _internal_requestWebView(postbox: account.postbox, network: account.network, stateManager: account.stateManager, peerId: peer, botId: bot, url: url, payload: payload, themeParams: theme, fromMenu: menu, replyToMessageId: reply, threadId: thread)
            }

            let withQuery = try value(request(url: "https://example.test/app", payload: "payload", theme: ["bg_color": "#101010"], menu: true, reply: reply, thread: Int64.max))
            assertResult(withQuery, url: "https://example.test/reply", flags: [.fullSize, .fullScreen, .sameOrigin], query: query, keepsAlive: true)
            assertResult(try value(request(thread: 55)), url: "https://example.test/plain", flags: [.fullScreen])
            assertResult(try value(request(reply: reply)), url: "https://example.test/no-thread", flags: [])
            XCTAssertFalse(try terminal(request(peer: PeerId(99))))
            XCTAssertFalse(try terminal(request(bot: PeerId(99))))
            XCTAssertFalse(try terminal(request(menu: true)))

            let peers = webViewInputPeer(12) + webViewInputUser(11)
            let parameters = webViewWireString("https://example.test/app") + webViewWireString("payload") + webViewTheme + webViewPlatform
            let expectedPayloads: [Data] = [
                wireWords(0x269dc2c1, 31) + peers + parameters + wireWords(0x75c1ad70, 1, 71, UInt32(Int32.max)),
                wireWords(0x269dc2c1, 0) + peers + webViewPlatform,
                wireWords(0x269dc2c1, 1) + peers + webViewPlatform + wireWords(0x75c1ad70, 0, 71),
                wireWords(0x269dc2c1, 16) + peers + webViewPlatform
            ]
            XCTAssertEqual(engine.payloads(method), expectedPayloads)
            XCTAssertTrue(engine.payloads("messages.prolongWebView").isEmpty)
        }
    }

    func testAppWebViewReferencesAndWritePermission() throws {
        try withAccount { account, engine in
            try seedUsers([11, 12], in: account)
            let method = "messages.requestAppWebView"
            let id: Int64 = 9_007_199_254_740_993
            let hash: Int64 = -4_294_967_299
            let named = BotAppReference.shortName(peerId: PeerId(11), shortName: "tracker")
            engine.enqueue(method, [
                .value(webViewResult("https://example.test/id", flags: 6, query: 123)),
                .value(webViewResult("https://example.test/name", flags: 8)),
                .error("BOT_APP_INVALID")
            ])
            func request(_ reference: BotAppReference, peer: Int64 = 12, payload: String? = nil, theme: [String: Any]? = nil, compact: Bool = false, fullscreen: Bool = false, allowWrite: Bool = false) -> Signal<RequestWebViewResult, RequestWebViewError> {
                _internal_requestAppWebView(postbox: account.postbox, network: account.network, stateManager: account.stateManager, peerId: PeerId(peer), appReference: reference, payload: payload, themeParams: theme, compact: compact, fullscreen: fullscreen, allowWrite: allowWrite)
            }

            let byId = try value(request(.id(id: id, accessHash: hash), payload: "hello", theme: ["bg_color": "#101010"], compact: true, fullscreen: true, allowWrite: true))
            assertResult(byId, url: "https://example.test/id", flags: [.fullSize, .fullScreen], query: 123)
            assertResult(try value(request(named)), url: "https://example.test/name", flags: [.sameOrigin])
            XCTAssertFalse(try terminal(request(named, peer: 99)))
            XCTAssertFalse(try terminal(request(.shortName(peerId: PeerId(99), shortName: "tracker"))))
            XCTAssertFalse(try terminal(request(named, allowWrite: true)))

            let appId = wireWords(0xa920bd7a) + wireLong(id) + wireLong(hash)
            let appName = wireWords(0x908c0407) + webViewInputUser(11) + webViewWireString("tracker")
            let peer = webViewInputPeer(12)
            let expectedPayloads: [Data] = [
                wireWords(0x53618bce, 0x187) + peer + appId + webViewWireString("hello") + webViewTheme + webViewPlatform,
                wireWords(0x53618bce, 0) + peer + appName + webViewPlatform,
                wireWords(0x53618bce, 1) + peer + appName + webViewPlatform
            ]
            XCTAssertEqual(engine.payloads(method), expectedPayloads)
        }
    }

    func testBotMessagePermissionMapsBooleanAndSwallowsRPCFailures() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            let check = "bots.canSendMessage"
            let allow = "bots.allowSendMessage"
            engine.enqueue(check, [.value(wireWords(0x997275b5)), .value(wireWords(0xbc799737)), .error("BOT_INVALID")])
            engine.enqueue(allow, [.value(webViewEmptyUpdates), .error("BOT_INVALID")])

            for expected in [true, false, false] {
                XCTAssertEqual(try first(_internal_canBotSendMessages(postbox: account.postbox, network: account.network, botId: PeerId(11))), expected)
            }
            XCTAssertFalse(try first(_internal_canBotSendMessages(postbox: account.postbox, network: account.network, botId: PeerId(99))))
            for _ in 0 ..< 2 {
                XCTAssertTrue(try terminal(_internal_allowBotSendMessages(postbox: account.postbox, network: account.network, stateManager: account.stateManager, botId: PeerId(11))))
            }
            XCTAssertEqual(engine.payloads(check), Array(repeating: wireWords(0x1359f4e6) + webViewInputUser(11), count: 3))
            XCTAssertEqual(engine.payloads(allow), Array(repeating: wireWords(0xf132e3ef) + webViewInputUser(11), count: 2))
        }
    }

    func testSendWebViewDataSerializesPayloadAndPropagatesFailure() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            let method = "messages.sendWebViewData"
            engine.enqueue(method, [.value(webViewEmptyUpdates), .error("DATA_INVALID")])
            func request(bot: Int64, button: String, data: String) -> Signal<Never, SendWebViewDataError> {
                _internal_sendWebViewData(postbox: account.postbox, network: account.network, stateManager: account.stateManager, botId: PeerId(bot), buttonText: button, data: data)
            }
            XCTAssertTrue(try terminal(request(bot: 11, button: "Send 🚀", data: #"{"value":7}"#)))
            XCTAssertFalse(try terminal(request(bot: 11, button: "", data: "")))
            XCTAssertFalse(try terminal(request(bot: 99, button: "Unknown", data: "unused")))

            let prefix = wireWords(0xdc0242c8) + webViewInputUser(11)
            let payloads = engine.payloads(method)
            XCTAssertEqual(payloads.count, 2)
            XCTAssertEqual(payloads.map { Data($0.prefix(prefix.count)) }, [prefix, prefix])
            XCTAssertEqual(payloads.map { Data($0.dropFirst(prefix.count + 8)) }, [
                webViewWireString("Send 🚀") + webViewWireString(#"{"value":7}"#),
                webViewWireString("") + webViewWireString("")
            ])
        }
    }

    func testCustomMethodPreservesJSONTextAndHandlesMissingBotsAndRPCError() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            let method = "bots.invokeWebViewCustomMethod"
            let parameters = "{ \"name\": \"" + String(repeating: "★", count: 85) + "\" }"
            let result = #"{ "success" : true, "count" : 7 }"#
            engine.enqueue(method, [.value(webViewWireJSON(result)), .error("CUSTOM_METHOD_INVALID")])
            func request(bot: Int64, name: String, json: String) -> Signal<String, InvokeBotCustomMethodError> {
                _internal_invokeBotCustomMethod(postbox: account.postbox, network: account.network, botId: PeerId(bot), method: name, params: json)
            }
            XCTAssertEqual(try value(request(bot: 11, name: "launch", json: parameters)), result)
            XCTAssertFalse(try terminal(request(bot: 11, name: "unknown", json: "{}")))
            XCTAssertFalse(try terminal(request(bot: 99, name: "launch", json: "{}")))
            let header = wireWords(0x087fc5e7) + webViewInputUser(11)
            let expectedPayloads: [Data] = [
                header + webViewWireString("launch") + webViewWireJSON(parameters),
                header + webViewWireString("unknown") + webViewWireJSON("{}")
            ]
            XCTAssertEqual(engine.payloads(method), expectedPayloads)
        }
    }
    func testMonoforumReplyUsesThreadPeerOnlyWhenItResolves() throws {
        try withAccount { account, engine in
            try seedUsers([11, 13], in: account)
            let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(23))
            let channel = TelegramChannel(
                id: channelId, accessHash: .genericPublic(-42), title: "Fixture Channel", username: nil, photo: [],
                creationDate: 100, version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: [.isMonoforum],
                restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: false,
                nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
                approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
                linkedMonoforumId: nil, linkedCommunityId: nil
            )
            _ = try first(account.postbox.transaction { transaction in
                updatePeersCustom(transaction: transaction, peers: [channel], update: { _, updated in updated })
            })
            let method = "messages.requestWebView"
            engine.enqueue(method, [.value(webViewResult("https://example.test/forum", query: 10)), .value(webViewResult("https://example.test/fallback"))])
            let reply = MessageId(peerId: channelId, namespace: Namespaces.Message.Cloud, id: 77)
            for (thread, url, query) in [(Int64(13), "https://example.test/forum", Int64?(10)), (Int64(99), "https://example.test/fallback", nil)] {
                let result = try value(_internal_requestWebView(postbox: account.postbox, network: account.network, stateManager: account.stateManager, peerId: channelId, botId: PeerId(11), url: nil, payload: nil, themeParams: nil, fromMenu: false, replyToMessageId: reply, threadId: thread))
                assertResult(result, url: url, flags: [], query: query, keepsAlive: query != nil)
            }
            let channelPeer = wireWords(0x27bcbbfc) + wireLong(23) + wireLong(-42)
            let request = wireWords(0x269dc2c1, 1) + channelPeer + webViewInputUser(11) + webViewPlatform
            let expectedPayloads: [Data] = [
                request + wireWords(0x75c1ad70, 32, 77) + webViewInputPeer(13),
                request + wireWords(0x75c1ad70, 0, 77)
            ]
            XCTAssertEqual(engine.payloads(method), expectedPayloads)
        }
    }

    func testUpdateStarRefProgramStoresServerFieldsAndPreservesCachedProgramOnFailure() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            let bot = PeerId(11)
            let method = "bots.updateStarRefProgram"
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [bot]) { _, _ in CachedUserData() }
            })
            let amount = wireWords(0xbbb6b4a3) + wireLong(9_007_199_254_740_993) + wireWords(250_000_000)
            let details = wireWords(24, 54321) + amount
            engine.enqueue(method, [
                .value(webViewStarRefProgram(commission: 190, details: details)),
                .error("BOT_INVALID"),
                .value(webViewStarRefProgram(commission: 225)),
                .value(webViewStarRefProgram(commission: 0))
            ])

            func readProgram() throws -> TelegramStarRefProgram? {
                try first(account.postbox.transaction { transaction in
                    (transaction.getPeerCachedData(peerId: bot) as? CachedUserData)?.starRefProgram
                })
            }
            let detailed = TelegramStarRefProgram(botId: bot, commissionPermille: 190, durationMonths: 24, endDate: 54321, dailyRevenuePerUser: StarsAmount(value: 9_007_199_254_740_993, nanos: 250_000_000))
            XCTAssertTrue(try terminal(_internal_updateStarRefProgram(account: account, id: bot, program: (180, 12))))
            XCTAssertEqual(try readProgram(), detailed)
            XCTAssertTrue(try terminal(_internal_updateStarRefProgram(account: account, id: bot, program: (200, nil))))
            XCTAssertEqual(try readProgram(), detailed)
            XCTAssertTrue(try terminal(_internal_updateStarRefProgram(account: account, id: bot, program: (220, nil))))
            XCTAssertEqual(try readProgram(), TelegramStarRefProgram(botId: bot, commissionPermille: 225, durationMonths: nil, endDate: nil, dailyRevenuePerUser: nil))
            XCTAssertTrue(try terminal(_internal_updateStarRefProgram(account: account, id: bot, program: nil)))
            XCTAssertEqual(try readProgram(), TelegramStarRefProgram(botId: bot, commissionPermille: 0, durationMonths: nil, endDate: nil, dailyRevenuePerUser: nil))
            XCTAssertTrue(try terminal(_internal_updateStarRefProgram(account: account, id: PeerId(99), program: (250, 12))))

            let input = webViewInputUser(11)
            let expectedPayloads: [Data] = [
                wireWords(0x778b5ab3, 1) + input + wireWords(180, 12),
                wireWords(0x778b5ab3, 0) + input + wireWords(200),
                wireWords(0x778b5ab3, 0) + input + wireWords(220),
                wireWords(0x778b5ab3, 0) + input + wireWords(0)
            ]
            XCTAssertEqual(engine.payloads(method), expectedPayloads)
        }
    }

    func testStarRefConnectionLookupFiltersRevokedEmptyAndUnresolvableResults() throws {
        try withAccount { account, engine in
            try seedUsers([11, 12, 13], in: account)
            let method = "payments.getConnectedStarRefBot"
            engine.enqueue(method, [
                .value(webViewStarRefConnections([webViewStarRefConnection(), webViewStarRefConnection(bot: 13, url: "https://example.test/second")])),
                .value(webViewStarRefConnections([webViewStarRefConnection(flags: 2)])),
                .value(webViewStarRefConnections([webViewStarRefConnection(bot: 99)])),
                .value(webViewStarRefConnections([])),
                .error("BOT_INVALID")
            ])
            func lookup(bot: Int64 = 11, target: Int64 = 12) throws -> EngineConnectedStarRefBotsContext.Item? {
                try first(_internal_getStarRefBotConnection(account: account, id: PeerId(bot), targetId: PeerId(target)))
            }
            let item = try XCTUnwrap(lookup())
            XCTAssertEqual(item.peer.id, PeerId(11))
            XCTAssertEqual(item.url, "https://example.test/ref")
            XCTAssertEqual(item.timestamp, 12_345)
            XCTAssertEqual(item.commissionPermille, 185)
            XCTAssertEqual(item.durationMonths, 12)
            XCTAssertEqual(item.participants, 4_294_967_300)
            XCTAssertEqual(item.revenue, 9_007_199_254_740_993)
            for _ in 0 ..< 4 {
                XCTAssertNil(try lookup())
            }
            XCTAssertNil(try lookup(bot: 99))
            XCTAssertNil(try lookup(target: 99))
            XCTAssertEqual(engine.payloads(method), Array(repeating: wireWords(0xb7d998f0) + webViewInputPeer(12) + webViewInputUser(11), count: 5))
        }
    }

    func testStarRefBotConnectMapsOptionalDurationAndFailsWithoutAResolvedBot() throws {
        try withAccount { account, engine in
            try seedUsers([11, 12], in: account)
            let method = "payments.connectStarRefBot"
            engine.enqueue(method, [
                .value(webViewStarRefConnections([webViewStarRefConnection(flags: 0)])),
                .value(webViewStarRefConnections([webViewStarRefConnection(bot: 99)])),
                .value(webViewStarRefConnections([])),
                .error("BOT_INVALID")
            ])
            func connect(peer: Int64 = 12, bot: Int64 = 11) -> Signal<EngineConnectedStarRefBotsContext.Item, ConnectStarRefBotError> {
                _internal_connectStarRefBot(account: account, id: PeerId(peer), botId: PeerId(bot))
            }
            let item = try value(connect())
            XCTAssertEqual(item.peer.id, PeerId(11))
            XCTAssertEqual(item.url, "https://example.test/ref")
            XCTAssertEqual(item.timestamp, 12_345)
            XCTAssertEqual(item.commissionPermille, 185)
            XCTAssertNil(item.durationMonths)
            XCTAssertEqual(item.participants, 4_294_967_300)
            XCTAssertEqual(item.revenue, 9_007_199_254_740_993)
            for _ in 0 ..< 3 {
                XCTAssertFalse(try terminal(connect()))
            }
            XCTAssertFalse(try terminal(connect(peer: 99)))
            XCTAssertFalse(try terminal(connect(bot: 99)))
            XCTAssertEqual(engine.payloads(method), Array(repeating: wireWords(0x7ed5348a) + webViewInputPeer(12) + webViewInputUser(11), count: 4))
        }
    }

    func testManagingBotPauseAndResumeUpdateCacheEvenWhenRPCFails() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            let chat = PeerId(11)
            let bot = PeerId(12)
            let method = "account.toggleConnectedBotPaused"
            let settings = PeerStatusSettings(flags: [.canReport], requestChatTitle: "Keep this", managingBot: .init(id: bot, manageUrl: "https://example.test/manage", isPaused: false, canReply: false))
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [chat]) { _, _ in CachedUserData().withUpdatedPeerStatusSettings(settings) }
            })
            engine.enqueue(method, [.value(wireWords(0x997275b5)), .error("BOT_INVALID")])

            func readSettings() throws -> PeerStatusSettings? {
                try first(account.postbox.transaction { transaction in
                    (transaction.getPeerCachedData(peerId: chat) as? CachedUserData)?.peerStatusSettings
                })
            }
            XCTAssertTrue(try terminal(_internal_toggleChatManagingBotIsPaused(account: account, chatId: chat)))
            var expected = settings
            expected.managingBot?.isPaused = true
            XCTAssertEqual(try readSettings(), expected)
            XCTAssertTrue(try terminal(_internal_toggleChatManagingBotIsPaused(account: account, chatId: chat)))
            expected.managingBot?.isPaused = false
            expected.managingBot?.canReply = true
            XCTAssertEqual(try readSettings(), expected)
            XCTAssertTrue(try terminal(_internal_toggleChatManagingBotIsPaused(account: account, chatId: PeerId(99))))

            let request = wireWords(0x646e1097) + webViewInputPeer(11)
            XCTAssertEqual(engine.payloads(method), [request + wireWords(0x997275b5), request + wireWords(0xbc799737)])
        }
    }

    func testRemovingManagingBotUpdatesBothCachesForEachRecipientMode() throws {
        try withAccount { account, engine in
            try seedUsers([11, 12, 13, 14, 1000], in: account)
            let chat = PeerId(11)
            let bot = PeerId(12)
            let extra = PeerId(13)
            let excluded = PeerId(14)
            let method = "account.disablePeerConnectedBot"
            let settings = PeerStatusSettings(flags: [.canBlock], requestChatTitle: "Keep this", managingBot: .init(id: bot, manageUrl: nil, isPaused: true, canReply: false))
            engine.enqueue(method, [.value(wireWords(0x997275b5)), .error("BOT_INVALID")])

            for exclude in [false, true] {
                let recipients = TelegramBusinessRecipients(categories: [.contacts], additionalPeers: exclude ? [extra] : [chat, extra], excludePeers: [excluded], exclude: exclude)
                let connected = TelegramAccountConnectedBot(id: bot, recipients: recipients, rights: [.reply, .readMessages], device: "Fixture", date: 123, location: "Test")
                _ = try first(account.postbox.transaction { transaction in
                    transaction.updatePeerCachedData(peerIds: [chat, account.peerId]) { peerId, _ in
                        if peerId == chat {
                            return CachedUserData().withUpdatedPeerStatusSettings(settings)
                        }
                        return CachedUserData().withUpdatedConnectedBot(connected)
                    }
                })
                XCTAssertTrue(try terminal(_internal_removeChatManagingBot(account: account, chatId: chat)))

                let stored = try first(account.postbox.transaction { transaction in
                    let chatData = transaction.getPeerCachedData(peerId: chat) as? CachedUserData
                    let selfData = transaction.getPeerCachedData(peerId: account.peerId) as? CachedUserData
                    return (chatData?.peerStatusSettings, selfData?.connectedBot)
                })
                XCTAssertEqual(stored.0, PeerStatusSettings(flags: [.canBlock], requestChatTitle: "Keep this"))
                let expectedRecipients = TelegramBusinessRecipients(categories: [.contacts], additionalPeers: exclude ? [chat, extra] : [extra], excludePeers: exclude ? [excluded] : [chat, excluded], exclude: exclude)
                XCTAssertEqual(stored.1, TelegramAccountConnectedBot(id: bot, recipients: expectedRecipients, rights: [.reply, .readMessages], device: "Fixture", date: 123, location: "Test"))
            }
            XCTAssertEqual(engine.payloads(method), Array(repeating: wireWords(0x5e437ed9) + webViewInputPeer(11), count: 2))
        }
    }

    func testAffiliateTargetsMergeAccountBotsAndBothChatResponseShapes() throws {
        try withAccount { account, engine in
            try seedUsers([1000], in: account)
            let bot = wireWords(0xb1b8cc83, 0x4003, 0) + wireLong(11) + wireLong(9011) + webViewWireString("Affiliate Bot") + wireWords(0)
            let chat = wireWords(0x41cbf256, 1) + wireLong(33) + webViewWireString("Affiliate Chat") + wireWords(0x37c1011c, 7, 7200, 1)
            let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(33))
            let botsMethod = "bots.getAdminedBots"
            let chatsMethod = "channels.getAdminedPublicChannels"
            engine.enqueue(botsMethod, [.value(wireVector([bot])), .error("BOT_INVALID"), .error("BOT_INVALID")])
            engine.enqueue(chatsMethod, [
                .value(wireWords(0x64ff9fd5) + wireVector([chat])),
                .value(wireWords(0x9cd81144, 123) + wireVector([chat])),
                .error("CHAT_ADMIN_REQUIRED")
            ])

            XCTAssertEqual(try first(_internal_getPossibleStarRefBotTargets(account: account)).map(\.id), [account.peerId, PeerId(11), groupId])
            XCTAssertEqual(try first(_internal_getPossibleStarRefBotTargets(account: account)).map(\.id), [account.peerId, groupId])
            XCTAssertEqual(try first(_internal_getPossibleStarRefBotTargets(account: account)).map(\.id), [account.peerId])
            let stored = try first(account.postbox.transaction { transaction in
                ((transaction.getPeer(PeerId(11)) as? TelegramUser)?.firstName, (transaction.getPeer(groupId) as? TelegramGroup)?.title)
            })
            XCTAssertEqual(stored.0, "Affiliate Bot")
            XCTAssertEqual(stored.1, "Affiliate Chat")
            XCTAssertEqual(engine.payloads(botsMethod), Array(repeating: wireWords(0xb0711d83), count: 3))
            XCTAssertEqual(engine.payloads(chatsMethod), Array(repeating: wireWords(0xf8b036af, 0), count: 3))
        }
    }
    func testConnectedAffiliatePagesUseLastResolvedLinkAndDeduplicate() throws {
        try withAccount { account, engine in
            try seedUsers([11, 12, 13], in: account)
            let method = "payments.getConnectedStarRefBots"
            let firstLink = "https://example.test/first"
            let secondLink = "https://example.test/second"
            let firstItem = webViewStarRefConnection(bot: 11, url: firstLink)
            let secondItem = webViewStarRefConnection(bot: 13, flags: 0, url: secondLink)
            let unresolved = webViewStarRefConnection(bot: 99, url: "https://example.test/unresolved")
            let firstPage = wireWords(0x98d5ea1d, 45) + wireVector([firstItem, unresolved]) + wireVector([])
            engine.enqueue(method, [
                .value(firstPage),
                .value(webViewStarRefConnections([firstItem, secondItem])),
                .value(webViewStarRefConnections([]))
            ])

            let context = EngineConnectedStarRefBotsContext(account: account, peerId: PeerId(12))
            let initial = try first(context.state |> filter { $0.isLoaded })
            XCTAssertEqual(initial.items.map(\.url), [firstLink])
            XCTAssertEqual(initial.totalCount, 45)
            XCTAssertNotNil(initial.nextOffset)

            context.loadMore()
            let paged = try first(context.state |> filter { $0.items.count == 2 })
            XCTAssertEqual(paged.items.map(\.url), [firstLink, secondLink])
            XCTAssertEqual(paged.items.map { $0.peer.id }, [PeerId(11), PeerId(13)])
            XCTAssertEqual(paged.items.map(\.durationMonths), [12, nil])
            XCTAssertEqual(paged.totalCount, 2)
            XCTAssertNotNil(paged.nextOffset)

            context.loadMore()
            let terminal = try first(context.state |> filter { $0.isLoaded && $0.nextOffset == nil })
            XCTAssertEqual(terminal.items, paged.items)
            XCTAssertEqual(terminal.totalCount, 2)

            let peer = webViewInputPeer(12)
            let offsetRequest = wireWords(0x5869a553, 4) + peer + wireWords(12_345)
            let expectedPayloads: [Data] = [
                wireWords(0x5869a553, 0) + peer + wireWords(100),
                offsetRequest + webViewWireString(firstLink) + wireWords(100),
                offsetRequest + webViewWireString(secondLink) + wireWords(100)
            ]
            XCTAssertEqual(engine.payloads(method), expectedPayloads)

            let removeMethod = "payments.editConnectedStarRefBot"
            let removed = expectation(description: "Affiliate removal reaches the scripted transport")
            engine.route(removeMethod) { _ in
                removed.fulfill()
                return .value(webViewStarRefConnections([]))
            }
            context.remove(url: firstLink)
            let filtered = try first(context.state |> filter { $0.items.count == 1 })
            XCTAssertEqual(filtered.items.map(\.url), [secondLink])
            wait(for: [removed], timeout: 5)
            XCTAssertEqual(engine.payloads(removeMethod), [wireWords(0xe4fca4a3, 1) + peer + webViewWireString(firstLink)])
        }
    }

    func testSuggestedAffiliatePagesUseSortFlagsOpaqueOffsetAndResolvedBotOrder() throws {
        try withAccount { account, engine in
            try seedUsers([11, 12, 13], in: account)
            let method = "payments.getSuggestedStarRefBots"
            let offset = "opaque-next-🔑"
            let firstProgram = webViewStarRefProgram(commission: 190)
            let unresolved = wireWords(0xdd0c66f2, 0) + wireLong(99) + wireWords(500)
            let secondProgram = wireWords(0xdd0c66f2, 1) + wireLong(13) + wireWords(225, 18)
            engine.enqueue(method, [
                .value(wireWords(0xb4d5d859, 1, 45) + wireVector([firstProgram, unresolved]) + wireVector([]) + webViewWireString(offset)),
                .value(wireWords(0xb4d5d859, 0, 45) + wireVector([firstProgram, secondProgram]) + wireVector([])),
                .error("PEER_ID_INVALID"),
                .value(wireWords(0xb4d5d859, 0, 0) + wireVector([]) + wireVector([]))
            ])

            let byRevenue = EngineSuggestedStarRefBotsContext(account: account, peerId: PeerId(12), sortMode: .revenue)
            let firstPage = try first(byRevenue.state |> filter { $0.isLoaded })
            XCTAssertEqual(firstPage.items.map { $0.peer.id }, [PeerId(11)])
            XCTAssertEqual(firstPage.items.map { $0.program.commissionPermille }, [190])
            XCTAssertEqual(firstPage.totalCount, 45)
            XCTAssertEqual(firstPage.nextOffset, offset)

            byRevenue.loadMore()
            let lastPage = try first(byRevenue.state |> filter { $0.isLoaded && $0.nextOffset == nil })
            XCTAssertEqual(lastPage.items.map { $0.peer.id }, [PeerId(11), PeerId(13)])
            XCTAssertEqual(lastPage.items.map { $0.program.commissionPermille }, [190, 225])
            XCTAssertEqual(lastPage.items.map { $0.program.durationMonths }, [nil, 18])
            XCTAssertEqual(lastPage.totalCount, 2)

            let byDate = EngineSuggestedStarRefBotsContext(account: account, peerId: PeerId(12), sortMode: .date)
            let unsuccessful = try first(byDate.state |> filter { $0.isLoaded })
            XCTAssertTrue(unsuccessful.items.isEmpty)
            XCTAssertEqual(unsuccessful.totalCount, 0)
            XCTAssertNil(unsuccessful.nextOffset)

            let byProfitability = EngineSuggestedStarRefBotsContext(account: account, peerId: PeerId(12), sortMode: .profitability)
            let empty = try first(byProfitability.state |> filter { $0.isLoaded })
            XCTAssertTrue(empty.items.isEmpty)
            XCTAssertEqual(empty.totalCount, 0)
            XCTAssertNil(empty.nextOffset)

            let peer = webViewInputPeer(12)
            let expectedPayloads: [Data] = [
                wireWords(0x0d6b48f7, 1) + peer + webViewWireString("") + wireWords(100),
                wireWords(0x0d6b48f7, 1) + peer + webViewWireString(offset) + wireWords(100),
                wireWords(0x0d6b48f7, 2) + peer + webViewWireString("") + wireWords(100),
                wireWords(0x0d6b48f7, 0) + peer + webViewWireString("") + wireWords(100)
            ]
            XCTAssertEqual(engine.payloads(method), expectedPayloads)
        }
    }
}
