#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func opt(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func int(_ value: Any) -> Int64 {
    (value as! NSNumber).int64Value
}

private func peerId(_ value: Any) -> PeerId {
    let fields = value as! [Any]
    return PeerId(namespace: ._internalFromInt32Value(Int32(int(fields[0]))), id: ._internalFromInt64Value(int(fields[1])))
}

private func makePeer(_ id: PeerId, name: String) -> Peer {
    let raw = id.id._internalGetInt64Value()
    if id.namespace == Namespaces.Peer.CloudUser {
        return TelegramUser(id: id, accessHash: .personal(raw + 1000), firstName: name, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil,
            restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
            profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
    return TelegramChannel(id: id, accessHash: .personal(raw + 2000), title: name, username: nil, photo: [], creationDate: 1, version: 0, participationStatus: .member,
        info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [.isCreator], restrictionInfo: nil, adminRights: nil, bannedRights: nil,
        defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
        emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func botInfo(_ description: String) -> BotInfo {
    BotInfo(description: description, photo: nil, video: nil, commands: [], menuButton: .commands, privacyPolicyUrl: nil, appSettings: nil, verifierSettings: nil)
}

private func cachedUser(_ fields: [String: Any]) -> CachedPeerData {
    var data = CachedUserData()
    if let about = fields["about"] as? String {
        data = data.withUpdatedAbout(about)
    }
    if let info = fields["editable"] as? [String] {
        data = data.withUpdatedEditableBotInfo(EditableBotInfo(name: info[0], about: info[1], description: info[2]))
    }
    if let description = fields["botDescription"] as? String {
        data = data.withUpdatedBotInfo(botInfo(description))
    }
    return data
}

private func describeCache(_ data: CachedPeerData?) -> Any {
    if let data = data as? CachedUserData {
        return [opt(data.editableBotInfo.map { [$0.name, $0.about, $0.description] }), opt(data.about), opt(data.botInfo?.description),
            data.flags.contains(.botCanManageEmojiStatus)] as [Any]
    }
    if data is CachedGroupData {
        return "group"
    }
    return NSNull()
}

private func events<T, E>(_ signal: Signal<T, E>, _ describe: @escaping (T) -> Any) throws -> Any {
    let expectation = XCTestExpectation(description: "terminal")
    let result = Atomic<[Any]>(value: [])
    let disposable = signal.start(next: { value in
        _ = result.modify { $0 + [describe(value)] }
    }, error: { error in
        _ = result.modify { $0 + ["error \(error)"] }
        expectation.fulfill()
    }, completed: {
        _ = result.modify { $0 + ["done"] }
        expectation.fulfill()
    })
    defer { disposable.dispose() }
    guard XCTWaiter.wait(for: [expectation], timeout: 25) == .completed else {
        throw CocoaError(.featureUnsupported)
    }
    return result.with { $0 }
}

private func codeData(_ value: [Any]) -> ChangeAccountPhoneNumberData {
    let type: SentAuthorizationCodeType = value[0] as! String == "sms" ? .sms(length: Int32(int(value[1]))) : .call(length: Int32(int(value[1])))
    return ChangeAccountPhoneNumberData(type: type, hash: value[2] as! String, timeout: (value[3] as? NSNumber)?.int32Value,
        nextType: (value[4] as? NSNumber).flatMap { AuthorizationCodeNextType(rawValue: $0.int32Value) })
}

func observeLinkedEngineBotEdits(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, scripted in
        let engine = TelegramEngine(account: account)
        for (method, values) in input["replies"] as! [String: [[String: Any]]] {
            scripted.enqueue(method, values.map { value in
                if let error = value["error"] as? String {
                    return .rpcError(400, error)
                }
                return .value(Data(value["bytes"] as! [UInt8]))
            })
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "peer":
                let peer = makePeer(peerId(a[1]), name: a[2] as! String)
                _ = try host.terminal(account.postbox.transaction { $0.updatePeersInternal([peer], update: { _, updated in updated }) })
            case "cache":
                let id = peerId(a[1])
                let data: CachedPeerData = (a[2] as? [String: Any]).map(cachedUser) ?? CachedGroupData()
                _ = try host.terminal(account.postbox.transaction { $0.updatePeerCachedData(peerIds: [id], update: { _, _ in data }) })
            case "read":
                let id = peerId(a[1])
                trace.append(try host.first(account.postbox.transaction { transaction -> Any in
                    [opt((transaction.getPeer(id) as? TelegramUser)?.firstName), describeCache(transaction.getPeerCachedData(peerId: id))] as [Any]
                }))
            case "botName":
                trace.append(try events(engine.peers.updateBotName(peerId: peerId(a[1]), name: a[2] as! String)) { _ in "value" })
            case "botAbout":
                trace.append(try events(engine.peers.updateBotAbout(peerId: peerId(a[1]), about: a[2] as! String)) { _ in "value" })
            case "botDescription":
                trace.append(try events(_internal_updateBotDescription(account: account, peerId: peerId(a[1]), description: a[2] as! String)) { _ in "value" })
            case "emojiAccess":
                trace.append(try events(engine.peers.toggleBotEmojiStatusAccess(peerId: peerId(a[1]), enabled: a[2] as! Bool)) { _ in "value" })
            case "reorder":
                let names = (a[2] as! [String]).map { TelegramPeerUsername(flags: [.isActive], username: $0) }
                let id = peerId(a[1])
                trace.append(try events(engine.peers.reorderAddressNames(domain: .peer(id), names: names)) { _ in "value" })
                trace.append(try host.first(account.postbox.transaction { ($0.getPeer(id) as? TelegramChannel)?.usernames.map { $0.username } ?? [] }))
            case "sameChannels":
                let values = (a[1] as! [[Any]]).map { TelegramAdminedPublicChannel(peer: EnginePeer(makePeer(PeerId(int($0[0])), name: $0[1] as! String)), subscriberCount: ($0[2] as? NSNumber)?.intValue) }
                trace.append(values.map { $0 == values[0] })
            case "sameCodes":
                let values = (a[1] as! [[Any]]).map(codeData)
                trace.append(values.map { $0 == values[0] })
            case "appConfig":
                let text = a[1] as! String
                _ = try host.terminal(account.postbox.transaction { $0.setPreferencesEntry(key: PreferencesKeys.appConfiguration, value: PreferencesEntry(AppConfiguration(data: JSON(string: text), hash: Int32(int(a[2]))))) })
                trace.append(try events(engine.accountData.refreshedAppConfiguration()) { [$0.hash, opt($0.data?["k"] as? String)] as [Any] })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = scripted.payloads(method).map(Array.init)
        }
    }
    return ["trace": trace, "requests": requests] as [String: Any]
}
#endif
