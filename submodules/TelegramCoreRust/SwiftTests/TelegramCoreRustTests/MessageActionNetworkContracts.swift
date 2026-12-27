import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func actionWireBytes(_ data: Data) -> Data {
    var encoded: Data
    if data.count < 254 {
        encoded = Data([UInt8(data.count)])
    } else {
        encoded = Data([254, UInt8(truncatingIfNeeded: data.count), UInt8(truncatingIfNeeded: data.count >> 8), UInt8(truncatingIfNeeded: data.count >> 16)])
    }
    encoded.append(data)
    encoded.append(Data(count: (4 - encoded.count % 4) % 4))
    return encoded
}

private func actionWireString(_ text: String) -> Data {
    actionWireBytes(Data(text.utf8))
}

private func actionInputPeer(_ id: Int64) -> Data {
    wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
}

private func actionChannelId(_ id: Int64) -> PeerId {
    PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id))
}

private func actionGroupId(_ id: Int64) -> PeerId {
    PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(id))
}

private func actionInputChannelPeer(_ id: Int64, hash: Int64 = -42) -> Data {
    wireWords(0x27bcbbfc) + wireLong(id) + wireLong(hash)
}

private func actionWireChannel(_ id: Int64, title: String, subscribers: UInt32? = nil) -> Data {
    let withCount: UInt32 = subscribers == nil ? 0 : 1 << 17
    let identity = wireWords(0x7ad15240, 0x2020 | withCount, 0) + wireLong(id) + wireLong(-42)
    return identity + actionWireString(title) + wireWords(0x37c1011c, 7200) + (subscribers.map { wireWords($0) } ?? Data())
}

private func actionWireGroup(_ id: Int64, title: String, subscribers: UInt32) -> Data {
    wireWords(0x41cbf256, 0) + wireLong(id) + actionWireString(title) + wireWords(0x37c1011c, subscribers, 7200, 1)
}

private func actionWireSendAs(_ peer: Data, premium: Bool) -> Data {
    wireWords(0xb81c7034, premium ? 1 : 0) + peer
}

private func actionWireSendAsResponse(chats: [Data], peers: [Data]) -> Data {
    wireWords(0xf496b0c6) + wireVector(peers) + wireVector(chats) + wireVector([])
}

private func actionWireCallback(message: String? = nil, url: String? = nil, alert: Bool = false) -> Data {
    var flags: UInt32 = alert ? 2 : 0
    if message != nil { flags |= 1 }
    if url != nil { flags |= 4 }
    return wireWords(0x36585ea4, flags) + (message.map(actionWireString) ?? Data()) + (url.map(actionWireString) ?? Data()) + wireWords(15)
}

private func actionWireAccepted(_ url: String?) -> Data {
    wireWords(0x623a8fa0, url == nil ? 0 : 1) + (url.map(actionWireString) ?? Data())
}

private let actionTrue = wireWords(0x997275b5)
private let actionFalse = wireWords(0xbc799737)
private let actionDefaultAuth = wireWords(0xa9d6db1f)

final class MessageActionNetworkContracts: OfflineAccountCase {
    private func message(_ id: Int32 = 71, peer: Int64 = 11, namespace: Int32 = Namespaces.Message.Cloud) -> MessageId {
        MessageId(peerId: PeerId(peer), namespace: namespace, id: id)
    }

    private func seedUnaddressable(_ account: Account) throws {
        let user = TelegramUser(
            id: PeerId(12), accessHash: nil, firstName: "Local Peer", lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil,
            backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil
        )
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: [user], update: { _, updated in updated })
        })
    }

    private func callbackLabel(_ result: MessageActionCallbackResult) -> String {
        switch result {
        case .none: return "none"
        case let .alert(text): return "alert/\(text)"
        case let .toast(text): return "toast/\(text)"
        case let .url(url): return "url/\(url)"
        }
    }

    private func callbackErrorLabel(_ error: MessageActionCallbackError) -> String {
        switch error {
        case .generic: return "generic"
        case .twoStepAuthMissing: return "missing"
        case let .twoStepAuthTooFresh(seconds): return "password-fresh/\(seconds)"
        case let .authSessionTooFresh(seconds): return "session-fresh/\(seconds)"
        case .limitExceeded: return "limit"
        case .requestPassword: return "request-password"
        case .invalidPassword: return "invalid-password"
        case .restricted: return "restricted"
        case .userBlocked: return "blocked"
        }
    }

    private func callbackOutcome(_ signal: Signal<MessageActionCallbackResult, MessageActionCallbackError>) throws -> String {
        try first(signal |> map(callbackLabel) |> `catch` { error in .single(self.callbackErrorLabel(error)) })
    }

    private func passwordCheckOutcome(_ signal: Signal<Never, MessageActionCallbackError>) throws -> String {
        let bridged = Signal<String, MessageActionCallbackError> { subscriber in
            signal.start(error: subscriber.putError, completed: {
                subscriber.putNext("complete")
                subscriber.putCompletion()
            })
        }
        return try first(bridged |> `catch` { error in .single(self.callbackErrorLabel(error)) })
    }

    func testMessageCallbacksUseGameAndDataFlagsAndPreferAlertOrToastOverURL() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            try seedUnaddressable(account)
            let method = "messages.getBotCallbackAnswer"
            engine.enqueue(method, [
                .value(actionWireCallback(message: "Alert 📌", url: "https://example.test/ignored", alert: true)),
                .value(actionWireCallback(message: "Toast", url: "https://example.test/ignored")),
                .value(actionWireCallback(url: "https://example.test/game")),
                .value(actionWireCallback())
            ])
            let data = Data([0, 128, 255])
            func request(_ id: Int32, game: Bool = false, password: String? = nil, payload: Data? = nil, peer: Int64 = 11) -> Signal<MessageActionCallbackResult, MessageActionCallbackError> {
                _internal_requestMessageActionCallback(account: account, messageId: message(id, peer: peer), isGame: game, password: password, data: payload.map(MemoryBuffer.init(data:)))
            }
            XCTAssertEqual(try callbackOutcome(request(71, game: true, payload: data)), "alert/Alert 📌")
            XCTAssertEqual(try callbackOutcome(request(72, password: "", payload: Data())), "toast/Toast")
            XCTAssertEqual(try callbackOutcome(request(73, game: true)), "url/https://example.test/game")
            XCTAssertEqual(try callbackOutcome(request(74)), "none")
            XCTAssertEqual(try callbackOutcome(request(75, peer: 12)), "none")
            let peer = actionInputPeer(11)
            let expected: [Data] = [
                wireWords(0x9342ca07, 3) + peer + wireWords(71) + actionWireBytes(data),
                wireWords(0x9342ca07, 1) + peer + wireWords(72) + actionWireBytes(Data()),
                wireWords(0x9342ca07, 2) + peer + wireWords(73),
                wireWords(0x9342ca07, 0) + peer + wireWords(74)
            ]
            XCTAssertEqual(engine.payloads(method), expected)
            XCTAssertTrue(engine.payloads("account.getPassword").isEmpty)
        }
    }

    func testRegularCallbacksMapServerErrorsAndValidateFreshnessSuffixes() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            let method = "messages.getBotCallbackAnswer"
            let checks: [(String, String)] = [
                ("FLOOD_WAIT_15", "limit"), ("PASSWORD_HASH_INVALID", "invalid-password"), ("PASSWORD_MISSING", "missing"),
                ("PASSWORD_TOO_FRESH_2147483647", "password-fresh/2147483647"), ("PASSWORD_TOO_FRESH_2147483648", "generic"),
                ("SESSION_TOO_FRESH_0", "session-fresh/0"), ("SESSION_TOO_FRESH_bad", "generic"),
                ("USER_PRIVACY_RESTRICTED", "restricted"), ("USER_BLOCKED", "blocked"), ("MESSAGE_ID_INVALID", "generic")
            ]
            engine.enqueue(method, checks.map { .error($0.0) })
            for (_, expected) in checks {
                let signal = _internal_requestMessageActionCallback(account: account, messageId: message(), isGame: false, password: nil, data: nil)
                XCTAssertEqual(try callbackOutcome(signal), expected)
            }
            let payload = wireWords(0x9342ca07, 0) + actionInputPeer(11) + wireWords(71)
            let expected: [Data] = Array(repeating: payload, count: checks.count)
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testPasswordCheckCompletesSuccessfulRequestsAndClassifiesPasswordAndPeerErrors() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            try seedUnaddressable(account)
            let method = "messages.getBotCallbackAnswer"
            let checks: [(String, String)] = [
                ("PASSWORD_HASH_INVALID", "request-password"), ("PASSWORD_MISSING", "missing"),
                ("PASSWORD_TOO_FRESH_45", "password-fresh/45"), ("PASSWORD_TOO_FRESH_bad", "generic"),
                ("SESSION_TOO_FRESH_90", "session-fresh/90"), ("SESSION_TOO_FRESH_2147483648", "generic"),
                ("USER_PRIVACY_RESTRICTED", "restricted"), ("USER_BLOCKED", "blocked"), ("FLOOD_WAIT_15", "generic")
            ]
            engine.enqueue(method, [.value(actionWireCallback(message: "Ignored"))] + checks.map { .error($0.0) })
            let payload = Data([9, 0, 255])
            let success = _internal_requestMessageActionCallbackPasswordCheck(account: account, messageId: message(), isGame: true, data: MemoryBuffer(data: payload))
            XCTAssertEqual(try passwordCheckOutcome(success), "complete")
            for (_, expected) in checks {
                let signal = _internal_requestMessageActionCallbackPasswordCheck(account: account, messageId: message(), isGame: false, data: nil)
                XCTAssertEqual(try passwordCheckOutcome(signal), expected)
            }
            let badInput = _internal_requestMessageActionCallbackPasswordCheck(account: account, messageId: message(peer: 12), isGame: false, data: nil)
            XCTAssertEqual(try passwordCheckOutcome(badInput), "generic")
            let ephemeral = _internal_requestMessageActionCallbackPasswordCheck(account: account, messageId: message(namespace: Namespaces.Message.EphemeralLocal), isGame: false, data: nil)
            XCTAssertEqual(try passwordCheckOutcome(ephemeral), "generic")

            let successPayload = wireWords(0x9342ca07, 3) + actionInputPeer(11) + wireWords(71) + actionWireBytes(payload)
            let failurePayload = wireWords(0x9342ca07, 0) + actionInputPeer(11) + wireWords(71)
            let expected: [Data] = [successPayload] + Array(repeating: failurePayload, count: checks.count)
            XCTAssertEqual(engine.payloads(method), expected)
            XCTAssertTrue(engine.payloads("account.getPassword").isEmpty)
        }
    }

    func testNonemptyPasswordFetchesAuthStateBeforeCallbackAndBailsOnMissingOrFailedChallenge() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            let method = "account.getPassword"
            let noChallenge = wireWords(0x957b50fb, 0, 0xd45ab096, 0x004a8537) + actionWireBytes(Data())
            engine.enqueue(method, [.value(noChallenge), .error("FLOOD_WAIT_4"), .error("PASSWORD_SETTINGS_UNAVAILABLE")])
            for expected in ["missing", "limit", "generic"] {
                let signal = _internal_requestMessageActionCallback(account: account, messageId: message(), isGame: false, password: "fixture", data: nil)
                XCTAssertEqual(try callbackOutcome(signal), expected)
            }
            let expected: [Data] = Array(repeating: wireWords(0x548a30f5), count: 3)
            XCTAssertEqual(engine.payloads(method), expected)
            XCTAssertTrue(engine.payloads("messages.getBotCallbackAnswer").isEmpty)
        }
    }

    func testEphemeralCallbacksUseTheirOwnDataFlagAndRejectGameOrPasswordLocally() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            try seedUnaddressable(account)
            let method = "ephemeral.getCallbackAnswer"
            engine.enqueue(method, [
                .value(actionWireCallback(message: "Alert", alert: true)), .value(actionWireCallback(message: "Toast")),
                .value(actionWireCallback(url: "https://example.test/message")), .value(actionWireCallback()),
                .error("FLOOD_WAIT_1"), .error("MESSAGE_ID_INVALID")
            ])
            let data = Data([7, 0, 2, 255])
            func request(id: Int32 = 71, game: Bool = false, password: String? = nil, payload: Data? = nil, peer: Int64 = 11, space: Int32 = Namespaces.Message.EphemeralAnchored) -> Signal<MessageActionCallbackResult, MessageActionCallbackError> {
                _internal_requestMessageActionCallback(account: account, messageId: message(id, peer: peer, namespace: space), isGame: game, password: password, data: payload.map(MemoryBuffer.init(data:)))
            }
            XCTAssertEqual(try callbackOutcome(request(payload: data)), "alert/Alert")
            XCTAssertEqual(try callbackOutcome(request(id: 72, space: Namespaces.Message.EphemeralLocal)), "toast/Toast")
            XCTAssertEqual(try callbackOutcome(request()), "url/https://example.test/message")
            XCTAssertEqual(try callbackOutcome(request()), "none")
            XCTAssertEqual(try callbackOutcome(request()), "limit")
            XCTAssertEqual(try callbackOutcome(request()), "generic")
            XCTAssertEqual(try callbackOutcome(request(peer: 12)), "none")
            XCTAssertEqual(try callbackOutcome(request(game: true)), "generic")
            XCTAssertEqual(try callbackOutcome(request(password: "")), "generic")

            let peer = actionInputPeer(11)
            let baseline = wireWords(0x3fa464c8, 0) + peer + wireWords(71)
            let expected: [Data] = [
                wireWords(0x3fa464c8, 2) + peer + wireWords(71) + actionWireBytes(data),
                wireWords(0x3fa464c8, 0) + peer + wireWords(72),
                baseline, baseline, baseline, baseline
            ]
            XCTAssertEqual(engine.payloads(method), expected)
            XCTAssertTrue(engine.payloads("messages.getBotCallbackAnswer").isEmpty)
            XCTAssertTrue(engine.payloads("account.getPassword").isEmpty)
        }
    }

    func testURLAuthRequestsMapBotClientMetadataMatchCodesAndResponseDefaults() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            try seedUnaddressable(account)
            let method = "messages.requestUrlAuth"
            let url = "https://example.test/login"
            let origin = "https://example.test/webview"
            let bot = wireWords(0xb1b8cc83, 0x4003, 0) + wireLong(31) + wireLong(1031) + actionWireString("Login Bot") + wireWords(0)
            let metadata = actionWireString("Browser") + actionWireString("Platform") + actionWireString("192.0.2.44") + actionWireString("Region")
            let consent = wireVector([actionWireString("042"), actionWireString("117")]) + wireLong(9_007_199_254_740_993) + actionWireString("Verified App")
            let complete = wireWords(0xbdca6167, 0xff) + bot + actionWireString("example.test") + metadata + consent
            let minimal = wireWords(0xbdca6167, 0) + bot + actionWireString("minimal.example.test")
            engine.enqueue(method, [.value(complete), .value(minimal), .value(actionWireAccepted(url)), .value(actionDefaultAuth), .error("URL_INVALID")])

            let wanted = try first(_internal_requestMessageActionUrlAuth(account: account, subject: .url(url: url, inAppOrigin: origin)))
            guard case let .request(domain, peer, clientData, flags, codes, hint) = wanted else {
                return XCTFail("Expected authorization request")
            }
            XCTAssertEqual(domain, "example.test")
            XCTAssertEqual(peer.id, PeerId(31))
            XCTAssertEqual((peer as? TelegramUser)?.firstName, "Login Bot")
            XCTAssertEqual(clientData, .init(browser: "Browser", platform: "Platform", ip: "192.0.2.44", region: "Region", isApp: true, appName: "Verified App"))
            XCTAssertEqual(flags, [.requestWriteAccess, .requestPhoneNumber, .showMatchCodesFirst])
            XCTAssertEqual(codes, ["042", "117"])
            XCTAssertEqual(hint, PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(9_007_199_254_740_993)))

            let withoutMetadata = try first(_internal_requestMessageActionUrlAuth(account: account, subject: .message(id: message(), buttonId: 17)))
            guard case let .request(minimalDomain, minimalBot, minimalClient, minimalFlags, minimalCodes, minimalHint) = withoutMetadata else {
                return XCTFail("Expected authorization request with omitted metadata")
            }
            XCTAssertEqual(minimalDomain, "minimal.example.test")
            XCTAssertEqual(minimalBot.id, PeerId(31))
            XCTAssertNil(minimalClient)
            XCTAssertEqual(minimalFlags, [])
            XCTAssertNil(minimalCodes)
            XCTAssertNil(minimalHint)

            let accepted = try first(_internal_requestMessageActionUrlAuth(account: account, subject: .url(url: url, inAppOrigin: nil)))
            if case let .accepted(value) = accepted {
                XCTAssertEqual(value, url)
            } else {
                XCTFail("Expected accepted URL")
            }
            for subject: MessageActionUrlSubject in [.url(url: url, inAppOrigin: nil), .url(url: url, inAppOrigin: nil), .message(id: message(peer: 12), buttonId: 17)] {
                if case .default = try first(_internal_requestMessageActionUrlAuth(account: account, subject: subject)) {
                } else {
                    XCTFail("Expected default authorization")
                }
            }

            let direct = wireWords(0x894cc99c, 4) + actionWireString(url)
            let expected: [Data] = [
                wireWords(0x894cc99c, 12) + actionWireString(url) + actionWireString(origin),
                wireWords(0x894cc99c, 2) + actionInputPeer(11) + wireWords(71, 17),
                direct, direct, direct
            ]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testURLAuthAcceptanceUsesSubjectSpecificFlagsAndMatchCode() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            try seedUnaddressable(account)
            let method = "messages.acceptUrlAuth"
            let url = "https://example.test/login"
            engine.enqueue(method, [.value(actionWireAccepted(url)), .value(actionWireAccepted(nil)), .value(actionDefaultAuth), .error("URL_AUTH_EXPIRED")])

            func accept(_ subject: MessageActionUrlSubject, write: Bool = false, phone: Bool = false, code: String? = nil) -> Signal<MessageActionUrlAuthResult, MessageActionUrlAuthError> {
                _internal_acceptMessageActionUrlAuth(account: account, subject: subject, allowWriteAccess: write, sharePhoneNumber: phone, matchCode: code)
            }
            func result(_ signal: Signal<MessageActionUrlAuthResult, MessageActionUrlAuthError>) throws -> String {
                let mapped = signal
                    |> map { value -> String in
                        if case let .accepted(acceptedUrl) = value {
                            return acceptedUrl ?? "accepted-without-url"
                        }
                        return "default"
                    }
                    |> `catch` { error -> Signal<String, NoError> in
                        switch error {
                        case .generic: return .single("generic")
                        case .urlExpired: return .single("expired")
                        }
                    }
                return try first(mapped)
            }

            XCTAssertEqual(try result(accept(.url(url: url, inAppOrigin: "https://example.test/source"), write: true, phone: true, code: "042")), url)
            XCTAssertEqual(try result(accept(.message(id: message(), buttonId: 17), write: true, phone: true, code: "117")), "accepted-without-url")
            XCTAssertEqual(try result(accept(.message(id: message(72), buttonId: 18), write: true, phone: true)), "default")
            XCTAssertEqual(try result(accept(.url(url: url, inAppOrigin: nil))), "generic")
            XCTAssertEqual(try result(accept(.message(id: message(peer: 12), buttonId: 17))), "default")

            let peer = actionInputPeer(11)
            let expected: [Data] = [
                wireWords(0x18dd4e92, 29) + actionWireString(url) + actionWireString("042"),
                wireWords(0x18dd4e92, 18) + peer + wireWords(71, 17) + actionWireString("117"),
                wireWords(0x18dd4e92, 2) + peer + wireWords(72, 18),
                wireWords(0x18dd4e92, 4) + actionWireString(url)
            ]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testURLAuthMatchCodesAndDeclineUseExactPayloadsAndSwallowRemoteErrors() throws {
        try withAccount { account, engine in
            let match = "messages.checkUrlAuthMatchCode"
            let decline = "messages.declineUrlAuth"
            let url = "https://example.test/login"
            engine.enqueue(match, [.value(actionTrue), .value(actionFalse), .error("CODE_INVALID")])
            engine.enqueue(decline, [.value(actionTrue), .error("URL_INVALID")])
            XCTAssertTrue(try first(_internal_checkUrlAuthMatchCode(account: account, url: url, matchCode: "042")))
            XCTAssertFalse(try first(_internal_checkUrlAuthMatchCode(account: account, url: url, matchCode: "117")))
            XCTAssertFalse(try first(_internal_checkUrlAuthMatchCode(account: account, url: url, matchCode: "bad")))
            XCTAssertTrue(try terminal(_internal_declineUrlAuth(account: account, url: url)))
            XCTAssertTrue(try terminal(_internal_declineUrlAuth(account: account, url: url)))
            let header = wireWords(0xc9a47b0b) + actionWireString(url)
            let expectedMatches: [Data] = [header + actionWireString("042"), header + actionWireString("117"), header + actionWireString("bad")]
            let expectedDeclines: [Data] = Array(repeating: wireWords(0x35436bbc) + actionWireString(url), count: 2)
            XCTAssertEqual(engine.payloads(match), expectedMatches)
            XCTAssertEqual(engine.payloads(decline), expectedDeclines)
        }
    }

    private func channel(_ id: Int64, group: Bool = false, creator: Bool = false, administrator: Bool = false, hash: Int64? = -42) -> TelegramChannel {
        TelegramChannel(
            id: actionChannelId(id), accessHash: hash.map { .genericPublic($0) }, title: "Fixture channel", username: nil, photo: [],
            creationDate: 100, version: 1, participationStatus: .member,
            info: group ? .group(.init(flags: [])) : .broadcast(.init(flags: [])),
            flags: creator ? [.isCreator] : [], restrictionInfo: nil, adminRights: administrator ? TelegramChatAdminRights(rights: [.canChangeInfo]) : nil,
            bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: false, nameColor: nil, backgroundEmojiId: nil,
            profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
            verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil
        )
    }

    private func seedChannels(_ account: Account, _ channels: [TelegramChannel]) throws {
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: channels, update: { _, updated in updated })
        })
    }

    private func sendAsCacheId(_ target: PeerId, live: Bool) -> ItemCacheEntryId {
        let key = ValueBoxKey(length: 8)
        key.setInt64(0, value: target.toInt64())
        let collection = live ? Namespaces.CachedItemCollection.cachedLiveStorySendAsPeers : Namespaces.CachedItemCollection.cachedSendAsPeers
        return ItemCacheEntryId(collectionId: collection, key: key)
    }

    private func cachedSendAs(_ account: Account, target: PeerId, live: Bool) throws -> CachedSendAsPeers? {
        let id = sendAsCacheId(target, live: live)
        return try first(account.postbox.transaction { transaction in
            transaction.retrieveItemCacheEntry(id: id)?.get(CachedSendAsPeers.self)
        })
    }

    func testSendAsEligibilityAndRemoteChatOrderSubscriberCountsAndPremiumFlags() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            try seedUnaddressable(account)
            try seedChannels(account, [
                channel(21, group: true), channel(22, creator: true), channel(23, administrator: true),
                channel(24), channel(25, group: true, hash: nil)
            ])
            let method = "channels.getSendAs"
            let incoming = actionWireSendAsResponse(chats: [
                actionWireChannel(31, title: "Broadcast", subscribers: 1234),
                actionWireGroup(32, title: "Group", subscribers: 37),
                actionWireChannel(33, title: "No count")
            ], peers: [
                actionWireSendAs(wireWords(0x36c6019a) + wireLong(32), premium: false),
                actionWireSendAs(wireWords(0xa2a5371e) + wireLong(31), premium: true),
                actionWireSendAs(wireWords(0xa2a5371e) + wireLong(99), premium: true)
            ])
            engine.enqueue(method, [.value(incoming), .value(incoming), .value(incoming), .error("CHAT_ADMIN_REQUIRED")])
            func available(_ target: PeerId) throws -> [SendAsPeer] {
                try first(_internal_peerSendAsAvailablePeers(accountPeerId: account.peerId, network: account.network, postbox: account.postbox, peerId: target))
            }
            for id: Int64 in [21, 22, 23] {
                let peers = try available(actionChannelId(id))
                XCTAssertEqual(peers.map { $0.peer.id }, [actionChannelId(31), actionGroupId(32), actionChannelId(33)])
                XCTAssertEqual(peers.map(\.subscribers), [1234, 37, nil])
                XCTAssertEqual(peers.map(\.isPremiumRequired), [true, false, false])
            }
            for target in [actionChannelId(24), actionChannelId(25), actionChannelId(99), PeerId(11), PeerId(12)] {
                XCTAssertTrue(try available(target).isEmpty)
            }
            XCTAssertTrue(try available(actionChannelId(21)).isEmpty)
            let stored = try first(account.postbox.transaction { transaction in
                ((transaction.getPeer(actionChannelId(31)) as? TelegramChannel)?.title,
                 (transaction.getPeer(actionGroupId(32)) as? TelegramGroup)?.title)
            })
            XCTAssertEqual(stored.0, "Broadcast")
            XCTAssertEqual(stored.1, "Group")
            let header = wireWords(0xe785a43f, 0)
            let expected: [Data] = [header + actionInputChannelPeer(21), header + actionInputChannelPeer(22), header + actionInputChannelPeer(23), header + actionInputChannelPeer(21)]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testSendAsCacheEmitsStoredPeersThenReplacesTheEntryEvenAfterRemoteError() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            try seedChannels(account, [channel(21, group: true), channel(22)])
            let target = actionChannelId(21)
            let oldChannel = actionChannelId(22)
            let newChannel = actionChannelId(31)
            let method = "channels.getSendAs"
            let cacheId = sendAsCacheId(target, live: false)
            let old = CachedSendAsPeers(peerIds: [PeerId(99), PeerId(11), oldChannel], premiumRequiredPeerIds: [oldChannel], timestamp: 100)
            let entry = try XCTUnwrap(CodableEntry(old))
            _ = try first(account.postbox.transaction { transaction in
                let participants = CachedChannelParticipantsSummary(memberCount: 321, adminCount: nil, bannedCount: nil, kickedCount: nil)
                transaction.updatePeerCachedData(peerIds: [oldChannel]) { _, _ in CachedChannelData().withUpdatedParticipantsSummary(participants) }
                transaction.putItemCacheEntry(id: cacheId, entry: entry)
            })
            let reply = actionWireSendAsResponse(chats: [actionWireChannel(31, title: "New", subscribers: 81)], peers: [
                actionWireSendAs(wireWords(0xa2a5371e) + wireLong(31), premium: true)
            ])
            engine.enqueue(method, [.value(reply), .error("CHAT_ADMIN_REQUIRED")])
            let now = Int32(Date().timeIntervalSince1970)
            func list() throws -> [[SendAsPeer]] {
                try first(_internal_cachedPeerSendAsAvailablePeers(account: account, peerId: target)
                    |> map { [$0] }
                    |> reduceLeft(value: [[SendAsPeer]](), f: +))
            }
            let emissions = try list()
            XCTAssertEqual(emissions.map { $0.map { $0.peer.id } }, [[PeerId(11), oldChannel], [newChannel]])
            XCTAssertEqual(emissions.map { $0.map(\.subscribers) }, [[nil, 321], [81]])
            XCTAssertEqual(emissions.map { $0.map(\.isPremiumRequired) }, [[false, true], [true]])
            let fresh = try XCTUnwrap(cachedSendAs(account, target: target, live: false))
            XCTAssertEqual(fresh.peerIds, [newChannel])
            XCTAssertEqual(fresh.premiumRequiredPeerIds, [newChannel])
            XCTAssertGreaterThanOrEqual(fresh.timestamp, now)
            XCTAssertLessThanOrEqual(fresh.timestamp, Int32(Date().timeIntervalSince1970))

            let onError = try list()
            XCTAssertEqual(onError.map { $0.map { $0.peer.id } }, [[newChannel], []])
            XCTAssertEqual(onError.first?.first?.isPremiumRequired, true)
            let cleared = try XCTUnwrap(cachedSendAs(account, target: target, live: false))
            XCTAssertTrue(cleared.peerIds.isEmpty)
            XCTAssertTrue(cleared.premiumRequiredPeerIds.isEmpty)
            let expected: [Data] = Array(repeating: wireWords(0xe785a43f, 0) + actionInputChannelPeer(21), count: 2)
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testLiveStorySendAsUsesItsOwnCacheAndAcceptsUserTargetWithLiveFlag() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            try seedUnaddressable(account)
            try seedChannels(account, [channel(22)])
            let target = PeerId(11)
            let oldChannel = actionChannelId(22)
            let method = "channels.getSendAs"
            let liveId = sendAsCacheId(target, live: true)
            let messageId = sendAsCacheId(target, live: false)
            let legacy = Data(#"{"peerIds":[11],"timestamp":120}"#.utf8)
            let messageEntry = try XCTUnwrap(CodableEntry(JSONDecoder().decode(CachedSendAsPeers.self, from: legacy)))
            let old = try XCTUnwrap(CodableEntry(CachedSendAsPeers(peerIds: [oldChannel, PeerId(99)], premiumRequiredPeerIds: [oldChannel], timestamp: 123)))
            _ = try first(account.postbox.transaction { transaction in
                let participants = CachedChannelParticipantsSummary(memberCount: 75, adminCount: nil, bannedCount: nil, kickedCount: nil)
                transaction.updatePeerCachedData(peerIds: [oldChannel]) { _, _ in CachedChannelData().withUpdatedParticipantsSummary(participants) }
                transaction.putItemCacheEntry(id: liveId, entry: old)
                transaction.putItemCacheEntry(id: messageId, entry: messageEntry)
            })
            let broadcast = actionWireChannel(31, title: "Show", subscribers: 18)
            let group = actionWireGroup(32, title: "Audience", subscribers: 5)
            let reply = actionWireSendAsResponse(chats: [broadcast, group], peers: [
                actionWireSendAs(wireWords(0xa2a5371e) + wireLong(31), premium: true)
            ])
            engine.enqueue(method, [.value(reply), .error("PEER_ID_INVALID")])

            let versions = _internal_cachedLiveStorySendAsAvailablePeers(account: account, peerId: target)
                |> map { [$0] }
                |> reduceLeft(value: [[SendAsPeer]](), f: +)
            let values = try first(versions)
            XCTAssertEqual(values.map { $0.map { $0.peer.id } }, [[oldChannel], [actionChannelId(31), actionGroupId(32)]])
            XCTAssertEqual(values.map { $0.map(\.subscribers) }, [[75], [18, 5]])
            XCTAssertEqual(values.map { $0.map(\.isPremiumRequired) }, [[true], [true, false]])
            let stored = try XCTUnwrap(cachedSendAs(account, target: target, live: true))
            XCTAssertEqual(stored.peerIds, [actionChannelId(31), actionGroupId(32)])
            XCTAssertEqual(stored.premiumRequiredPeerIds, [actionChannelId(31)])
            XCTAssertGreaterThan(stored.timestamp, 123)
            let independent = try XCTUnwrap(cachedSendAs(account, target: target, live: false))
            XCTAssertEqual(independent.peerIds, [target])
            XCTAssertTrue(independent.premiumRequiredPeerIds.isEmpty)
            XCTAssertEqual(independent.timestamp, 120)
            XCTAssertTrue(try first(_internal_liveStorySendAsAvailablePeers(account: account, peerId: target)).isEmpty)
            XCTAssertTrue(try first(_internal_liveStorySendAsAvailablePeers(account: account, peerId: PeerId(12))).isEmpty)
            XCTAssertTrue(try first(_internal_liveStorySendAsAvailablePeers(account: account, peerId: PeerId(99))).isEmpty)
            let expected: [Data] = Array(repeating: wireWords(0xe785a43f, 2) + actionInputPeer(11), count: 2)
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testSavingDefaultSendAsPersistsOptimisticChannelChoiceAndUsesSelfConstructor() throws {
        try withAccount { account, engine in
            try seedUsers([11, 1000], in: account)
            try seedUnaddressable(account)
            try seedChannels(account, [channel(21, group: true), channel(22, hash: -53)])
            let target = actionChannelId(21)
            let secondary = actionChannelId(22)
            let method = "messages.saveDefaultSendAs"
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [target, PeerId(11)]) { id, _ in
                    if id == target {
                        return CachedChannelData().withUpdatedAbout("Keep this").withUpdatedSendAsPeerId(PeerId(11))
                    }
                    return CachedUserData()
                }
            })
            engine.enqueue(method, [.value(actionTrue), .error("SEND_AS_PEER_INVALID"), .value(actionFalse)])
            func selected() throws -> PeerId? {
                try first(account.postbox.transaction { transaction in
                    (transaction.getPeerCachedData(peerId: target) as? CachedChannelData)?.sendAsPeerId
                })
            }

            XCTAssertTrue(try terminal(_internal_updatePeerSendAsPeer(account: account, peerId: target, sendAs: account.peerId)))
            XCTAssertEqual(try selected(), account.peerId)
            XCTAssertFalse(try terminal(_internal_updatePeerSendAsPeer(account: account, peerId: target, sendAs: secondary)))
            XCTAssertEqual(try selected(), secondary)
            XCTAssertFalse(try terminal(_internal_updatePeerSendAsPeer(account: account, peerId: target, sendAs: PeerId(12))))
            XCTAssertFalse(try terminal(_internal_updatePeerSendAsPeer(account: account, peerId: PeerId(99), sendAs: secondary)))
            XCTAssertTrue(try terminal(_internal_updatePeerSendAsPeer(account: account, peerId: PeerId(11), sendAs: secondary)))
            XCTAssertEqual(try selected(), secondary)
            let stored = try first(account.postbox.transaction { transaction in
                ((transaction.getPeerCachedData(peerId: target) as? CachedChannelData)?.about, transaction.getPeerCachedData(peerId: PeerId(11)) is CachedUserData)
            })
            XCTAssertEqual(stored.0, "Keep this")
            XCTAssertTrue(stored.1)
            let header = wireWords(0xccfddf96)
            let expected: [Data] = [
                header + actionInputChannelPeer(21) + wireWords(0x7da07ec9),
                header + actionInputChannelPeer(21) + actionInputChannelPeer(22, hash: -53),
                header + actionInputPeer(11) + actionInputChannelPeer(22, hash: -53)
            ]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }
}
