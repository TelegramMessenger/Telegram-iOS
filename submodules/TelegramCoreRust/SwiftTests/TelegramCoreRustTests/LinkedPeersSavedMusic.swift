#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private struct LinkedMusicCache: Codable {
    let files: [TelegramMediaFile]
    let count: Int32
}

private func linkedMusicNull(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func linkedMusicFile(_ value: Any?) -> TelegramMediaFile {
    let fields = value as! [String: Any]
    let id = fields["id"] as! Int64
    let marker = UInt8(fields["marker"] as! Int)
    let resource: TelegramMediaResource
    if fields["cloud"] as! Bool {
        resource = CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id + 2000, size: 128,
            fileReference: Data([marker]), fileName: nil)
    } else {
        resource = EmptyMediaResource()
    }
    return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource,
        previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/ogg", size: 128,
        attributes: [.Audio(isVoice: false, duration: 11, title: fields["title"] as? String, performer: "Fixture", waveform: nil)], alternativeRepresentations: [])
}

private func linkedMusicReference(_ value: Any?, profile: Any?) -> FileMediaReference {
    let media = linkedMusicFile(value)
    if let id = profile as? Int64 {
        return .savedMusic(peer: .user(id: id, accessHash: id + 1000), media: media)
    }
    return .standalone(media: media)
}

private func linkedMusicTitle(_ file: TelegramMediaFile) -> Any {
    for attribute in file.attributes {
        if case let .Audio(_, _, title, _, _) = attribute { return linkedMusicNull(title) }
    }
    return NSNull()
}

private func linkedMusicFileValue(_ file: TelegramMediaFile) -> Any {
    let resource = file.resource as? CloudDocumentMediaResource
    return [file.fileId.id, linkedMusicTitle(file), linkedMusicNull(resource?.fileReference?.first.map { Int($0) }),
        linkedMusicNull(resource?.accessHash)] as [Any]
}

private func linkedMusicCacheId(_ id: PeerId) -> ItemCacheEntryId {
    let key = ValueBoxKey(length: 8)
    key.setInt64(0, value: id.toInt64())
    return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedProfileSavedMusic, key: key)
}

private func linkedMusicState(_ state: ProfileSavedMusicContext.State) -> Any {
    let data: String
    switch state.dataState {
    case .loading: data = "loading"
    case let .ready(canLoadMore): data = canLoadMore ? "more" : "end"
    }
    return [state.files.map { [$0.fileId.id, linkedMusicTitle($0)] as [Any] }, linkedMusicNull(state.count), data] as [Any]
}

func observeLinkedPeersSavedMusic(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let peers = TelegramEngine(account: account).peers
        var contexts: [String: ProfileSavedMusicContext] = [:]
        var observations: [Disposable] = []
        let updates = Atomic<[Any]>(value: [])
        var held: [Signal<Never, AddSavedMusicError>] = []
        let mutations = DisposableSet()
        defer {
            mutations.dispose()
            observations.forEach { $0.dispose() }
            Queue.mainQueue().sync { contexts = [:] }
        }
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        func waitRequests(_ method: String, _ count: Int) throws {
            let issued = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in engine.payloads(method).count >= count }, object: nil)
            guard XCTWaiter.wait(for: [issued], timeout: 25) == .completed else { throw CocoaError(.fileReadUnknown) }
        }
        func matching(_ name: String, _ data: String, _ ids: [Int64]) throws -> ProfileSavedMusicContext.State {
            try host.first(contexts[name]!.state |> filter { state in
                guard state.files.map(\.fileId.id) == ids else { return false }
                switch state.dataState {
                case .loading: return data == "loading"
                case let .ready(canLoadMore): return data == (canLoadMore ? "more" : "end")
                }
            })
        }
        for step in input["actions"] as! [[Any]] {
            switch step[0] as! String {
            case "users":
                try host.seedUsers(step[1] as! [Int64], in: account)
            case "group":
                let id = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(step[1] as! Int64))
                let group = TelegramGroup(id: id, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member,
                    flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
                _ = try host.first(account.postbox.transaction { tx in
                    updatePeersCustom(transaction: tx, peers: [group], update: { _, updated in updated })
                })
            case "seed":
                let fields = step[1] as! [String: Any]
                let files = (fields["files"] as? [Any])?.map { linkedMusicFile($0) }
                let entry = files.map { CodableEntry(LinkedMusicCache(files: $0, count: Int32(fields["count"] as! Int)))! }
                let ids = fields["ids"] as? [Int64]
                let preview = (fields["preview"] as? [String: Any]).map { linkedMusicFile($0) }
                let cachedUser = fields["cachedUser"] as! Bool
                let key = linkedMusicCacheId(account.peerId)
                _ = try host.first(account.postbox.transaction { tx in
                    if let entry { tx.putItemCacheEntry(id: key, entry: entry) }
                    if let ids { tx.setPreferencesEntry(key: PreferencesKeys.savedMusicIds(), value: PreferencesEntry(SavedMusicIdsList(items: ids))) }
                    if cachedUser { tx.updatePeerCachedData(peerIds: [account.peerId]) { _, _ in CachedUserData().withUpdatedSavedMusic(preview) } }
                })
            case "snapshot":
                let key = linkedMusicCacheId(account.peerId)
                let value = try host.first(account.postbox.transaction { tx -> [Any] in
                    let cache = tx.retrieveItemCacheEntry(id: key)?.get(LinkedMusicCache.self)
                    let ids = tx.getPreferencesEntry(key: PreferencesKeys.savedMusicIds())?.get(SavedMusicIdsList.self)?.items
                    let cached = tx.getPeerCachedData(peerId: account.peerId)
                    return [linkedMusicNull(cache.map { [$0.files.map { [$0.fileId.id, linkedMusicTitle($0)] as [Any] }, $0.count] as [Any] }),
                        linkedMusicNull(ids?.sorted()), linkedMusicNull((cached as? CachedUserData)?.savedMusic?.fileId.id), cached != nil]
                })
                trace.append(value)
            case "ids":
                trace.append(linkedMusicNull(try host.first(peers.savedMusicIds())?.sorted()))
            case "storedIds":
                let stored = try host.first(account.postbox.transaction { $0.getPreferencesEntry(key: PreferencesKeys.savedMusicIds())?.get(SavedMusicIdsList.self) })
                let other = SavedMusicIdsList(items: step[1] as! [Int64])
                trace.append([linkedMusicNull(stored?.items), stored == stored, stored == other] as [Any])
            case "sync":
                switch try host.first(synchronizeSavedMusicIdsOnce(postbox: account.postbox, network: account.network)) {
                case let .answered(next): trace.append(["answered", linkedMusicNull(next)] as [Any])
                case .refused: trace.append("refused")
                case .failed: trace.append("failed")
                }
            case "keep":
                trace.append(try host.terminal(_internal_keepSavedMusicIdsUpdated(postbox: account.postbox, network: account.network, accountPeerId: account.peerId)))
            case "managed":
                let running = managedSavedMusicIdsUpdates(postbox: account.postbox, network: account.network, accountPeerId: account.peerId).start()
                observations.append(running)
                try waitRequests("account.getSavedMusicIds", step[1] as! Int)
                _ = try host.first(peers.savedMusicIds() |> filter { $0 != nil })
                running.dispose()
            case "byId":
                let fields = step[1] as! [Any]
                let id = fields[1] as! Int64
                let peer: PeerReference
                switch fields[0] as! String {
                case "user": peer = .user(id: id, accessHash: id + 1000)
                case "group": peer = .group(id: id)
                default: peer = .channel(id: id, accessHash: id + 1000)
                }
                let found = try host.first(_internal_getSavedMusicById(postbox: account.postbox, network: account.network, peer: peer, file: linkedMusicFile(step[2])))
                trace.append(linkedMusicNull(found.map { linkedMusicFileValue($0) }))
            case "add":
                trace.append(try host.terminal(peers.addSavedMusic(file: linkedMusicReference(step[1], profile: step[3]),
                    afterFile: (step[2] as? [String: Any]).map { linkedMusicReference($0, profile: nil) })))
            case "remove":
                trace.append(try host.terminal(peers.removeSavedMusic(file: linkedMusicReference(step[1], profile: step[2]))))
            case "context":
                let name = step[1] as! String
                let peerId = (step[2] as? Int64).map { PeerId($0) } ?? PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value((step[2] as! [Int64])[0]))
                Queue.mainQueue().sync { contexts[name] = ProfileSavedMusicContext(account: account, peerId: peerId) }
            case "release":
                Queue.mainQueue().sync { contexts[step[1] as! String] = nil }
            case "wait":
                trace.append(linkedMusicState(try matching(step[1] as! String, step[2] as! String, step[3] as! [Int64])))
            case "current":
                trace.append(linkedMusicState(try host.first(contexts[step[1] as! String]!.state)))
            case "observe":
                observations.append(contexts[step[1] as! String]!.state.start(next: { value in
                    _ = updates.modify { $0 + [linkedMusicState(value)] }
                }))
            case "updates":
                trace.append(updates.swap([]))
            case "waitRequests":
                try waitRequests(step[1] as! String, step[2] as! Int)
            case "loadMore":
                Queue.mainQueue().sync { contexts[step[1] as! String]!.loadMore() }
            case "reload":
                Queue.mainQueue().sync { contexts[step[1] as! String]!.reload() }
            case "reentrantReload":
                let context = contexts[step[1] as! String]!
                var reloaded = false
                Queue.mainQueue().sync {
                    observations.append(context.state.start(next: { value in
                        if case .loading = value.dataState, !reloaded {
                            reloaded = true
                            context.reload()
                        }
                    }))
                    context.loadMore()
                }
            case "contextAdd", "contextHold":
                let context = contexts[step[1] as! String]!
                var signal: Signal<Never, AddSavedMusicError>?
                Queue.mainQueue().sync {
                    signal = context.addMusic(file: linkedMusicReference(step[2], profile: nil),
                        afterFile: (step[3] as? [String: Any]).map { linkedMusicReference($0, profile: nil) }, apply: step[4] as! Bool)
                }
                if step[0] as! String == "contextHold" {
                    held.append(signal!)
                } else {
                    trace.append(try host.terminal(signal!))
                }
            case "held":
                trace.append(try host.terminal(held.removeFirst()))
            case "contextRemove":
                let context = contexts[step[1] as! String]!
                var signal: Signal<Never, NoError>?
                Queue.mainQueue().sync { signal = context.removeMusic(file: linkedMusicReference(step[2], profile: nil)) }
                trace.append(try host.terminal(signal!))
            case "concurrent":
                let context = contexts[step[1] as! String]!
                let results = Atomic<[Int: String]>(value: [:])
                let calls = step[2] as! [[Any]]
                let finished = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in results.with { $0.count } == calls.count }, object: nil)
                Queue.mainQueue().sync {
                    for (index, call) in calls.enumerated() {
                        if call[0] as! String == "add" {
                            mutations.add(context.addMusic(file: linkedMusicReference(call[1], profile: nil)).start(error: { _ in
                                _ = results.modify { var value = $0; value[index] = "error"; return value }
                            }, completed: {
                                _ = results.modify { var value = $0; value[index] = "done"; return value }
                            }))
                        } else {
                            mutations.add(context.removeMusic(file: linkedMusicReference(call[1], profile: nil)).start(completed: {
                                _ = results.modify { var value = $0; value[index] = "done"; return value }
                            }))
                        }
                    }
                }
                guard XCTWaiter.wait(for: [finished], timeout: 25) == .completed else { throw CocoaError(.fileReadUnknown) }
                trace.append(calls.indices.map { index in results.with { $0[index]! } })
            case "cancelled":
                let context = contexts[step[1] as! String]!
                var running: Disposable?
                Queue.mainQueue().sync {
                    running = context.addMusic(file: linkedMusicReference(step[2], profile: nil)).start()
                }
                try waitRequests("account.saveMusic", step[3] as! Int)
                running!.dispose()
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map(Array.init)
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
