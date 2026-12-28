#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private func peersmoreShareParse<T>(_ bytes: Any) throws -> T {
    guard let value = Api.parse(Buffer(data: Data(bytes as! [UInt8]))) as? T else { throw CocoaError(.coderReadCorrupt) }
    return value
}

private func peersmoreShareDescribe(_ theme: TelegramShareTheme?) -> Any {
    guard let theme else { return NSNull() }
    switch theme {
    case .default:
        return "default"
    case .emojiBackdrop:
        return "emoji"
    case let .gift(gift):
        switch gift {
        case let .generic(value): return ["generic", value.id, value.price] as [Any]
        case let .unique(value): return ["unique", value.slug] as [Any]
        }
    }
}

private func peersmoreShareFile(_ id: Int64) -> TelegramMediaFile {
    let resource = CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id + 2000, size: 4, fileReference: Data([1]), fileName: nil)
    return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource,
        previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: 4,
        attributes: [], alternativeRepresentations: [])
}

private func peersmoreShareUnique(_ file: Int64) -> TelegramShareTheme {
    .gift(.unique(StarGift.UniqueGift(id: 1, giftId: 2, title: "Gift", number: 3, slug: "slug-\(file)", owner: nil,
        attributes: [.model(name: "Model", file: peersmoreShareFile(file), rarity: .rare, crafted: false)],
        availability: .init(issued: 1, total: 2), giftAddress: nil, resellAmounts: nil, resellForTonOnly: false, releasedBy: nil,
        valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil, hostPeerId: nil,
        minOfferStars: nil, craftChancePermille: nil)))
}

func observeLinkedPeersmoreShare(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var results: [Any] = []
    var requests: [String: Int] = [:]
    try host.withAccount { account, engine in
        let replies = input["replies"] as! [String: [Any]]
        for (method, list) in replies {
            engine.enqueue(method, list.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        setupAccount(account)
        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(body))
        }
        func waitFor(_ condition: @escaping () -> Bool) -> Bool {
            let met = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
            return XCTWaiter.wait(for: [met], timeout: 20) == .completed
        }
        let running = DisposableSet()
        defer { running.dispose() }
        for step in input["actions"] as! [[Any]] {
            switch step[0] as! String {
            case "theme":
                let theme: Api.ShareTheme = try peersmoreShareParse(step[1])
                results.append(peersmoreShareDescribe(TelegramShareTheme(apiShareTheme: theme)))
            case "html":
                let widget = BotProfileWidget(canQuery: false, backgroundQuery: false, payload: Data(step[1] as! [UInt8]), publicData: nil,
                    publicDataHash: nil, chatData: nil)
                results.append(widget.html() as Any? ?? NSNull())
            case "store":
                let id = PeerId(step[1] as! Int64)
                let theme: TelegramShareTheme?
                if let file = step[2] as? NSNumber {
                    theme = peersmoreShareUnique(file.int64Value)
                } else {
                    let apiTheme: Api.ShareTheme = try peersmoreShareParse(step[2])
                    theme = TelegramShareTheme(apiShareTheme: apiTheme)
                }
                try transaction { transaction in
                    transaction.updatePeerCachedData(peerIds: [id]) { _, _ in CachedUserData().withUpdatedShareTheme(theme) }
                }
            case "preload":
                running.add(_internal_preloadShareTheme(account: account, peerId: PeerId(step[1] as! Int64)).start())
            case "waitRequests":
                let method = step[1] as! String
                let count = (step[2] as! NSNumber).intValue
                results.append(waitFor { engine.payloads(method).count >= count })
            case "seedWidgets":
                let plain = PeerId(step[1] as! Int64)
                let stored = PeerId(step[2] as! Int64)
                try transaction { transaction in
                    transaction.updatePeerCachedData(peerIds: [plain]) { _, _ in CachedUserData() }
                    transaction.updatePeerCachedData(peerIds: [stored]) { _, _ in
                        CachedUserData().withUpdatedBotProfileWidget(BotProfileWidget(canQuery: true, backgroundQuery: false,
                            payload: Data([1]), publicData: nil, publicDataHash: nil, chatData: nil))
                    }
                }
            case "updates":
                let updates: [Api.Update] = try (step[1] as! [Any]).map(peersmoreShareParse)
                try transaction { transaction in
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId,
                        state: AuthorizedAccountState.State(pts: 1, qts: 0, date: 1, seq: 0), invalidatedChannels: []))
                }
                account.stateManager.addUpdateGroups([.withDate(updates: updates, date: 2, users: [], chats: [])])
            case "widgets":
                let ids = (step[1] as! [NSNumber]).map { PeerId($0.int64Value) }
                let awaited = ids[ids.count - 1]
                _ = waitFor {
                    let data = (try? transaction { $0.getPeerCachedData(peerId: awaited) }) as? CachedUserData
                    return data?.botProfileWidget?.chatData != nil
                }
                results.append(try transaction { transaction in
                    ids.map { id -> Any in
                        guard let data = transaction.getPeerCachedData(peerId: id) as? CachedUserData else { return NSNull() }
                        guard let widget = data.botProfileWidget else { return "none" }
                        return widget.chatData.map { String(decoding: $0, as: UTF8.self) } ?? ""
                    }
                })
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in replies.keys {
            requests[method] = engine.payloads(method).count
        }
    }
    return ["results": results, "requests": requests]
}
#endif
