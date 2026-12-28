import Foundation
@testable import Postbox
import SwiftSignalKit

private final class P3MinimalMedia: Media {
    static let register: Void = {
        declareEncodable(P3MinimalMedia.self, f: { P3MinimalMedia(decoder: $0) })
    }()

    let id: MediaId?
    let peerIds: [PeerId] = []

    init(id: MediaId? = nil) {
        self.id = id
    }

    init(decoder: PostboxDecoder) {
        self.id = nil
    }

    func encode(_ encoder: PostboxEncoder) {
    }

    func isEqual(to other: Media) -> Bool {
        return other is P3MinimalMedia
    }

    func isSemanticallyEqual(to other: Media) -> Bool {
        return other is P3MinimalMedia
    }
}

private final class P3MinimalResource: MediaResource {
    let id: MediaResourceId
    let size: Int64?

    init(id: String, size: Int64?) {
        self.id = MediaResourceId(id)
        self.size = size
    }

    func isEqual(to other: MediaResource) -> Bool {
        guard let other = other as? P3MinimalResource else {
            return false
        }
        return self.id == other.id && self.size == other.size
    }
}

private final class P3MinimalAttribute: MessageAttribute {
    static let register: Void = {
        declareEncodable(P3MinimalAttribute.self, f: { P3MinimalAttribute(decoder: $0) })
    }()

    init() {
    }

    init(decoder: PostboxDecoder) {
    }

    func encode(_ encoder: PostboxEncoder) {
    }
}

private final class P3MinimalPeer: Peer {
    static let register: Void = {
        declareEncodable(P3MinimalPeer.self, f: { P3MinimalPeer(decoder: $0) })
    }()

    let id: PeerId
    let indexName: PeerIndexNameRepresentation
    let associatedPeerId: PeerId?
    let notificationSettingsPeerId: PeerId? = nil
    let associatedMediaIds: [MediaId]? = nil
    let timeoutAttribute: UInt32? = nil

    init(id: PeerId, title: String, associatedPeerId: PeerId? = nil) {
        self.id = id
        self.indexName = .title(title: title, addressNames: [])
        self.associatedPeerId = associatedPeerId
    }

    init(decoder: PostboxDecoder) {
        self.id = PeerId(decoder.decodeInt64ForKey("i", orElse: 0))
        self.indexName = .title(title: decoder.decodeStringForKey("t", orElse: ""), addressNames: [])
        self.associatedPeerId = decoder.decodeOptionalInt64ForKey("a").map(PeerId.init)
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64(self.id.toInt64(), forKey: "i")
        encoder.encodeString(self.indexName.indexName(.firstNameFirst), forKey: "t")
        if let associatedPeerId = self.associatedPeerId {
            encoder.encodeInt64(associatedPeerId.toInt64(), forKey: "a")
        }
    }

    func isEqual(_ other: Peer) -> Bool {
        guard let other = other as? P3MinimalPeer else {
            return false
        }
        return self.id == other.id && self.indexName == other.indexName && self.associatedPeerId == other.associatedPeerId
    }
}

private final class P3OverridePeer: Peer {
    let id: PeerId
    let indexName: PeerIndexNameRepresentation
    let associatedPeerId: PeerId?
    let associatedPeerOverridesIdentity: Bool = true
    let notificationSettingsPeerId: PeerId? = nil
    let associatedMediaIds: [MediaId]? = nil
    let timeoutAttribute: UInt32? = nil

    init(id: PeerId, associatedPeerId: PeerId?) {
        self.id = id
        self.indexName = .title(title: "override", addressNames: [])
        self.associatedPeerId = associatedPeerId
    }

    init(decoder: PostboxDecoder) {
        self.id = PeerId(0)
        self.indexName = .title(title: "", addressNames: [])
        self.associatedPeerId = nil
    }

    func encode(_ encoder: PostboxEncoder) {
    }

    func isEqual(_ other: Peer) -> Bool {
        guard let other = other as? P3OverridePeer else {
            return false
        }
        return self.id == other.id && self.associatedPeerId == other.associatedPeerId
    }
}

private func p3MakeTempDir(_ name: String) -> String {
    let path = directory + "/p3api-\(name)-\(UUID().uuidString)"
    try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    return path
}

private func p3MappedFile() -> [Any] {
    let dir = p3MakeTempDir("mapped")
    defer { try? FileManager.default.removeItem(atPath: dir) }
    let filePath = dir + "/buf.bin"

    let initialSize: Int
    let afterGrowSize: Int
    let sameSize: Int
    let fullRead1: String
    let sliceRead: String
    let afterPatchRead: String
    let afterClearRead: String
    let afterShrinkSize: Int
    let afterShrinkRead: String

    do {
        let mapped = MappedFile(path: filePath)
        initialSize = mapped.size
        mapped.size = 16
        afterGrowSize = mapped.size
        mapped.size = 16
        sameSize = mapped.size

        let payload: [UInt8] = [0x10, 0x21, 0x32, 0x43, 0x54, 0x65, 0x76, 0x87,
                                0x98, 0xa9, 0xba, 0xcb, 0xdc, 0xed, 0xfe, 0x0f]
        payload.withUnsafeBytes { raw in
            mapped.write(at: 0..<16, from: raw.baseAddress!)
        }
        mapped.synchronize()

        var fullBuf = [UInt8](repeating: 0, count: 16)
        fullBuf.withUnsafeMutableBytes { raw in
            mapped.read(at: 0..<16, to: raw.baseAddress!)
        }
        fullRead1 = hex(Data(fullBuf))

        var sliceBuf = [UInt8](repeating: 0, count: 4)
        sliceBuf.withUnsafeMutableBytes { raw in
            mapped.read(at: 4..<8, to: raw.baseAddress!)
        }
        sliceRead = hex(Data(sliceBuf))

        let patch: [UInt8] = [0xaa, 0xbb, 0xcc, 0xdd]
        patch.withUnsafeBytes { raw in
            mapped.write(at: 4..<8, from: raw.baseAddress!)
        }
        mapped.synchronize()

        var patchedBuf = [UInt8](repeating: 0, count: 16)
        patchedBuf.withUnsafeMutableBytes { raw in
            mapped.read(at: 0..<16, to: raw.baseAddress!)
        }
        afterPatchRead = hex(Data(patchedBuf))

        mapped.clear()
        var clearedBuf = [UInt8](repeating: 0xff, count: 16)
        clearedBuf.withUnsafeMutableBytes { raw in
            mapped.read(at: 0..<16, to: raw.baseAddress!)
        }
        afterClearRead = hex(Data(clearedBuf))

        let persisted: [UInt8] = [0xde, 0xad, 0xbe, 0xef, 0x01, 0x02, 0x03, 0x04]
        persisted.withUnsafeBytes { raw in
            mapped.write(at: 0..<8, from: raw.baseAddress!)
        }
        mapped.size = 8
        afterShrinkSize = mapped.size
        mapped.synchronize()

        var shrinkBuf = [UInt8](repeating: 0, count: 8)
        shrinkBuf.withUnsafeMutableBytes { raw in
            mapped.read(at: 0..<8, to: raw.baseAddress!)
        }
        afterShrinkRead = hex(Data(shrinkBuf))
    }

    let reopened = MappedFile(path: filePath)
    let reopenedSize = reopened.size
    var reopenBuf = [UInt8](repeating: 0, count: 8)
    reopenBuf.withUnsafeMutableBytes { raw in
        reopened.read(at: 0..<8, to: raw.baseAddress!)
    }
    let reopenedRead = hex(Data(reopenBuf))

    return [
        initialSize,
        afterGrowSize,
        sameSize,
        fullRead1,
        sliceRead,
        afterPatchRead,
        afterClearRead,
        afterShrinkSize,
        afterShrinkRead,
        reopenedSize,
        reopenedRead
    ]
}

private func p3SqliteBlobIO() -> [Any] {
    let dir = p3MakeTempDir("blobio")
    defer { try? FileManager.default.removeItem(atPath: dir) }
    let queue = Queue(name: "p3api.blobio")
    let table = ValueBoxTable(id: 501, keyType: .binary, compactValuesOnCreation: false)
    let k = key("a1b2")

    var readFull = ""
    var readSlice = ""
    var readLen = -1
    var rwBefore = ""
    var rwAfter = ""
    var getAfter = ""
    var missingCalled = false
    var reopenedValue = ""

    queue.sync {
        let store = SqliteValueBox(
            basePath: dir,
            queue: queue,
            isTemporary: false,
            isReadOnly: false,
            useCaches: false,
            removeDatabaseOnError: false,
            encryptionParameters: nil,
            upgradeProgress: { _ in }
        )!
        store.begin()
        store.set(table, key: k, value: MemoryBuffer(data: bytes("0102030405060708")))
        store.commit()

        store.read(table, key: k) { length, readAt in
            readLen = length
            var full = [UInt8](repeating: 0, count: length)
            full.withUnsafeMutableBytes { raw in
                readAt(raw.baseAddress!, 0, length)
            }
            readFull = hex(Data(full))

            var slice = [UInt8](repeating: 0, count: 4)
            slice.withUnsafeMutableBytes { raw in
                readAt(raw.baseAddress!, 2, 4)
            }
            readSlice = hex(Data(slice))
        }

        store.read(table, key: key("ffff")) { _, _ in
            missingCalled = true
        }

        store.begin()
        store.readWrite(table, key: k) { length, readAt, writeAt in
            var before = [UInt8](repeating: 0, count: length)
            before.withUnsafeMutableBytes { raw in
                readAt(raw.baseAddress!, 0, length)
            }
            rwBefore = hex(Data(before))

            let patch: [UInt8] = [0xaa, 0xbb, 0xcc]
            patch.withUnsafeBytes { raw in
                writeAt(raw.baseAddress!, 2, patch.count)
            }

            var after = [UInt8](repeating: 0, count: length)
            after.withUnsafeMutableBytes { raw in
                readAt(raw.baseAddress!, 0, length)
            }
            rwAfter = hex(Data(after))
        }
        store.commit()

        getAfter = hex(store.get(table, key: k)!.makeData())
        store.internalClose()
    }

    queue.sync {
        let reopened = SqliteValueBox(
            basePath: dir,
            queue: queue,
            isTemporary: false,
            isReadOnly: false,
            useCaches: false,
            removeDatabaseOnError: false,
            encryptionParameters: nil,
            upgradeProgress: { _ in }
        )!
        reopenedValue = hex(reopened.get(table, key: k)!.makeData())
        reopened.internalClose()
    }

    return [readLen, readFull, readSlice, missingCalled, rwBefore, rwAfter, getAfter, reopenedValue]
}

private func p3DatabaseSurface() -> [Any] {
    let dir = p3MakeTempDir("dbsurf")
    defer { try? FileManager.default.removeItem(atPath: dir) }

    let openDirCode: Int32
    let openDirIsFailure: Bool
    switch Database.open(dir, readOnly: false) {
    case .success:
        openDirIsFailure = false
        openDirCode = 0
    case let .failure(err):
        openDirIsFailure = true
        openDirCode = err.code
    }

    let initNil = (Database(dir, readOnly: false) == nil)
    let memOk: Bool
    let createOk: Bool
    let insertOk: Bool
    let badSqlOk: Bool
    let databaseError: Any

    switch Database.open(":memory:", readOnly: false) {
    case let .success(db):
        memOk = true
        createOk = db.execute("CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)")
        insertOk = db.execute("INSERT INTO t VALUES (1, 'ok')")
        badSqlOk = db.execute("SELECT * FROM nonexistent_table_xyz")
        databaseError = db.currentError() as Any
    case .failure:
        memOk = false
        createOk = false
        insertOk = false
        badSqlOk = false
        databaseError = NSNull()
    }

    let fileDbPath = dir + "/plain.sqlite"
    let fileInitOk = (Database(fileDbPath, readOnly: false) != nil)

    return [openDirIsFailure, openDirCode, initNil, memOk, createOk, insertOk, badSqlOk, databaseError, fileInitOk]
}

private func p3ValueBoxKey() -> [Any] {
    let k1 = ValueBoxKey(length: 8)
    let head: [UInt8] = [0x01, 0x02, 0x03, 0x04]
    let tail: [UInt8] = [0x05, 0x06, 0x07, 0x08]
    head.withUnsafeBytes { k1.setBytes(0, value: $0) }
    tail.withUnsafeBytes { k1.setBytes(4, value: $0) }

    let k2 = ValueBoxKey(length: 8)
    head.withUnsafeBytes { k2.setBytes(0, value: $0) }
    let tail2: [UInt8] = [0x05, 0x06, 0x07, 0x09]
    tail2.withUnsafeBytes { k2.setBytes(4, value: $0) }

    let k1Copy = ValueBoxKey(MemoryBuffer(data: k1.getData(0, length: 8)))
    let set: Set<ValueBoxKey> = [k1, k1Copy, k2]

    let keyTypes: [ValueBoxKeyType] = [.binary, .int64]
    let typeNames = keyTypes.map { t -> String in
        switch t {
        case .binary: return "binary"
        case .int64: return "int64"
        }
    }

    return [
        hex(k1.getData(0, length: 8)),
        k1.getInt32(0),
        k1.getInt32(4),
        k1 == k1Copy,
        k1 < k2,
        k2 < k1,
        set.count,
        k1.description,
        hex(k1.reversed.getData(0, length: 8)),
        hex(k1.successor.getData(0, length: k1.successor.length)),
        hex(k2.predecessor.getData(0, length: k2.predecessor.length)),
        typeNames
    ]
}

private func p3CodingSurface() -> [Any] {
    let emptyBuf = MemoryBuffer()
    var emptyCount = -1
    emptyBuf.withRawBufferPointer { raw in
        emptyCount = raw.count
    }

    let filledBuf = MemoryBuffer(data: bytes("deadbeef"))
    var filledHex = ""
    filledBuf.withRawBufferPointer { raw in
        filledHex = hex(Data(raw))
    }

    let encoder = PostboxEncoder()
    encoder.encodeKey("k")
    let rawKeyHex = hex(encoder.makeData())
    encoder.reset()
    encoder.encodeInt32(42, forKey: "n")
    let sharedLenBefore = encoder.sharedWriteBuffer.length
    encoder.sharedWriteBuffer.reset()
    let sharedLenAfter = encoder.sharedWriteBuffer.length

    let adaptedEnc = AdaptedPostboxEncoder()
    let adaptedDec = AdaptedPostboxDecoder()
    let jsonEnc = JSONEncoder()
    let jsonDec = JSONDecoder()

    let collectionId = ItemCollectionId(namespace: 3, id: 99)
    let mediaId = MediaId(namespace: 2, id: 777)
    let peerId = PeerId(namespace: ._internalFromInt32Value(1), id: ._internalFromInt64Value(555))
    let msgId = MessageId(peerId: peerId, namespace: 0, id: 123)
    let msgIdx = MessageIndex(id: msgId, timestamp: 1700000000)
    let storyId = StoryId(peerId: peerId, id: 9)
    let ifaceState = StoredPeerChatInterfaceState(overrideChatTimestamp: 456, historyScrollMessageIndex: msgIdx, associatedMessageIds: [], data: bytes("cafe"))
    let threadIdx = StoredPeerThreadCombinedState.Index(timestamp: 100, threadId: 7, messageId: 12)
    let threadIdx2 = StoredPeerThreadCombinedState.Index(timestamp: 100, threadId: 7, messageId: 13)
    let threadState = StoredPeerThreadCombinedState(data: CodableEntry(data: bytes("0102")), validIndexBoundary: threadIdx)

    func roundTrip<T: Codable>(_ value: T, _ fields: (T) -> Any) -> [Any] {
        [fields(try! adaptedDec.decode(T.self, from: adaptedEnc.encode(value))),
         fields(try! jsonDec.decode(T.self, from: jsonEnc.encode(value)))]
    }

    func peerFields(_ value: PeerId) -> [Any] { [value.namespace._internalGetInt32Value(), value.id._internalGetInt64Value()] }
    func messageFields(_ value: MessageId) -> [Any] { [peerFields(value.peerId), value.namespace, value.id] }
    func indexFields(_ value: MessageIndex) -> [Any] { [messageFields(value.id), value.timestamp] }
    func threadFields(_ value: StoredPeerThreadCombinedState.Index) -> [Any] { [value.timestamp, value.threadId, value.messageId] }

    struct P3RawEncWrap: Encodable {
        let obj: AdaptedPostboxEncoder.RawObjectData
    }
    struct P3RawDecWrap: Decodable {
        let obj: AdaptedPostboxDecoder.RawObjectData
    }
    let rawEncObj = AdaptedPostboxEncoder.RawObjectData(typeHash: 12345, data: bytes("010203"))
    let rawEncData = try! adaptedEnc.encode(P3RawEncWrap(obj: rawEncObj))
    let rawDecWrap = try! adaptedDec.decode(P3RawDecWrap.self, from: rawEncData)
    let rawDecObj = rawDecWrap.obj
    let rawDecInit = AdaptedPostboxDecoder.RawObjectData(data: bytes("0405"), typeHash: 77)

    return [
        emptyCount,
        filledHex,
        filledBuf.description,
        rawKeyHex,
        sharedLenBefore,
        sharedLenAfter,
        roundTrip(collectionId) { [$0.namespace, $0.id] as [Any] },
        roundTrip(mediaId) { [$0.namespace, $0.id] as [Any] },
        roundTrip(peerId, peerFields),
        try! jsonDec.decode(PeerId.Namespace.self, from: jsonEnc.encode(peerId.namespace))._internalGetInt32Value(),
        roundTrip(peerId.id) { $0._internalGetInt64Value() },
        roundTrip(msgId, messageFields),
        roundTrip(msgIdx, indexFields),
        roundTrip(storyId) { [peerFields($0.peerId), $0.id] as [Any] },
        roundTrip(ifaceState) {
            [$0.overrideChatTimestamp.map { $0 as Any } ?? NSNull(),
             $0.historyScrollMessageIndex.map { indexFields($0) as Any } ?? NSNull(),
             $0.associatedMessageIds.map(messageFields),
             $0.data.map { hex($0) as Any } ?? NSNull()] as [Any]
        },
        roundTrip(threadIdx, threadFields),
        roundTrip(threadState) { [hex($0.data.data), $0.validIndexBoundary.map { threadFields($0) as Any } ?? NSNull()] as [Any] },
        threadIdx < threadIdx2,
        [rawDecObj.typeHash, hex(rawDecObj.data)] as [Any],
        [rawDecInit.typeHash, hex(rawDecInit.data)] as [Any]
    ]
}

private func p3StorageBoxSurface() -> [Any] {
    let dir = p3MakeTempDir("storagebox")
    defer { try? FileManager.default.removeItem(atPath: dir) }

    var hookCalls: [Int64] = []
    let previousHook = storageBoxDebugFunc
    storageBoxDebugFunc = { value in hookCalls.append(value) }
    defer { storageBoxDebugFunc = previousHook }

    let sbox = StorageBox(logger: StorageBox.Logger(impl: { _ in }), basePath: dir, isMainProcess: true)
    let id1 = Data("res-one".utf8)
    let id2 = Data("res-two".utf8)
    let id3 = Data("res-three".utf8)

    let ref1 = StorageBox.Reference(peerId: 100, messageNamespace: 0, messageId: 1)
    sbox.add(reference: ref1, to: id1, contentType: 2)
    sbox.update(id: id1, size: 512)

    let sem = DispatchSemaphore(value: 0)
    var addedCount1 = -1
    sbox.addEmptyReferencesIfNotReferenced(
        ids: [(id: id1, size: 999), (id: id2, size: 256), (id: id3, size: 128)],
        contentType: 4,
        completion: { count in
            addedCount1 = count
            sem.signal()
        }
    )
    precondition(sem.wait(timeout: .now() + 10) == .success)

    var addedCount2 = -1
    sbox.addEmptyReferencesIfNotReferenced(
        ids: [(id: id2, size: 256)],
        contentType: 4,
        completion: { count in
            addedCount2 = count
            sem.signal()
        }
    )
    precondition(sem.wait(timeout: .now() + 10) == .success)

    let allEntries: [StorageBox.Entry] = first(sbox.all()).sorted { $0.id.lexicographicallyPrecedes($1.id) }
    let entrySummary = allEntries.map { [String(decoding: $0.id, as: UTF8.self), $0.references.map { Int($0.peerId) }] as [Any] }
    let gotEntries: [StorageBox.Entry] = first(sbox.get(ids: [id1, id2, id3])).sorted { $0.id.lexicographicallyPrecedes($1.id) }
    let gotSummary = gotEntries.map { [String(decoding: $0.id, as: UTF8.self), $0.references.map { Int($0.peerId) }] as [Any] }
    let stats: StorageBox.AllStats = first(sbox.getAllStats())
    let totalTypes = stats.total.contentTypes.keys.sorted().map { k -> [Any] in
        let ct: StorageBox.Stats.ContentTypeStats = stats.total.contentTypes[k]!
        return [Int(k), Int(ct.size), ct.messages.count]
    }
    let totalBytes: Int64 = first(sbox.totalSize())

    let h1 = HashId(data: Data(repeating: 0xab, count: 16))
    let h2 = HashId(data: Data(repeating: 0xab, count: 16))
    let h3 = HashId(data: Data(repeating: 0xcd, count: 16))
    let hashSet: Set<HashId> = [h1, h2, h3]

    storageBoxDebugFunc?(42)

    return [
        addedCount1,
        addedCount2,
        entrySummary,
        gotSummary,
        totalTypes,
        Int(totalBytes),
        h1 == h2,
        h1 != h3,
        hashSet.count,
        hookCalls.map { Int($0) }
    ]
}

private func p3MediaBoxSurface() -> [Any] {
    let dir = p3MakeTempDir("mediabox")
    defer { try? FileManager.default.removeItem(atPath: dir) }

    let key = MediaBoxEncryptionKey(id: 7, key: Data(repeating: 0x33, count: 32))!
    let cipher = MediaBoxFileCipher(key: key)
    let (_, keystream) = cipher.makeHeader()

    var zeroBuf: [UInt8] = [0x11]
    let zeroApplyOk = zeroBuf.withUnsafeMutableBytes { raw in
        keystream.apply(raw.baseAddress!, count: 0, at: 0)
    }
    let negApplyOk = zeroBuf.withUnsafeMutableBytes { raw in
        keystream.apply(raw.baseAddress!, count: 1, at: -1)
    }
    var emptyData = Data()
    let emptyDataOk = keystream.apply(&emptyData, at: 0)

    let original = Data("Hello Postbox Keystream Offset Test!".utf8)
    var transformed = original
    let encOk = keystream.apply(&transformed, at: 19)
    let encryptedHex = hex(transformed)
    let decOk = keystream.apply(&transformed, at: 19)

    let plainPath = dir + "/sample.dat"
    try! original.write(to: URL(fileURLWithPath: plainPath))
    let completeData = MediaResourceData(path: plainPath, offset: 0, size: Int64(original.count), complete: true)
    let partialData = MediaResourceData(path: plainPath, offset: 6, size: 7, complete: false)
    let exportPath = dir + "/exported.dat"
    let exportOk = completeData.export(to: exportPath)
    let exportedBytes = try! Data(contentsOf: URL(fileURLWithPath: exportPath))
    let sharedLease = completeData.lease(fileName: "sample.dat")
    sharedLease?.release()
    let localLeaseStore = MediaBoxPlaintextLeaseStore(rootPath: dir + "/leases")
    let localLease = localLeaseStore.lease(sourcePath: plainPath, fileName: "sample.dat")
    let lease = localLease.map { [$0.path, FileManager.default.fileExists(atPath: $0.path)] as [Any] }
    localLease?.release()

    let res: MediaResource = P3MinimalResource(id: "r1", size: 10)
    let media: Media = P3MinimalMedia()

    let rangeModes: [ResourceDataRangeMode] = [.complete, .incremental, .partial]
    let fetchSources: [FetchResourceSourceType] = [.local, .remote]
    let fetchErrors: [FetchResourceError] = [.generic]
    let fmModes: [MediaBoxFileManager.Mode] = [.read, .readwrite]
    let fmErrors: [MediaBoxFileManager.AccessError] = [.generic]

    return [
        zeroApplyOk,
        negApplyOk,
        emptyDataOk,
        encOk,
        encryptedHex,
        decOk,
        hex(transformed),
        MediaBox.migrationDelay,
        completeData.reader() != nil,
        completeData.read().map { hex($0) as Any } ?? NSNull(),
        String(decoding: partialData.read() ?? Data(), as: UTF8.self),
        completeData.isEncrypted,
        exportOk,
        hex(exportedBytes),
        lease.map { $0 as Any } ?? NSNull(),
        res.streamable,
        Int(res.headerSize),
        media.storyIds.isEmpty,
        media.mediaIds.isEmpty,
        media.isLikelyToBeUpdated(),
        media.preventsAutomaticMessageSendingFailure(),
        media.indexableText == nil,
        rangeModes.count,
        fetchSources.count,
        fetchErrors.count,
        fmModes.count,
        fmErrors.count
    ]
}

private func p3PostboxMessageAtId() -> [Any] {
    let peer = PeerId(9801)
    let validId = MessageId(peerId: peer, namespace: 0, id: 10)
    let missingId = MessageId(peerId: peer, namespace: 0, id: 99)
    let staleId = MessageId(peerId: peer, namespace: 0, id: 20)

    first(box.transaction { tx -> Void in
        tx.updatePeersInternal([FixturePeer(id: peer, title: "p3-msg")]) { _, new in new }
        let m1 = StoreMessage(
            id: validId, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
            timestamp: 100, flags: [], tags: [], globalTags: [], localTags: [],
            forwardInfo: nil, authorId: peer, text: "valid-msg", attributes: [], media: []
        )
        let m2 = StoreMessage(
            id: staleId, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
            timestamp: 200, flags: [], tags: [], globalTags: [], localTags: [],
            forwardInfo: nil, authorId: peer, text: "stale-msg", attributes: [], media: []
        )
        _ = tx.addMessages([m1, m2], location: .Random)
    })

    let foundBefore = first(box.messageAtId(validId))?.text ?? ""
    let missingRead = (first(box.messageAtId(missingId)) == nil)

    first(box.transaction { tx -> Void in
        let db = tx.postboxImpl!
        let staleKey = ValueBoxKey(length: 8 + 4 + 4 + 4)
        staleKey.setInt64(0, value: staleId.peerId.toInt64())
        staleKey.setInt32(8, value: staleId.namespace)
        staleKey.setInt32(12, value: 200)
        staleKey.setInt32(16, value: staleId.id)
        db.messageHistoryTable.valueBox.remove(
            db.messageHistoryTable.table,
            key: staleKey,
            secure: false
        )
    })

    let staleRead = (first(box.messageAtId(staleId)) == nil)
    let lifetime = Transaction.recentlyDeletedMessagesLifetime

    return [foundBefore, missingRead, staleRead, Int(lifetime)]
}

private func p3MessageTypesAndIterators() -> [Any] {
    let peerId = PeerId(namespace: ._internalFromInt32Value(1), id: ._internalFromInt64Value(42))
    let mid = MessageId(peerId: peerId, namespace: 2, id: 77)
    var encoded = Data()
    mid.encodeToData(&encoded)
    let arrEncoded = MessageId.encodeArrayToData([mid])

    let mTags = MessageTags(rawValue: (1 << 0) | (1 << 3) | (1 << 10))
    let mIter = Array(mTags).map { Int($0.rawValue) }
    let mEmptyIter = Array(MessageTags()).map { Int($0.rawValue) }

    let gTags = GlobalMessageTags(rawValue: (1 << 1) | (1 << 5))
    let gIter = Array(gTags).map { Int($0.rawValue) }

    let lTags = LocalMessageTags(rawValue: (1 << 0) | (1 << 2))
    let lIter = Array(lTags).map { Int($0.rawValue) }

    let flags: [UInt32] = [
        MessageFlags.CanBeGroupedIntoFeed.rawValue,
        MessageFlags.WasScheduled.rawValue,
        MessageFlags.CountedAsIncoming.rawValue,
        MessageFlags.IsForumTopic.rawValue,
        MessageFlags.ReactionsArePossible.rawValue,
        MessageFlags.IsIncomingMask.rawValue
    ]
    let storeFlags: [UInt32] = [
        StoreMessageFlags.CanBeGroupedIntoFeed.rawValue,
        StoreMessageFlags.WasScheduled.rawValue,
        StoreMessageFlags.CountedAsIncoming.rawValue,
        StoreMessageFlags.IsForumTopic.rawValue,
        StoreMessageFlags.ReactionsArePossible.rawValue,
        StoreMessageFlags.IsIncomingMask.rawValue
    ]
    let fwdFlags = MessageForwardInfo.Flags(rawValue: 1)
    let orderStats = MessageHistoryViewOrderStatistics(rawValue: 1)

    let attr: MessageAttribute = P3MinimalAttribute()

    return [
        encoded.count,
        hex(encoded),
        arrEncoded.count,
        MessageTags.All.rawValue,
        mIter,
        mEmptyIter,
        gIter,
        lIter,
        flags.map { Int($0) },
        storeFlags.map { Int($0) },
        Int(fwdFlags.rawValue),
        Int(orderStats.rawValue),
        attr.associatedPeerIds.isEmpty,
        attr.associatedMessageIds.isEmpty,
        attr.associatedMediaIds.isEmpty,
        attr.automaticTimestampBasedAttribute == nil,
        attr.associatedStoryIds.isEmpty
    ]
}

private func p3ChatListFilterAndLocation() -> [Any] {
    let pPinned = P3MinimalPeer(id: PeerId(1), title: "pinned")
    let pExcluded = P3MinimalPeer(id: PeerId(2), title: "excluded")
    let pIncluded = P3MinimalPeer(id: PeerId(3), title: "included")
    let pRegular = P3MinimalPeer(id: PeerId(4), title: "regular")
    let pOverrideExcluded = P3OverridePeer(id: PeerId(5), associatedPeerId: PeerId(2))
    let pOverrideIncluded = P3OverridePeer(id: PeerId(6), associatedPeerId: PeerId(3))

    let archive = PeerGroupId(rawValue: 1)
    let extraGroup = PeerGroupId(rawValue: 2)

    let pred = ChatListFilterPredicate(
        includePeerIds: [PeerId(3)],
        excludePeerIds: [PeerId(2)],
        pinnedPeerIds: [PeerId(1)],
        messageCounterKind: nil,
        includeAdditionalPeerGroupIds: [extraGroup],
        include: { _, isRemoved, isUnread, isContact, counterResult in
            return !isRemoved && (isUnread || isContact || (counterResult == true))
        }
    )

    let rPinned = pred.includes(peer: pPinned, groupId: .root, isRemovedFromTotalUnreadCount: false, isUnread: true, isContact: true, messageCounterResult: true)
    let rExcluded = pred.includes(peer: pExcluded, groupId: .root, isRemovedFromTotalUnreadCount: false, isUnread: true, isContact: true, messageCounterResult: true)
    let rOverrideExcluded = pred.includes(peer: pOverrideExcluded, groupId: .root, isRemovedFromTotalUnreadCount: false, isUnread: true, isContact: true, messageCounterResult: true)
    let rIncluded = pred.includes(peer: pIncluded, groupId: archive, isRemovedFromTotalUnreadCount: true, isUnread: false, isContact: false, messageCounterResult: false)
    let rOverrideIncluded = pred.includes(peer: pOverrideIncluded, groupId: archive, isRemovedFromTotalUnreadCount: true, isUnread: false, isContact: false, messageCounterResult: false)
    let rDisallowedGroup = pred.includes(peer: pRegular, groupId: archive, isRemovedFromTotalUnreadCount: false, isUnread: true, isContact: true, messageCounterResult: true)
    let rAllowedGroup = pred.includes(peer: pRegular, groupId: extraGroup, isRemovedFromTotalUnreadCount: false, isUnread: true, isContact: false, messageCounterResult: nil)
    let rRootReject = pred.includes(peer: pRegular, groupId: .root, isRemovedFromTotalUnreadCount: true, isUnread: true, isContact: true, messageCounterResult: true)
    let rRootAccept = pred.includes(peer: pRegular, groupId: .root, isRemovedFromTotalUnreadCount: false, isUnread: false, isContact: true, messageCounterResult: nil)

    let pinLo = ChatListIndex.pinnedLowerBound
    let pinTop = ChatListIndex(pinningIndex: 0, messageIndex: MessageIndex.absoluteUpperBound())
    let unpinned = ChatListIndex(pinningIndex: nil, messageIndex: MessageIndex.absoluteUpperBound())

    let locPeer = ChatLocationInput.peer(peerId: PeerId(10), threadId: 77)
    let locThread = ChatLocationInput.thread(peerId: PeerId(11), threadId: 88, data: .complete())
    let locCustom = ChatLocationInput.customChatContents
    let resolved: ResolvedChatLocationInput = .peer(peerId: PeerId(10), threadId: 77)
    let nsEntry: ChatListNamespaceEntry = .hole(MessageIndex.absoluteLowerBound())
    let readState = ChatListViewReadState(state: CombinedPeerReadState(states: []), isMuted: true)

    let resolvedIsPeer: Bool
    if case .peer = resolved { resolvedIsPeer = true } else { resolvedIsPeer = false }
    let nsIsHole: Bool
    if case .hole = nsEntry { nsIsHole = true } else { nsIsHole = false }

    return [
        rPinned,
        rExcluded,
        rOverrideExcluded,
        rIncluded,
        rOverrideIncluded,
        rDisallowedGroup,
        rAllowedGroup,
        rRootReject,
        rRootAccept,
        Int(pinLo.pinningIndex!),
        unpinned < pinLo,
        pinLo < pinTop,
        locPeer.peerId?.toInt64() as Any,
        locPeer.threadId as Any,
        locThread.peerId?.toInt64() as Any,
        locThread.threadId as Any,
        locCustom.peerId == nil,
        locCustom.threadId == nil,
        resolvedIsPeer,
        nsIsHole,
        readState.isMuted
    ]
}

private func p3PeerExtensionsAndSubPeers() -> [Any] {
    let basePeer: Peer = P3MinimalPeer(id: PeerId(7001), title: "base")
    let counterTags = PeerSummaryCounterTags(rawValue: (1 << 0) | (1 << 2) | (1 << 4))
    let counterIter = Array(counterTags).map { Int($0.rawValue) }
    let counterEmpty = Array(PeerSummaryCounterTags()).map { Int($0.rawValue) }

    let person = PeerIndexNameRepresentation.personName(first: "Ada", last: "Lovelace", addressNames: ["ada"], phoneNumber: "123")
    let firstFirst = person.indexName(.firstNameFirst)
    let lastFirst = person.indexName(.lastNameFirst)

    let tokNone = stringIndexTokens("Hello World", transliteration: .none).count
    let tokCombined = stringIndexTokens("Привет", transliteration: .combined).count
    let tokTrans = stringIndexTokens("Привет", transliteration: .transliterated).count

    let owner = PeerId(7100)
    let sub = PeerId(7101)
    first(box.transaction { tx -> Void in
        tx.updatePeersInternal([
            FixturePeer(id: owner, title: "owner", associatedPeerId: sub),
            FixturePeer(id: sub, title: "sub")
        ]) { _, new in new }
    })

    let combinedWithSub = first(box.combinedView(keys: [.peer(peerId: owner, components: [.subPeers])]))
    let viewWithSub = combinedWithSub.views[.peer(peerId: owner, components: [.subPeers])] as! PeerView
    let viewWithoutSub: PeerView = first(box.peerView(id: owner))

    return [
        basePeer.additionalAssociatedPeerId == nil,
        basePeer.associatedPeerOverridesIdentity,
        basePeer.containerPeerId == nil,
        counterIter,
        counterEmpty,
        firstFirst,
        lastFirst,
        tokNone,
        tokCombined >= 1,
        tokTrans >= 1,
        viewWithSub.peers[sub] != nil,
        viewWithoutSub.peers[owner] != nil
    ]
}

private func p3SimpleCollections() -> [Any] {
    var dict = SimpleDictionary<String, Int>()
    let emptyStart = dict.isEmpty
    dict["a"] = 1
    dict["b"] = 2
    dict["c"] = 3
    dict["b"] = 20
    let countAfterInsert = dict.count
    let getB = dict["b"] ?? -1
    let getMissing = dict["z"] == nil

    var iterated: [[Any]] = []
    for (k, v) in dict {
        iterated.append([k, v])
    }

    let filteredNone = dict.filteredOut(keysIn: ["nope"]) == nil
    let filteredSome = dict.filteredOut(keysIn: ["b"])!
    let filteredIter = Array(filteredSome).map { [$0.0, $0.1] as [Any] }

    dict["b"] = nil
    let removedB = (dict["b"] == nil)
    let eqSame = dict.isEqual(other: filteredSome, with: ==)

    let dictFromMap = SimpleDictionary(["a": 1, "c": 30])
    let eqDiffVal = dict.isEqual(other: dictFromMap, with: ==)
    let eqDiffCount = dict.isEqual(other: SimpleDictionary(["a": 1]), with: ==)
    let eqDiffKey = dict.isEqual(other: SimpleDictionary(["a": 1, "x": 3]), with: ==)

    var s = SimpleSet<Int>()
    let setEmptyContains = s.contains(1)
    s.insert(1)
    s.insert(2)
    s.insert(1)
    let setHas1 = s.contains(1)
    let setHas2 = s.contains(2)
    let setHas3 = s.contains(3)

    return [
        emptyStart,
        countAfterInsert,
        getB,
        getMissing,
        iterated,
        filteredNone,
        filteredIter,
        removedB,
        eqSame,
        eqDiffVal,
        eqDiffCount,
        eqDiffKey,
        setEmptyContains,
        setHas1,
        setHas2,
        setHas3
    ]
}

private func p3DescriptionsExtensionsAndViews() -> [Any] {
    let peerId = PeerId(namespace: ._internalFromInt32Value(0), id: ._internalFromInt64Value(50))
    let msgId = MessageId(peerId: peerId, namespace: 0, id: 5)
    let msgIdx = MessageIndex(id: msgId, timestamp: 1234)
    let mediaId = MediaId(namespace: 1, id: 9)
    let memBuf = MemoryBuffer(data: bytes("0a0b"))
    let vbKey = ValueBoxKey(memBuf)

    let chatHole = ChatListHole(index: msgIdx)
    let holeSpace = MessageHistoryHoleSpace.tag(MessageTags(rawValue: 4))
    let holeOpSpaceFromEverywhere = MessageHistoryHoleOperationSpace(.everywhere)
    let holeOpSpaceFromTag = MessageHistoryHoleOperationSpace(holeSpace)
    let peerHole = MessageHistoryViewPeerHole(peerId: peerId, namespace: 0, threadId: 7)
    let viewHole = MessageHistoryViewHole.peer(peerHole)
    let relDir = MessageHistoryViewRelativeHoleDirection.aroundId(msgId)
    let holesViewEntry = MessageHistoryHolesViewEntry(hole: viewHole, direction: relDir, space: holeOpSpaceFromTag, count: 10, userId: 99)
    let tagSummary = MessageHistoryTagNamespaceSummary(version: 1, count: 3, range: MessageHistoryTagNamespaceCountValidityRange(maxId: 50))
    let interestHole = MessageOfInterestHole(hole: viewHole, direction: relDir)
    let readState = PeerReadState.idBased(maxIncomingReadId: 10, maxOutgoingReadId: 8, maxKnownId: 12, count: 2, markedUnread: false)
    let tsAttrEntry = TimestampBasedMessageAttributesEntry(tag: 1, timestamp: 500, messageId: msgId)

    let descriptions: [String] = [
        chatHole.description,
        memBuf.description,
        mediaId.description,
        msgId.description,
        holeSpace.description,
        holeOpSpaceFromEverywhere.description,
        holeOpSpaceFromTag.description,
        holesViewEntry.description,
        tagSummary.description,
        peerHole.description,
        viewHole.description,
        relDir.description,
        interestHole.description,
        peerId.description,
        peerId.namespace.description,
        readState.description,
        tsAttrEntry.description,
        vbKey.description
    ]

    let prefEntry = PreferencesEntry(data: bytes("01"))
    let prefResourcesEmpty = prefEntry.relatedResources.isEmpty

    let lowDiskReason = SqliteValueBox.lowDiskSpaceFailureReason

    let tempDir = p3MakeTempDir("tempbox")
    defer { try? FileManager.default.removeItem(atPath: tempDir) }
    TempBox.initializeShared(basePath: tempDir, processType: "p3", launchSpecificId: 1)
    let tbDir: TempBoxDirectory = TempBox.shared.tempDirectory()
    let tbDirExists = FileManager.default.fileExists(atPath: tbDir.path)
    TempBox.shared.dispose(tbDir)

    let contactIdsView: ContactPeerIdsView = first(box.contactPeerIdsView())
    let failedView: FailedMessageIdsView = first(box.failedMessageIdsView(peerId: peerId))
    let unsentView: UnsentMessageIdsView = first(box.unsentMessageIdsView())
    let stateView: PostboxStateView = first(box.stateView())
    let syncReadView: SynchronizePeerReadStatesView = first(box.synchronizePeerReadStatesView())
    let chatHolesView: ChatListHolesView = first(box.chatListHolesView())
    let forumHolesView: ForumTopicListHolesView = first(box.forumTopicListHolesView())
    let combinedViews = first(box.combinedView(keys: [
        .messageOfInterestHole(location: .peer(peerId: peerId, threadId: nil), namespace: 0, count: 10),
        .basicPeer(peerId),
        .storiesState(key: PostboxStoryStatesKey.local)
    ]))
    let msgView: MessageView = first(box.messageView(msgId))
    let multiPeersView: MultiplePeersView = first(box.multiplePeersView([peerId]))
    let mergedLogView: PeerMergedOperationLogView = first(box.mergedOperationLogView(tag: PeerOperationLogTag(value: 1), filterByPeerId: nil, limit: 5))
    let tsView: TimestampBasedMessageAttributesView = first(box.timestampBasedMessageAttributesView(tag: 1))

    let storyExp = StoryExpirationTimeEntry(id: StoryId(peerId: peerId, id: 1), expirationTimestamp: 999)
    let unreadEntry = UnreadMessageCountsItemEntry.peer(peerId, nil)
    let countCat = PeerGroupUnreadCountersCombinedSummary.CountingCategory.chats
    let muteCat = PeerGroupUnreadCountersCombinedSummary.MuteCategory.all
    let unreadStateCat = ChatListTotalUnreadStateCategory.filtered
    let unreadStats = ChatListTotalUnreadStateStats.messages
    let mergedIdx = StorePeerOperationLogEntryTagMergedIndex.automatic

    let unreadKind: String
    switch unreadEntry {
    case .peer: unreadKind = "peer"
    case .total: unreadKind = "total"
    case .totalInGroup: unreadKind = "totalInGroup"
    }

    return [
        descriptions,
        prefResourcesEmpty,
        lowDiskReason,
        tbDirExists,
        contactIdsView.peerIds.count,
        failedView.ids.count,
        unsentView.ids.count,
        stateView.state == nil,
        syncReadView.operations.count,
        chatHolesView.entries.count,
        forumHolesView.entries.count,
        combinedViews.views.count,
        msgView.message == nil,
        multiPeersView.peers.count,
        mergedLogView.entries.count,
        tsView.head == nil,
        Int(storyExp.expirationTimestamp),
        unreadKind,
        [String(describing: countCat), String(describing: muteCat)],
        [unreadStateCat.rawValue, unreadStats.rawValue],
        String(describing: mergedIdx)
    ]
}

func phase3PublicApiProbe(_ op: [Any]) -> [Any] {
    _ = P3MinimalMedia.register
    _ = P3MinimalAttribute.register
    _ = P3MinimalPeer.register

    switch op[1] as! String {
    case "mapped-file":
        return p3MappedFile()
    case "sqlite-blob-io":
        return p3SqliteBlobIO()
    case "database-surface":
        return p3DatabaseSurface()
    case "value-box-key":
        return p3ValueBoxKey()
    case "coding-surface":
        return p3CodingSurface()
    case "storage-box":
        return p3StorageBoxSurface()
    case "media-box":
        return p3MediaBoxSurface()
    case "postbox-message-at-id":
        return p3PostboxMessageAtId()
    case "message-types":
        return p3MessageTypesAndIterators()
    case "chatlist-filter-location":
        return p3ChatListFilterAndLocation()
    case "peer-extensions-subpeers":
        return p3PeerExtensionsAndSubPeers()
    case "simple-collections":
        return p3SimpleCollections()
    case "descriptions-extensions-views":
        return p3DescriptionsExtensionsAndViews()
    default:
        fatalError("unknown phase3PublicApiProbe op: \(op)")
    }
}
