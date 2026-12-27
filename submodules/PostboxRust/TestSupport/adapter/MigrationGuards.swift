import Foundation
@testable import Postbox
import SwiftSignalKit

func migrationGuard(_ name: String, _ box: Postbox, _ directory: String) {
    let version: Int32
    switch name {
    case "migration_inclusion_15": version = 15
    case "migration_inclusion_16": version = 16
    case "migration_media_19": version = 19
    case "migration_media_20": version = 20
    case "migration_inclusion_24": version = 24
    case "migration_missing": version = 11
    case "migration_newer": version = 26
    default: fatalError("unknown migration guard")
    }
    let path = directory + "/migration"
    let queue = Queue(name: "PostboxConformance.MigrationGuard")
    queue.sync {
        let store = SqliteValueBox(basePath: path + "/db", queue: queue, isTemporary: false,
            isReadOnly: false, useCaches: false, removeDatabaseOnError: false,
            encryptionParameters: encryption.withForceEncryptionIfNoSet(false), upgradeProgress: { _ in })!
        defer { store.internalClose() }
        let metadata = MetadataTable(valueBox: store, table: MetadataTable.tableSpec(0), useCaches: false)
        store.begin()
        metadata.setUserVersion(version)
        func row(_ id: Int32, _ rowKey: String, _ value: Data) {
            let table = ValueBoxTable(id: id, keyType: id == 8 ? .int64 : .binary,
                compactValuesOnCreation: id == 4 || id == 9 || version == 24)
            store.set(table, key: key(rowKey), value: MemoryBuffer(data: value))
        }
        let peer = "0000000000000001"
        switch version {
        case 15, 16, 24:
            row(8, peer, Data([0, 4]))
            if version == 24 {
                row(9, String(repeating: "00", count: 15) + peer + "01", Data())
            }
        case 19, 20:
            let messageId = "0000000000000001"
            row(4, peer + messageId, Data(repeating: 0, count: 5))
            var message = Data(repeating: 0, count: 32)
            message.append(bytes("01000000" + "00000000" + "0100000000000000"))
            row(7, peer + "00000000" + messageId, message)
            row(6, "000000000000000000000001", Data([2]))
        default: break
        }
        store.commit()
        if case let .inplace(upgrade)? = registeredUpgrades()[version] {
            store.begin()
            upgrade(metadata, store, { _ in })
            store.commit()
        }
    }
    if version == 11 || version == 26 {
        _ = first(openPostbox(basePath: path, seedConfiguration: seed, encryptionParameters: encryption.withForceEncryptionIfNoSet(false),
            timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: false,
            isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
            |> filter { if case .upgrading = $0 { return false }; return true })
    }
}
