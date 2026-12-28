#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias LinkedStoryPreviewsFields = [String: Any]

private func linkedStoryPreviewsRequired<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedStoryPreviewsOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedStoryPreviewsPeerId(_ id: Int64) -> PeerId {
    PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id))
}

private func linkedStoryPreviewsImage(_ id: Int64, representations: [TelegramMediaImageRepresentation] = []) -> TelegramMediaImage {
    TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: representations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
}

private func linkedStoryPreviewsMedia(_ row: LinkedStoryPreviewsFields) throws -> Media {
    let kind = try linkedStoryPreviewsRequired(row["kind"] as? String)
    if kind == "unsupported" {
        return TelegramMediaUnsupported()
    }
    let id = try linkedStoryPreviewsRequired(row["id"] as? Int64)
    switch kind {
    case "photo":
        let resource = CloudPhotoSizeMediaResource(datacenterId: 2, photoId: id, accessHash: id + 1, sizeSpec: "x", size: nil, fileReference: Data([1]))
        return linkedStoryPreviewsImage(id, representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 1, height: 1), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)])
    case "document":
        let resource = CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id + 1, size: 10, fileReference: (row["reference"] as? [UInt8]).map { Data($0) }, fileName: nil)
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 10, attributes: [], alternativeRepresentations: [])
    case "plain":
        return linkedStoryPreviewsImage(id)
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func linkedStoryPreviewsPendingItem(_ row: LinkedStoryPreviewsFields) throws -> Stories.PendingItem {
    let target: Stories.PendingTarget
    if let bot = row["bot"] as? Int64 {
        target = .botPreview(id: linkedStoryPreviewsPeerId(bot), language: row["language"] as? String)
    } else {
        target = .myStories
    }
    let stableId = try linkedStoryPreviewsRequired(row["stableId"] as? Int32)
    return Stories.PendingItem(target: target, stableId: stableId, timestamp: 200, media: linkedStoryPreviewsImage(try linkedStoryPreviewsRequired(row["media"] as? Int64)), mediaAreas: [], text: "", entities: [], embeddedStickers: [], pin: false, privacy: EngineStoryPrivacy(base: .everyone, additionallyIncludePeers: []), isForwardingDisabled: false, period: 86400, randomId: Int64(stableId), forwardInfo: nil, folders: [], music: nil, uploadInfo: nil)
}

private func linkedStoryPreviewsState(_ state: StoryListContextState) -> LinkedStoryPreviewsFields {
    let reference: Any
    switch state.peerReference {
    case let .user(id, accessHash): reference = [id, accessHash] as [Any]
    case nil: reference = NSNull()
    default: reference = "other"
    }
    return [
        "items": state.items.map { item -> [Any] in
            [item.id.id, linkedStoryPreviewsOptional(item.storyItem.media.id?.id), item.storyItem.timestamp, item.storyItem.isPending, item.storyItem.expirationTimestamp == Int32.max]
        },
        "total": state.totalCount,
        "more": state.loadMoreToken != nil,
        "cached": state.isCached,
        "hasCache": state.hasCache,
        "loading": state.isLoading,
        "languages": state.availableLanguages.map { [$0.id, $0.name] },
        "peer": reference
    ]
}

private func linkedStoryPreviewsPause(_ seconds: Double) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
}

func observeLinkedStoryPreviews(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let actions = try linkedStoryPreviewsRequired(input["actions"] as? [[Any]])
    var trace: [Any] = []
    try host.withAccount { account, network in
        let engine = TelegramEngine(account: account)
        var contexts: [String: BotPreviewStoryListContext] = [:]
        var groups: [String: DispatchGroup] = [:]
        for action in actions {
            let operation = try linkedStoryPreviewsRequired(action[0] as? String)
            switch operation {
            case "users":
                try host.seedUsers(try linkedStoryPreviewsRequired(action[1] as? [Int64]), in: account)
            case "locales":
                let locales = try linkedStoryPreviewsRequired(action[1] as? [[String]]).map { pair in
                    LocalizationInfo(languageCode: pair[0], baseLanguageCode: nil, customPluralizationCode: nil, title: pair[1], localizedTitle: pair[1], isOfficial: true, totalStringCount: 10, translatedStringCount: 10, platformUrl: "")
                }
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.setPreferencesEntry(key: PreferencesKeys.localizationListState, value: PreferencesEntry(LocalizationListState(availableOfficialLocalizations: locales, availableSavedLocalizations: [])))
                })
            case "cache":
                let peerId = linkedStoryPreviewsPeerId(try linkedStoryPreviewsRequired(action[1] as? Int64))
                let items = try linkedStoryPreviewsRequired(action[2] as? [LinkedStoryPreviewsFields]).map { row in
                    CachedUserData.BotPreview.Item(media: try linkedStoryPreviewsMedia(row), timestamp: try linkedStoryPreviewsRequired(row["date"] as? Int32))
                }
                let languages = try linkedStoryPreviewsRequired(action[3] as? [String])
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.updatePeerCachedData(peerIds: [peerId]) { _, data in
                        (data as? CachedUserData ?? CachedUserData()).withUpdatedBotPreview(CachedUserData.BotPreview(items: items, alternativeLanguageCodes: languages))
                    }
                })
            case "cached":
                let peerId = linkedStoryPreviewsPeerId(try linkedStoryPreviewsRequired(action[1] as? Int64))
                trace.append(linkedStoryPreviewsOptional(try host.first(account.postbox.transaction { transaction in
                    (transaction.getPeerCachedData(peerId: peerId) as? CachedUserData)?.botPreview.map { preview in
                        ["items": preview.items.map { [linkedStoryPreviewsOptional($0.media.id?.id), $0.timestamp] as [Any] }, "languages": preview.alternativeLanguageCodes] as LinkedStoryPreviewsFields
                    }
                })))
            case "pending":
                let items = try linkedStoryPreviewsRequired(action[1] as? [LinkedStoryPreviewsFields]).map(linkedStoryPreviewsPendingItem)
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.setLocalStoryState(state: CodableEntry(Stories.LocalState(items: items)))
                })
            case "context":
                let name = try linkedStoryPreviewsRequired(action[1] as? String)
                let peerId = linkedStoryPreviewsPeerId(try linkedStoryPreviewsRequired(action[2] as? Int64))
                let context = BotPreviewStoryListContext(account: account, engine: engine, peerId: peerId, language: action[3] as? String, assumeEmpty: try linkedStoryPreviewsRequired(action[4] as? Bool))
                contexts[name] = context
                trace.append(linkedStoryPreviewsOptional(context.language))
            case "state":
                let context = try linkedStoryPreviewsRequired(contexts[try linkedStoryPreviewsRequired(action[1] as? String)])
                let wanted = try linkedStoryPreviewsRequired(action[2] as? LinkedStoryPreviewsFields)
                let state = try host.first(context.state |> filter { state in
                    if let media = wanted["media"] as? [Int64], media != state.items.map({ $0.storyItem.media.id?.id ?? 0 }) { return false }
                    if let loading = wanted["loading"] as? Bool, loading != state.isLoading { return false }
                    if let more = wanted["more"] as? Bool, more != (state.loadMoreToken != nil) { return false }
                    if let peer = wanted["peer"] as? Bool, peer != (state.peerReference != nil) { return false }
                    return true
                })
                trace.append(linkedStoryPreviewsState(state))
            case "loadMore":
                let context = try linkedStoryPreviewsRequired(contexts[try linkedStoryPreviewsRequired(action[1] as? String)])
                let called = Atomic<Bool>(value: false)
                context.loadMore(completion: { _ = called.swap(true) })
                linkedStoryPreviewsPause(0.1)
                trace.append(called.with { $0 })
            case "reorder":
                let context = try linkedStoryPreviewsRequired(contexts[try linkedStoryPreviewsRequired(action[1] as? String)])
                context.reorderItems(media: try linkedStoryPreviewsRequired(action[2] as? [LinkedStoryPreviewsFields]).map(linkedStoryPreviewsMedia))
            case "events":
                let updates = try linkedStoryPreviewsRequired(action[1] as? [[Any]]).map { row -> InternalBotPreviewUpdate in
                    let peerId = linkedStoryPreviewsPeerId(try linkedStoryPreviewsRequired(row[1] as? Int64))
                    let language = row[2] as? String
                    if try linkedStoryPreviewsRequired(row[0] as? String) == "added" {
                        return .added(peerId: peerId, language: language, item: CachedUserData.BotPreview.Item(media: linkedStoryPreviewsImage(try linkedStoryPreviewsRequired(row[3] as? Int64)), timestamp: try linkedStoryPreviewsRequired(row[4] as? Int32)))
                    }
                    let ids = try linkedStoryPreviewsRequired(row[3] as? [Int64]).map { MediaId(namespace: Namespaces.Media.CloudImage, id: $0) }
                    return .deleted(peerId: peerId, language: language, ids: ids)
                }
                account.stateManager.injectBotPreviewUpdates(updates: updates)
            case "upload":
                let peerId = linkedStoryPreviewsPeerId(try linkedStoryPreviewsRequired(action[1] as? Int64))
                let language = action[2] as? String
                let stableId = try linkedStoryPreviewsRequired(action[3] as? Int32)
                let signal = _internal_uploadBotPreviewImpl(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, stateManager: account.stateManager, messageMediaPreuploadManager: account.messageMediaPreuploadManager, revalidationContext: account.mediaReferenceRevalidationContext, auxiliaryMethods: account.auxiliaryMethods, toPeerId: peerId, language: language, stableId: stableId, media: TelegramMediaMap(latitude: 1.0, longitude: 2.0, heading: nil, accuracyRadius: nil, venue: nil), mediaAreas: [], text: "", entities: [], embeddedStickers: [], randomId: 1)
                trace.append(try host.terminal(signal))
            case "delete":
                let peerId = linkedStoryPreviewsPeerId(try linkedStoryPreviewsRequired(action[1] as? Int64))
                let media = try linkedStoryPreviewsRequired(action[3] as? [LinkedStoryPreviewsFields]).map(linkedStoryPreviewsMedia)
                trace.append(try host.terminal(_internal_deleteBotPreviews(account: account, peerId: peerId, language: action[2] as? String, media: media)))
            case "deleteLanguage":
                let peerId = linkedStoryPreviewsPeerId(try linkedStoryPreviewsRequired(action[1] as? Int64))
                let media = try linkedStoryPreviewsRequired(action[3] as? [LinkedStoryPreviewsFields]).map(linkedStoryPreviewsMedia)
                trace.append(try host.terminal(_internal_deleteBotPreviewsLanguage(account: account, peerId: peerId, language: try linkedStoryPreviewsRequired(action[2] as? String), media: media)))
            case "enqueue":
                let method = try linkedStoryPreviewsRequired(action[1] as? String)
                let replies = try linkedStoryPreviewsRequired(action[2] as? [Any])
                network.enqueue(method, try replies.map { reply in
                    if let error = reply as? String { return .error(error) }
                    return .value(Data(try linkedStoryPreviewsRequired(reply as? [UInt8])))
                })
            case "hold":
                let method = try linkedStoryPreviewsRequired(action[1] as? String)
                let name = try linkedStoryPreviewsRequired(action[2] as? String)
                let group = DispatchGroup()
                group.enter()
                groups[name] = group
                network.enqueue(method, [.after(group, delay: .milliseconds(0), Data(try linkedStoryPreviewsRequired(action[3] as? [UInt8])))])
            case "release":
                try linkedStoryPreviewsRequired(groups.removeValue(forKey: try linkedStoryPreviewsRequired(action[1] as? String))).leave()
            case "sent":
                let method = try linkedStoryPreviewsRequired(action[1] as? String)
                let count = try linkedStoryPreviewsRequired(action[2] as? Int)
                let deadline = Date().addingTimeInterval(20.0)
                while network.payloads(method).count < count && Date() < deadline {
                    linkedStoryPreviewsPause(0.01)
                }
                linkedStoryPreviewsPause(0.1)
                trace.append(["sent", network.payloads(method).count] as [Any])
            case "payloads":
                let method = try linkedStoryPreviewsRequired(action[1] as? String)
                trace.append(network.payloads(method).map { Array($0) })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif
