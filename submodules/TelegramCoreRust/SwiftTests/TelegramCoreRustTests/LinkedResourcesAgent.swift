#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func agentHex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

private func agentData(_ value: Any) -> Data {
    Data((value as! [NSNumber]).map { $0.uint8Value })
}

private func agentSettingsValue(_ settings: EngineAgentSettings) -> Any {
    [
        settings.keys.map { [$0.provider, $0.keyLast4, $0.dateConnected] as [Any] },
        settings.activeProvider as Any,
        settings.model as Any,
        settings.modelName as Any,
        settings.effort?.rawValue as Any,
        settings.effortSupported
    ] as [Any]
}

private func agentProviderValue(_ provider: EngineAgentProvider) -> Any {
    [provider.id, provider.title, provider.vendor, provider.keyUrl, provider.modelsSearchable, provider.iconEmojiId as Any] as [Any]
}

private func agentPageValue(_ page: EngineAgentModelsPage) -> Any {
    [
        page.models.map { [$0.id, $0.name, $0.description as Any, $0.iconEmojiId as Any, $0.effortSupported] as [Any] },
        page.nextOffset as Any
    ] as [Any]
}

private func agentOutcome<T>(_ signal: Signal<T, EngineAgentError>, host: OfflineAccountCase, _ map: @escaping (T) -> Any) -> (Disposable, () -> [Any]?) {
    let values = Atomic<[Any]>(value: [])
    let ended = Atomic<String?>(value: nil)
    let subscription = signal.start(next: { value in
        let mapped = map(value)
        _ = values.modify { $0 + [mapped] }
    }, error: { error in
        _ = ended.swap("\(error)")
    }, completed: {
        _ = ended.swap("completed")
    })
    return (subscription, {
        ended.with { $0 }.map { end in values.with { $0 } + [end] }
    })
}

func observeLinkedResourcesAgent(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var observations: [Any] = []
    try host.withAccount { account, engine in
        let states = Atomic<[Any]>(value: [])
        let cached = Atomic<[Any]>(value: [])
        let updates = Atomic<[Any]>(value: [])
        var gates: [String: DispatchGroup] = [:]
        var context: AgentSettingsContext?
        var pending: [String: (Disposable, () -> [Any]?)] = [:]
        let stateDisposable = MetaDisposable()
        let cachedDisposable = MetaDisposable()
        let updatesDisposable = MetaDisposable()
        let agent = TelegramEngine(account: account).agent
        defer {
            stateDisposable.dispose()
            cachedDisposable.dispose()
            updatesDisposable.dispose()
            pending.values.forEach { $0.0.dispose() }
            context = nil
        }

        func reply(_ value: [String: Any]) -> ScriptedEngine.Reply {
            if let text = value["error"] as? String {
                return .rpcError(400, text)
            }
            if let name = value["gate"] as? String {
                let group = gates[name] ?? DispatchGroup()
                gates[name] = group
                group.enter()
                return .after(group, delay: .milliseconds(0), agentData(value["value"]!))
            }
            return .value(agentData(value["value"]!))
        }

        func wait(_ condition: () -> Bool) {
            let deadline = Date(timeIntervalSinceNow: 8)
            while !condition() && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.005)
            }
        }

        func request(_ step: [String: Any]) -> Signal<EngineAgentSettings, EngineAgentError> {
            let value = step["value"] as? String ?? ""
            let key = step["key"] as? String ?? ""
            let direct = step["direct"] as? Bool ?? false
            switch step["name"] as! String {
            case "settings":
                return agent.settings()
            case "connect":
                return direct ? agent.connect(provider: value, key: key) : context!.connect(provider: value, key: key)
            case "disconnect":
                return direct ? agent.disconnect(provider: value) : context!.disconnect(provider: value)
            case "active":
                return direct ? agent.setActiveProvider(value) : context!.setActiveProvider(value)
            case "model":
                return context!.setModel(value)
            default:
                return context!.setEffort(EngineAgentEffort(rawValue: value)!)
            }
        }

        func finish(_ outcome: (Disposable, () -> [Any]?)) -> Any {
            wait { outcome.1() != nil }
            outcome.0.dispose()
            return outcome.1() as Any
        }

        func stored(_ key: Int8) throws -> Any {
            try host.first(account.postbox.transaction { transaction -> Any in
                let boxKey = ValueBoxKey(length: 1)
                boxKey.setInt8(0, value: key)
                let entry = transaction.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedAgent, key: boxKey))
                return entry.map { agentHex($0.data) } as Any
            })
        }

        for step in input["steps"] as! [[String: Any]] {
            switch step["op"] as! String {
            case "enqueue":
                engine.enqueue(step["method"] as! String, (step["replies"] as! [[String: Any]]).map(reply))
            case "release":
                gates.removeValue(forKey: step["gate"] as! String)?.leave()
            case "context":
                let created = agent.settingsContext()
                context = created
                stateDisposable.set(created.state.start(next: { state in
                    let value: [Any] = [
                        state.settings.map(agentSettingsValue) as Any,
                        state.providers.map { $0.map(agentProviderValue) } as Any,
                        state.loadFailed
                    ]
                    _ = states.modify { $0 + [value] }
                }))
            case "drop":
                stateDisposable.set(nil)
                context = nil
            case "reload":
                context!.reload()
            case "states":
                let count = (step["count"] as! NSNumber).intValue
                wait { states.with { $0.count } >= count }
                observations.append(states.with { $0 })
            case "awaitRequests":
                let method = step["method"] as! String
                let count = (step["count"] as! NSNumber).intValue
                wait { engine.payloads(method).count >= count }
                observations.append(engine.payloads(method).count)
            case "requests":
                observations.append(engine.payloads(step["method"] as! String).map(agentHex))
            case "stored":
                observations.append([try stored(0), try stored(1)])
            case "call":
                observations.append(finish(agentOutcome(request(step), host: host, agentSettingsValue)))
            case "begin":
                pending[step["id"] as! String] = agentOutcome(request(step), host: host, agentSettingsValue)
            case "finish":
                observations.append(finish(pending.removeValue(forKey: step["id"] as! String)!))
            case "providers":
                observations.append(finish(agentOutcome(agent.providers(), host: host, { $0.map(agentProviderValue) })))
            case "models":
                let provider = step["provider"] as! String
                let signal: Signal<EngineAgentModelsPage, EngineAgentError>
                if let limit = step["limit"] as? NSNumber {
                    signal = context!.models(provider: provider, query: step["query"] as? String, offset: step["offset"] as? String, limit: limit.int32Value)
                } else {
                    signal = context!.models(provider: provider)
                }
                observations.append(finish(agentOutcome(signal, host: host, agentPageValue)))
            case "watchCached":
                cachedDisposable.set(agent.cachedSettings().start(next: { settings in
                    let value = settings.map(agentSettingsValue) as Any
                    _ = cached.modify { $0 + [value] }
                }))
            case "cached":
                let count = (step["count"] as! NSNumber).intValue
                wait { cached.with { $0.count } >= count }
                observations.append(cached.with { $0 })
            case "online":
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: PeerId(1000), state: AuthorizedAccountState.State(pts: 1, qts: 1, date: 7200, seq: 0), invalidatedChannels: []))
                })
                account.stateManager.reset()
                updatesDisposable.set(agent.settingsUpdates().start(next: { settings in
                    let value = agentSettingsValue(settings)
                    _ = updates.modify { $0 + [value] }
                }))
                wait { !engine.payloads("updates.getDifference").isEmpty }
            case "update":
                let parsed = Api.parse(TelegramApi.Buffer(data: agentData(step["bytes"]!))) as! Api.Updates
                account.stateManager.addUpdates(parsed)
            case "updates":
                let count = (step["count"] as! NSNumber).intValue
                wait { updates.with { $0.count } >= count }
                observations.append(updates.with { $0 })
            case "availability":
                observations.append([agentApiIsAvailable, EngineAgentEffort.allCases.map { $0.rawValue }] as [Any])
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return observations
}
#endif
