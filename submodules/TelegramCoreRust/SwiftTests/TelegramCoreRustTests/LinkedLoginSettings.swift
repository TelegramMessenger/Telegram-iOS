#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func settingsData(_ value: Any) -> Data {
    let characters = Array(value as! String)
    return Data(stride(from: 0, to: characters.count, by: 2).map { UInt8(String(characters[$0 ... $0 + 1]), radix: 16)! })
}

private func settingsHex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

private func settingsOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func settingsParsed<T>(_ value: Any) -> T {
    Api.parse(TelegramApi.Buffer(data: settingsData(value))) as! T
}

private func settingsInt(_ value: Any) -> Int64 {
    (value as! NSNumber).int64Value
}

private func settingsBool(_ value: Any) -> Bool {
    (value as! NSNumber).boolValue
}

private func settingsPreset(_ value: AutodownloadPresetSettings) -> [Any] {
    [value.disabled, value.photoSizeMax, value.videoSizeMax, value.fileSizeMax, value.preloadLargeVideo, value.lessDataForPhoneCalls, value.videoUploadMaxbitrate]
}

private func settingsAutodownload(_ value: AutodownloadSettings) -> [Any] {
    [settingsPreset(value.lowPreset), settingsPreset(value.mediumPreset), settingsPreset(value.highPreset)]
}

private func settingsCache(_ value: CacheStorageSettings) -> [Any] {
    [value.defaultCacheStorageTimeout, value.defaultCacheStorageLimitGigabytes,
     value.categoryStorageTimeout.map { [$0.key.rawValue, $0.value] as [Any] }.sorted { ($0[0] as! String) < ($1[0] as! String) }]
}

private func settingsContent(_ value: ContentSettings) -> [Any] {
    [value.ignoreContentRestrictionReasons.sorted(), value.addContentRestrictionReasons]
}

private func settingsServer(_ input: Any) -> ProxyServerSettings {
    let a = input as! [Any]
    let connection: ProxyServerConnection
    switch a[2] as! String {
    case "socks5": connection = .socks5(username: a[3] as? String, password: a[4] as? String)
    case "mtp": connection = .mtp(secret: settingsData(a[3]))
    default: connection = .web(secret: settingsData(a[3]), path: a[4] as! String)
    }
    return ProxyServerSettings(host: a[0] as! String, port: Int32(settingsInt(a[1])), connection: connection)
}

private func settingsServerValue(_ value: ProxyServerSettings) -> [Any] {
    switch value.connection {
    case let .socks5(username, password): return [value.host, value.port, "socks5", settingsOptional(username), settingsOptional(password)]
    case let .mtp(secret): return [value.host, value.port, "mtp", settingsHex(secret)]
    case let .web(secret, path): return [value.host, value.port, "web", settingsHex(secret), path]
    }
}

private func settingsLink(_ value: (host: String, path: String, secret: Data)?) -> Any {
    settingsOptional(value.map { [$0.host, $0.path, settingsHex($0.secret)] })
}

private func settingsPeers(_ input: Any, host: OfflineAccountCase) -> [PeerId: SelectivePrivacyPeer] {
    var result: [PeerId: SelectivePrivacyPeer] = [:]
    for entry in input as! [[Any]] {
        let id = settingsInt(entry[1])
        let peer: Peer
        if entry[0] as! String == "userWithGroupId" {
            peer = host.fixtureUser(PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(id)).toInt64())
        } else if entry[0] as! String == "group" {
            peer = TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(id)), title: "g", photo: [], participantCount: 5,
                                 role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
        } else {
            peer = host.fixtureUser(id)
        }
        let count = (entry[2] as? NSNumber)?.int32Value
        result[peer.id] = entry[0] as! String == "engine" ? SelectivePrivacyPeer(peer: EnginePeer(peer), participantCount: count) : SelectivePrivacyPeer(peer: peer, participantCount: count)
    }
    return result
}

private func settingsPrivacy(_ input: Any, host: OfflineAccountCase) -> SelectivePrivacySettings {
    let a = input as! [Any]
    switch a[0] as! String {
    case "everyone": return .enableEveryone(disableFor: settingsPeers(a[1], host: host))
    case "contacts": return .enableContacts(enableFor: settingsPeers(a[1], host: host), disableFor: settingsPeers(a[2], host: host), enableForPremium: settingsBool(a[3]), enableForBots: settingsBool(a[4]))
    default: return .disableEveryone(enableFor: settingsPeers(a[1], host: host), enableForCloseFriends: settingsBool(a[2]), enableForPremium: settingsBool(a[3]), enableForBots: settingsBool(a[4]))
    }
}

private func settingsAccountPrivacy(_ changed: String) -> AccountPrivacySettings {
    let open = SelectivePrivacySettings.enableEveryone(disableFor: [:])
    let closed = SelectivePrivacySettings.disableEveryone(enableFor: [:], enableForCloseFriends: false, enableForPremium: false, enableForBots: false)
    func value(_ name: String) -> SelectivePrivacySettings { name == changed ? closed : open }
    var global = GlobalPrivacySettings.default
    if changed == "globalSettings" {
        global.hideReadTime = true
    }
    return AccountPrivacySettings(presence: value("presence"), groupInvitations: value("groupInvitations"), voiceCalls: value("voiceCalls"), voiceCallsP2P: value("voiceCallsP2P"),
                                  profilePhoto: value("profilePhoto"), forwards: value("forwards"), phoneNumber: value("phoneNumber"), phoneDiscoveryEnabled: changed != "phoneDiscoveryEnabled",
                                  voiceMessages: value("voiceMessages"), bio: value("bio"), birthday: value("birthday"), giftsAutoSave: value("giftsAutoSave"),
                                  noPaidMessages: value("noPaidMessages"), savedMusic: value("savedMusic"), globalSettings: global,
                                  accountRemovalTimeout: changed == "accountRemovalTimeout" ? 2 : 1, messageAutoremoveTimeout: changed == "messageAutoremoveTimeout" ? 3 : nil)
}

private func settingsReaction(_ value: MessageReaction.Reaction) -> [Any] {
    switch value {
    case let .builtin(text): return ["builtin", text]
    case let .custom(id): return ["custom", id]
    case .stars: return ["stars"]
    }
}

private func settingsColors(_ value: EngineAvailableColorOptions) -> [Any] {
    func set(_ value: EngineAvailableColorOptions.ColorOption) -> [Any] {
        [value.palette.colors, value.background.colors, settingsOptional(value.stories?.colors)]
    }
    return [value.hash, value.options.map { option in
        [option.key, set(option.value.light), settingsOptional(option.value.dark.map(set)), option.value.isHidden,
         settingsOptional(option.value.requiredChannelMinBoostLevel), settingsOptional(option.value.requiredGroupMinBoostLevel)] as [Any]
    }]
}

func observeLinkedLoginSettings(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let logger = (Logger.shared.logToFile, Logger.shared.logToConsole, Logger.shared.redactSensitiveData)
        defer {
            Logger.shared.logToFile = logger.0
            Logger.shared.logToConsole = logger.1
            Logger.shared.redactSensitiveData = logger.2
        }
        for (method, replies) in input["replies"] as! [String: [String]] {
            engine.enqueue(method, replies.map { reply in
                reply.hasPrefix("=") ? .value(settingsData(String(reply.dropFirst()))) : .error(reply)
            })
        }
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: account.basePath + "/linked-settings", isTemporary: true, isReadOnly: false, useCaches: false,
            removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        defer { host.drainManager(manager) }
        let watched = Atomic<[Any]>(value: [])
        let watch = MetaDisposable()
        defer { watch.dispose() }
        func shared<T: Codable>(_ key: ValueBoxKey, _ type: T.Type) throws -> T? {
            try host.first(manager.transaction { $0.getSharedData(key)?.get(type) })
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "autodownload":
                let parsed: Api.account.AutoDownloadSettings? = a[1] is NSNull ? nil : settingsParsed(a[1])
                let seen = Atomic<[Any]>(value: [])
                _ = try host.first(updateAutodownloadSettingsInteractively(accountManager: manager) { current in
                    _ = seen.swap(settingsAutodownload(current))
                    return parsed.map { AutodownloadSettings(apiAutodownloadSettings: $0) } ?? current
                })
                let stored = try shared(SharedDataKeys.autodownloadSettings, AutodownloadSettings.self)
                trace.append([seen.with { $0 }, settingsOptional(stored.map(settingsAutodownload))] as [Any])
            case "autodownloadApi":
                let v = a[1] as! [Any]
                let preset = AutodownloadPresetSettings(disabled: settingsBool(v[0]), photoSizeMax: settingsInt(v[1]), videoSizeMax: settingsInt(v[2]), fileSizeMax: settingsInt(v[3]),
                                                        preloadLargeVideo: settingsBool(v[4]), lessDataForPhoneCalls: settingsBool(v[5]), videoUploadMaxbitrate: Int32(settingsInt(v[6])))
                let buffer = TelegramApi.Buffer()
                apiAutodownloadPresetSettings(preset).serialize(buffer, true)
                trace.append(settingsHex(buffer.makeData()))
            case "cacheStorage":
                let limit = Int32(settingsInt(a[1]))
                let seen = Atomic<[Any]>(value: [])
                _ = try host.first(updateCacheStorageSettingsInteractively(accountManager: manager) { current in
                    _ = seen.swap(settingsCache(current))
                    var current = current
                    current.defaultCacheStorageLimitGigabytes = limit
                    return current
                })
                let stored = try shared(SharedDataKeys.cacheStorageSettings, CacheStorageSettings.self)
                trace.append([seen.with { $0 }, settingsOptional(stored.map(settingsCache))] as [Any])
            case "accountCache":
                let value = AccountSpecificCacheStorageSettings.Value(key: PeerId(settingsInt(a[1])), value: Int32(settingsInt(a[2])))
                _ = try host.first(updateAccountSpecificCacheStorageSettingsInteractively(postbox: account.postbox) { current in
                    var current = current
                    current.peerStorageTimeoutExceptions.append(value)
                    return current
                })
                let stored = try host.first(account.postbox.transaction { transaction in
                    transaction.getPreferencesEntry(key: PreferencesKeys.accountSpecificCacheStorageSettings)?.get(AccountSpecificCacheStorageSettings.self)
                })
                trace.append(settingsOptional(stored.map { $0.peerStorageTimeoutExceptions.map { [$0.key.toInt64(), Int64($0.value)] } }))
            case "watchContent":
                watch.set(getContentSettings(postbox: account.postbox).start(next: { value in
                    _ = watched.modify { $0 + [settingsContent(value)] }
                }))
                _ = try host.first(account.postbox.transaction { _ in true })
                trace.append(true)
            case "content":
                let value = try host.first(account.postbox.transaction { getContentSettings(transaction: $0) })
                trace.append([settingsContent(value), watched.with { $0 }] as [Any])
            case "contentGet":
                let value = try host.first(contentSettingsConfiguration(network: account.network))
                trace.append([value.sensitiveContentEnabled, value.canAdjustSensitiveContent, value == ContentSettingsConfiguration.default])
            case "contentSet":
                trace.append(try host.terminal(updateRemoteContentSettingsConfiguration(postbox: account.postbox, network: account.network, sensitiveContentEnabled: settingsBool(a[1]))))
            case "notify":
                let value = MessageNotificationSettings(apiSettings: settingsParsed(a[1]))
                trace.append([value.enabled, value.displayPreviews, String(describing: value.sound), value.storySettings.mute.rawValue,
                              value.storySettings.hideSender.rawValue, String(describing: value.storySettings.sound)] as [Any])
            case "logging":
                _ = try host.first(updateLoggingSettings(accountManager: manager) { current in
                    var current = current
                    if !(a[1] is NSNull) { current = current.withUpdatedLogToFile(settingsBool(a[1])) }
                    if !(a[2] is NSNull) { current = current.withUpdatedLogToConsole(settingsBool(a[2])) }
                    if !(a[3] is NSNull) { current = current.withUpdatedRedactSensitiveData(settingsBool(a[3])) }
                    return current
                })
                let stored = try shared(SharedDataKeys.loggingSettings, LoggingSettings.self)
                trace.append([settingsOptional(stored.map { [$0.logToFile, $0.logToConsole, $0.redactSensitiveData] }),
                              [Logger.shared.logToFile, Logger.shared.logToConsole, Logger.shared.redactSensitiveData]] as [Any])
            case "network":
                let change: (NetworkSettings) -> NetworkSettings = { current in
                    var current = current
                    current.reducedBackupDiscoveryTimeout = settingsBool(a[2])
                    current.backupHostOverride = a[3] as? String
                    current.applicationUpdateUrlPrefix = a[4] as? String
                    return current
                }
                switch a[1] as! String {
                case "postbox":
                    _ = try host.first(updateNetworkSettingsInteractively(postbox: account.postbox, network: account.network, change))
                default:
                    _ = try host.first(account.postbox.transaction { transaction -> Bool in
                        updateNetworkSettingsInteractively(transaction: transaction, network: nil, change)
                        return true
                    })
                }
                let stored = try host.first(account.postbox.transaction { transaction in
                    transaction.getPreferencesEntry(key: PreferencesKeys.networkSettings)?.get(NetworkSettings.self)
                })
                let applied = account.network.context.apiEnvironment.networkSettings
                trace.append([settingsOptional(stored.map { [$0.reducedBackupDiscoveryTimeout, settingsOptional($0.backupHostOverride), settingsOptional($0.applicationUpdateUrlPrefix)] as [Any] }),
                              settingsOptional(applied.map { $0.reducedBackupDiscoveryTimeout })] as [Any])
            case "reaction":
                let value: MessageReaction.Reaction
                switch a[1] as! String {
                case "custom": value = .custom(settingsInt(a[2]))
                case "stars": value = .stars
                default: value = .builtin(a[2] as! String)
                }
                let completed = try host.terminal(updateReactionSettingsInteractively(postbox: account.postbox) { current in
                    var current = current
                    current.quickReaction = value
                    return current
                })
                let stored = try host.first(account.postbox.transaction { transaction in
                    transaction.getPreferencesEntry(key: PreferencesKeys.reactionSettings)?.get(ReactionSettings.self)
                })!
                trace.append([completed, settingsReaction(stored.quickReaction), settingsReaction(stored.effectiveQuickReaction(hasPremium: true)),
                              settingsReaction(stored.effectiveQuickReaction(hasPremium: false))] as [Any])
            case "proxyUpdate":
                let server = settingsServer(a[1])
                let changed = try host.first(updateProxySettingsInteractively(accountManager: manager) { current in
                    var current = current
                    current.enabled = true
                    current.servers = [server]
                    current.activeServer = server
                    return current
                })
                let stored = try shared(SharedDataKeys.proxySettings, ProxySettings.self)
                trace.append([changed, settingsOptional(stored.map { [$0.enabled, $0.servers.map(settingsServerValue), settingsOptional($0.activeServer.map(settingsServerValue)), $0.useForCalls] as [Any] })] as [Any])
            case "proxyServer":
                let server = settingsServer(a[1])
                let mt = server.mtProxySettings
                let configuration = server.webProxyConfiguration
                trace.append([server.isWebProxy,
                              [mt.ip, mt.port, settingsOptional(mt.username), settingsOptional(mt.password), settingsOptional(mt.secret.map(settingsHex)), mt.webProxy] as [Any],
                              settingsOptional(configuration.map { [$0.host, $0.path, settingsHex($0.secret)] }),
                              settingsOptional(server.webProxyAddress),
                              settingsOptional(webProxySettingsLink(server))] as [Any])
            case "proxyText":
                let text = a[1] as! String
                trace.append([settingsOptional(canonicalWebProxyHost(text)),
                              settingsOptional(canonicalWebProxyAddress(text).map { [$0.host, $0.path] }),
                              settingsOptional(parseWebProxySecret(text).map(settingsHex)),
                              settingsOptional(parseWebProxySettingsLink(text).map(settingsServerValue))] as [Any])
            case "secretString":
                trace.append(webProxySecretString(settingsData(a[1])))
            case "proxyMake":
                trace.append(settingsOptional(makeWebProxySettings(address: a[1] as! String, secret: a[2] as! String).map(settingsServerValue)))
            case "proxyQuery":
                let items = (a[1] as! [[Any]]).map { URLQueryItem(name: $0[0] as! String, value: $0[1] as? String) }
                trace.append(settingsLink(parseWebProxyLinkQueryItems(items)))
            case "privacy":
                let lhs = settingsPrivacy(a[1], host: host), rhs = settingsPrivacy(a[2], host: host)
                trace.append(lhs == rhs)
            case "privacyPeers":
                let lhs = settingsPeers(a[1], host: host), rhs = settingsPeers(a[2], host: host)
                trace.append([lhs.values.map { $0.userCount }.sorted(), lhs == rhs] as [Any])
            case "accountPrivacy":
                let base = settingsAccountPrivacy("")
                trace.append((a[1] as! [String]).map { base == settingsAccountPrivacy($0) })
            case "gifts":
                let value: Api.DisallowedGiftsSettings? = a[1] is NSNull ? nil : settingsParsed(a[1])
                trace.append(TelegramDisallowedGifts(apiDisallowedGifts: value).rawValue)
            case "unarchive":
                let ids = (a[1] as! [[Any]]).map { PeerId(settingsInt($0[1])) }
                try host.seedUsers((a[1] as! [[Any]]).map { settingsInt($0[1]) }, in: account)
                _ = try host.first(account.postbox.transaction { transaction -> Bool in
                    for (entry, peerId) in zip(a[1] as! [[Any]], ids) {
                        transaction.updatePeerChatListInclusion(peerId, inclusion: .ifHasMessagesOrOneOf(groupId: Namespaces.PeerGroup.archive, pinningIndex: nil, minTimestamp: 100))
                        let status = PeerStatusSettings(flags: PeerStatusSettings.Flags(rawValue: Int32(settingsInt(entry[2]))))
                        let data: CachedPeerData
                        switch entry[0] as! String {
                        case "user": data = CachedUserData().withUpdatedPeerStatusSettings(status)
                        case "group": data = CachedGroupData().withUpdatedPeerStatusSettings(status)
                        case "channel": data = CachedChannelData().withUpdatedPeerStatusSettings(status)
                        default: data = CachedUserData()
                        }
                        transaction.updatePeerCachedData(peerIds: [peerId], update: { _, _ in data })
                    }
                    return true
                })
                for peerId in ids {
                    unarchiveAutomaticallyArchivedPeer(account: account, peerId: peerId)
                }
                trace.append(try host.first(account.postbox.transaction { transaction -> [[Any]] in
                    ids.map { peerId -> [Any] in
                        let inclusion: Any
                        if case let .ifHasMessagesOrOneOf(groupId, _, _) = transaction.getPeerChatListInclusion(peerId) {
                            inclusion = groupId.rawValue
                        } else {
                            inclusion = NSNull()
                        }
                        let cached = transaction.getPeerCachedData(peerId: peerId)
                        let status = (cached as? CachedUserData)?.peerStatusSettings ?? (cached as? CachedGroupData)?.peerStatusSettings ?? (cached as? CachedChannelData)?.peerStatusSettings
                        let pending = transaction.getPendingPeerNotificationSettings(peerId) as? TelegramPeerNotificationSettings
                        return [inclusion, settingsOptional(status.map { $0.flags.rawValue }), settingsOptional(pending.map { String(describing: $0.muteState) })]
                    }
                }))
            case "colors":
                let scope: PeerColorsScope = a[1] as! String == "profile" ? .profile : .replies
                func current() throws -> [Any] {
                    try host.first(account.postbox.transaction { settingsColors(currentAvailableColorOptions(transaction: $0, scope: scope)) })
                }
                let before = try current()
                _ = try host.first(synchronizePeerColorsOnce(postbox: account.postbox, network: account.network, scope: scope, sendsHash: true))
                trace.append([before, try current()] as [Any])
            case "voip":
                func current() throws -> Any {
                    try host.first(account.postbox.transaction { settingsOptional(currentVoipConfiguration(transaction: $0).serializedData) })
                }
                let before = try current()
                let poll = managedVoipConfigurationUpdates(postbox: account.postbox, network: account.network).start()
                defer { poll.dispose() }
                _ = try host.first(account.postbox.preferencesView(keys: [PreferencesKeys.voipConfiguration])
                    |> filter { $0.values[PreferencesKeys.voipConfiguration] != nil })
                trace.append([before, try current()] as [Any])
            default:
                preconditionFailure()
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { [UInt8]($0) }
        }
    }
    return ["trace": trace, "requests": requests] as [String: Any]
}
#endif
