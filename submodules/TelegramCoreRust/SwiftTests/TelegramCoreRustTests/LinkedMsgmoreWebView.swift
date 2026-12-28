#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private typealias BotFields = [String: Any]

private func botPeer(_ value: Any?) -> PeerId {
    PeerId((value as! NSNumber).int64Value)
}

private func botOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func botData(_ value: Any) -> Data {
    Data((value as! [NSNumber]).map { $0.uint8Value })
}

private func botProlong(_ specs: [BotFields], routes: [[Any]], account: Account, engine: ScriptedEngine,
    host: OfflineAccountCase) throws -> Any {
    let asked = host.expectation(description: "Every web view asked to be prolonged")
    asked.expectedFulfillmentCount = specs.count
    let failed = host.expectation(description: "Refused prolongations ended their signals")
    failed.expectedFulfillmentCount = routes.filter { $0[1] is String }.count
    let replies = Dictionary(uniqueKeysWithValues: routes.map { row -> (Data, ScriptedEngine.Reply) in
        (botData(row[0]), (row[1] as? String).map { .error($0) } ?? .value(botData(row[1])))
    })
    engine.route("messages.prolongWebView") { payload in
        asked.fulfill()
        return replies[payload] ?? .error("UNEXPECTED_REQUEST")
    }
    var signals: [Signal<Never, KeepWebViewError>] = []
    for spec in specs {
        let peer = botPeer(spec["peer"])
        let reply = (spec["reply"] as? NSNumber).map { MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: $0.int32Value) }
        let result = try host.first(_internal_requestWebView(postbox: account.postbox, network: account.network,
            stateManager: account.stateManager, peerId: peer, botId: botPeer(spec["bot"]), url: nil, payload: nil, themeParams: nil,
            fromMenu: false, replyToMessageId: reply, threadId: (spec["thread"] as? NSNumber)?.int64Value)
            |> map(Optional.init)
            |> `catch` { _ -> Signal<RequestWebViewResult?, NoError> in
                .single(nil)
            })
        signals.append(result!.keepAliveSignal!)
    }
    let outcomes = Atomic<[Int: String]>(value: [:])
    let disposables = signals.enumerated().map { index, signal in
        signal.start(error: { _ in
            _ = outcomes.modify { $0.merging([index: "error"]) { _, new in new } }
            failed.fulfill()
        }, completed: {
            _ = outcomes.modify { $0.merging([index: "completed"]) { _, new in new } }
        })
    }
    defer {
        for disposable in disposables {
            disposable.dispose()
        }
    }
    host.wait(for: [asked, failed], timeout: 90)
    return outcomes.with { values in (0 ..< signals.count).map { values[$0] ?? "open" } }
}

private func botState(_ items: Int, _ total: Int, _ finished: Bool, _ loaded: Bool) -> [Any] {
    [items, total, finished, loaded]
}

private func botChannel(_ id: PeerId, monoforum: Bool) -> TelegramChannel {
    TelegramChannel(id: id, accessHash: .personal(id.id._internalGetInt64Value() + 2000), title: "Channel", username: nil, photo: [],
        creationDate: 1, version: 1, participationStatus: .member, info: .group(.init(flags: [])),
        flags: monoforum ? [.isMonoforum] : [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil,
        usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
        emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
        linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func botKeepAlive(_ specs: [BotFields], account: Account, host: OfflineAccountCase) throws -> Any {
    var signals: [Signal<Never, KeepWebViewError>] = []
    for spec in specs {
        let peer = botPeer(spec["peer"])
        let reply = (spec["reply"] as? NSNumber).map { MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: $0.int32Value) }
        let result = try host.first(_internal_requestWebView(postbox: account.postbox, network: account.network,
            stateManager: account.stateManager, peerId: peer, botId: botPeer(spec["bot"]), url: nil, payload: nil, themeParams: nil,
            fromMenu: false, replyToMessageId: reply, threadId: (spec["thread"] as? NSNumber)?.int64Value)
            |> map(Optional.init)
            |> `catch` { _ -> Signal<RequestWebViewResult?, NoError> in
                .single(nil)
            })
        signals.append(result!.keepAliveSignal!)
    }
    let outcomes = Atomic<[Int: String]>(value: [:])
    let disposables = signals.enumerated().map { index, signal in
        signal.start(error: { _ in
            _ = outcomes.modify { $0.merging([index: "error"]) { _, new in new } }
        }, completed: {
            _ = outcomes.modify { $0.merging([index: "completed"]) { _, new in new } }
        })
    }
    for disposable in disposables {
        disposable.dispose()
    }
    return outcomes.with { values in (0 ..< signals.count).map { values[$0] ?? "open" } }
}

func observeLinkedMsgmoreWebView(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        try host.seedUsers((input["users"] as! [NSNumber]).map { $0.int64Value }, in: account)
        let replies = input["replies"] as! [String: [Any]]
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String {
                    return .error(error)
                }
                return .value(Data((value as! [NSNumber]).map { $0.uint8Value }))
            })
        }
        var connected: EngineConnectedStarRefBotsContext?
        var suggested: EngineSuggestedStarRefBotsContext?
        let suggestedStates = ValuePromise<Int>(0)
        let suggestedLatest = Atomic<EngineSuggestedStarRefBotsContext.State?>(value: nil)
        let suggestedEmissions = Atomic<Int>(value: 0)
        let suggestedDisposable = MetaDisposable()
        let pendingDisposable = MetaDisposable()
        defer {
            suggestedDisposable.dispose()
            pendingDisposable.dispose()
        }
        let states = ValuePromise<Int>(0)
        let latest = Atomic<EngineConnectedStarRefBotsContext.State?>(value: nil)
        let emissions = Atomic<Int>(value: 0)
        let stateDisposable = MetaDisposable()
        defer {
            stateDisposable.dispose()
        }
        for action in input["actions"] as! [[Any]] {
            switch action[0] as! String {
            case "channel":
                let channel = botChannel(botPeer(action[1]), monoforum: action[2] as! Bool)
                _ = try host.first(account.postbox.transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: [channel], update: { _, updated in updated })
                })
            case "prolong":
                trace.append(try botProlong(action[1] as! [BotFields], routes: action[2] as! [[Any]], account: account, engine: engine,
                    host: host))
            case "keepAlive":
                trace.append(try botKeepAlive(action[1] as! [BotFields], account: account, host: host))
            case "uuid":
                let first = try host.first(_internal_secureBotStorageUuid(account: account))
                let second = try host.first(_internal_secureBotStorageUuid(account: account))
                let stored = try host.first(account.postbox.transaction {
                    $0.getPreferencesEntry(key: PreferencesKeys.secureBotStorageState())?.get(TelegramSecureBotStorageState.self)
                })
                trace.append([first == second, stored?.uuid == first, Int64(first).map { $0 >= 0 } ?? false] as [Any])
            case "store":
                let value = (action[3] as? NSNumber).map { String(repeating: "a", count: $0.intValue) }
                trace.append(try host.terminal(_internal_setBotStorageValue(postbox: account.postbox, peerId: botPeer(action[1]),
                    key: action[2] as! String, value: value)))
            case "clear":
                trace.append(try host.terminal(_internal_clearBotStorage(postbox: account.postbox, peerId: botPeer(action[1]))))
            case "stored":
                let peerId = botPeer(action[1])
                let state = try host.first(account.postbox.transaction {
                    $0.getPreferencesEntry(key: PreferencesKeys.botStorageState(peerId: peerId))?.get(TelegramBotStorageState.self)
                })
                trace.append(botOptional(state.map { state in state.data.keys.sorted().map { [$0, state.data[$0]!.count] as [Any] } }))
            case "biometricsNew":
                let first = TelegramBotBiometricsState.create()
                let second = TelegramBotBiometricsState.create()
                trace.append([first.deviceId.count, first.accessRequested, first.accessGranted, first.opaqueToken == nil,
                    first.deviceId != second.deviceId] as [Any])
            case "biometrics":
                let peerId = botPeer(action[1])
                let token = TelegramBotBiometricsState.OpaqueToken(publicKey: Data([1, 2]), data: Data([3]))
                _ = try host.terminal(_internal_updateBotBiometricsState(account: account, peerId: peerId, update: { previous in
                    var state = previous ?? TelegramBotBiometricsState(deviceId: Data([9]), accessRequested: true, accessGranted: false, opaqueToken: nil)
                    if previous != nil {
                        state.accessGranted = true
                        state.opaqueToken = token
                    }
                    return state
                }))
                let stored = try host.first(account.postbox.transaction {
                    $0.getPreferencesEntry(key: PreferencesKeys.botBiometricsState(peerId: peerId))?.get(TelegramBotBiometricsState.self)
                })!
                trace.append([Array(stored.deviceId), stored.accessRequested, stored.accessGranted,
                    botOptional(stored.opaqueToken.map { [Array($0.publicKey), Array($0.data)] })] as [Any])
            case "biometricsJunk":
                let peerId = botPeer(action[1])
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.setPreferencesEntry(key: PreferencesKeys.botBiometricsState(peerId: peerId),
                        value: PreferencesEntry(TelegramSecureBotStorageState(uuid: "junk")))
                    transaction.setPreferencesEntry(key: PreferencesKeys.botBiometricsStatePrefix(),
                        value: PreferencesEntry(TelegramSecureBotStorageState(uuid: "junk")))
                    let short = ValueBoxKey(length: 8)
                    short.setInt32(0, value: PreferencesKeys.botBiometricsStatePrefix().getInt32(0))
                    short.setInt32(4, value: 1)
                    transaction.setPreferencesEntry(key: short,
                        value: PreferencesEntry(TelegramSecureBotStorageState(uuid: "junk")))
                })
            case "biometricBots":
                trace.append(try host.first(_internal_botsWithBiometricState(account: account)).map { $0.toInt64() }.sorted())
            case "cache":
                let peerId = action[1] is NSNull ? account.peerId : botPeer(action[1])
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.updatePeerCachedData(peerIds: [peerId], update: { _, _ in CachedUserData() })
                })
            case "toggle":
                trace.append(try host.terminal(_internal_toggleChatManagingBotIsPaused(account: account, chatId: botPeer(action[1]))))
            case "removeBot":
                trace.append(try host.terminal(_internal_removeChatManagingBot(account: account, chatId: botPeer(action[1]))))
            case "cached":
                let peerId = action[1] is NSNull ? account.peerId : botPeer(action[1])
                let data = try host.first(account.postbox.transaction { $0.getPeerCachedData(peerId: peerId) as? CachedUserData })
                trace.append(botOptional(data.map { [$0.peerStatusSettings == nil, $0.connectedBot == nil] }))
            case "permille":
                trace.append((action[1] as! [NSNumber]).map { [formatPermille($0.int32Value), formatPermille($0.intValue)] })
            case "connectedEqual", "programEqual":
                let peers = try host.first(account.postbox.transaction { transaction in
                    Dictionary(uniqueKeysWithValues: (input["users"] as! [NSNumber]).compactMap { number in
                        transaction.getPeer(PeerId(number.int64Value)).map { (number.int64Value, EnginePeer($0)) }
                    })
                })
                let programs = action[0] as! String == "programEqual"
                trace.append((action[1] as! [[[Any]]]).map { pair -> Bool in
                    if programs {
                        let items = pair.map { row in
                            EngineSuggestedStarRefBotsContext.Item(peer: peers[(row[0] as! NSNumber).int64Value]!,
                                program: TelegramStarRefProgram(botId: botPeer(row[0]), commissionPermille: (row[1] as! NSNumber).int32Value,
                                    durationMonths: nil, endDate: nil, dailyRevenuePerUser: nil))
                        }
                        return items[0] == items[1]
                    } else {
                        let items = pair.map { row in
                            EngineConnectedStarRefBotsContext.Item(peer: peers[(row[0] as! NSNumber).int64Value]!, url: row[1] as! String,
                                timestamp: (row[2] as! NSNumber).int32Value, commissionPermille: (row[3] as! NSNumber).int32Value,
                                durationMonths: (row[4] as? NSNumber)?.int32Value, participants: (row[5] as! NSNumber).int64Value,
                                revenue: (row[6] as! NSNumber).int64Value)
                        }
                        return items[0] == items[1]
                    }
                })
            case "open":
                let context = EngineConnectedStarRefBotsContext(account: account, peerId: botPeer(action[1]))
                connected = context
                stateDisposable.set(nil)
                _ = latest.swap(nil)
                stateDisposable.set(context.state.start(next: { state in
                    _ = latest.swap(state)
                    states.set(emissions.modify { $0 + 1 })
                }))
                if action.count > 2 {
                    context.loadMore()
                }
                _ = try host.first(states.get() |> filter { _ in latest.with { $0?.isLoaded == true } })
                trace.append(latest.with { botState($0!.items.count, $0!.totalCount, $0!.nextOffset == nil, $0!.isLoaded) })
            case "loadMore":
                connected!.loadMore()
            case "openSuggested":
                let context = EngineSuggestedStarRefBotsContext(account: account, peerId: botPeer(action[1]), sortMode: .date)
                suggested = context
                suggestedDisposable.set(context.state.start(next: { state in
                    _ = suggestedLatest.swap(state)
                    suggestedStates.set(suggestedEmissions.modify { $0 + 1 })
                }))
                context.loadMore()
                _ = try host.first(suggestedStates.get() |> filter { _ in suggestedLatest.with { $0?.isLoaded == true } })
                trace.append(suggestedLatest.with { botState($0!.items.count, $0!.totalCount, $0!.nextOffset == nil, $0!.isLoaded) })
            case "suggestedMore":
                suggested!.loadMore()
            case "program":
                let peerId = botPeer(action[1])
                let ended = try host.terminal(_internal_updateStarRefProgram(account: account, id: peerId,
                    program: (commissionPermille: 100, durationMonths: nil)))
                let data = try host.first(account.postbox.transaction { $0.getPeerCachedData(peerId: peerId) as? CachedUserData })
                trace.append([ended, data != nil, data?.starRefProgram == nil] as [Any])
            case "webView":
                let result = try host.first(_internal_requestWebView(postbox: account.postbox, network: account.network,
                    stateManager: account.stateManager, peerId: botPeer(action[1]), botId: botPeer(action[2]), url: nil, payload: nil,
                    themeParams: nil, fromMenu: false, replyToMessageId: nil, threadId: nil)
                    |> map(Optional.init)
                    |> `catch` { _ -> Signal<RequestWebViewResult?, NoError> in
                        .single(nil)
                    })
                trace.append(botOptional(result.map { [$0.flags.rawValue, $0.queryId.map { $0 as Any } ?? NSNull(), $0.url] as [Any] }))
            case "mainWebView":
                let result = try host.first(_internal_requestMainWebView(postbox: account.postbox, network: account.network,
                    peerId: botPeer(action[1]), botId: botPeer(action[2]), source: .generic, themeParams: nil, compact: false,
                    fullscreen: false)
                    |> map(Optional.init)
                    |> `catch` { _ -> Signal<RequestWebViewResult?, NoError> in
                        .single(nil)
                    })
                trace.append(botOptional(result.map { [$0.flags.rawValue, $0.queryId.map { $0 as Any } ?? NSNull(), $0.url] as [Any] }))
            case "dismiss":
                try host.first(account.postbox.transaction { transaction in
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2,
                        peerId: account.peerId, state: AuthorizedAccountState.State(pts: 1, qts: 0, date: 1, seq: 0),
                        invalidatedChannels: []))
                })
                account.stateManager.reset()
                let result = try host.first(_internal_requestWebView(postbox: account.postbox, network: account.network,
                    stateManager: account.stateManager, peerId: botPeer(action[1]), botId: botPeer(action[2]), url: nil, payload: nil,
                    themeParams: nil, fromMenu: false, replyToMessageId: nil, threadId: nil)
                    |> map(Optional.init)
                    |> `catch` { _ -> Signal<RequestWebViewResult?, NoError> in
                        .single(nil)
                    })!
                let finished = ValuePromise<Bool>()
                pendingDisposable.set(result.keepAliveSignal!.start(completed: {
                    finished.set(true)
                }))
                account.stateManager.addUpdates(.updates(.init(updates: [.updateWebViewResultSent(.init(queryId: result.queryId!))],
                    users: [], chats: [], date: 1, seq: 0)))
                trace.append(try host.first(finished.get()))
            case "allowMessages":
                let ended = Atomic<Bool>(value: false)
                pendingDisposable.set(_internal_allowBotSendMessages(postbox: account.postbox, network: account.network,
                    stateManager: account.stateManager, botId: botPeer(action[1])).start(completed: {
                        _ = ended.swap(true)
                    }))
                _ = try host.first(account.postbox.transaction { _ in })
                trace.append(ended.with { $0 })
            case "connect":
                trace.append(try host.terminal(_internal_connectStarRefBot(account: account, id: botPeer(action[1]), botId: botPeer(action[2]))))
            case "remove":
                let target = emissions.with { $0 } + (action[2] as! NSNumber).intValue
                connected!.remove(url: action[1] as! String)
                _ = try host.first(states.get() |> filter { $0 >= target })
            case "items":
                let count = (action[1] as! NSNumber).intValue
                _ = try host.first(states.get() |> filter { _ in latest.with { $0?.items.count == count } })
                trace.append(latest.with { $0!.items.map { [$0.peer.id.toInt64(), $0.url] as [Any] } })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in replies.keys {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
