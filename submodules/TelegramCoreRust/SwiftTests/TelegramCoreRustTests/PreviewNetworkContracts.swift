import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

final class PreviewNetworkContracts: OfflineAccountCase {
    private let previewMethod = "messages.getWebPagePreview"
    private let webpageMethod = "messages.getWebPage"
    private let recommendationsMethod = "channels.getChannelRecommendations"
    private let appsMethod = "bots.getPopularAppBots"

    func testCachedWebpageUsesSingleCallerURLOrStoredCanonicalURL() throws {
        try withAccount { account, rpc in
            let page = webpage(41, url: "https://site.test/canonical")
            let pending = TelegramMediaWebpage(webpageId: mediaId(42), content: .Pending(7200, "https://site.test/pending"))
            try store([page, pending], in: account)

            let cases: [([String], MediaId, String)] = [
                (["https://alias.test"], page.webpageId, "https://alias.test"),
                (["https://first.test", "https://last.test"], page.webpageId, "https://site.test/canonical"),
                ([], page.webpageId, "https://site.test/canonical"),
                ([], pending.webpageId, "https://site.test/pending")
            ]
            for (urls, id, expectedSource) in cases {
                let result = try preview(first(webpagePreview(account: account, urls: urls, webpageId: id)))
                XCTAssertEqual(result.sourceUrl, expectedSource)
                XCTAssertEqual(result.webpage.webpageId, id)
            }
            XCTAssertTrue(rpc.payloads(previewMethod).isEmpty)
        }
    }

    func testPreviewJoinsURLsParsesWebpageAndPersistsUsers() throws {
        try withAccount { account, rpc in
            let canonical = "https://site.test/canonical"
            let urls = ["https://a.test", "https://b.test"]
            let missing = TelegramMediaWebpage(webpageId: mediaId(43), content: .Pending(7200, nil))
            try store([missing], in: account)
            let response = previewReply(wireWords(0xddf10c3b, 0) + wireWebpage(44, url: canonical, title: "Preview"), users: [user(1301, name: "Preview Author")])
            rpc.enqueue(previewMethod, [.value(response)])
            let result = try preview(first(webpagePreview(account: account, urls: urls, webpageId: missing.webpageId)))
            XCTAssertEqual(result.sourceUrl, canonical)
            XCTAssertEqual(result.webpage.webpageId, mediaId(44))
            let contents = try loaded(result.webpage)
            XCTAssertEqual(contents.title, "Preview")
            XCTAssertEqual(contents.displayUrl, "site.test")
            XCTAssertEqual(contents.hash, 29)
            XCTAssertEqual(contents.isMediaLargeByDefault, true)
            let author = try first(account.postbox.transaction { $0.getPeer(PeerId(1301)) as? TelegramUser })
            XCTAssertEqual(author?.firstName, "Preview Author")
            XCTAssertEqual(rpc.payloads(previewMethod), [wireWords(0x570d6f6f, 0) + tlString("https://a.test https://b.test")])
        }
    }

    func testPreviewReturnsNilOnRPCFailureAndEmptyOrUnusableMedia() throws {
        try withAccount { account, rpc in
            let emptyMedia = previewReply(wireWords(0x3ded6320))
            let emptyPage = previewReply(wireWords(0xddf10c3b, 0, 0x211a1788, 0) + wireLong(45))
            let noURL = previewReply(wireWords(0xddf10c3b, 0, 0xb0d13e47, 0) + wireLong(46) + wireWords(7200))
            rpc.enqueue(previewMethod, [.error("WEBPAGE_CURL_FAILED"), .value(emptyMedia), .value(emptyPage), .value(noURL)])
            let secret = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(20))
            for _ in 0..<4 {
                let result = try first(webpagePreview(account: account, urls: ["https://site.test"], forPeerId: secret))
                XCTAssertEqual(result, .result(nil))
            }
            let request = wireWords(0x570d6f6f, 0) + tlString("https://site.test")
            XCTAssertEqual(rpc.payloads(previewMethod), [request, request, request, request])
        }
    }

    func testPendingPreviewUsesServerURLAndPendingDate() throws {
        try withAccount { account, rpc in
            let serverURL = "https://site.test/pending"
            let wirePending = wireWords(0xb0d13e47, 1) + wireLong(47) + tlString(serverURL) + wireWords(7250)
            rpc.enqueue(previewMethod, [.value(previewReply(wireWords(0xddf10c3b, 0) + wirePending))])
            let result = try first(webpagePreviewWithProgress(account: account, urls: ["https://alias.test"]))
            guard case let .result(preview?) = result, case let .Pending(date, url) = preview.webpage.content else {
                XCTFail("Expected a pending webpage")
                return
            }
            XCTAssertEqual(preview.webpage.webpageId, mediaId(47))
            XCTAssertEqual(date, 7250)
            XCTAssertEqual(url, serverURL)
            XCTAssertEqual(preview.sourceUrl, serverURL)
            XCTAssertEqual(rpc.payloads(previewMethod), [wireWords(0x570d6f6f, 0) + tlString("https://alias.test")])
        }
    }

    func testActualizeMatchingPageAndMergeNotModifiedViews() throws {
        try withAccount { account, rpc in
            let input = webpage(48, instantViews: 14)
            try store([input], in: account)
            let sameId = webpageReply(wireWebpage(48, url: "https://site.test/new", title: "Refreshed"), users: [user(1302, name: "Editor")])
            let notModified = webpageReply(wireWords(0x7311ca11, 1, 76))
            let wrongId = webpageReply(wireWebpage(49, url: "https://site.test/wrong", title: "Wrong"))
            rpc.enqueue(webpageMethod, [.value(sameId), .value(notModified), .value(wrongId), .error("WEBPAGE_NOT_FOUND")])

            let updated = try first(actualizedWebpage(account: account, webpage: input))
            XCTAssertEqual(updated.webpageId, input.webpageId)
            XCTAssertEqual(try loaded(updated).title, "Refreshed")
            XCTAssertEqual(updated.content.url, "https://site.test/new")
            let editor = try first(account.postbox.transaction { $0.getPeer(PeerId(1302)) as? TelegramUser })
            XCTAssertEqual(editor?.firstName, "Editor")

            let withViews = try first(actualizedWebpage(account: account, webpage: input))
            let contents = try loaded(withViews)
            XCTAssertEqual(contents.title, "Local")
            XCTAssertEqual(contents.instantPage?._parse().views, 76)
            XCTAssertEqual(contents.instantPage?._parse().blocks, [.paragraph(.plain("Text"))])
            XCTAssertEqual(withViews.content.url, input.content.url)
            let stored = try XCTUnwrap(first(account.postbox.transaction { $0.getMedia(input.webpageId) as? TelegramMediaWebpage }))
            XCTAssertEqual(try loaded(stored).instantPage?._parse().views, 76)

            let values = Atomic(value: 0)
            for page in [input, input, TelegramMediaWebpage(webpageId: mediaId(50), content: .Pending(7200, nil))] {
                XCTAssertTrue(try terminal(actualizedWebpage(account: account, webpage: page) |> beforeNext { _ in
                    _ = values.modify { $0 + 1 }
                }))
            }
            XCTAssertEqual(values.with { $0 }, 0)
            let request = wireWords(0x8d9692a3) + tlString("https://site.test/page") + wireWords(19)
            XCTAssertEqual(rpc.payloads(webpageMethod), [request, request, request, request])
        }
    }

    func testRemoteWebpageChecksReferenceIDAndUpdatesExistingMedia() throws {
        try withAccount { account, rpc in
            let original = webpage(51)
            try store([original], in: account)
            let response = webpageReply(wireWebpage(51, url: "https://site.test/new", title: "Remote"), users: [user(1303, name: "Remote Author")])
            rpc.enqueue(webpageMethod, [.value(response), .value(response), .value(response), .error("WEBPAGE_NOT_FOUND")])
            XCTAssertNil(try remote(WebpageReference(content: .none), account: account))
            XCTAssertNil(try remote(WebpageReference(content: .webPage(id: 99, url: "https://site.test/page")), account: account))
            XCTAssertEqual(try remote(WebpageReference(content: .webPage(id: 0, url: "https://site.test/page")), account: account)?.webpageId, mediaId(51))
            let before = try XCTUnwrap(first(account.postbox.transaction { $0.getMedia(original.webpageId) as? TelegramMediaWebpage }))
            XCTAssertEqual(try loaded(before).title, "Local")
            let updated = try XCTUnwrap(remote(WebpageReference(original), account: account))
            XCTAssertEqual(try loaded(updated).title, "Remote")
            XCTAssertNil(try remote(WebpageReference(original), account: account))
            let state = try first(account.postbox.transaction {
                ($0.getMedia(original.webpageId) as? TelegramMediaWebpage, $0.getPeer(PeerId(1303)) as? TelegramUser)
            })
            XCTAssertEqual(try loaded(XCTUnwrap(state.0)).title, "Remote")
            XCTAssertEqual(state.1?.firstName, "Remote Author")
            let request = wireWords(0x8d9692a3) + tlString("https://site.test/page") + wireWords(0)
            XCTAssertEqual(rpc.payloads(webpageMethod), [request, request, request, request])
        }
    }

    func testScopedRecommendationsRetryFilterMembersAndResetHiddenOnRefresh() throws {
        try withAccount { account, rpc in
            let target = channelId(301)
            let unavailable = channelId(302)
            let group = channelId(303)
            let peers = TelegramEngine(account: account).peers
            try seedChannels([
                storedChannel(301, accessHash: .personal(2301)),
                storedChannel(302, accessHash: nil),
                storedChannel(303, accessHash: .personal(2303), broadcast: false)
            ], in: account)
            XCTAssertNil(try first(peers.recommendedChannels(peerId: target)))
            XCTAssertNil(try first(peers.recommendedChannelPeerIds(peerId: target)))
            XCTAssertTrue(try terminal(peers.toggleRecommendedChannelsHidden(peerId: target, hidden: true)))
            for scope in [unavailable, group, channelId(304)] {
                XCTAssertTrue(try terminal(peers.requestRecommendedChannels(peerId: scope)))
            }
            XCTAssertTrue(rpc.payloads(recommendationsMethod).isEmpty)

            let chats = [channel(311, left: true, subscribers: 415), channel(312, left: false, subscribers: 900), channel(313, left: true, subscribers: 20)]
            rpc.enqueue(recommendationsMethod, [.rpcError(500, "INTERNAL"), .value(wireWords(0x9cd81144, 31) + wireVector(chats))])
            XCTAssertTrue(try terminal(peers.requestRecommendedChannels(peerId: target)))
            XCTAssertEqual(try first(peers.recommendedChannelPeerIds(peerId: target)), [channelId(311), channelId(312), channelId(313)])
            let recommended = try XCTUnwrap(first(peers.recommendedChannels(peerId: target)))
            XCTAssertEqual(recommended.channels.map { $0.peer.id }, [channelId(311), channelId(313)])
            XCTAssertEqual(recommended.channels.map(\.subscribers), [415, 20])
            XCTAssertEqual(recommended.count, 31)
            XCTAssertFalse(recommended.isHidden)

            XCTAssertTrue(try terminal(peers.toggleRecommendedChannelsHidden(peerId: target, hidden: true)))
            XCTAssertEqual(try first(peers.recommendedChannels(peerId: target))?.isHidden, true)
            XCTAssertTrue(try terminal(peers.requestRecommendedChannels(peerId: target)))
            XCTAssertEqual(rpc.payloads(recommendationsMethod).count, 2)
            rpc.enqueue(recommendationsMethod, [.value(wireWords(0x64ff9fd5) + wireVector([channel(314, left: true, subscribers: 60)]))])
            XCTAssertTrue(try terminal(peers.requestRecommendedChannels(peerId: target, forceUpdate: true)))
            let refreshed = try XCTUnwrap(first(peers.recommendedChannels(peerId: target)))
            XCTAssertEqual(refreshed.channels.map { $0.peer.id }, [channelId(314)])
            XCTAssertEqual(refreshed.channels.map(\.subscribers), [60])
            XCTAssertEqual(refreshed.count, 1)
            XCTAssertFalse(refreshed.isHidden)

            let request = wireWords(0x25a71742, 1, 0xf35aec28) + wireLong(301) + wireLong(2301)
            XCTAssertEqual(rpc.payloads(recommendationsMethod), [request, request, request])
        }
    }

    func testGlobalRecommendationCacheRefreshesStaleAndLegacyEntriesAndNormalizesEmpty() throws {
        try withAccount { account, rpc in
            let peers = TelegramEngine(account: account).peers
            let cache = cacheKey(collection: Namespaces.CachedItemCollection.recommendedChannels)
            XCTAssertNil(try first(peers.recommendedChannels(peerId: nil)))
            let now = Int32(Date().timeIntervalSince1970)
            try putCache(cache, ids: [channelId(311)], timestamp: now, account: account)
            XCTAssertTrue(try terminal(peers.requestGlobalRecommendedChannelsIfNeeded()))
            XCTAssertTrue(rpc.payloads(recommendationsMethod).isEmpty)

            let noResults = wireWords(0x9cd81144, 50) + wireVector([])
            let refreshed = wireWords(0x64ff9fd5) + wireVector([channel(315, left: true, subscribers: 10)])
            rpc.enqueue(recommendationsMethod, [.value(refreshed), .value(noResults)])
            try putCache(cache, ids: [channelId(311)], timestamp: now - 3700, account: account)
            XCTAssertTrue(try terminal(peers.requestGlobalRecommendedChannelsIfNeeded()))
            XCTAssertEqual(try first(peers.recommendedChannelPeerIds(peerId: nil)), [channelId(315)])

            try putCache(cache, ids: [channelId(315)], timestamp: nil, account: account)
            XCTAssertTrue(try terminal(peers.requestGlobalRecommendedChannelsIfNeeded()))
            XCTAssertEqual(try first(peers.recommendedChannels(peerId: nil)), RecommendedChannels(channels: [], count: 0, isHidden: false))
            XCTAssertNil(try first(peers.recommendedChannelPeerIds(peerId: nil)))
            XCTAssertEqual(rpc.payloads(recommendationsMethod), [wireWords(0x25a71742, 0), wireWords(0x25a71742, 0)])
        }
    }

    func testRecommendedAppsUseSeparateCacheAndRefreshWhenStale() throws {
        try withAccount { account, rpc in
            let peers = TelegramEngine(account: account).peers
            let cache = cacheKey(collection: Namespaces.CachedItemCollection.recommendedApps)
            XCTAssertNil(try first(peers.recommendedAppPeerIds()))
            let response = wireWords(0x1991b13b, 1) + tlString("next") + wireVector([user(1401, name: "First"), user(1402, name: "Second")])
            rpc.enqueue(appsMethod, [.value(response), .value(wireWords(0x1991b13b, 0) + wireVector([]))])
            XCTAssertTrue(try terminal(peers.requestRecommendedAppsIfNeeded()))
            XCTAssertEqual(try first(peers.recommendedAppPeerIds()), [PeerId(1401), PeerId(1402)])
            XCTAssertNil(try first(peers.recommendedChannelPeerIds(peerId: nil)))
            XCTAssertTrue(try terminal(peers.requestRecommendedAppsIfNeeded()))
            XCTAssertEqual(rpc.payloads(appsMethod).count, 1)
            let cacheEntry = try XCTUnwrap(first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: cache)?.get(CachedRecommendedChannels.self) }))
            XCTAssertEqual(cacheEntry.count, 2)
            XCTAssertFalse(cacheEntry.isHidden)
            XCTAssertNotNil(cacheEntry.timestamp)

            try putCache(cache, ids: [PeerId(1402)], timestamp: 1, account: account)
            XCTAssertTrue(try terminal(peers.requestRecommendedAppsIfNeeded()))
            XCTAssertNil(try first(peers.recommendedAppPeerIds()))
            XCTAssertEqual(rpc.payloads(appsMethod), [wireWords(0xc2510192, 0, 100), wireWords(0xc2510192, 0, 100)])
        }
    }

    func testLegacyRecommendationCacheDefaultsAndGoldenEncoding() throws {
        let raw = Data("{\"l\":[1301,1302],\"h\":true}".utf8)
        let decoded = try JSONDecoder().decode(CachedRecommendedChannels.self, from: raw)
        XCTAssertEqual(decoded.peerIds, [PeerId(1301), PeerId(1302)])
        XCTAssertEqual(decoded.count, 0)
        XCTAssertTrue(decoded.isHidden)
        XCTAssertNil(decoded.timestamp)
        let encoded = try JSONEncoder().encode(CachedRecommendedChannels(peerIds: [PeerId(1302)], count: 21, isHidden: false, timestamp: 7200))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(fields.keys.sorted(), ["c", "h", "l", "ts"])
        XCTAssertEqual(fields["l"] as? [Int64], [1302])
        XCTAssertEqual(fields["c"] as? Int32, 21)
        XCTAssertEqual(fields["h"] as? Bool, false)
        XCTAssertEqual(fields["ts"] as? Int32, 7200)
    }

    private func mediaId(_ id: Int64) -> MediaId {
        MediaId(namespace: Namespaces.Media.CloudWebpage, id: id)
    }

    private func webpage(_ id: Int64, url: String = "https://site.test/page", instantViews: Int32? = nil) -> TelegramMediaWebpage {
        let instantPage = instantViews.map {
            InstantPage(blocks: [.paragraph(.plain("Text"))], media: [:], isComplete: true, rtl: false, url: url, views: $0)
        }
        let content = TelegramMediaWebpageLoadedContent(url: url, displayUrl: "site.test", hash: 19, type: nil, websiteName: nil, title: "Local", text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: false, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: instantPage)
        return TelegramMediaWebpage(webpageId: mediaId(id), content: .Loaded(content))
    }

    private func store(_ webpages: [TelegramMediaWebpage], in account: Account) throws {
        _ = try first(account.postbox.transaction { transaction in
            for webpage in webpages {
                transaction.storeMediaIfNotPresent(media: webpage)
            }
        })
    }

    private func preview(_ value: WebpagePreviewResult) throws -> WebpagePreviewResult.Result {
        if case let .result(result) = value { return try XCTUnwrap(result) }
        throw CocoaError(.coderValueNotFound)
    }

    private func loaded(_ page: TelegramMediaWebpage) throws -> TelegramMediaWebpageLoadedContent {
        if case let .Loaded(content) = page.content { return content }
        throw CocoaError(.coderValueNotFound)
    }

    private func remote(_ reference: WebpageReference, account: Account) throws -> TelegramMediaWebpage? {
        try first(updatedRemoteWebpage(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, webPage: reference))
    }

    private func wireWebpage(_ id: Int64, url: String, title: String) -> Data {
        var result = wireWords(0xe89c45b2, 0x2004) + wireLong(id)
        result += tlString(url) + tlString("site.test") + wireWords(29) + tlString(title)
        return result
    }

    private func previewReply(_ media: Data, users: [Data] = []) -> Data {
        wireWords(0x8c9a88ac) + media + wireVector([]) + wireVector(users)
    }

    private func webpageReply(_ page: Data, users: [Data] = []) -> Data {
        wireWords(0xfd5e12bd) + page + wireVector([]) + wireVector(users)
    }

    private func user(_ id: Int64, name: String) -> Data {
        wireWords(0xb1b8cc83, 3, 0) + wireLong(id) + wireLong(id + 1000) + tlString(name)
    }

    private func channel(_ id: Int64, left: Bool, subscribers: UInt32) -> Data {
        var result = wireWords(0x7ad15240, left ? 0x22024 : 0x22020, 0) + wireLong(id) + wireLong(id + 2000)
        result += tlString("Channel \(id)") + wireWords(0x37c1011c, 7000, subscribers)
        return result
    }

    private func channelId(_ id: Int64) -> PeerId {
        PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id))
    }

    private func storedChannel(_ id: Int64, accessHash: TelegramPeerAccessHash?, broadcast: Bool = true) -> TelegramChannel {
        TelegramChannel(id: channelId(id), accessHash: accessHash, title: "Seed", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func seedChannels(_ channels: [TelegramChannel], in account: Account) throws {
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: channels, update: { _, updated in updated })
        })
    }

    private func cacheKey(collection: Int8) -> ItemCacheEntryId {
        let key = ValueBoxKey(length: 8)
        key.setInt64(0, value: 0)
        return ItemCacheEntryId(collectionId: collection, key: key)
    }

    private func putCache(_ key: ItemCacheEntryId, ids: [PeerId], timestamp: Int32?, account: Account) throws {
        let entry = try XCTUnwrap(CodableEntry(CachedRecommendedChannels(peerIds: ids, count: 1, isHidden: true, timestamp: timestamp)))
        _ = try first(account.postbox.transaction { $0.putItemCacheEntry(id: key, entry: entry) })
    }

    private func tlString(_ value: String) -> Data {
        let bytes = Data(value.utf8)
        let count = bytes.count + 1
        return Data([UInt8(bytes.count)]) + bytes + Data(count: (4 - count % 4) % 4)
    }
}
