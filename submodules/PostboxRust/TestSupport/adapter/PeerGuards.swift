import Foundation
import SwiftSignalKit
@testable import Postbox

private struct GuardPeerNotificationSettings: PeerNotificationSettings {
    var behavior: PeerNotificationSettingsBehavior { .none }

    init() {}
    init(decoder: PostboxDecoder) {}
    func encode(_ encoder: PostboxEncoder) {}
    func isEqual(to other: PeerNotificationSettings) -> Bool { other is GuardPeerNotificationSettings }
    func isRemovedFromTotalUnreadCount(default defaultValue: Bool) -> Bool { defaultValue }
}

func peerGuard(_ name: String, _ box: Postbox) {
    first(box.transaction { tx in
        let store = tx.postboxImpl!
        let peer = PeerId(42)
        let other = PeerId(43)
        let key = ValueBoxKey(length: 8)
        key.setInt64(0, value: peer.toInt64())

        switch name {
        case "peer_negative_legacy_id":
            let id = PeerId(namespace: ._internalFromInt32Value(3), id: ._internalFromInt64Value(Int64(Int32.min) - 1))
            _ = id.toInt64()
        case "peer_behavior_missing_reset", "peer_behavior_unknown_case":
            let encoder = PostboxEncoder()
            encoder.encodeInt32(name == "peer_behavior_missing_reset" ? 1 : 2, forKey: "_v")
            _ = PeerNotificationSettingsBehavior(decoder: PostboxDecoder(buffer: ReadBuffer(data: encoder.makeData())))
        case "peer_table_missing_updated", "peer_table_missing_dependent", "peer_table_missing_commit":
            let table = store.peerTable
            table.set(FixturePeer(id: peer, title: "initial"))
            table.beforeCommit()
            table.set(FixturePeer(id: peer, title: "updated"))
            table.ageMemoryCache()
            table.ageMemoryCache()

            switch name {
            case "peer_table_missing_updated":
                table.valueBox.remove(table.table, key: key, secure: false)
                _ = table.transactionUpdatedPeers(contactsTable: store.contactsTable)
            case "peer_table_missing_dependent":
                table.commitDependentTables()
            default:
                table.beforeCommit()
            }
        case "peer_settings_missing_commit":
            let table = store.peerNotificationSettingsTable
            var updatedSettings: Set<PeerId> = []
            _ = table.setPending(id: peer, settings: GuardPeerNotificationSettings(), updatedSettings: &updatedSettings)
            table.ageMemoryCache()
            table.ageMemoryCache()
            table.beforeCommit()
        case "peer_settings_invalid_current", "peer_settings_invalid_pending":
            let table = store.peerNotificationSettingsTable
            let encoder = PostboxEncoder()
            encoder.encodeRootObject(FixturePeer(id: peer, title: "fixture"))
            let payload = encoder.makeData()
            let flags: UInt32 = name == "peer_settings_invalid_current" ? 1 : 2
            let header = [flags, UInt32(payload.count)].flatMap { word in
                (0..<4).map { UInt8(truncatingIfNeeded: word >> (8 * $0)) }
            }
            table.valueBox.set(table.table, key: key, value: MemoryBuffer(data: Data(header) + payload))
            _ = table.getEffective(peer)
        case "peer_pending_view_missing_settings":
            store.pendingPeerNotificationSettingsIndexTable.set(peerId: peer, pending: true)
            _ = MutablePendingPeerNotificationSettingsView(postbox: store)
        case "peer_contacts_clear_updated":
            store.contactsTable.replace([peer])
            store.contactsTable.clearMemoryCache()
        case "peer_reverse_duplicate", "peer_reverse_missing", "peer_reverse_clear_updated", "peer_reverse_invalid_length":
            let table = store.reverseAssociatedPeerTable
            switch name {
            case "peer_reverse_duplicate":
                table.addReverseAssociation(target: peer, from: other)
                table.addReverseAssociation(target: peer, from: other)
            case "peer_reverse_missing":
                table.removeReverseAssociation(target: peer, from: other)
            case "peer_reverse_clear_updated":
                table.addReverseAssociation(target: peer, from: other)
                table.clearMemoryCache()
            default:
                table.valueBox.set(table.table, key: key, value: MemoryBuffer(data: Data([0])))
                _ = table.get(peerId: peer)
            }
        default:
            preconditionFailure(name)
        }
    })
}
