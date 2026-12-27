import Foundation
@testable import Postbox
import SwiftSignalKit

private let openFixtureQueue = Queue(name: "PostboxConformance.OpenFixture")

private struct OpenFixtureClient {
    let postbox: Postbox
    let readOnly: Bool
}

private var openFixtureClients: [String: OpenFixtureClient] = [:]

private let openFixtureTempBox: Void = {
    TempBox.initializeShared(basePath: directory + "/open-fixtures", processType: "copy", launchSpecificId: 1)
}()

private func openFixturePath(_ name: String) -> String {
    precondition(!name.isEmpty && name.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 })
    return directory + "/open-fixtures/stores/" + name
}

private func openFixtureRaw<T>(_ path: String, readOnly: Bool, owner: Bool, plaintext: Bool = false, _ body: (SqliteValueBox, MetadataTable) -> T) -> T {
    var result: T?
    openFixtureQueue.sync {
        guard let store = SqliteValueBox(basePath: path + "/db", queue: openFixtureQueue, isTemporary: readOnly,
            isReadOnly: readOnly, useCaches: false, removeDatabaseOnError: owner,
            encryptionParameters: plaintext ? nil : encryption, upgradeProgress: { _ in }) else {
            fatalError("could not open synthetic fixture data")
        }
        defer { store.internalClose() }
        let metadata = MetadataTable(valueBox: store, table: MetadataTable.tableSpec(0), useCaches: false)
        store.begin()
        result = body(store, metadata)
        store.commit()
    }
    return result!
}

private func openFixtureMake(_ path: String, version: Int32?, rows: [[String]]) {
    precondition(!FileManager.default.fileExists(atPath: path + "/db/db_sqlite"))
    openFixtureRaw(path, readOnly: false, owner: true) { store, metadata in
        if let version {
            precondition((21...25).contains(version))
            metadata.setUserVersion(version)
        }
        metadata.setMasterClientId(1234)
        for row in rows {
            store.set(PreferencesTable.tableSpec(35), key: key(row[0]), value: MemoryBuffer(data: bytes(row[1])))
        }
    }
}

private func openFixtureInspect(_ path: String, keys: [String]) -> [Any] {
    openFixtureRaw(path, readOnly: true, owner: false) { store, metadata in
        let preferences = PreferencesTable(valueBox: store, table: PreferencesTable.tableSpec(35), useCaches: false)
        return [metadata.userVersion().map { $0 as Any } ?? NSNull(), metadata.masterClientId(),
            metadata.messageCountersConverted(), metadata.mediaEncryptionKey() != nil,
            keys.map { observed(preferences.get(key: key($0))) }]
    }
}

private func openFixtureConnect(_ path: String, handle: String, mode: String, clock: Int32, generateMediaKey: Bool) -> [Any] {
    precondition(openFixtureClients[handle] == nil)
    let options: (main: Bool, temporary: Bool, readonly: Bool, copy: Bool, owner: Bool)
    switch mode {
    case "owner": options = (true, false, false, false, true)
    case "temporary": options = (false, true, false, false, false)
    case "reader": options = (false, true, true, false, false)
    case "copy": options = (true, false, false, true, false)
    default: fatalError("unknown Postbox open fixture mode")
    }
    if options.copy { _ = openFixtureTempBox }
    let previousDefault = MediaBox.encryptsNewMediaByDefault
    MediaBox.encryptsNewMediaByDefault = generateMediaKey
    defer { MediaBox.encryptsNewMediaByDefault = previousDefault }

    let progress = Atomic<[Float]>(value: [])
    let outcome: PostboxResult = first(openPostbox(basePath: path, seedConfiguration: seed,
        encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: clock,
        isMainProcess: options.main, isTemporary: options.temporary, isReadOnly: options.readonly,
        useCopy: options.copy, useCaches: false, removeDatabaseOnError: options.owner)
        |> mapToSignal { update -> Signal<PostboxResult, NoError> in
            switch update {
            case let .upgrading(value):
                _ = progress.modify { $0 + [value] }
                return .complete()
            case .error:
                return .single(.error)
            case let .postbox(postbox):
                return combineLatest(postbox.mediaBox.storageBox.totalSize(), postbox.mediaBox.cacheStorageBox.totalSize())
                    |> map { _ in .postbox(postbox) }
            }
        })
    switch outcome {
    case .error:
        return ["error", progress.swap([]), NSNull()]
    case let .postbox(postbox):
        openFixtureClients[handle] = OpenFixtureClient(postbox: postbox, readOnly: options.readonly)
        first(postbox.transaction { _ in () })
        return ["open", progress.swap([]), postbox.mediaBox.isEncryptionConfigured]
    case .upgrading:
        fatalError("progress is not a terminal startup state")
    }
}

private func openFixtureTransaction(_ client: OpenFixtureClient, actions: [[Any]]) -> [Any] {
    first(client.postbox.transaction { tx -> [Any] in
        var reads: [Any] = []
        for action in actions {
            func id() -> MessageId {
                MessageId(peerId: PeerId(42), namespace: 0, id: (action[1] as! NSNumber).int32Value)
            }
            switch action[0] as! String {
            case "get":
                reads.append(observed(tx.getPreferencesEntry(key: key(action[1] as! String))))
            case "put":
                precondition(!client.readOnly)
                tx.setPreferencesEntry(key: key(action[1] as! String),
                    value: (action[2] as? String).map { PreferencesEntry(data: bytes($0)) })
            case "pending":
                precondition(!client.readOnly)
                let message = StoreMessage(id: id(), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                    threadId: nil, timestamp: (action[2] as! NSNumber).int32Value, flags: [.Unsent, .Sending], tags: [],
                    globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "startup fixture", attributes: [], media: [])
                _ = tx.addMessages([message], location: .Random)
            case "message":
                let fields = tx.getMessage(id()).map { message -> [Any] in
                    [message.timestamp, message.flags.contains(.Unsent), message.flags.contains(.Sending), message.flags.contains(.Failed)]
                }
                reads.append(fields.map { $0 as Any } ?? NSNull())
            default:
                fatalError("unknown Postbox open fixture action")
            }
        }
        return reads
    })
}

func openProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "plain":
        let path = openFixturePath(op[2] as! String)
        precondition(!FileManager.default.fileExists(atPath: path + "/db/db_sqlite"))
        openFixtureRaw(path, readOnly: false, owner: true, plaintext: true) { store, metadata in
            metadata.setUserVersion(25)
            store.set(PreferencesTable.tableSpec(35), key: key("44"), value: MemoryBuffer(data: bytes("00ff10")))
        }
        return []
    case "seed":
        openFixtureMake(openFixturePath(op[2] as! String), version: (op[3] as? NSNumber)?.int32Value, rows: op[4] as! [[String]])
        return []
    case "inspect":
        return openFixtureInspect(openFixturePath(op[2] as! String), keys: op[3] as! [String])
    case "files":
        let path = openFixturePath(op[2] as! String)
        return ["", "/db", "/db/db_sqlite"].map { FileManager.default.fileExists(atPath: path + $0) }
    case "connect":
        return openFixtureConnect(openFixturePath(op[2] as! String), handle: op[3] as! String, mode: op[4] as! String,
            clock: (op[5] as! NSNumber).int32Value, generateMediaKey: (op[6] as! NSNumber).boolValue)
    case "disconnect":
        for name in op.dropFirst(2) { openFixtureClients.removeValue(forKey: name as! String) }
        Postbox.sharedQueue.sync {}
        return []
    case "tx":
        return openFixtureTransaction(openFixtureClients[op[2] as! String]!, actions: op.dropFirst(3).map { $0 as! [Any] })
    default:
        fatalError("unknown Postbox open fixture request")
    }
}
