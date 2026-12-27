import Foundation
import sqlcipher
@testable import Postbox
import SwiftSignalKit

private final class P3FmtLeaf: PostboxCoding, Hashable {
    let k: Int32
    let v: String

    init(k: Int32, v: String) {
        self.k = k
        self.v = v
    }

    init(decoder: PostboxDecoder) {
        self.k = decoder.decodeInt32ForKey("k", orElse: 0)
        self.v = decoder.decodeStringForKey("v", orElse: "")
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(self.k, forKey: "k")
        encoder.encodeString(self.v, forKey: "v")
    }

    static func ==(lhs: P3FmtLeaf, rhs: P3FmtLeaf) -> Bool {
        return lhs.k == rhs.k && lhs.v == rhs.v
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(self.k)
        hasher.combine(self.v)
    }
}

private final class P3FmtNotifSettings: PeerNotificationSettings {
    let muted: Bool

    init(muted: Bool) {
        self.muted = muted
    }

    init(decoder: PostboxDecoder) {
        self.muted = decoder.decodeBoolForKey("m", orElse: false)
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeBool(self.muted, forKey: "m")
    }

    func isRemovedFromTotalUnreadCount(`default`: Bool) -> Bool {
        return self.muted
    }

    var behavior: PeerNotificationSettingsBehavior {
        return .none
    }

    func isEqual(to other: PeerNotificationSettings) -> Bool {
        guard let other = other as? P3FmtNotifSettings else { return false }
        return self.muted == other.muted
    }
}

private final class P3FmtUnorderedMeta: UnorderedItemListTagMetaInfo {
    let rev: Int32

    init(rev: Int32) {
        self.rev = rev
    }

    init(decoder: PostboxDecoder) {
        self.rev = decoder.decodeInt32ForKey("r", orElse: 0)
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(self.rev, forKey: "r")
    }

    func isEqual(to other: UnorderedItemListTagMetaInfo) -> Bool {
        guard let other = other as? P3FmtUnorderedMeta else { return false }
        return self.rev == other.rev
    }
}

private final class P3FmtRawState: PostboxCoding {
    let seq: Int32

    init(seq: Int32) {
        self.seq = seq
    }

    init(decoder: PostboxDecoder) {
        self.seq = decoder.decodeInt32ForKey("s", orElse: 0)
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(self.seq, forKey: "s")
    }
}

private struct P3FmtCodableInner: Codable, Equatable, Hashable {
    var code: Int32
    var label: String
}

private struct P3FmtCodableModel: Codable, Equatable {
    var i32: Int32
    var i64: Int64
    var flag: Bool
    var dbl: Double
    var str: String
    var data: Data
    var i32s: [Int32]
    var i64s: [Int64]
    var strs: [String]
    var blobs: [Data]
    var nested: P3FmtCodableInner
    var items: [P3FmtCodableInner]
    var emptyArr: [Int32]
}

private struct P3FmtCodableExplicitNil: Codable, Equatable {
    var present: Int32
    var absent: Int32?

    enum CodingKeys: String, CodingKey {
        case present
        case absent
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.present, forKey: .present)
        if let absent = self.absent {
            try container.encode(absent, forKey: .absent)
        } else {
            try container.encodeNil(forKey: .absent)
        }
    }
}

private struct P3FmtCodableDict: Codable, Equatable {
    var map: [P3FmtCodableInner: P3FmtCodableInner]
}

private let p3FmtRegisterOnce: Void = {
    declareEncodable(P3FmtLeaf.self, f: { P3FmtLeaf(decoder: $0) })
    declareEncodable(P3FmtNotifSettings.self, f: { P3FmtNotifSettings(decoder: $0) })
    declareEncodable(P3FmtUnorderedMeta.self, f: { P3FmtUnorderedMeta(decoder: $0) })
    declareEncodable(P3FmtRawState.self, f: { P3FmtRawState(decoder: $0) })
}()

private func p3FmtTempDir(_ name: String) -> String {
    let path = directory + "/p3fmt-\(name)-\(UUID().uuidString)"
    try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    return path
}

private func p3FmtEncParams(_ seed: UInt8, previous: UInt8? = nil, force: Bool = true) -> ValueBoxEncryptionParameters {
    var prev: ValueBoxEncryptionParameters.Previous?
    if let previous = previous {
        prev = ValueBoxEncryptionParameters.Previous(
            key: ValueBoxEncryptionParameters.Key(data: Data(repeating: previous, count: 32))!,
            salt: ValueBoxEncryptionParameters.Salt(data: Data(repeating: previous &+ 1, count: 16))!
        )
    }
    return ValueBoxEncryptionParameters(
        forceEncryptionIfNoSet: force,
        key: ValueBoxEncryptionParameters.Key(data: Data(repeating: seed, count: 32))!,
        salt: ValueBoxEncryptionParameters.Salt(data: Data(repeating: seed &+ 1, count: 16))!,
        previous: prev
    )
}

private func p3FmtOpenPostbox(basePath: String, seedConfig: SeedConfiguration = seed, encryption: ValueBoxEncryptionParameters = p3FmtEncParams(0x55, force: false)) -> Postbox {
    return first(openPostbox(
        basePath: basePath,
        seedConfiguration: seedConfig,
        encryptionParameters: encryption,
        timestampForAbsoluteTimeBasedOperations: 0,
        isMainProcess: true,
        isTemporary: false,
        isReadOnly: false,
        useCopy: false,
        useCaches: false,
        removeDatabaseOnError: true
    ) |> mapToSignal { state -> Signal<Postbox, NoError> in
        switch state {
        case .error:
            fatalError("p3fmt openPostbox failed")
        case .upgrading:
            return .complete()
        case let .postbox(db):
            return combineLatest(db.mediaBox.storageBox.totalSize(), db.mediaBox.cacheStorageBox.totalSize()) |> map { _ in db }
        }
    })
}

private func p3FmtSqliteDump(dbPath: String, hexKey: String?, tableNames: [String]) -> [String: Any] {
    var handle: OpaquePointer?
    let rc = sqlite3_open_v2(dbPath, &handle, SQLITE_OPEN_READONLY, nil)
    precondition(rc == SQLITE_OK && handle != nil)
    defer { sqlite3_close(handle) }
    sqlite3_busy_timeout(handle, 5000)
    precondition(sqlite3_exec(handle, "PRAGMA cipher_plaintext_header_size=32", nil, nil, nil) == SQLITE_OK)
    precondition(sqlite3_exec(handle, "PRAGMA cipher_default_plaintext_header_size=32", nil, nil, nil) == SQLITE_OK)
    if let hexKey = hexKey {
        precondition(sqlite3_exec(handle, "PRAGMA key=\"x'\(hexKey)'\"", nil, nil, nil) == SQLITE_OK)
    }

    var schemas: [String: String] = [:]
    var stmt: OpaquePointer?
    precondition(sqlite3_prepare_v2(handle, "SELECT name, sql FROM sqlite_master WHERE type='table' ORDER BY name", -1, &stmt, nil) == SQLITE_OK)
    while sqlite3_step(stmt) == SQLITE_ROW {
        if let namePtr = sqlite3_column_text(stmt, 0), let sqlPtr = sqlite3_column_text(stmt, 1) {
            schemas[String(cString: namePtr)] = String(cString: sqlPtr)
        }
    }
    sqlite3_finalize(stmt)

    var tablesOut: [String: Any] = [:]
    for name in tableNames {
        guard let sql = schemas[name] else {
            tablesOut[name] = ["sql": NSNull(), "rows": []]
            continue
        }
        var rows: [[Any]] = []
        if name.hasPrefix("ft") {
            var q: OpaquePointer?
            precondition(sqlite3_prepare_v2(handle, "SELECT collectionId, itemId, contents, tags FROM \(name) ORDER BY itemId", -1, &q, nil) == SQLITE_OK)
            while sqlite3_step(q) == SQLITE_ROW {
                let c0 = sqlite3_column_text(q, 0).map { String(cString: $0) } ?? ""
                let c1 = sqlite3_column_text(q, 1).map { String(cString: $0) } ?? ""
                let c2 = sqlite3_column_text(q, 2).map { String(cString: $0) } ?? ""
                let c3 = sqlite3_column_text(q, 3).map { String(cString: $0) } ?? ""
                rows.append([c0, c1, c2, c3])
            }
            sqlite3_finalize(q)
        } else if name == "__meta_fulltext_tables" {
            var q: OpaquePointer?
            precondition(sqlite3_prepare_v2(handle, "SELECT name FROM __meta_fulltext_tables ORDER BY name", -1, &q, nil) == SQLITE_OK)
            while sqlite3_step(q) == SQLITE_ROW {
                rows.append([Int(sqlite3_column_int64(q, 0))])
            }
            sqlite3_finalize(q)
        } else {
            var q: OpaquePointer?
            precondition(sqlite3_prepare_v2(handle, "SELECT key, value FROM \(name) ORDER BY key", -1, &q, nil) == SQLITE_OK)
            while sqlite3_step(q) == SQLITE_ROW {
                let keyType = sqlite3_column_type(q, 0)
                let keyOut: Any
                if keyType == SQLITE_INTEGER {
                    keyOut = Int64(sqlite3_column_int64(q, 0))
                } else {
                    let len = Int(sqlite3_column_bytes(q, 0))
                    if len == 0 {
                        keyOut = ""
                    } else {
                        keyOut = hex(Data(bytes: sqlite3_column_blob(q, 0)!, count: len))
                    }
                }
                let valLen = Int(sqlite3_column_bytes(q, 1))
                let valHex: String
                if valLen == 0 {
                    valHex = ""
                } else {
                    valHex = hex(Data(bytes: sqlite3_column_blob(q, 1)!, count: valLen))
                }
                rows.append([keyOut, valHex])
            }
            sqlite3_finalize(q)
        }
        tablesOut[name] = ["sql": sql, "rows": rows]
    }
    return tablesOut
}

private func p3FmtReadFileData(_ path: String) -> Data {
    return (try? Data(contentsOf: URL(fileURLWithPath: path))) ?? Data()
}

private func p3FmtWalChecksum(_ bytes: [UInt8], bigEndianWords: Bool) -> (UInt32, UInt32) {
    var s0: UInt32 = 0
    var s1: UInt32 = 0
    var i = 0
    while i + 8 <= bytes.count {
        let w0: UInt32
        let w1: UInt32
        if bigEndianWords {
            w0 = (UInt32(bytes[i]) << 24) | (UInt32(bytes[i + 1]) << 16) | (UInt32(bytes[i + 2]) << 8) | UInt32(bytes[i + 3])
            w1 = (UInt32(bytes[i + 4]) << 24) | (UInt32(bytes[i + 5]) << 16) | (UInt32(bytes[i + 6]) << 8) | UInt32(bytes[i + 7])
        } else {
            w0 = UInt32(bytes[i]) | (UInt32(bytes[i + 1]) << 8) | (UInt32(bytes[i + 2]) << 16) | (UInt32(bytes[i + 3]) << 24)
            w1 = UInt32(bytes[i + 4]) | (UInt32(bytes[i + 5]) << 8) | (UInt32(bytes[i + 6]) << 16) | (UInt32(bytes[i + 7]) << 24)
        }
        s0 = s0 &+ w0 &+ s1
        s1 = s1 &+ w1 &+ s0
        i += 8
    }
    return (s0, s1)
}

func phase3StorageFormatProbe(_ op: [Any]) -> [Any] {
    _ = p3FmtRegisterOnce
    let action = op[1] as! String

    switch action {
    case "coding_all_tags_encode":
        let encoder = PostboxEncoder()
        encoder.encodeInt32(-1234567, forKey: "i32")
        encoder.encodeInt64(-9000000000000000001, forKey: "i64")
        encoder.encodeBool(true, forKey: "bt")
        encoder.encodeBool(false, forKey: "bf")
        encoder.encodeDouble(3.25, forKey: "dbl")
        encoder.encodeString("héllo", forKey: "str")
        encoder.encodeObject(P3FmtLeaf(k: 7, v: "ok"), forKey: "obj")
        encoder.encodeInt32Array([-1, 0, 42], forKey: "i32a")
        encoder.encodeInt64Array([-2, 99], forKey: "i64a")
        encoder.encodeObjectArray([P3FmtLeaf(k: 1, v: "a"), P3FmtLeaf(k: 2, v: "b")], forKey: "obja")
        encoder.encodeObjectDictionary([P3FmtLeaf(k: 10, v: "dk"): P3FmtLeaf(k: 20, v: "dv")], forKey: "dict")
        encoder.encodeData(Data([0xde, 0xad, 0xbe, 0xef]), forKey: "bin")
        encoder.encodeNil(forKey: "nil")
        encoder.encodeStringArray(["x", "", "é"], forKey: "stra")
        encoder.encodeDataArray([Data([0x01, 0x02]), Data()], forKey: "bina")
        return [hex(encoder.makeData()), Int(postboxEncodableTypeHash(P3FmtLeaf.self))]

    case "coding_all_tags_decode":
        let data = bytes(op[2] as! String)
        let d = PostboxDecoder(buffer: ReadBuffer(data: data))
        let i32 = Int(d.decodeInt32ForKey("i32", orElse: 0))
        let i64 = d.decodeInt64ForKey("i64", orElse: 0)
        let bt = d.decodeBoolForKey("bt", orElse: false)
        let bf = d.decodeBoolForKey("bf", orElse: true)
        let dbl = d.decodeDoubleForKey("dbl", orElse: 0.0)
        let str = d.decodeStringForKey("str", orElse: "")
        let obj = d.decodeObjectForKey("obj") as! P3FmtLeaf
        let i32a = d.decodeInt32ArrayForKey("i32a").map { Int($0) }
        let i64a = d.decodeInt64ArrayForKey("i64a")
        let obja: [P3FmtLeaf] = d.decodeObjectArrayForKey("obja")
        let dict: [P3FmtLeaf: P3FmtLeaf] = d.decodeObjectDictionaryForKey("dict")
        let bin = hex(d.decodeDataForKey("bin") ?? Data())
        let isNil = d.decodeNilForKey("nil")
        let stra = d.decodeStringArrayForKey("stra")
        let bina = (d.decodeOptionalDataArrayForKey("bina") ?? []).map { hex($0) }
        let dictPair = dict.first.map { [Int($0.key.k), $0.key.v, Int($0.value.k), $0.value.v] as [Any] } ?? []
        return [
            i32,
            i64,
            bt,
            bf,
            dbl,
            str,
            [Int(obj.k), obj.v],
            i32a,
            i64a,
            obja.map { [Int($0.k), $0.v] as [Any] },
            dictPair,
            bin,
            isNil,
            stra,
            bina
        ]

    case "coding_edges_encode":
        let encoder = PostboxEncoder()
        encoder.encodeString("", forKey: "empty")
        encoder.encodeString("\u{FEFF}bom", forKey: "bom")
        encoder.encodeString("a\0b\0", forKey: "nul")
        encoder.encodeString("é😀", forKey: "utf8")
        encoder.encodeInt32(Int32.min, forKey: "i32min")
        encoder.encodeInt32(Int32.max, forKey: "i32max")
        encoder.encodeInt64(Int64.min, forKey: "i64min")
        encoder.encodeInt64(Int64.max, forKey: "i64max")
        encoder.encodeDouble(-0.0, forKey: "negz")
        encoder.encodeDouble(Double.infinity, forKey: "pinf")
        encoder.encodeDouble(-Double.infinity, forKey: "ninf")
        encoder.encodeDouble(Double.leastNonzeroMagnitude, forKey: "sub")
        encoder.encodeDouble(Double(bitPattern: 0x7ff8000000000000), forKey: "qnan")
        encoder.encodeInt32Array([], forKey: "ei32a")
        encoder.encodeInt64Array([], forKey: "ei64a")
        encoder.encodeStringArray([], forKey: "estra")
        encoder.encodeDataArray([], forKey: "ebina")
        encoder.encodeObjectArray([P3FmtLeaf](), forKey: "eobja")
        encoder.encodeObjectDictionary([P3FmtLeaf: P3FmtLeaf](), forKey: "edict")
        encoder.encodeData(Data(), forKey: "ebin")
        encoder.encodeInt32(9, forKey: "")
        return [hex(encoder.makeData())]

    case "coding_edges_decode":
        let data = bytes(op[2] as! String)
        let d = PostboxDecoder(buffer: ReadBuffer(data: data))
        let empty = d.decodeStringForKey("empty", orElse: "ERR")
        let bom = d.decodeStringForKey("bom", orElse: "ERR")
        let nul = d.decodeStringForKey("nul", orElse: "ERR")
        let utf8 = d.decodeStringForKey("utf8", orElse: "ERR")
        let i32min = Int(d.decodeInt32ForKey("i32min", orElse: 0))
        let i32max = Int(d.decodeInt32ForKey("i32max", orElse: 0))
        let i64min = d.decodeInt64ForKey("i64min", orElse: 0)
        let i64max = d.decodeInt64ForKey("i64max", orElse: 0)
        let negzBits = String(format: "%016llx", d.decodeDoubleForKey("negz", orElse: 1.0).bitPattern)
        let pinfBits = String(format: "%016llx", d.decodeDoubleForKey("pinf", orElse: 0.0).bitPattern)
        let ninfBits = String(format: "%016llx", d.decodeDoubleForKey("ninf", orElse: 0.0).bitPattern)
        let subBits = String(format: "%016llx", d.decodeDoubleForKey("sub", orElse: 0.0).bitPattern)
        let qnanVal = d.decodeDoubleForKey("qnan", orElse: 0.0)
        let qnanBits = String(format: "%016llx", qnanVal.bitPattern)
        let emptyKeyVal = Int(d.decodeInt32ForKey("", orElse: -1))
        let bomUtf8Hex = hex(Data(bom.utf8))
        let nulUtf8Hex = hex(Data(nul.utf8))
        return [
            empty,
            bomUtf8Hex,
            nulUtf8Hex,
            utf8,
            i32min,
            i32max,
            i64min,
            i64max,
            negzBits,
            pinfBits,
            ninfBits,
            subBits,
            qnanVal.isNaN,
            qnanBits,
            d.decodeInt32ArrayForKey("ei32a").count,
            d.decodeInt64ArrayForKey("ei64a").count,
            d.decodeStringArrayForKey("estra").count,
            (d.decodeOptionalDataArrayForKey("ebina") ?? []).count,
            (d.decodeObjectArrayForKey("eobja") as [P3FmtLeaf]).count,
            (d.decodeObjectDictionaryForKey("edict") as [P3FmtLeaf: P3FmtLeaf]).count,
            d.decodeDataForKey("ebin")?.count ?? -1,
            emptyKeyVal
        ]

    case "coding_root_and_murmur":
        let encoder = PostboxEncoder()
        encoder.encodeRootObject(P3FmtLeaf(k: 55, v: "root"))
        let rootHex = hex(encoder.makeData())
        let names = ["", "a", "ab", "abc", "abcd", "abcde", "FixturePeer", "P3FmtLeaf"]
        let hashes = names.map { Int(persistentHash32($0)) }
        let decoded = PostboxDecoder(buffer: ReadBuffer(data: bytes(rootHex))).decodeRootObject() as! P3FmtLeaf
        return [rootHex, hashes, Int(decoded.k), decoded.v]

    case "coding_adapted_roundtrip":
        let rustModelHex = op[2] as! String
        let rustNilHex = op[3] as! String
        let rustDictHex = op[4] as! String
        let model = P3FmtCodableModel(
            i32: -7,
            i64: 1234567890123,
            flag: true,
            dbl: -12.5,
            str: "\u{FEFF}hi",
            data: Data([0xaa, 0xbb, 0xcc]),
            i32s: [1, -2],
            i64s: [100, -200],
            strs: ["one", "two"],
            blobs: [Data([0x10]), Data([0x20, 0x30])],
            nested: P3FmtCodableInner(code: 42, label: "in"),
            items: [P3FmtCodableInner(code: 1, label: "x")],
            emptyArr: []
        )
        let swiftModelData = try! AdaptedPostboxEncoder().encode(model)
        let decodedModel = try! AdaptedPostboxDecoder().decode(P3FmtCodableModel.self, from: bytes(rustModelHex))
        let jsonEncoded = try! JSONEncoder().encode(decodedModel)
        let jsonDecoded = try! JSONDecoder().decode(P3FmtCodableModel.self, from: jsonEncoded)

        let explicitNil = P3FmtCodableExplicitNil(present: 5, absent: nil)
        let swiftNilData = try! AdaptedPostboxEncoder().encode(explicitNil)
        let decodedNil = try! AdaptedPostboxDecoder().decode(P3FmtCodableExplicitNil.self, from: bytes(rustNilHex))

        let dictModel = P3FmtCodableDict(map: [P3FmtCodableInner(code: 3, label: "k"): P3FmtCodableInner(code: 4, label: "v")])
        let swiftDictData = try! AdaptedPostboxEncoder().encode(dictModel)
        let decodedDict = try! AdaptedPostboxDecoder().decode(P3FmtCodableDict.self, from: bytes(rustDictHex))

        return [
            hex(swiftModelData),
            decodedModel == model,
            jsonDecoded == model,
            hex(swiftNilData),
            decodedNil == explicitNil,
            hex(swiftDictData),
            decodedDict == dictModel
        ]

    case "vbkey_endianness_and_ops":
        let k = ValueBoxKey(length: 1 + 1 + 2 + 4 + 4 + 8 + 3)
        k.setInt8(0, value: -5)
        k.setUInt8(1, value: 0xfe)
        k.setUInt16(2, value: 0x1234)
        k.setInt32(4, value: -0x01020304)
        k.setUInt32(8, value: 0x89abcdef)
        k.setInt64(12, value: 0x0102030405060708)
        k.setData(20, value: Data([0xaa, 0xbb, 0xcc]))

        let succBase = ValueBoxKey(MemoryBuffer(data: Data([0x01, 0xff])))
        let predBase = ValueBoxKey(MemoryBuffer(data: Data([0x01, 0x00])))
        let predZero = ValueBoxKey(MemoryBuffer(data: Data([0x00, 0x00])))

        let peerSamples: [PeerId] = [
            PeerId(namespace: ._internalFromInt32Value(0), id: ._internalFromInt64Value(12345)),
            PeerId(namespace: ._internalFromInt32Value(1), id: ._internalFromInt64Value(67890)),
            PeerId(namespace: ._internalFromInt32Value(2), id: ._internalFromInt64Value(0x1_0000_0005)),
            PeerId(namespace: ._internalFromInt32Value(3), id: ._internalFromInt64Value(-42)),
            PeerId(namespace: .max, id: ._internalFromInt64Value(0))
        ]
        return [
            hex(k.getData(0, length: k.length)),
            hex(succBase.successor.getData(0, length: succBase.successor.length)),
            hex(predBase.predecessor.getData(0, length: predBase.predecessor.length)),
            hex(predZero.predecessor.getData(0, length: predZero.predecessor.length)),
            hex(succBase.reversed.getData(0, length: succBase.reversed.length)),
            peerSamples.map { $0.toInt64() }
        ]

    case "tables_metadata_and_prefs":
        let dir = p3FmtTempDir("meta-prefs")
        let pb = p3FmtOpenPostbox(basePath: dir)
        first(pb.transaction { tx in
            tx.setState(P3FmtRawState(seq: 77))
            tx.replaceRemoteContactCount(12)
            let pk = ValueBoxKey(length: 4)
            pk.setInt32(0, value: 0x11223344)
            tx.setPreferencesEntry(key: pk, value: PreferencesEntry(data: Data([0xca, 0xfe, 0xba, 0xbe])))
        })
        let dumpPb = p3FmtSqliteDump(dbPath: dir + "/db/db_sqlite", hexKey: nil, tableNames: ["t0", "t35"])

        let metaDir = p3FmtTempDir("meta-raw")
        defer { try? FileManager.default.removeItem(atPath: metaDir) }
        let q = Queue(name: "p3fmt.meta")
        q.sync {
            let vb = SqliteValueBox(basePath: metaDir, queue: q, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in })!
            let mt = MetadataTable(valueBox: vb, table: MetadataTable.tableSpec(0), useCaches: false)
            vb.begin()
            mt.setUserVersion(25)
            mt.setMasterClientId(987654321)
            mt.setRemoteContactCount(12)
            mt.setMessageCountersConverted(true)
            let mediaKey = MediaBoxEncryptionKey(id: 0x01020304, key: Data((0 ..< 32).map { UInt8($0) }))!
            mt.setMediaEncryptionKey(mediaKey)
            mt.setState(P3FmtRawState(seq: 77))
            vb.commit()
            vb.internalClose()
        }
        let dumpMeta = p3FmtSqliteDump(dbPath: metaDir + "/db_sqlite", hexKey: nil, tableNames: ["t0"])
        return [dumpPb, dumpMeta]

    case "tables_peers":
        let dir = p3FmtTempDir("peers")
        let pb = p3FmtOpenPostbox(basePath: dir)
        let p1 = PeerId(namespace: ._internalFromInt32Value(0), id: ._internalFromInt64Value(1001))
        let p2 = PeerId(namespace: ._internalFromInt32Value(2), id: ._internalFromInt64Value(2002))
        first(pb.transaction { tx in
            tx.updatePeersInternal([
                FixturePeer(id: p1, title: "Alice"),
                FixturePeer(id: p2, title: "Channel", associatedPeerId: p1)
            ], update: { _, updated in updated })
            tx.updatePeerCachedData(peerIds: [p1], update: { _, _ in
                FixtureCachedPeerData(peerIds: [p2], associatedHistoryMessageId: MessageId(peerId: p2, namespace: 0, id: 55))
            })
            tx.updateCurrentPeerNotificationSettings([p1: P3FmtNotifSettings(muted: true)])
            tx.updatePendingPeerNotificationSettings(peerId: p1, settings: P3FmtNotifSettings(muted: false))
        })
        return [p3FmtSqliteDump(dbPath: dir + "/db/db_sqlite", hexKey: nil, tableNames: ["t2", "t18", "t19"])]

    case "tables_message_history":
        let dir = p3FmtTempDir("msghist")
        let pb = p3FmtOpenPostbox(basePath: dir)
        let p0 = PeerId(namespace: ._internalFromInt32Value(0), id: ._internalFromInt64Value(500))
        let msgId = MessageId(peerId: p0, namespace: 0, id: 10)
        first(pb.transaction { tx in
            tx.updatePeersInternal([FixturePeer(id: p0, title: "Chat")], update: { _, u in u })
            let msg = StoreMessage(
                id: msgId,
                customStableId: 42,
                globallyUniqueId: 9001,
                groupingKey: 777,
                threadId: 123,
                timestamp: 1700000000,
                flags: [.Incoming],
                tags: MessageTags(rawValue: 4),
                globalTags: GlobalMessageTags(rawValue: 2),
                localTags: LocalMessageTags(rawValue: 1),
                forwardInfo: nil,
                authorId: p0,
                text: "hello world",
                attributes: [],
                media: []
            )
            _ = tx.addMessages([msg], location: .Random)
        })
        return [p3FmtSqliteDump(dbPath: dir + "/db/db_sqlite", hexKey: nil, tableNames: ["t7", "t4", "t10", "ft41", "__meta_fulltext_tables"])]

    case "tables_holes_and_anchor":
        let dir = p3FmtTempDir("holes-anchor")
        let anchoredSeed = SeedConfiguration(
            globalMessageIdsPeerIdNamespaces: [],
            initializeChatListWithHole: (nil, nil),
            messageHoles: [:],
            upgradedMessageHoles: [:],
            messageThreadHoles: { _, _ in nil },
            existingMessageTags: [],
            messageTagsWithSummary: [],
            existingGlobalMessageTags: [],
            peerNamespacesRequiringMessageTextIndex: [],
            peerSummaryCounterTags: { _, _ in PeerSummaryCounterTags() },
            peerSummaryIsThreadBased: { _, _ in (false, false) },
            additionalChatListIndexNamespace: nil,
            messageNamespacesRequiringGroupStatsValidation: [],
            defaultMessageNamespaceReadStates: [:],
            chatMessagesNamespaces: [0],
            getGlobalNotificationSettings: { _ in nil },
            defaultGlobalNotificationSettings: PostboxGlobalNotificationSettings(defaultIncludePeer: { _ in true }),
            mergeMessageAttributes: { _, _, _, _ in },
            decodeMessageThreadInfo: { _ in nil },
            decodeAutoremoveTimeout: { _ in nil },
            decodeDisplayPeerAsRegularChat: { _ in false },
            isPeerUpgradeMessage: { _ in false },
            automaticThreadIndexInfo: { _, _ in nil },
            customTagsFromAttributes: { _ in [] },
            displaySavedMessagesAsTopicListPreferencesKey: ValueBoxKey("topics"),
            messageHistoryAnchoredNamespaces: [._internalFromInt32Value(0): [0]]
        )
        let pb = p3FmtOpenPostbox(basePath: dir, seedConfig: anchoredSeed)
        let p0 = PeerId(namespace: ._internalFromInt32Value(0), id: ._internalFromInt64Value(600))
        let p1 = PeerId(namespace: ._internalFromInt32Value(0), id: ._internalFromInt64Value(601))
        first(pb.transaction { tx in
            tx.addHole(peerId: p0, threadId: nil, namespace: 0, space: .everywhere, range: 10 ... 20)
            tx.addHole(peerId: p0, threadId: nil, namespace: 0, space: .tag(MessageTags(rawValue: 8)), range: 30 ... 40)
            tx.setMessageHistoryAnchor(peerId: p0, namespace: 0, anchor: .id(99))
            tx.setMessageHistoryAnchor(peerId: p1, namespace: 0, anchor: .none)
        })
        return [p3FmtSqliteDump(dbPath: dir + "/db/db_sqlite", hexKey: nil, tableNames: ["t56", "t89"])]

    case "tables_tags_and_threads":
        let dir = p3FmtTempDir("tags-threads")
        let pb = p3FmtOpenPostbox(basePath: dir)
        let p0 = PeerId(namespace: ._internalFromInt32Value(2), id: ._internalFromInt64Value(700))
        let msgId = MessageId(peerId: p0, namespace: 0, id: 15)
        first(pb.transaction { tx in
            tx.updatePeersInternal([FixturePeer(id: p0, title: "Forum", isForum: true)], update: { _, u in u })
            tx.replaceGlobalMessageTagsHole(globalTags: GlobalMessageTags(rawValue: 2), index: MessageIndex.absoluteUpperBound(), with: nil, messages: [])
            let msg = StoreMessage(
                id: msgId,
                customStableId: 1,
                globallyUniqueId: nil,
                groupingKey: nil,
                threadId: 500,
                timestamp: 1700000100,
                flags: [],
                tags: MessageTags(rawValue: 4),
                globalTags: GlobalMessageTags(rawValue: 2),
                localTags: [],
                forwardInfo: nil,
                authorId: nil,
                text: "thread msg",
                attributes: [],
                media: []
            )
            _ = tx.addMessages([msg], location: .Random)
            let threadInfo = StoredMessageHistoryThreadInfo(
                data: CodableEntry(data: Data([0x11, 0x22])),
                summary: StoredMessageHistoryThreadInfo.Summary(totalUnreadCount: 3, isMarkedUnread: true, mutedUntil: 1800000000, maxOutgoingReadId: 10)
            )
            tx.setMessageHistoryThreadInfo(peerId: p0, threadId: 500, info: threadInfo)
        })
        return [p3FmtSqliteDump(dbPath: dir + "/db/db_sqlite", hexKey: nil, tableNames: ["t12", "t39", "t62", "t72", "t73"])]

    case "tables_readstate_and_counters":
        let dir = p3FmtTempDir("read-counters")
        let pb = p3FmtOpenPostbox(basePath: dir)
        let p0 = PeerId(namespace: ._internalFromInt32Value(0), id: ._internalFromInt64Value(800))
        let p1 = PeerId(namespace: ._internalFromInt32Value(0), id: ._internalFromInt64Value(801))
        first(pb.transaction { tx in
            tx.resetIncomingReadStates([
                p0: [0: .idBased(maxIncomingReadId: 10, maxOutgoingReadId: 12, maxKnownId: 15, count: 3, markedUnread: true)],
                p1: [0: .indexBased(
                    maxIncomingReadIndex: MessageIndex(id: MessageId(peerId: p1, namespace: 0, id: 5), timestamp: 1000),
                    maxOutgoingReadIndex: MessageIndex(id: MessageId(peerId: p1, namespace: 0, id: 6), timestamp: 1005),
                    count: 2,
                    markedUnread: false
                )]
            ])
            let peerKey = MessageCounterKey(peerId: p0, threadId: nil, kind: .mention)
            tx.resetMessageCounter(peerKey, holeUpperBound: 100, count: 4, confirmed: true, answerMessageIds: [10, 20])
            tx.fillMessageCounterHole(peerKey, range: 1 ... 30, memberIds: [10, 20], count: 4)
            let threadKey = MessageCounterKey(peerId: p0, threadId: 77, kind: .reaction)
            tx.resetMessageCounter(threadKey, holeUpperBound: 50, count: 1, confirmed: false, answerMessageIds: [25])
        })
        return [p3FmtSqliteDump(dbPath: dir + "/db/db_sqlite", hexKey: nil, tableNames: ["t14", "t86", "t87", "t88"])]

    case "tables_chatlist":
        let dir = p3FmtTempDir("chatlist")
        let pb = p3FmtOpenPostbox(basePath: dir)
        let p0 = PeerId(namespace: ._internalFromInt32Value(0), id: ._internalFromInt64Value(900))
        let p1 = PeerId(namespace: ._internalFromInt32Value(0), id: ._internalFromInt64Value(901))
        let p2 = PeerId(namespace: ._internalFromInt32Value(0), id: ._internalFromInt64Value(902))
        first(pb.transaction { tx in
            tx.updatePeersInternal([
                FixturePeer(id: p0, title: "Pinned"),
                FixturePeer(id: p1, title: "Regular"),
                FixturePeer(id: p2, title: "Hidden")
            ], update: { _, u in u })
            let m0 = StoreMessage(id: MessageId(peerId: p0, namespace: 0, id: 5), customStableId: 1, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1700001000, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "a", attributes: [], media: [])
            let m1 = StoreMessage(id: MessageId(peerId: p1, namespace: 0, id: 8), customStableId: 2, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1700002000, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "b", attributes: [], media: [])
            _ = tx.addMessages([m0, m1], location: .Random)
            tx.updatePeerChatListInclusion(p0, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: 2, minTimestamp: 1700000500))
            tx.updatePeerChatListInclusion(p1, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            tx.updatePeerChatListInclusion(p2, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            tx.addChatListHole(groupId: .root, hole: ChatListHole(index: MessageIndex(id: MessageId(peerId: p1, namespace: 0, id: 1), timestamp: 1699999999)))
        })
        first(pb.transaction { tx in
            tx.updatePeerChatListInclusion(p2, inclusion: .notIncluded)
        })
        return [p3FmtSqliteDump(dbPath: dir + "/db/db_sqlite", hexKey: nil, tableNames: ["t9", "t8"])]

    case "tables_caches_and_lists":
        let dir = p3FmtTempDir("caches-lists")
        let pb = p3FmtOpenPostbox(basePath: dir)
        first(pb.transaction { tx in
            let cacheKey = ValueBoxKey(length: 4)
            cacheKey.setInt32(0, value: 0x0a0b0c0d)
            tx.putItemCacheEntry(id: ItemCacheEntryId(collectionId: 3, key: cacheKey), entry: CodableEntry(data: Data([0xde, 0xad])))

            tx.replaceOrderedItemListItems(collectionId: 7, items: [
                OrderedItemListEntry(id: MemoryBuffer(data: Data([0x01, 0x02])), contents: CodableEntry(data: Data([0xaa]))),
                OrderedItemListEntry(id: MemoryBuffer(data: Data([0x03, 0x04])), contents: CodableEntry(data: Data([0xbb, 0xcc])))
            ])

            let tag = UnorderedItemListEntryTag(value: ValueBoxKey(MemoryBuffer(data: Data([0x55, 0x66]))))
            let itemId = ValueBoxKey(MemoryBuffer(data: Data([0x77, 0x88])))
            _ = tx.unorderedItemListApplyDifference(
                tag: tag,
                previousInfo: nil,
                updatedInfo: P3FmtUnorderedMeta(rev: 5),
                setItems: [UnorderedItemListEntry(id: itemId, info: UnorderedItemListEntryInfo(hashValue: 0x0102030405060708), contents: P3FmtLeaf(k: 9, v: "u"))],
                removeItemIds: []
            )
        })
        return [p3FmtSqliteDump(dbPath: dir + "/db/db_sqlite", hexKey: nil, tableNames: ["t25", "t38", "t37", "t42"])]

    case "tables_pending_and_oplog":
        let dir = p3FmtTempDir("pending-oplog")
        let pb = p3FmtOpenPostbox(basePath: dir)
        let p0 = PeerId(namespace: ._internalFromInt32Value(0), id: ._internalFromInt64Value(1100))
        let msgId = MessageId(peerId: p0, namespace: 0, id: 33)
        first(pb.transaction { tx in
            let seedMsg = StoreMessage(id: msgId, customStableId: 1, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1700003000, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "act", attributes: [], media: [])
            _ = tx.addMessages([seedMsg], location: .Random)
            tx.setPendingMessageAction(type: FixturePendingRead.consumeMention, id: msgId, action: FixturePendingRead())
            tx.operationLogAddEntry(
                peerId: p0,
                tag: PeerOperationLogTag(value: 4),
                tagLocalIndex: .automatic,
                tagMergedIndex: .automatic,
                contents: P3FmtLeaf(k: 88, v: "op")
            )
        })
        return [p3FmtSqliteDump(dbPath: dir + "/db/db_sqlite", hexKey: nil, tableNames: ["t46", "t45", "t31", "t29", "t30"])]

    case "tables_stories":
        let dir = p3FmtTempDir("stories")
        let pb = p3FmtOpenPostbox(basePath: dir)
        let p0 = PeerId(namespace: ._internalFromInt32Value(0), id: ._internalFromInt64Value(1200))
        first(pb.transaction { tx in
            tx.setStoryItems(peerId: p0, items: [
                StoryItemsTableEntry(value: CodableEntry(data: Data([0x10, 0x20, 0x30])), id: 7, expirationTimestamp: 1700050000, isCloseFriends: true, isLiveStream: false),
                StoryItemsTableEntry(value: CodableEntry(data: Data([0x40])), id: 9, expirationTimestamp: nil, isCloseFriends: false, isLiveStream: true)
            ])
            tx.setLocalStoryState(state: CodableEntry(data: Data([0xab, 0xcd])))
            tx.setSubscriptionsStoriesState(key: .filtered, state: CodableEntry(data: Data([0xef])))
            tx.setPeerStoryState(peerId: p0, state: StoredStoryPeerState(entry: CodableEntry(data: Data([0x01, 0x02])), maxSeenId: 7))
        })
        return [p3FmtSqliteDump(dbPath: dir + "/db/db_sqlite", hexKey: nil, tableNames: ["t69", "t80", "t65", "t79"])]

    case "sqlite_plaintext_and_wal_headers":
        let dir = p3FmtTempDir("sqlite-wal")
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let q = Queue(name: "p3fmt.wal")
        var dbHeader100 = ""
        var walHeaderPrefix16 = ""
        var walChecksumValid = false
        var walMagicHex = ""
        var walFramePageNum: Int = 0
        var walFrameDbSize: Int = 0
        var walFrameSaltMatch = false
        var walHasFrames = false
        q.sync {
            let vb = SqliteValueBox(basePath: dir, queue: q, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in })!
            let table = ValueBoxTable(id: 35, keyType: .binary, compactValuesOnCreation: false)
            vb.begin()
            vb.set(table, key: ValueBoxKey("k1"), value: MemoryBuffer(data: Data("PLAIN_PAYLOAD_12345".utf8)))
            vb.commit()

            let walData = p3FmtReadFileData(dir + "/db_sqlite-wal")
            if walData.count >= 32 + 24 {
                walHasFrames = true
                let walBytes = [UInt8](walData)
                walMagicHex = hex(Data(walBytes[0 ..< 4]))
                walHeaderPrefix16 = hex(Data(walBytes[0 ..< 16]))
                let bigEndian = (walBytes[3] == 0x83)
                let (s0, s1) = p3FmtWalChecksum(Array(walBytes[0 ..< 24]), bigEndianWords: bigEndian)
                let storedS0 = (UInt32(walBytes[24]) << 24) | (UInt32(walBytes[25]) << 16) | (UInt32(walBytes[26]) << 8) | UInt32(walBytes[27])
                let storedS1 = (UInt32(walBytes[28]) << 24) | (UInt32(walBytes[29]) << 16) | (UInt32(walBytes[30]) << 8) | UInt32(walBytes[31])
                walChecksumValid = (s0 == storedS0 && s1 == storedS1)
                walFramePageNum = Int((UInt32(walBytes[32]) << 24) | (UInt32(walBytes[33]) << 16) | (UInt32(walBytes[34]) << 8) | UInt32(walBytes[35]))
                walFrameDbSize = Int((UInt32(walBytes[36]) << 24) | (UInt32(walBytes[37]) << 16) | (UInt32(walBytes[38]) << 8) | UInt32(walBytes[39]))
                walFrameSaltMatch = (Array(walBytes[16 ..< 24]) == Array(walBytes[40 ..< 48]))
            }
            vb.checkpoint()
            let dbData = p3FmtReadFileData(dir + "/db_sqlite")
            dbHeader100 = hex(dbData.prefix(100))
            vb.internalClose()
        }
        return [
            String(dbHeader100.prefix(48)),
            String(dbHeader100.dropFirst(120).prefix(8)),
            walHasFrames,
            walMagicHex,
            walHeaderPrefix16,
            walChecksumValid,
            walFramePageNum >= 1,
            walFrameDbSize >= 0,
            walFrameSaltMatch
        ]

    case "sqlite_encrypted_header_and_ciphertext":
        let dir = p3FmtTempDir("sqlite-enc")
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let params = p3FmtEncParams(0x41)
        let marker = Data("POSTBOX_SECRET_MARKER_9876543210".utf8)
        let ddlMarker = Data("CREATE TABLE".utf8)
        let q = Queue(name: "p3fmt.enc")
        q.sync {
            let vb = SqliteValueBox(basePath: dir, queue: q, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, encryptionParameters: params, upgradeProgress: { _ in })!
            let table = ValueBoxTable(id: 35, keyType: .binary, compactValuesOnCreation: false)
            vb.begin()
            vb.set(table, key: ValueBoxKey("secret"), value: MemoryBuffer(data: marker))
            vb.commit()
            vb.checkpoint()
            vb.internalClose()
        }
        let rawDb = p3FmtReadFileData(dir + "/db_sqlite")
        let headerPrefix24 = hex(rawDb.prefix(24))
        let hasPlaintextMarker = rawDb.range(of: marker) != nil
        let hasDdlMarker = rawDb.range(of: ddlMarker) != nil
        let pageAligned = (rawDb.count >= 4096 && rawDb.count % 4096 == 0)
        let wrongParams = p3FmtEncParams(0x99)
        let wrongProbe = SqliteValueBox.probeDatabaseKeyCodes(basePath: dir, encryptionParameters: wrongParams)
        let rightProbe = SqliteValueBox.probeDatabaseKeyCodes(basePath: dir, encryptionParameters: params)
        return [
            headerPrefix24,
            pageAligned,
            hasPlaintextMarker,
            hasDdlMarker,
            Int(wrongProbe.currentKeyCode ?? -1),
            Int(rightProbe.currentKeyCode ?? -1),
            rightProbe.state == .current
        ]

    case "sqlite_reencryption_transition":
        let dir = p3FmtTempDir("sqlite-reenc")
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let dbPath = dir + "/db_sqlite"
        let reencDir = SqliteValueBox.reencryptionDirectoryPath(databasePath: dbPath)
        let keyBytes = ValueBoxKey("reenc_k")
        let valData = Data([0x12, 0x34, 0x56, 0x78, 0x9a, 0xbc, 0xde, 0xf0])
        let q = Queue(name: "p3fmt.reenc")
        q.sync {
            let vb = SqliteValueBox(basePath: dir, queue: q, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in })!
            let table = ValueBoxTable(id: 35, keyType: .binary, compactValuesOnCreation: false)
            vb.begin()
            vb.set(table, key: keyBytes, value: MemoryBuffer(data: valData))
            vb.commit()
            vb.checkpoint()
            vb.internalClose()
        }
        let plainPage1 = p3FmtReadFileData(dbPath).prefix(4096)

        var sawExportDirAtExported = false
        var sawExportFileAtVerified = false
        SqliteValueBox.setReencryptionStepObserver(databasePath: dbPath) { step in
            if step == .exported {
                sawExportDirAtExported = FileManager.default.fileExists(atPath: reencDir)
            } else if step == .verified {
                sawExportFileAtVerified = FileManager.default.fileExists(atPath: reencDir + "/db_sqlite")
            }
            return true
        }
        let key1 = p3FmtEncParams(0x11)
        let mig1 = SqliteValueBox.migrateDatabaseEncryption(basePath: dir, encryptionParameters: key1)
        SqliteValueBox.setReencryptionStepObserver(databasePath: dbPath, nil)
        let reencDirCleanedAfter1 = !FileManager.default.fileExists(atPath: reencDir)
        let enc1Page1 = p3FmtReadFileData(dbPath).prefix(4096)

        let key2 = p3FmtEncParams(0x22, previous: 0x11)
        var sawExportDirRotate = false
        SqliteValueBox.setReencryptionStepObserver(databasePath: dbPath) { step in
            if step == .exported {
                sawExportDirRotate = FileManager.default.fileExists(atPath: reencDir)
            }
            return true
        }
        let mig2 = SqliteValueBox.migrateDatabaseEncryption(basePath: dir, encryptionParameters: key2)
        SqliteValueBox.setReencryptionStepObserver(databasePath: dbPath, nil)
        let reencDirCleanedAfter2 = !FileManager.default.fileExists(atPath: reencDir)
        let enc2Page1 = p3FmtReadFileData(dbPath).prefix(4096)

        let oldKeyProbe = SqliteValueBox.probeDatabaseKeyCodes(basePath: dir, encryptionParameters: key1)
        var reopenedHex = ""
        q.sync {
            let vb = SqliteValueBox(basePath: dir, queue: q, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, encryptionParameters: p3FmtEncParams(0x22), upgradeProgress: { _ in })!
            let table = ValueBoxTable(id: 35, keyType: .binary, compactValuesOnCreation: false)
            vb.begin()
            reopenedHex = hex(vb.get(table, key: keyBytes)?.makeData() ?? Data())
            vb.commit()
            vb.internalClose()
        }

        let plainBodyDiffersEnc1 = Data(plainPage1.dropFirst(32)) != Data(enc1Page1.dropFirst(32))
        let enc1BodyDiffersEnc2 = Data(enc1Page1.dropFirst(32)) != Data(enc2Page1.dropFirst(32))
        let enc2HeaderMagicHex = hex(enc2Page1.prefix(18))

        return [
            mig1 == .migrated(from: .plaintext),
            mig2 == .migrated(from: .previous),
            sawExportDirAtExported,
            sawExportFileAtVerified,
            reencDirCleanedAfter1,
            sawExportDirRotate,
            reencDirCleanedAfter2,
            plainBodyDiffersEnc1,
            enc1BodyDiffersEnc2,
            enc2HeaderMagicHex,
            Int(oldKeyProbe.currentKeyCode ?? -1),
            reopenedHex
        ]

    case "mediabox_cipher_interop":
        let keyId = UInt32((op[2] as! NSNumber).uint32Value)
        let masterKey = bytes(op[3] as! String)
        let rustHeader = bytes(op[4] as! String)
        let plaintext = bytes(op[5] as! String)
        let rustEncryptedFile = bytes(op[6] as! String)
        let sliceOffset = Int64((op[7] as! NSNumber).int64Value)
        let sliceLen = Int((op[8] as! NSNumber).intValue)

        let keyObj = MediaBoxEncryptionKey(id: keyId, key: masterKey)!
        let cipher = MediaBoxFileCipher(key: keyObj)
        let ks = cipher.keystream(header: [UInt8](rustHeader))!
        var swiftCiphertext = plaintext
        precondition(ks.apply(&swiftCiphertext, at: 0))

        let dir = p3FmtTempDir("mb-cipher")
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let rustFilePath = dir + "/rust.enc"
        try! rustEncryptedFile.write(to: URL(fileURLWithPath: rustFilePath))
        let enc = MediaBoxEncryption()
        enc.keyProvider = { keyObj }
        enc.encryptsWrites = true
        guard case let .reader(reader) = enc.openReader(path: rustFilePath) else {
            fatalError("openReader failed on Rust-encrypted file")
        }
        let fullDecrypted = reader.readAll() ?? Data()
        let sliceDecrypted = reader.readData(offset: sliceOffset, count: sliceLen)

        let livePath = dir + "/swift-live.enc"
        precondition(enc.writeEncrypted(data: plaintext, to: livePath, cipher: cipher, atomic: true))
        let liveRaw = p3FmtReadFileData(livePath)
        let livePrefix16 = hex(liveRaw.prefix(16))
        let liveIvBitClear = (liveRaw.count >= 64) && ((liveRaw[24] & 0x80) == 0)
        let liveSizeOk = (liveRaw.count == 64 + plaintext.count)
        guard case let .reader(liveReader) = enc.openReader(path: livePath) else {
            fatalError("openReader failed on live Swift file")
        }
        let liveRoundtripOk = (liveReader.readAll() == plaintext)

        return [
            hex(swiftCiphertext),
            reader.isEncrypted,
            Int(reader.contentSize),
            hex(fullDecrypted),
            hex(sliceDecrypted),
            livePrefix16,
            liveIvBitClear,
            liveSizeOk,
            liveRoundtripOk
        ]

    case "mediabox_cipher_tamper_and_markers":
        let keyId = UInt32((op[2] as! NSNumber).uint32Value)
        let masterKey = bytes(op[3] as! String)
        let rustEncryptedFile = bytes(op[4] as! String)
        let watermark = (op[5] as! NSNumber).int64Value

        let keyObj = MediaBoxEncryptionKey(id: keyId, key: masterKey)!
        let cipher = MediaBoxFileCipher(key: keyObj)
        let enc = MediaBoxEncryption()
        enc.keyProvider = { keyObj }
        let dir = p3FmtTempDir("mb-tamper")
        defer { try? FileManager.default.removeItem(atPath: dir) }

        let headerTamperOffsets = [0, 8, 9, 10, 12, 16, 24, 32, 63]
        var headerTamperRejected: [Bool] = []
        for idx in headerTamperOffsets {
            var copy = rustEncryptedFile
            copy[idx] ^= 0x01
            let p = dir + "/t-\(idx).enc"
            try! copy.write(to: URL(fileURLWithPath: p))
            let ksNil = (cipher.keystream(header: [UInt8](copy.prefix(64))) == nil)
            let unavailable: Bool
            switch enc.openReader(path: p) {
            case .unavailable: unavailable = true
            case .reader(let r): unavailable = !r.isEncrypted
            case .missing: unavailable = false
            }
            headerTamperRejected.append(ksNil && unavailable)
        }

        var payloadTampered = rustEncryptedFile
        payloadTampered[64] ^= 0x01
        let ptPath = dir + "/t-payload.enc"
        try! payloadTampered.write(to: URL(fileURLWithPath: ptPath))
        let payloadDeltaXor: Int
        if case let .reader(origR) = enc.openReader(path: {
            let p = dir + "/orig.enc"
            try! rustEncryptedFile.write(to: URL(fileURLWithPath: p))
            return p
        }()), case let .reader(tampR) = enc.openReader(path: ptPath),
           let origPlain = origR.readAll(), let tampPlain = tampR.readAll(),
           !origPlain.isEmpty, !tampPlain.isEmpty {
            payloadDeltaXor = Int(origPlain[0] ^ tampPlain[0])
        } else {
            payloadDeltaXor = -1
        }

        let migMarker = cipher.migrationMarker(watermark: watermark)
        let unrMarker = cipher.unreadableScanMarker(watermark: watermark)
        var migTamperedHdr = migMarker
        migTamperedHdr[16] ^= 0x01
        var migTamperedMac = migMarker
        migTamperedMac[55] ^= 0x01
        var unrTamperedMac = unrMarker
        unrTamperedMac[24] ^= 0x80

        return [
            headerTamperRejected,
            payloadDeltaXor,
            hex(migMarker),
            hex(unrMarker),
            cipher.migrationWatermark(marker: migMarker) == watermark,
            cipher.migrationWatermark(marker: migTamperedHdr) == nil,
            cipher.migrationWatermark(marker: migTamperedMac) == nil,
            cipher.unreadableScanWatermark(marker: unrMarker) == watermark,
            cipher.unreadableScanWatermark(marker: unrTamperedMac) == nil,
            cipher.migrationWatermark(marker: unrMarker) == nil
        ]

    case "mediabox_filemap_formats":
        let rustV2Hex = op[2] as! String
        let rustV1Hex = op[3] as! String
        let tamperedV2Hex = op[4] as! String

        let dir = p3FmtTempDir("filemap")
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let manager = MediaBoxFileManager(queue: nil)

        let map1 = MediaBoxFileMap()
        map1.fill(0 ..< 100)
        map1.fill(200 ..< 350)
        map1.fill(1000 ..< 2048)
        map1.truncate(4096)
        let path1 = dir + "/map1.map"
        map1.serialize(manager: manager, to: path1)
        let raw1 = p3FmtReadFileData(path1)
        let reopened1 = try! MediaBoxFileMap.read(manager: manager, path: path1)

        let mapNil = MediaBoxFileMap()
        mapNil.fill(16 ..< 64)
        let pathNil = dir + "/mapnil.map"
        mapNil.serialize(manager: manager, to: pathNil)
        let rawNil = p3FmtReadFileData(pathNil)

        let rustV2Path = dir + "/rust-v2.map"
        try! bytes(rustV2Hex).write(to: URL(fileURLWithPath: rustV2Path))
        let decodedV2 = try! MediaBoxFileMap.read(manager: manager, path: rustV2Path)

        let rustV1Path = dir + "/rust-v1.map"
        try! bytes(rustV1Hex).write(to: URL(fileURLWithPath: rustV1Path))
        let decodedV1 = try! MediaBoxFileMap.read(manager: manager, path: rustV1Path)

        let tampPath = dir + "/tamp.map"
        try! bytes(tamperedV2Hex).write(to: URL(fileURLWithPath: tampPath))
        var tamperedRejected = false
        do {
            _ = try MediaBoxFileMap.read(manager: manager, path: tampPath)
        } catch {
            tamperedRejected = true
        }

        let r1Ranges: [[Int]] = reopened1.ranges.ranges.map { [Int($0.lowerBound), Int($0.upperBound)] }
        let v2Ranges: [[Int]] = decodedV2.ranges.ranges.map { [Int($0.lowerBound), Int($0.upperBound)] }
        let v1Ranges: [[Int]] = decodedV1.ranges.ranges.map { [Int($0.lowerBound), Int($0.upperBound)] }
        let r1Trunc: Int = reopened1.truncationSize.map { Int($0) } ?? -1
        let v2Trunc: Int = decodedV2.truncationSize.map { Int($0) } ?? -1
        let v1Trunc: Int = decodedV1.truncationSize.map { Int($0) } ?? -1

        return [
            hex(raw1),
            Int(reopened1.sum),
            r1Trunc,
            r1Ranges,
            hex(rawNil),
            Int(decodedV2.sum),
            v2Trunc,
            v2Ranges,
            Int(decodedV1.sum),
            v1Trunc,
            v1Ranges,
            tamperedRejected
        ]

    case "storagebox_schema_and_rows":
        let dir = p3FmtTempDir("storagebox")
        let logger = StorageBox.Logger(impl: { _ in })
        let sb = StorageBox(logger: logger, basePath: dir, isMainProcess: true)
        let p1 = PeerId(namespace: ._internalFromInt32Value(0), id: ._internalFromInt64Value(3001))
        let p2 = PeerId(namespace: ._internalFromInt32Value(2), id: ._internalFromInt64Value(3002))
        let idA = Data("res_alpha".utf8)
        let idB = Data("res_beta".utf8)
        sb.add(reference: StorageBox.Reference(peerId: p1.toInt64(), messageNamespace: 0, messageId: 10), to: idA, contentType: 1)
        sb.update(id: idA, size: 1024)
        sb.add(reference: StorageBox.Reference(peerId: p2.toInt64(), messageNamespace: 0, messageId: 20), to: idA, contentType: 1)
        sb.add(reference: StorageBox.Reference(peerId: p1.toInt64(), messageNamespace: 0, messageId: 11), to: idB, contentType: 2)
        sb.update(id: idB, size: 2048)
        sb.update(id: idB, size: 4096)
        _ = first(sb.totalSize())
        return [p3FmtSqliteDump(dbPath: dir + "/db/db_sqlite", hexKey: nil, tableNames: ["t15", "t16", "t17", "t19", "t20", "t21"])]

    default:
        fatalError("unknown p3fmt action: \(action)")
    }
}
