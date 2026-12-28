#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private struct Z4bReleaseCachedFolders: Codable {
    let folders: [StoryListContextState.Folder]
}

func observeLinkedZ4bRelease(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, network in
        try host.seedUsers([41], in: account)
        let replies = (input["replies"] as! [String: [[UInt8]]]).mapValues { $0.map { Data($0) } }
        switch input["op"] as! String {
        case "subscriptions": try z4bReleaseSubscriptions(input, replies: replies, account: account, network: network, host: host, into: &result)
        case "folders": try z4bReleaseFolders(titles: input["titles"] as! [String], replies: replies, account: account, network: network, host: host, into: &result)
        case "botPreview": try z4bReleaseBotPreview(language: input["language"] as! String, account: account, network: network, host: host, into: &result)
        case "reaction": try z4bReleaseReaction(input: input, replies: replies, account: account, network: network, host: host, into: &result)
        default: throw CocoaError(.featureUnsupported)
        }
        result["rpc"] = Dictionary(uniqueKeysWithValues: (input["rpc"] as! [String]).map { ($0, network.payloads($0).map(Array.init)) })
    }
    return result
}

private func z4bReleaseWait(_ name: String, _ condition: () throws -> Bool) throws {
    let deadline = Date().addingTimeInterval(20)
    while try !condition() {
        if Date() > deadline { throw NSError(domain: "wait timed out: \(name)", code: 1) }
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
}

private func z4bReleaseMainHop() throws {
    let done = Atomic(value: false)
    DispatchQueue.main.async { _ = done.swap(true) }
    try z4bReleaseWait("main queue") { done.with { $0 } }
}

private func z4bReleaseSubscriptions(_ input: [String: Any], replies: [String: [Data]], account: Account, network: ScriptedEngine, host: OfflineAccountCase, into result: inout [String: Any]) throws {
    let method = "stories.getAllStories"
    let pages = try XCTUnwrap(replies[method])
    let reply = DispatchGroup(), completion = DispatchGroup()
    reply.enter()
    network.enqueue(method, [.after(reply, delay: .nanoseconds(0), pages[0])] + pages.dropFirst().map(ScriptedEngine.Reply.value))
    let context = Atomic<StorySubscriptionsContext?>(value: StorySubscriptionsContext(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, isHidden: false))
    weak let owner = context.with { $0 }
    let queue = try XCTUnwrap(Mirror(reflecting: owner!).descendant("queue") as? Queue)
    let release = input["release"] as? Bool ?? true
    let key = PostboxViewKey.storiesState(key: .subscriptions(.filtered))
    let observed = Atomic<[String]>(value: [])
    completion.enter()
    let view = account.postbox.combinedView(keys: [key]).start(next: { combined in
        guard let state = (combined.views[key] as? StoryStatesView)?.value?.get(Stories.SubscriptionsState.self) else { return }
        if observed.with({ $0.isEmpty }) {
            queue.justDispatch { completion.wait() }
            if release { _ = context.swap(nil) }
        }
        _ = observed.modify { $0 + [state.opaqueState] }
    })
    defer { view.dispose() }
    if input["page"] as? Bool == true { owner?.loadMore() }
    reply.leave()
    func saved() throws -> String {
        try host.first(account.postbox.transaction { $0.getAllStorySubscriptions(key: .filtered).0?.get(Stories.SubscriptionsState.self)?.opaqueState ?? "" })
    }
    do {
        defer { completion.leave() }
        try z4bReleaseWait("subscriptions state saved") { observed.with { !$0.isEmpty } }
        result["saved"] = try saved()
    }
    queue.sync {}
    if !release { try z4bReleaseWait("subscriptions page saved") { observed.with { $0.count >= 2 } } }
    result["retained"] = owner != nil
    result["states"] = observed.with { $0 }
    result["final"] = try saved()
    withExtendedLifetime(context) {}
}

private func z4bReleaseFolders(titles: [String], replies: [String: [Data]], account: Account, network: ScriptedEngine, host: OfflineAccountCase, into result: inout [String: Any]) throws {
    let method = "stories.createAlbum"
    let gate = DispatchGroup()
    gate.enter()
    let values = replies[method]!
    network.enqueue(method, [.after(gate, delay: .milliseconds(1), values[0]), .value(values[1])])
    let peerId = PeerId(41)
    let cacheKey = ValueBoxKey(length: 9)
    cacheKey.setInt64(0, value: peerId.toInt64())
    cacheKey.setInt8(8, value: 0)
    let cacheId = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedPeerStoryListHeads, key: cacheKey)
    func folders() throws -> [[Any]] {
        try host.first(account.postbox.transaction { transaction -> [[Any]] in
            (transaction.retrieveItemCacheEntry(id: cacheId)?.get(Z4bReleaseCachedFolders.self)?.folders ?? []).map { [$0.id, $0.title] as [Any] }
        })
    }
    let releasedCalls = Atomic<[Int64]>(value: [])
    var context: PeerStoryListContext? = PeerStoryListContext(account: account, peerId: peerId, isArchived: false, folderId: nil)
    weak let weakContext = context
    let releasedRequest = context!.addFolder(title: titles[0], items: [], completion: { id in _ = releasedCalls.modify { $0 + [id ?? -1] } })
    defer { releasedRequest.dispose() }
    try z4bReleaseWait("album request") { network.payloads(method).count == 1 }
    context = nil
    result["released"] = weakContext == nil
    gate.leave()
    try z4bReleaseWait("album cached") { try !folders().isEmpty }
    try z4bReleaseMainHop()
    result["releasedCalls"] = releasedCalls.with { $0 }
    result["releasedFolders"] = try folders()
    let retainedCalls = Atomic<[Int64]>(value: [])
    let retained = PeerStoryListContext(account: account, peerId: peerId, isArchived: false, folderId: nil)
    let retainedRequest = retained.addFolder(title: titles[1], items: [], completion: { id in _ = retainedCalls.modify { $0 + [id ?? -1] } })
    defer { retainedRequest.dispose() }
    try z4bReleaseWait("retained completion") { !retainedCalls.with { $0 }.isEmpty }
    result["retainedCalls"] = retainedCalls.with { $0 }
    result["retainedFolders"] = try folders()
    withExtendedLifetime(retained) {}
}

private func z4bReleaseBotPreview(language: String, account: Account, network: ScriptedEngine, host: OfflineAccountCase, into result: inout [String: Any]) throws {
    let method = "bots.getPreviewInfo"
    let engine = TelegramEngine(account: account)
    var context: BotPreviewStoryListContext? = BotPreviewStoryListContext(account: account, engine: engine, peerId: PeerId(41), language: language, assumeEmpty: false)
    weak let weakContext = context
    context = nil
    result["released"] = weakContext == nil && context == nil
    let retained = BotPreviewStoryListContext(account: account, engine: engine, peerId: PeerId(41), language: language, assumeEmpty: false)
    try z4bReleaseWait("preview request") { !network.payloads(method).isEmpty }
    try z4bReleaseMainHop()
    result["requests"] = network.payloads(method).count
    withExtendedLifetime(retained) {}
}

private func z4bReleaseReaction(input: [String: Any], replies: [String: [Data]], account: Account, network: ScriptedEngine, host: OfflineAccountCase, into result: inout [String: Any]) throws {
    let directory = URL(fileURLWithPath: account.basePath).appendingPathComponent("z4b-\(UUID().uuidString)")
    let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
    defer { host.drainManager(manager) }
    var secondary: Account? = Account(accountManager: manager, id: AccountRecordId(rawValue: 2), basePath: account.basePath, testingEnvironment: true, postbox: account.postbox, network: account.network, networkArguments: account.networkArguments, peerId: account.peerId, auxiliaryMethods: account.auxiliaryMethods, supplementary: true, isSupportUser: false)
    weak let weakSecondary = secondary
    let stateManager: AccountStateManager = secondary!.stateManager
    let reactions = secondary!.storyReactionContext
    let barrier = DispatchGroup()
    barrier.enter()
    let testReply = replies["help.test"]![0]
    network.route("help.test") { _ in .after(barrier, delay: .milliseconds(1), testReply) }
    let delivered = DispatchGroup()
    delivered.enter()
    network.enqueue("stories.sendReaction", [.releasing(delivered, replies["stories.sendReaction"]![0])])
    let storyId = StoryId(peerId: PeerId(41), id: Int32(input["story"] as! Int))
    var request: Disposable? = _internal_setStoryReaction(account: secondary!, peerId: storyId.peerId, id: storyId.id, reaction: .builtin(input["emoji"] as! String)).start()
    try z4bReleaseWait("reaction delivered") { delivered.wait(timeout: .now()) == .success }
    result["pendingBefore"] = reactions.isPending(storyId)
    request?.dispose()
    request = nil
    secondary = nil
    try z4bReleaseWait("secondary account released") { weakSecondary == nil && secondary == nil && request == nil }
    result["pendingWhileUpdating"] = reactions.isPending(storyId)
    barrier.leave()
    try z4bReleaseWait("reaction finished") { !reactions.isPending(storyId) }
    result["pendingAfter"] = reactions.isPending(storyId)
    withExtendedLifetime(stateManager) {}
}
#endif
