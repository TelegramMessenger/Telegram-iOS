#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func sessionValue(_ s: RecentAccountSession) -> Any {
    [s.hash, s.deviceModel, s.platform, s.systemVersion, s.apiId, s.appName, s.appVersion, s.creationDate, s.activityDate, s.ip, s.country, s.region, s.flags.rawValue, s.isCurrent] as [Any]
}

private func webValue(_ s: WebAuthorization) -> Any {
    [s.hash, s.botId.toInt64(), s.domain, s.browser, s.platform, s.dateCreated, s.dateActive, s.ip, s.region] as [Any]
}

private func addedSession(_ hash: Int64, _ flags: Int32) -> RecentAccountSession {
    RecentAccountSession(hash: hash, deviceModel: "added", platform: "added", systemVersion: "added", apiId: 1, appName: "added", appVersion: "added", creationDate: 1, activityDate: 2, ip: "added", country: "added", region: "added", flags: .init(rawValue: flags))
}

func observeLinkedAuthSessions(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let privacy = TelegramEngine(account: account).privacy
        let replies = input["replies"] as! [String: [Any]]
        var held: [String: DispatchGroup] = [:]
        defer { held.values.forEach { $0.leave() } }
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                if let fields = value as? [String: [UInt8]] {
                    let group = DispatchGroup()
                    group.enter()
                    held[method] = group
                    return .after(group, delay: .milliseconds(0), Data(fields["held"]!))
                }
                if let error = value as? [Any], let code = error.first as? Int32, error.count == 2, let text = error[1] as? String {
                    return .rpcError(code, text)
                }
                return .value(Data(value as! [UInt8]))
            })
        }
        var active: ActiveSessionsContext?
        var web: WebSessionsContext?
        func outcome<T, E>(_ signal: Signal<T, E>) throws -> String {
            try host.first(signal
            |> mapToSignal { _ -> Signal<String, E> in .complete() }
            |> then(Signal<String, E>.single("ok"))
            |> `catch` { error -> Signal<String, NoError> in .single(String(describing: error)) })
        }
        func activeState() throws -> Any {
            let state = try host.first(active!.state |> filter { !$0.isLoadingMore })
            return [state.sessions.map(sessionValue), state.ttlDays] as [Any]
        }
        func session(_ hash: Any) throws -> RecentAccountSession {
            let state = try host.first(active!.state |> filter { !$0.isLoadingMore })
            return state.sessions.first(where: { $0.hash == hash as! Int64 }) ?? addedSession(hash as! Int64, 0)
        }
        var remembered: WebSessionsContextState?
        func spin(until done: () -> Bool) throws {
            let deadline = Date(timeIntervalSinceNow: 20)
            while !done() {
                guard Date() < deadline else { throw CocoaError(.userCancelled) }
                _ = RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
            }
        }
        func released(_ method: String, _ start: (@escaping (String) -> Void) -> Disposable) throws -> String {
            let ended = Atomic<[String]>(value: [])
            let running = start { value in _ = ended.modify { $0 + [value] } }
            defer { running.dispose() }
            try spin { !engine.payloads(method).isEmpty }
            active = nil
            var drained = false
            DispatchQueue.main.async { drained = true }
            try spin { drained }
            held.removeValue(forKey: method)!.leave()
            try spin { ended.with { !$0.isEmpty } }
            return ended.with { $0.joined(separator: " ") }
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "open": active = privacy.activeSessions()
            case "state": trace.append(try activeState())
            case "current":
                let state = try host.first(active!.state)
                trace.append([state.isLoadingMore, state.sessions.map { $0.hash }, state.ttlDays] as [Any])
            case "load": active!.loadMore()
            case "add": active!.addSession(addedSession(a[1] as! Int64, a[2] as! Int32))
            case "remove": trace.append(try outcome(active!.remove(hash: a[1] as! Int64)))
            case "removeOther": trace.append(try outcome(active!.removeOther()))
            case "secret": trace.append(try outcome(active!.updateSessionAcceptsSecretChats(try session(a[1]), accepts: a[2] as! Bool)))
            case "calls": trace.append(try outcome(active!.updateSessionAcceptsIncomingCalls(try session(a[1]), accepts: a[2] as! Bool)))
            case "ttl": trace.append(try outcome(active!.updateAuthorizationTTL(days: a[1] as! Int32)))
            case "openWeb": web = privacy.webSessions()
            case "loadWeb": web!.loadMore()
            case "webState":
                let state = try host.first(web!.state |> filter { !$0.isLoadingMore })
                let peers = state.peers.sorted { $0.key.toInt64() < $1.key.toInt64() }.map { [$0.key.toInt64(), $0.value.debugDisplayTitle] as [Any] }
                trace.append([state.sessions.map(webValue), peers] as [Any])
            case "removeWeb": trace.append(try host.first(web!.remove(hash: a[1] as! Int64)))
            case "removeAllWeb": trace.append(try host.first(web!.removeAll()))
            case "review":
                let timestamp = Int32(Date().timeIntervalSince1970) - (a[2] as! Int32)
                let id = a[1] as! Int64
                let item = NewSessionReview(id: id, device: "d", location: "l", timestamp: timestamp)
                _ = try host.terminal(account.postbox.transaction { tx in
                    tx.addOrMoveToFirstPositionOrderedItemListItem(collectionId: Namespaces.OrderedItemList.NewSessionReviews, item: OrderedItemListEntry(id: NewSessionReview.Id(id: id).rawValue, contents: CodableEntry(item)!), removeTailIfCountExceeds: nil)
                })
            case "invalidReview":
                _ = try host.terminal(account.postbox.transaction { tx in
                    tx.addOrMoveToFirstPositionOrderedItemListItem(collectionId: Namespaces.OrderedItemList.NewSessionReviews, item: OrderedItemListEntry(id: NewSessionReview.Id(id: a[1] as! Int64).rawValue, contents: CodableEntry(data: Data([1, 2, 3]))), removeTailIfCountExceeds: nil)
                })
            case "autoconfirm":
                _ = try host.terminal(account.postbox.transaction { tx in
                    tx.setPreferencesEntry(key: PreferencesKeys.appConfiguration, value: PreferencesEntry(AppConfiguration(data: .dictionary(["authorization_autoconfirm_period": .number(a[1] as! Double)]), hash: 1)))
                })
            case "reviews":
                let entries = try host.first(account.postbox.transaction { $0.getOrderedListItems(collectionId: Namespaces.OrderedItemList.NewSessionReviews) })
                trace.append(entries.map { $0.contents.get(NewSessionReview.self)?.id ?? -1 })
            case "cleanup": trace.append(try outcome(privacy.cleanupSessionReviews()))
            case "confirm": trace.append(try outcome(privacy.confirmNewSessionReview(id: a[1] as! Int64)))
            case "terminate": trace.append(try outcome(privacy.terminateAnotherSession(id: a[1] as! Int64)))
            case "authorization":
                _ = try host.first(account.postbox.transaction { tx in
                    tx.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId, state: .init(pts: 1, qts: 0, date: 1, seq: 0), invalidatedChannels: []))
                })
                account.stateManager.addUpdateGroups([.withDate(updates: [.updateServiceNotification(.init(flags: 2, inboxDate: 100, type: "auth\(a[1] as! Int64)_100", message: "login", media: .messageMediaEmpty, entities: []))], date: 2, users: [], chats: [])])
            case "requested": try spin { engine.payloads(a[1] as! String).count >= a[2] as! Int }
            case "releasedRemove":
                trace.append(try released("account.resetAuthorization") { end in
                    active!.remove(hash: a[1] as! Int64).start(error: { end(String(describing: $0)) }, completed: { end("ok") })
                })
            case "releasedRemoveOther":
                trace.append(try released("auth.resetAuthorizations") { end in
                    active!.removeOther().start(error: { end(String(describing: $0)) }, completed: { end("ok") })
                })
            case "rememberWeb": remembered = try host.first(web!.state |> filter { !$0.isLoadingMore })
            case "compareWeb":
                let state = try host.first(web!.state |> filter { !$0.isLoadingMore })
                trace.append([state.sessions == remembered!.sessions, state == remembered!])
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in replies.keys {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
        active = nil
        web = nil
    }
    return ["trace": trace, "requests": requests]
}
#endif
