#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias PreviewFields = [String: Any]

private func previewPage(_ fields: PreviewFields) -> TelegramMediaWebpage {
    let id = MediaId(namespace: fields["namespace"] as! Int32, id: fields["id"] as! Int64)
    if let date = fields["pending"] as? Int32 {
        return TelegramMediaWebpage(webpageId: id, content: .Pending(date, fields["url"] as? String))
    }
    let url = fields["url"] as! String
    let instant = (fields["instant"] as? PreviewFields).map { row in
        InstantPage(blocks: (row["paragraphs"] as! [String]).map { .paragraph(.plain($0)) }, media: [:],
            isComplete: row["complete"] as! Bool, rtl: row["rtl"] as! Bool, url: url, views: row["views"] as? Int32)
    }
    let content = TelegramMediaWebpageLoadedContent(url: url, displayUrl: fields["display"] as! String,
        hash: fields["hash"] as! Int32, type: nil, websiteName: nil, title: fields["title"] as? String,
        text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil,
        isMediaLargeByDefault: fields["large"] as! Bool, imageIsVideoCover: false, image: nil, file: nil,
        story: nil, attributes: [], instantPage: instant)
    return TelegramMediaWebpage(webpageId: id, content: .Loaded(content))
}

private func previewRow(_ page: TelegramMediaWebpage) -> [Any] {
    let id = page.webpageId
    switch page.content {
    case let .Pending(date, url): return [id.namespace, id.id, "pending", date, url as Any]
    case let .Loaded(content):
        let instant = content.instantPage?._parse()
        let blocks = instant?.blocks.map { block -> Any in
            if case let .paragraph(.plain(text)) = block { return text }
            return String(describing: block)
        }
        return [id.namespace, id.id, "loaded", content.url, content.displayUrl, content.hash,
            content.title as Any, content.isMediaLargeByDefault as Any, instant?.views as Any, blocks as Any]
    }
}

private func previewResult(_ value: WebpagePreviewResult.Result?) -> Any {
    guard let value else { return NSNull() }
    return [value.sourceUrl, previewRow(value.webpage)] as [Any]
}

private func previewChannel(_ fields: PreviewFields) -> TelegramChannel {
    TelegramChannel(id: PeerId(fields["id"] as! Int64), accessHash: (fields["hash"] as? Int64).map { .personal($0) },
        title: fields["title"] as! String, username: nil, photo: [], creationDate: fields["date"] as! Int32,
        version: fields["version"] as! Int32, participationStatus: .member,
        info: fields["broadcast"] as! Bool ? .broadcast(.init(flags: [])) : .group(.init(flags: [])),
        flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil,
        usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
        profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
        subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
}

private func previewCacheKey(_ fields: PreviewFields) -> ItemCacheEntryId {
    let key = ValueBoxKey(length: 8)
    key.setInt64(0, value: fields["key"] as! Int64)
    return ItemCacheEntryId(collectionId: fields["collection"] as! Int8, key: key)
}

func observeLinkedWebPreviews(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: PreviewFields = [:]
    try host.withAccount { account, engine in
        let scripts = input["replies"] as! [String: [Any]]
        for (method, replies) in scripts {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String {
                    if let code = (input["codes"] as? [String: Int32])?[error] { return .rpcError(code, error) }
                    return .error(error)
                }
                return .value(Data(value as! [UInt8]))
            })
        }
        let peers = TelegramEngine(account: account).peers
        var trace: [Any] = []
        for action in input["actions"] as! [PreviewFields] {
            let peer = (action["peer"] as? Int64).map { PeerId($0) }
            let mediaId = (action["id"] as? Int64).flatMap { id in
                (action["namespace"] as? Int32).map { MediaId(namespace: $0, id: id) }
            }
            switch action["op"] as! String {
            case "store":
                let pages = (action["pages"] as! [PreviewFields]).map(previewPage)
                _ = try host.first(account.postbox.transaction { tx in
                    for page in pages { tx.storeMediaIfNotPresent(media: page) }
                })
            case "media":
                let page = try host.first(account.postbox.transaction { $0.getMedia(mediaId!) as? TelegramMediaWebpage })
                trace.append(page.map(previewRow) as Any)
            case "user":
                let user = try host.first(account.postbox.transaction { $0.getPeer(peer!) as? TelegramUser })
                trace.append(user?.firstName as Any)
            case "preview":
                switch try host.first(webpagePreview(account: account, urls: action["urls"] as! [String], webpageId: mediaId, forPeerId: peer)) {
                case let .result(value): trace.append(previewResult(value))
                case .progress: trace.append("progress")
                }
            case "progress":
                switch try host.first(webpagePreviewWithProgress(account: account, urls: action["urls"] as! [String], webpageId: mediaId, forPeerId: peer)) {
                case let .result(value): trace.append(previewResult(value))
                case let .progress(value): trace.append(value)
                }
            case "actualize":
                let pages = Atomic<[TelegramMediaWebpage]>(value: [])
                let signal = actualizedWebpage(account: account, webpage: previewPage(action["page"] as! PreviewFields))
                let completed = try host.terminal(signal |> beforeNext { page in _ = pages.modify { $0 + [page] } })
                trace.append([completed, pages.with { $0 }.map(previewRow)] as [Any])
            case "remote":
                let reference: WebpageReference
                if let page = action["page"] as? PreviewFields {
                    reference = WebpageReference(previewPage(page))
                } else if let id = action["id"] as? Int64 {
                    reference = WebpageReference(content: .webPage(id: id, url: action["url"] as! String))
                } else {
                    reference = WebpageReference(content: .none)
                }
                let page = try host.first(updatedRemoteWebpage(postbox: account.postbox, network: account.network,
                    accountPeerId: account.peerId, webPage: reference))
                trace.append(page.map(previewRow) as Any)
            case "seed":
                let channels = (action["channels"] as! [PreviewFields]).map(previewChannel)
                _ = try host.first(account.postbox.transaction { tx in
                    updatePeersCustom(transaction: tx, peers: channels, update: { _, updated in updated })
                })
            case "codec":
                let data = try JSONSerialization.data(withJSONObject: action["entry"]!)
                let cache = try JSONDecoder().decode(CachedRecommendedChannels.self, from: data)
                trace.append(try JSONSerialization.jsonObject(with: JSONEncoder().encode(cache)))
            case "put":
                let key = previewCacheKey(action)
                let data = try JSONSerialization.data(withJSONObject: action["entry"]!)
                let cache = try JSONDecoder().decode(CachedRecommendedChannels.self, from: data)
                let entry = CodableEntry(cache)!
                _ = try host.first(account.postbox.transaction { $0.putItemCacheEntry(id: key, entry: entry) })
            case "cache":
                let key = previewCacheKey(action)
                let cache = try host.first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: key)?.get(CachedRecommendedChannels.self) })
                trace.append(cache.map { [$0.peerIds.map { $0.toInt64() }, $0.count, $0.isHidden, $0.timestamp != nil] as [Any] } as Any)
            case "channels":
                let list = try host.first(peers.recommendedChannels(peerId: peer))
                trace.append(list.map { value in
                    [value.channels.map { [$0.peer.id.toInt64(), Int64($0.subscribers)] }, value.count, value.isHidden] as [Any]
                } as Any)
            case "channelIds":
                trace.append(try host.first(peers.recommendedChannelPeerIds(peerId: peer))?.map { $0.toInt64() } as Any)
            case "appIds":
                trace.append(try host.first(peers.recommendedAppPeerIds())?.map { $0.toInt64() } as Any)
            case "request":
                trace.append(try host.terminal(peers.requestRecommendedChannels(peerId: peer!, forceUpdate: action["force"] as! Bool)))
            case "hide":
                trace.append(try host.terminal(peers.toggleRecommendedChannelsHidden(peerId: peer!, hidden: action["hidden"] as! Bool)))
            case "global":
                trace.append(try host.terminal(peers.requestGlobalRecommendedChannelsIfNeeded()))
            case "apps":
                trace.append(try host.terminal(peers.requestRecommendedAppsIfNeeded()))
            case "payloads":
                trace.append(engine.payloads(action["method"] as! String).map { Array($0) })
            default: throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["rpc"] = Dictionary(uniqueKeysWithValues: scripts.keys.map { ($0, engine.payloads($0).map { Array($0) }) })
    }
    return result
}
#endif
