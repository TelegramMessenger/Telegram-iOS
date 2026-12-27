import Foundation
@testable import Postbox
import SwiftSignalKit

final class ProbePresence: PeerPresence {
    let value: Int32

    init(_ value: Int32) {
        self.value = value
    }

    init(decoder: PostboxDecoder) {
        self.value = decoder.decodeInt32ForKey("v", orElse: 0)
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(self.value, forKey: "v")
    }

    func isEqual(to other: PeerPresence) -> Bool {
        return (other as? ProbePresence)?.value == self.value
    }
}

private final class ProbePeerSettings: PeerNotificationSettings {
    let value: Int32
    let resetTimestamp: Int32?

    init(_ value: Int32, resetTimestamp: Int32? = nil) {
        self.value = value
        self.resetTimestamp = resetTimestamp
    }

    init(decoder: PostboxDecoder) {
        self.value = decoder.decodeInt32ForKey("v", orElse: 0)
        self.resetTimestamp = decoder.decodeOptionalInt32ForKey("r")
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(self.value, forKey: "v")
        if let resetTimestamp {
            encoder.encodeInt32(resetTimestamp, forKey: "r")
        }
    }

    func isRemovedFromTotalUnreadCount(default defaultValue: Bool) -> Bool {
        return self.value > 0
    }

    var behavior: PeerNotificationSettingsBehavior {
        self.resetTimestamp.map { .reset(atTimestamp: $0, toValue: ProbePeerSettings(0)) } ?? .none
    }

    func isEqual(to other: PeerNotificationSettings) -> Bool {
        guard let other = other as? ProbePeerSettings else {
            return false
        }
        return self.value == other.value && self.resetTimestamp == other.resetTimestamp
    }
}

private let probePeerCodings: Void = {
    declareEncodable(ProbePresence.self, f: { ProbePresence(decoder: $0) })
    declareEncodable(ProbePeerSettings.self, f: { ProbePeerSettings(decoder: $0) })
}()

private let peerEvents = Atomic<[Any]>(value: [])
private let peerWatch = MetaDisposable()

private func probeId(_ value: Any) -> PeerId {
    return PeerId((value as! NSNumber).int64Value)
}

private func optionalProbeId(_ value: Any) -> PeerId? {
    return (value as? NSNumber).map { PeerId($0.int64Value) }
}

private func probeOptional<T>(_ value: T?) -> Any {
    return value.map { $0 as Any } ?? NSNull()
}

private func probeIds<S: Sequence>(_ values: S) -> [Int64] where S.Element == PeerId {
    return values.map { $0.toInt64() }.sorted()
}

private func probePeer(_ peer: Peer?) -> Any {
    guard let peer = peer as? FixturePeer else {
        return NSNull()
    }
    return [
        peer.id.toInt64(),
        peer.title,
        probeOptional(peer.associatedPeerId?.toInt64()),
        probeOptional(peer.containerPeerId?.toInt64()),
        peer.associatedPeerOverridesIdentity
    ] as [Any]
}

private func probeCached(_ data: CachedPeerData?) -> Any {
    guard let data = data as? FixtureCachedPeerData else {
        return NSNull()
    }
    let history = data.associatedHistoryMessageId.map {
        [$0.peerId.toInt64(), Int64($0.namespace), Int64($0.id)]
    }
    return [probeIds(data.peerIds), probeOptional(history)] as [Any]
}

private func probeMap<T, U>(_ values: [PeerId: T], _ project: (T) -> U) -> [String: U] {
    return Dictionary(uniqueKeysWithValues: values.map { (String($0.key.toInt64()), project($0.value)) })
}

private func probeTitles(_ peers: [PeerId: Peer]) -> [String: String] {
    return probeMap(peers) { ($0 as! FixturePeer).title }
}

private func probePresences(_ values: [PeerId: PeerPresence]) -> [String: Int32] {
    return probeMap(values) { ($0 as! ProbePresence).value }
}

private func probeSettings(_ value: PeerNotificationSettings?) -> Any {
    guard let value = value as? ProbePeerSettings else {
        return NSNull()
    }
    return [value.value, probeOptional(value.resetTimestamp)] as [Any]
}

private func observePeers<T>(_ signal: Signal<T, NoError>, _ project: @escaping (T) -> Any) {
    peerWatch.set(signal.start(next: { value in
        let projected = project(value)
        _ = peerEvents.modify { $0 + [projected] }
    }))
}

private func observePeerView<T: PostboxView>(_ key: PostboxViewKey, _ project: @escaping (T) -> Any) {
    observePeers(box.combinedView(keys: [key])) { project($0.views[key] as! T) }
}

private func configurePeerWatch(_ name: String, _ arguments: [Any]) {
    peerWatch.set(nil)
    barrier()
    _ = peerEvents.swap([])
    switch name {
    case "associated":
        observePeerView(.associatedPeerIds(peerIds: Set(arguments.map(probeId)))) { (view: AssociatedPeerIdsView) in
            probeMap(view.associatedPeerIds) { probeIds($0) }
        }
    case "cached":
        observePeerView(.cachedPeerData(peerId: probeId(arguments[0]))) { (view: CachedPeerDataView) in
            probeCached(view.cachedPeerData)
        }
    case "basic":
        observePeerView(.basicPeer(probeId(arguments[0]))) { (view: BasicPeerView) in
            [probePeer(view.peer), view.isContact, probeSettings(view.notificationSettings)] as [Any]
        }
    case "peer":
        observePeers(box.peerView(id: probeId(arguments[0]))) { view in
            [
                "peers": probeTitles(view.peers),
                "presences": probePresences(view.peerPresences),
                "contact": view.peerIsContact,
                "cached": probeCached(view.cachedData),
                "associatedCached": probeMap(view.associatedCachedData) { probeCached($0) }
            ] as [String: Any]
        }
    case "multiple":
        observePeers(box.multiplePeersView(arguments.map(probeId))) { view in
            [probeTitles(view.peers), probePresences(view.presences)] as [Any]
        }
    case "contactIds":
        observePeers(box.contactPeerIdsView()) { view in
            [view.remoteTotalCount, probeIds(view.peerIds)] as [Any]
        }
    case "contacts":
        let accountId = optionalProbeId(arguments[0])
        observePeerView(.contacts(accountPeerId: accountId, includePresences: arguments[1] as! Bool)) { (view: ContactPeersView) in
            [probeIds(view.peers.map(\.id)), probePresences(view.peerPresences), probePeer(view.accountPeer)] as [Any]
        }
    case "isContact":
        observePeerView(.isContact(id: probeId(arguments[0]))) { (view: IsContactView) in
            view.isContact
        }
    case "presence":
        observePeerView(.peerPresences(peerIds: Set(arguments.map(probeId)))) { (view: PeerPresencesView) in
            probePresences(view.presences)
        }
    case "settings":
        observePeerView(.peerNotificationSettings(peerIds: Set(arguments.map(probeId)))) { (view: PeerNotificationSettingsView) in
            probeMap(view.notificationSettings) { probeSettings($0) }
        }
    case "pending":
        observePeerView(.pendingPeerNotificationSettings) { (view: PendingPeerNotificationSettingsView) in
            probeMap(view.entries) { probeSettings($0) }
        }
    case "behavior":
        observePeerView(.peerNotificationSettingsBehaviorTimestampView) { (view: PeerNotificationSettingsBehaviorTimestampView) in
            probeOptional(view.earliestTimestamp)
        }
    default:
        fatalError("unknown peer view")
    }
    barrier()
}

private func runPeerTransaction(_ actions: [Any]) -> [Any] {
    return first(box.transaction { tx -> [Any] in
        var reads: [Any] = []
        for value in actions {
            let action = value as! [Any]
            switch action[0] as! String {
            case "put", "reject":
                let peer = FixturePeer(
                    id: probeId(action[1]), title: action[2] as! String,
                    containerPeerId: optionalProbeId(action[4]), associatedPeerId: optionalProbeId(action[3]),
                    associatedPeerOverridesIdentity: action[5] as! Bool
                )
                let reject = action[0] as! String == "reject"
                tx.updatePeersInternal([peer]) { _, incoming in
                    return reject ? nil : incoming
                }
            case "get":
                reads.append(probePeer(tx.getPeer(probeId(action[1]))))
            case "associated":
                reads.append(probeIds(tx.getAssociatedPeerIds(probeId(action[1]))))
            case "cache":
                let id = probeId(action[1])
                let history = (action[3] as? [Any]).map {
                    MessageId(peerId: probeId($0[0]), namespace: ($0[1] as! NSNumber).int32Value, id: ($0[2] as! NSNumber).int32Value)
                }
                let data = (action[2] as? [Any]).map {
                    FixtureCachedPeerData(peerIds: Set($0.map(probeId)), associatedHistoryMessageId: history)
                }
                tx.updatePeerCachedData(peerIds: [id]) { _, _ in data }
            case "cached":
                reads.append(probeCached(tx.getPeerCachedData(peerId: probeId(action[1]))))
            case "contacts":
                tx.replaceContactPeerIds(Set(action.dropFirst().map(probeId)))
            case "contactCount":
                tx.replaceRemoteContactCount((action[1] as! NSNumber).int32Value)
            case "contactIds":
                reads.append([tx.getRemoteContactCount(), probeIds(tx.getContactPeerIds())] as [Any])
            case "isContact":
                reads.append(tx.isPeerContact(peerId: probeId(action[1])))
            case "presence":
                let id = probeId(action[1])
                let presence = ProbePresence((action[2] as! NSNumber).int32Value)
                let mergeMaximum = action[3] as! Bool
                tx.updatePeerPresencesInternal(presences: [id: presence]) { existing, incoming in
                    if mergeMaximum, (existing as! ProbePresence).value > (incoming as! ProbePresence).value {
                        return existing
                    }
                    return incoming
                }
            case "adjustPresence":
                let amount = (action[2] as! NSNumber).int32Value
                tx.updatePeerPresenceInternal(peerId: probeId(action[1])) {
                    ProbePresence(($0 as! ProbePresence).value + amount)
                }
            case "readPresence":
                let presence = tx.getPeerPresence(peerId: probeId(action[1])) as? ProbePresence
                reads.append(probeOptional(presence?.value))
            case "currentSettings":
                let value = (action[2] as! NSNumber).int32Value
                let timestamp = (action[3] as? NSNumber)?.int32Value
                tx.updateCurrentPeerNotificationSettings([probeId(action[1]): ProbePeerSettings(value, resetTimestamp: timestamp)])
            case "pendingSettings":
                let settings = (action[2] as? NSNumber).map { ProbePeerSettings($0.int32Value) }
                tx.updatePendingPeerNotificationSettings(peerId: probeId(action[1]), settings: settings)
            case "readSettings":
                let id = probeId(action[1])
                reads.append([probeSettings(tx.getPeerNotificationSettings(id: id)), probeSettings(tx.getPendingPeerNotificationSettings(id))])
            case "resetSettings":
                tx.resetAllPeerNotificationSettings(ProbePeerSettings((action[1] as! NSNumber).int32Value))
            case "allSettings":
                let settings = tx.getAllPeerNotificationSettings() ?? [:]
                reads.append(probeMap(settings) { probeSettings($0) })
            case "dueSettings":
                let due = tx.getPeerIdsAndNotificationSettingsWithBehaviorTimestampLessThanOrEqualTo((action[1] as! NSNumber).int32Value)
                reads.append(probeMap(Dictionary(uniqueKeysWithValues: due)) { probeSettings($0) })
            default:
                fatalError("unknown peer transaction action")
            }
        }
        return reads
    })
}

func peersProbe(_ op: [Any]) -> [Any] {
    _ = probePeerCodings
    switch op[1] as! String {
    case "watch":
        configurePeerWatch(op[2] as! String, Array(op.dropFirst(3)))
        return peerEvents.swap([])
    case "events":
        barrier()
        return peerEvents.swap([])
    case "unwatch":
        peerWatch.set(nil)
        barrier()
        return peerEvents.swap([])
    case "tx":
        return runPeerTransaction(Array(op.dropFirst(2)))
    case "searchContacts":
        let (peers, presences) = first(box.searchContacts(query: op[2] as! String))
        return [peers.map { $0.id.toInt64() }, probePresences(presences)]
    default:
        fatalError("unknown peer operation")
    }
}
