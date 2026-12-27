#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias WebFields = [String: Any]

private func webId(_ action: WebFields, _ key: String) -> PeerId {
    PeerId(action[key] as! Int64)
}

private func webSource(_ action: WebFields) throws -> RequestSimpleWebViewSource {
    switch action["source"] as! String {
    case "generic": return .generic
    case "inline": return .inline(startParam: action["start"] as? String)
    case "settings": return .settings
    default: throw CocoaError(.featureUnsupported)
    }
}

private func webRequest(_ a: WebFields, _ account: Account) throws -> Signal<RequestWebViewResult, RequestWebViewError> {
    let theme = a["theme"] as? WebFields
    let payload = a["payload"] as? String
    let url = a["url"] as? String
    let box = account.postbox
    let network = account.network
    switch a["op"] as! String {
    case "simple":
        return _internal_requestSimpleWebView(postbox: box, network: network, botId: webId(a, "bot"), url: url, source: try webSource(a), themeParams: theme)
    case "main":
        return _internal_requestMainWebView(postbox: box, network: network, peerId: webId(a, "peer"), botId: webId(a, "bot"), source: try webSource(a), themeParams: theme, compact: a["compact"] as! Bool, fullscreen: a["fullscreen"] as! Bool)
    case "join":
        return _internal_requestChatJoinWebView(network: network, queryId: a["query"] as! Int64, themeParams: theme)
    case "web":
        let peer = webId(a, "peer")
        let reply = (a["reply"] as? Int32).map { MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: $0) }
        return _internal_requestWebView(postbox: box, network: network, stateManager: account.stateManager, peerId: peer, botId: webId(a, "bot"), url: url, payload: payload, themeParams: theme, fromMenu: a["menu"] as! Bool, replyToMessageId: reply, threadId: a["thread"] as? Int64)
    case "app":
        let reference: BotAppReference
        if let id = a["id"] as? Int64 {
            reference = .id(id: id, accessHash: a["hash"] as! Int64)
        } else {
            reference = .shortName(peerId: webId(a, "bot"), shortName: a["name"] as! String)
        }
        return _internal_requestAppWebView(postbox: box, network: network, stateManager: account.stateManager, peerId: webId(a, "peer"), appReference: reference, payload: payload, themeParams: theme, compact: a["compact"] as! Bool, fullscreen: a["fullscreen"] as! Bool, allowWrite: a["write"] as! Bool)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func webValues<T, E>(_ host: OfflineAccountCase, _ signal: Signal<T, E>, _ render: (T) -> Any) throws -> [Any] {
    let values = Atomic<[T]>(value: [])
    let completed = try host.terminal(signal |> beforeNext { value in
        _ = values.modify { $0 + [value] }
    })
    return [completed, values.with { $0.map(render) }]
}

private func webConnection(_ item: EngineConnectedStarRefBotsContext.Item) -> [Any] {
    [item.peer.id.toInt64(), item.url, item.timestamp, item.commissionPermille,
     item.durationMonths as Any, item.participants, item.revenue]
}

private func webProgram(_ item: TelegramStarRefProgram) -> [Any] {
    [item.botId.toInt64(), item.commissionPermille, item.durationMonths as Any, item.endDate as Any,
     item.dailyRevenuePerUser?.value as Any, item.dailyRevenuePerUser?.nanos as Any]
}

private func webSeed(_ a: WebFields, _ tx: Transaction) throws {
    let id = webId(a, "peer")
    switch a["op"] as! String {
    case "channel":
        let channel = TelegramChannel(
            id: id, accessHash: .genericPublic(a["hash"] as! Int64), title: a["title"] as! String, username: nil,
            photo: [], creationDate: a["date"] as! Int32, version: a["version"] as! Int32,
            participationStatus: .member, info: .group(.init(flags: [])), flags: .init(rawValue: a["flags"] as! Int32),
            restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [],
            storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
            sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil
        )
        updatePeersCustom(transaction: tx, peers: [channel], update: { _, updated in updated })
    case "cache":
        tx.updatePeerCachedData(peerIds: [id]) { _, _ in CachedUserData() }
    case "manager":
        let settings = PeerStatusSettings(flags: .init(rawValue: a["flags"] as! Int32), requestChatTitle: a["title"] as? String,
            managingBot: .init(id: webId(a, "bot"), manageUrl: a["url"] as? String, isPaused: a["paused"] as! Bool, canReply: a["reply"] as! Bool))
        tx.updatePeerCachedData(peerIds: [id]) { _, _ in CachedUserData().withUpdatedPeerStatusSettings(settings) }
    case "recipients":
        let recipients = TelegramBusinessRecipients(categories: .init(rawValue: a["categories"] as! Int32),
            additionalPeers: Set((a["include"] as! [Int64]).map(PeerId.init)), excludePeers: Set((a["omit"] as! [Int64]).map(PeerId.init)), exclude: a["exclude"] as! Bool)
        let bot = TelegramAccountConnectedBot(id: webId(a, "bot"), recipients: recipients, rights: .init(rawValue: a["rights"] as! Int32),
            device: a["device"] as? String, date: a["date"] as? Int32, location: a["location"] as? String)
        tx.updatePeerCachedData(peerIds: [id]) { _, _ in CachedUserData().withUpdatedConnectedBot(bot) }
    default: throw CocoaError(.featureUnsupported)
    }
}

private func webStored(_ a: WebFields, _ tx: Transaction) -> Any {
    let id = webId(a, "peer")
    let data = tx.getPeerCachedData(peerId: id) as? CachedUserData
    switch a["op"] as! String {
    case "programState": return data?.starRefProgram.map(webProgram) as Any
    case "settings":
        return data?.peerStatusSettings.map { settings -> [Any] in
            let bot = settings.managingBot.map { [$0.id.toInt64(), $0.manageUrl as Any, $0.isPaused, $0.canReply] as [Any] }
            return [settings.flags.rawValue, settings.requestChatTitle as Any, bot as Any]
        } as Any
    case "connected":
        return data?.connectedBot.map { bot -> [Any] in
            let recipients = bot.recipients
            return [bot.id.toInt64(), recipients.categories.rawValue, recipients.additionalPeers.map { $0.toInt64() }.sorted(),
                    recipients.excludePeers.map { $0.toInt64() }.sorted(), recipients.exclude, bot.rights.rawValue,
                    bot.device as Any, bot.date as Any, bot.location as Any]
        } as Any
    default:
        let peer = tx.getPeer(id)
        return [(peer as? TelegramUser)?.firstName as Any, (peer as? TelegramGroup)?.title as Any] as [Any]
    }
}

func observeLinkedWebViews(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        try host.seedUsers(input["users"] as! [Int64], in: account)
        let replies = input["replies"] as! [String: [Any]]
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        let box = account.postbox
        let network = account.network
        var connected: EngineConnectedStarRefBotsContext?
        var suggested: EngineSuggestedStarRefBotsContext?
        var previousConnections: EngineConnectedStarRefBotsContext.State?
        var previousSuggestions: EngineSuggestedStarRefBotsContext.State?
        for a in input["actions"] as! [WebFields] {
            switch a["op"] as! String {
            case "simple", "main", "join", "web", "app":
                trace.append(try webValues(host, webRequest(a, account)) { value in
                    [value.url, value.flags.rawValue, value.queryId as Any, value.keepAliveSignal != nil] as [Any]
                })
            case "can":
                trace.append(try host.first(_internal_canBotSendMessages(postbox: box, network: network, botId: webId(a, "bot"))))
            case "allow":
                trace.append(try host.terminal(_internal_allowBotSendMessages(postbox: box, network: network, stateManager: account.stateManager, botId: webId(a, "bot"))))
            case "send":
                trace.append(try host.terminal(_internal_sendWebViewData(postbox: box, network: network, stateManager: account.stateManager, botId: webId(a, "bot"), buttonText: a["button"] as! String, data: a["data"] as! String)))
            case "custom":
                trace.append(try webValues(host, _internal_invokeBotCustomMethod(postbox: box, network: network, botId: webId(a, "bot"), method: a["method"] as! String, params: a["params"] as! String)) { $0 })
            case "channel", "cache", "manager", "recipients":
                try host.first(box.transaction { tx in Result { try webSeed(a, tx) } }).get()
            case "settings", "connected", "programState", "peer":
                trace.append(try host.first(box.transaction { tx in webStored(a, tx) }))
            case "update":
                let program = (a["commission"] as? Int32).map { (commissionPermille: $0, durationMonths: a["months"] as? Int32) }
                trace.append(try host.terminal(_internal_updateStarRefProgram(account: account, id: webId(a, "bot"), program: program)))
            case "toggle":
                trace.append(try host.terminal(_internal_toggleChatManagingBotIsPaused(account: account, chatId: webId(a, "peer"))))
            case "remove":
                trace.append(try host.terminal(_internal_removeChatManagingBot(account: account, chatId: webId(a, "peer"))))
            case "lookup":
                let item = try host.first(_internal_getStarRefBotConnection(account: account, id: webId(a, "bot"), targetId: webId(a, "peer")))
                trace.append(item.map(webConnection) as Any)
            case "connect":
                trace.append(try webValues(host, _internal_connectStarRefBot(account: account, id: webId(a, "peer"), botId: webId(a, "bot")), webConnection))
            case "targets":
                trace.append(try host.first(_internal_getPossibleStarRefBotTargets(account: account)).map { $0.id.toInt64() })
            case "connections":
                connected = EngineConnectedStarRefBotsContext(account: account, peerId: webId(a, "peer"))
                previousConnections = nil
            case "suggestions":
                let mode: EngineSuggestedStarRefBotsContext.SortMode
                switch a["sort"] as! String {
                case "revenue": mode = .revenue
                case "profitability": mode = .profitability
                case "date": mode = .date
                default: throw CocoaError(.featureUnsupported)
                }
                suggested = EngineSuggestedStarRefBotsContext(account: account, peerId: webId(a, "peer"), sortMode: mode)
                previousSuggestions = nil
            case "moreConnections": connected!.loadMore()
            case "moreSuggestions": suggested!.loadMore()
            case "connectionState":
                let state = try host.first(connected!.state |> filter { [previousConnections] in $0.isLoaded && $0 != previousConnections })
                previousConnections = state
                trace.append([state.items.map(webConnection), state.totalCount, state.nextOffset != nil] as [Any])
            case "suggestionState":
                let state = try host.first(suggested!.state |> filter { [previousSuggestions] in $0.isLoaded && $0 != previousSuggestions })
                previousSuggestions = state
                trace.append([state.items.map { webProgram($0.program) }, state.totalCount, state.nextOffset as Any] as [Any])
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in replies.keys {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests] as WebFields
}
#endif
