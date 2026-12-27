import XCTest
import Postbox
@testable import TelegramCore

final class OutgoingCodecContracts: XCTestCase {
    func testFileReferenceVariantsKeepDistinctFieldsInBothCodecs() throws {
        let remote = SecretChatOutgoingFileReference.remote(id: 9007199254740993, accessHash: -17)
        let storedRemote = checkStorage(remote) { fields in
            fields.encodeInt32(0, forKey: "v")
            fields.encodeInt64(9007199254740993, forKey: "i")
            fields.encodeInt64(-17, forKey: "a")
        }
        let jsonRemote = try checkJSON(remote, #"{"v":0,"i":9007199254740993,"a":-17}"#)
        for restored in [storedRemote, jsonRemote] {
            guard case let .remote(id, accessHash) = restored else { return XCTFail("Expected remote reference") }
            XCTAssertEqual(id, 9007199254740993)
            XCTAssertEqual(accessHash, -17)
        }

        let regular = SecretChatOutgoingFileReference.uploadedRegular(id: 41, partCount: 7, md5Digest: "stored-token", keyFingerprint: Int32.min)
        let storedRegular = checkStorage(regular) { fields in
            fields.encodeInt32(1, forKey: "v")
            fields.encodeInt64(41, forKey: "i")
            fields.encodeInt32(7, forKey: "p")
            fields.encodeString("stored-token", forKey: "d")
            fields.encodeInt32(Int32.min, forKey: "f")
        }
        let jsonRegular = try checkJSON(regular, #"{"v":1,"i":41,"p":7,"d":"stored-token","f":-2147483648}"#)
        for restored in [storedRegular, jsonRegular] {
            guard case let .uploadedRegular(id, partCount, digest, fingerprint) = restored else { return XCTFail("Expected regular upload") }
            XCTAssertEqual(id, 41)
            XCTAssertEqual(partCount, 7)
            XCTAssertEqual(digest, "stored-token")
            XCTAssertEqual(fingerprint, Int32.min)
        }

        let large = SecretChatOutgoingFileReference.uploadedLarge(id: Int64.max, partCount: 271, keyFingerprint: 19)
        let storedLarge = checkStorage(large) { fields in
            fields.encodeInt32(2, forKey: "v")
            fields.encodeInt64(Int64.max, forKey: "i")
            fields.encodeInt32(271, forKey: "p")
            fields.encodeInt32(19, forKey: "f")
        }
        let jsonLarge = try checkJSON(large, #"{"v":2,"i":9223372036854775807,"p":271,"f":19}"#)
        for restored in [storedLarge, jsonLarge] {
            guard case let .uploadedLarge(id, partCount, fingerprint) = restored else { return XCTFail("Expected large upload") }
            XCTAssertEqual(id, Int64.max)
            XCTAssertEqual(partCount, 271)
            XCTAssertEqual(fingerprint, 19)
        }
    }

    func testLegacyFileReferenceAndSizeDefaultsAndWideSizePrecedence() throws {
        let legacyReference = SecretChatOutgoingFileReference(decoder: decoder(PostboxEncoder()))
        guard case let .remote(id, accessHash) = legacyReference else { return XCTFail("Expected default remote reference") }
        XCTAssertEqual(id, 0)
        XCTAssertEqual(accessHash, 0)
        XCTAssertThrowsError(try JSONDecoder().decode(SecretChatOutgoingFileReference.self, from: Data("{}".utf8)))

        let reference = SecretChatOutgoingFileReference.remote(id: 9, accessHash: 11)
        let cases: [(Int32?, Int64?, Int64)] = [(Int32.max, nil, 2147483647), (15, 9007199254740993, 9007199254740993), (nil, nil, 0)]
        for (narrow, wide, expected) in cases {
            let fields = PostboxEncoder()
            fields.encodeObject(reference, forKey: "r")
            if let narrow { fields.encodeInt32(narrow, forKey: "s") }
            if let wide { fields.encodeInt64(wide, forKey: "s64") }
            fields.encodeBytes(MemoryBuffer(data: Data(repeating: 31, count: 32)), forKey: "k")
            fields.encodeBytes(MemoryBuffer(data: Data(repeating: 47, count: 32)), forKey: "i")

            let restored = SecretChatOutgoingFile(decoder: decoder(fields))
            XCTAssertEqual(restored.size, expected)
            XCTAssertEqual(restored.key.aesKey, Data(repeating: 31, count: 32))
            XCTAssertEqual(restored.key.aesIv, Data(repeating: 47, count: 32))
            let canonical = PostboxEncoder()
            restored.encode(canonical)
            let written = decoder(canonical)
            XCTAssertEqual(written.decodeOptionalInt64ForKey("s64"), expected)
            XCTAssertFalse(written.containsKey("s"))
        }
    }

    func testCurrentFileCodecPreservesSizeAndOpaqueStorageBytes() throws {
        let reference = SecretChatOutgoingFileReference.remote(id: 3, accessHash: -4)
        let keyBytes = Data(repeating: 1, count: 32)
        let ivBytes = Data(repeating: 2, count: 32)
        let file = SecretChatOutgoingFile(reference: reference, size: 9007199254740995, key: SecretFileEncryptionKey(aesKey: keyBytes, aesIv: ivBytes))
        let stored = checkStorage(file) { fields in
            fields.encodeObject(reference, forKey: "r")
            fields.encodeInt64(9007199254740995, forKey: "s64")
            fields.encodeBytes(MemoryBuffer(data: Data(repeating: 1, count: 32)), forKey: "k")
            fields.encodeBytes(MemoryBuffer(data: Data(repeating: 2, count: 32)), forKey: "i")
        }
        let restored = try checkJSON(file, """
        {"r":{"v":0,"i":3,"a":-4},"s64":9007199254740995,"k":"AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE=","i":"AgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgI="}
        """)
        for decoded in [stored, restored] {
            XCTAssertEqual(decoded.size, 9007199254740995)
            XCTAssertEqual(decoded.key.aesKey, Data(repeating: 1, count: 32))
            XCTAssertEqual(decoded.key.aesIv, Data(repeating: 2, count: 32))
            guard case let .remote(id, accessHash) = decoded.reference else { return XCTFail("Expected remote file") }
            XCTAssertEqual(id, 3)
            XCTAssertEqual(accessHash, -4)
        }
    }

    func testSendMessageStoresTupleAndOptionalFile() throws {
        let id = MessageId(peerId: PeerId(42), namespace: 3, id: Int32.max)
        let file = SecretChatOutgoingFile(reference: .uploadedLarge(id: 5, partCount: 2, keyFingerprint: 6), size: 9, key: syntheticFileBytes())
        let cases: [SecretChatOutgoingFile?] = [nil, file]
        for attachment in cases {
            let restored = checkStorage(SecretChatOutgoingOperationContents.sendMessage(layer: .layer144, id: id, file: attachment)) { fields in
                fields.encodeInt32(1, forKey: "r")
                fields.encodeInt32(144, forKey: "l")
                fields.encodeInt64(42, forKey: "i.p")
                fields.encodeInt32(3, forKey: "i.n")
                fields.encodeInt32(Int32.max, forKey: "i.i")
                if let attachment {
                    fields.encodeObject(attachment, forKey: "f")
                } else {
                    fields.encodeNil(forKey: "f")
                }
            }
            guard case let .sendMessage(layer, message, decodedFile) = restored else { return XCTFail("Expected send operation") }
            XCTAssertEqual(layer, .layer144)
            XCTAssertEqual(message, MessageId(peerId: PeerId(42), namespace: 3, id: Int32.max))
            if attachment == nil {
                XCTAssertNil(decodedFile)
            } else {
                let decodedFile = try XCTUnwrap(decodedFile)
                XCTAssertEqual(decodedFile.size, 9)
                guard case let .uploadedLarge(id, partCount, fingerprint) = decodedFile.reference else { return XCTFail("Expected large attachment") }
                XCTAssertEqual(id, 5)
                XCTAssertEqual(partCount, 2)
                XCTAssertEqual(fingerprint, 6)
            }
        }
    }

    func testStandalonePayloadRestoresRegisteredObjectsAndOmittedOptionals() throws {
        initializeAccountManagement()
        let payload = StandaloneSecretMessageContents(
            id: 9007199254740997, text: "Snow 雪", attributes: [ForwardCountMessageAttribute(count: 7)],
            media: TelegramMediaUnsupported(),
            file: SecretChatOutgoingFile(reference: .remote(id: 5, accessHash: 3), size: 6, key: syntheticFileBytes())
        )
        let encoder = PostboxEncoder()
        SecretChatOutgoingOperationContents.sendStandaloneMessage(layer: .layer101, contents: payload).encode(encoder)
        let fields = decoder(encoder)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("r"), 15)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("l"), 101)
        let jsonData = try XCTUnwrap(fields.decodeDataForKey("c"))
        let jsonObject = try XCTUnwrap(JSONSerialization.jsonObject(with: jsonData) as? [String: Any])
        XCTAssertEqual(Set(jsonObject.keys), Set(["i", "t", "a", "m", "f"]))
        XCTAssertEqual(jsonObject["i"] as? Int64, 9007199254740997)
        XCTAssertEqual(jsonObject["t"] as? String, "Snow 雪")
        XCTAssertEqual((jsonObject["a"] as? [String])?.count, 1)

        let restored = SecretChatOutgoingOperationContents(decoder: decoder(encoder))
        guard case let .sendStandaloneMessage(layer, decoded) = restored else { return XCTFail("Expected standalone message") }
        XCTAssertEqual(layer, .layer101)
        XCTAssertEqual(decoded.id, 9007199254740997)
        XCTAssertEqual(decoded.text, "Snow 雪")
        XCTAssertEqual(decoded.attributes.count, 1)
        XCTAssertEqual((decoded.attributes.first as? ForwardCountMessageAttribute)?.count, 7)
        XCTAssertTrue(decoded.media is TelegramMediaUnsupported)
        XCTAssertEqual(decoded.file?.size, 6)

        let minimal = StandaloneSecretMessageContents(id: 8, text: "", attributes: [], media: nil, file: nil)
        let restoredMinimal = try checkJSON(minimal, #"{"i":8,"t":"","a":[]}"#)
        XCTAssertEqual(restoredMinimal.id, 8)
        XCTAssertEqual(restoredMinimal.attributes.count, 0)
        XCTAssertNil(restoredMinimal.media)
        XCTAssertNil(restoredMinimal.file)
    }

    func testLegacyStandaloneRecordWithoutPayloadUsesEmptyContents() {
        let encoder = PostboxEncoder()
        encoder.encodeInt32(15, forKey: "r")
        encoder.encodeInt32(8, forKey: "l")

        let restored = SecretChatOutgoingOperationContents(decoder: decoder(encoder))

        guard case let .sendStandaloneMessage(layer, payload) = restored else { return XCTFail("Expected standalone message") }
        XCTAssertEqual(layer, .layer8)
        XCTAssertEqual(payload.id, 0)
        XCTAssertEqual(payload.text, "")
        XCTAssertEqual(payload.attributes.count, 0)
        XCTAssertNil(payload.media)
        XCTAssertNil(payload.file)
    }

    func testStandalonePayloadFiltersRootObjectsByStoredRole() throws {
        initializeAccountManagement()
        let attribute = PostboxEncoder()
        attribute.encodeRootObject(ForwardCountMessageAttribute(count: 4))
        let media = PostboxEncoder()
        media.encodeRootObject(TelegramMediaUnsupported())
        let data = try JSONSerialization.data(withJSONObject: [
            "i": 1, "t": "checked",
            "a": [media.makeData().base64EncodedString(), attribute.makeData().base64EncodedString()],
            "m": attribute.makeData().base64EncodedString()
        ] as [String: Any])

        let restored = try JSONDecoder().decode(StandaloneSecretMessageContents.self, from: data)

        XCTAssertEqual(restored.id, 1)
        XCTAssertEqual(restored.text, "checked")
        XCTAssertEqual(restored.attributes.count, 1)
        XCTAssertEqual((restored.attributes.first as? ForwardCountMessageAttribute)?.count, 4)
        XCTAssertNil(restored.media)
        XCTAssertNil(restored.file)
    }

    func testReadDeleteAndScreenshotKeepOrderedIdentifiers() {
        let ids: [Int64] = [9, Int64.min, 9, 9007199254740993]
        let read = checkStorage(SecretChatOutgoingOperationContents.readMessagesContent(layer: .layer46, actionGloballyUniqueId: 21, globallyUniqueIds: ids)) { fields in
            actionFields(fields, tag: 2, layer: 46, id: 21)
            fields.encodeInt64Array([9, Int64.min, 9, 9007199254740993], forKey: "u")
        }
        guard case let .readMessagesContent(readLayer, readAction, readIds) = read else { return XCTFail("Expected read operation") }
        XCTAssertEqual(readLayer, .layer46)
        XCTAssertEqual(readAction, 21)
        XCTAssertEqual(readIds, [9, Int64.min, 9, 9007199254740993])

        let delete = checkStorage(SecretChatOutgoingOperationContents.deleteMessages(layer: .layer73, actionGloballyUniqueId: -22, globallyUniqueIds: [])) { fields in
            actionFields(fields, tag: 3, layer: 73, id: -22)
            fields.encodeInt64Array([], forKey: "u")
        }
        guard case let .deleteMessages(deleteLayer, deleteAction, deleteIds) = delete else { return XCTFail("Expected delete operation") }
        XCTAssertEqual(deleteLayer, .layer73)
        XCTAssertEqual(deleteAction, -22)
        XCTAssertEqual(deleteIds, [])

        let message = MessageId(peerId: PeerId(142), namespace: 4, id: 71)
        let screenshot = checkStorage(SecretChatOutgoingOperationContents.screenshotMessages(layer: .layer101, actionGloballyUniqueId: 23, globallyUniqueIds: [13, 8], messageId: message)) { fields in
            actionFields(fields, tag: 4, layer: 101, id: 23)
            fields.encodeInt64Array([13, 8], forKey: "u")
            fields.encodeInt64(142, forKey: "m.p")
            fields.encodeInt32(4, forKey: "m.n")
            fields.encodeInt32(71, forKey: "m.i")
        }
        guard case let .screenshotMessages(screenshotLayer, screenshotAction, screenshotIds, screenshotId) = screenshot else { return XCTFail("Expected screenshot operation") }
        XCTAssertEqual(screenshotLayer, .layer101)
        XCTAssertEqual(screenshotAction, 23)
        XCTAssertEqual(screenshotIds, [13, 8])
        XCTAssertEqual(screenshotId, MessageId(peerId: PeerId(142), namespace: 4, id: 71))
    }

    func testResendNoopAndLayerSupportPreserveTypedFields() {
        let layerPairs: [(SecretChatSequenceBasedLayer, SecretChatLayer)] = [
            (.layer46, .layer46), (.layer73, .layer73), (.layer101, .layer101), (.layer144, .layer144)
        ]
        for (sequence, layer) in layerPairs {
            XCTAssertEqual(sequence.secretChatLayer, layer)
        }

        let resend = checkStorage(SecretChatOutgoingOperationContents.resendOperations(layer: .layer73, actionGloballyUniqueId: 9007199254740995, fromSeqNo: 0, toSeqNo: Int32.max)) { fields in
            actionFields(fields, tag: 6, layer: 73, id: 9007199254740995)
            fields.encodeInt32(0, forKey: "f")
            fields.encodeInt32(Int32.max, forKey: "t")
        }
        guard case let .resendOperations(layer, id, from, to) = resend else { return XCTFail("Expected resend operation") }
        XCTAssertEqual(layer, .layer73)
        XCTAssertEqual(id, 9007199254740995)
        XCTAssertEqual(from, 0)
        XCTAssertEqual(to, Int32.max)

        let report = checkStorage(SecretChatOutgoingOperationContents.reportLayerSupport(layer: .layer46, actionGloballyUniqueId: 27, layerSupport: 144)) { fields in
            actionFields(fields, tag: 7, layer: 46, id: 27)
            fields.encodeInt32(144, forKey: "l")
        }
        guard case let .reportLayerSupport(reportLayer, reportId, support) = report else { return XCTFail("Expected layer report") }
        XCTAssertEqual(reportLayer, .layer46)
        XCTAssertEqual(reportId, 27)
        XCTAssertEqual(support, 144)

        let noop = checkStorage(SecretChatOutgoingOperationContents.noop(layer: .layer144, actionGloballyUniqueId: Int64.min)) { fields in
            actionFields(fields, tag: 12, layer: 144, id: Int64.min)
        }
        guard case let .noop(noopLayer, noopId) = noop else { return XCTFail("Expected noop operation") }
        XCTAssertEqual(noopLayer, .layer144)
        XCTAssertEqual(noopId, Int64.min)
    }

    func testAutoremoveAndTerminationRoundTripDistinctFields() {
        let message = MessageId(peerId: PeerId(142), namespace: 1, id: 77)
        let timeout = checkStorage(SecretChatOutgoingOperationContents.setMessageAutoremoveTimeout(layer: .layer144, actionGloballyUniqueId: 35, timeout: 0, messageId: message)) { fields in
            actionFields(fields, tag: 13, layer: 144, id: 35)
            fields.encodeInt32(0, forKey: "t")
            fields.encodeInt64(142, forKey: "m.p")
            fields.encodeInt32(1, forKey: "m.n")
            fields.encodeInt32(77, forKey: "m.i")
        }
        guard case let .setMessageAutoremoveTimeout(layer, id, interval, target) = timeout else { return XCTFail("Expected timeout operation") }
        XCTAssertEqual(layer, .layer144)
        XCTAssertEqual(id, 35)
        XCTAssertEqual(interval, 0)
        XCTAssertEqual(target, MessageId(peerId: PeerId(142), namespace: 1, id: 77))

        let legacy = PostboxEncoder()
        legacy.encodeInt32(14, forKey: "r")
        legacy.encodeInt32(-3, forKey: "rs")
        let restoredLegacy = SecretChatOutgoingOperationContents(decoder: decoder(legacy))
        guard case let .terminate(legacySpam, legacyRemoval) = restoredLegacy else { return XCTFail("Expected legacy termination") }
        XCTAssertTrue(legacySpam)
        XCTAssertFalse(legacyRemoval)
        _ = checkStorage(restoredLegacy) { fields in
            fields.encodeInt32(14, forKey: "r")
            fields.encodeInt32(1, forKey: "rs")
            fields.encodeInt32(0, forKey: "requestRemoteHistoryRemoval")
        }

        let termination = checkStorage(SecretChatOutgoingOperationContents.terminate(reportSpam: false, requestRemoteHistoryRemoval: true)) { fields in
            fields.encodeInt32(14, forKey: "r")
            fields.encodeInt32(0, forKey: "rs")
            fields.encodeInt32(1, forKey: "requestRemoteHistoryRemoval")
        }
        guard case let .terminate(reportSpam, requestRemoval) = termination else { return XCTFail("Expected termination") }
        XCTAssertFalse(reportSpam)
        XCTAssertTrue(requestRemoval)
    }

    func testHandshakeAndRekeyRecordsStoreOpaqueBytesVerbatim() {
        let handshake = checkStorage(SecretChatOutgoingOperationContents.initialHandshakeAccept(
            gA: MemoryBuffer(data: Data([0, 3, 255])), accessHash: 9007199254740993, b: MemoryBuffer(data: Data([12, 0]))
        )) { fields in
            fields.encodeInt32(0, forKey: "r")
            fields.encodeBytes(MemoryBuffer(data: Data([0, 3, 255])), forKey: "g")
            fields.encodeInt64(9007199254740993, forKey: "h")
            fields.encodeBytes(MemoryBuffer(data: Data([12, 0])), forKey: "b")
        }
        guard case let .initialHandshakeAccept(left, hash, right) = handshake else { return XCTFail("Expected handshake record") }
        XCTAssertEqual(left.makeData(), Data([0, 3, 255]))
        XCTAssertEqual(hash, 9007199254740993)
        XCTAssertEqual(right.makeData(), Data([12, 0]))

        let request = checkStorage(SecretChatOutgoingOperationContents.pfsRequestKey(
            layer: .layer46, actionGloballyUniqueId: 8, rekeySessionId: 31, a: MemoryBuffer(data: Data([10, 0, 255]))
        )) { fields in
            actionFields(fields, tag: 8, layer: 46, id: 8)
            fields.encodeInt64(31, forKey: "s")
            fields.encodeBytes(MemoryBuffer(data: Data([10, 0, 255])), forKey: "a")
        }
        guard case let .pfsRequestKey(requestLayer, requestId, requestSession, requestBytes) = request else { return XCTFail("Expected request record") }
        XCTAssertEqual(requestLayer, .layer46)
        XCTAssertEqual(requestId, 8)
        XCTAssertEqual(requestSession, 31)
        XCTAssertEqual(requestBytes.makeData(), Data([10, 0, 255]))

        let accept = checkStorage(SecretChatOutgoingOperationContents.pfsAcceptKey(
            layer: .layer73, actionGloballyUniqueId: 9, rekeySessionId: 32,
            gA: MemoryBuffer(data: Data([5, 0, 6])), b: MemoryBuffer(data: Data([255, 1]))
        )) { fields in
            actionFields(fields, tag: 9, layer: 73, id: 9)
            fields.encodeInt64(32, forKey: "s")
            fields.encodeBytes(MemoryBuffer(data: Data([5, 0, 6])), forKey: "g")
            fields.encodeBytes(MemoryBuffer(data: Data([255, 1])), forKey: "b")
        }
        guard case let .pfsAcceptKey(acceptLayer, acceptId, acceptSession, first, second) = accept else { return XCTFail("Expected accept record") }
        XCTAssertEqual(acceptLayer, .layer73)
        XCTAssertEqual(acceptId, 9)
        XCTAssertEqual(acceptSession, 32)
        XCTAssertEqual(first.makeData(), Data([5, 0, 6]))
        XCTAssertEqual(second.makeData(), Data([255, 1]))
    }

    func testRekeyControlRecordsKeepSessionAndFingerprintWidths() {
        let abort = checkStorage(SecretChatOutgoingOperationContents.pfsAbortSession(layer: .layer101, actionGloballyUniqueId: 18, rekeySessionId: 9007199254740995)) { fields in
            actionFields(fields, tag: 10, layer: 101, id: 18)
            fields.encodeInt64(9007199254740995, forKey: "s")
        }
        guard case let .pfsAbortSession(layer, id, session) = abort else { return XCTFail("Expected abort record") }
        XCTAssertEqual(layer, .layer101)
        XCTAssertEqual(id, 18)
        XCTAssertEqual(session, 9007199254740995)

        let commit = checkStorage(SecretChatOutgoingOperationContents.pfsCommitKey(layer: .layer144, actionGloballyUniqueId: 19, rekeySessionId: -20, keyFingerprint: Int64.min)) { fields in
            actionFields(fields, tag: 11, layer: 144, id: 19)
            fields.encodeInt64(-20, forKey: "s")
            fields.encodeInt64(Int64.min, forKey: "f")
        }
        guard case let .pfsCommitKey(commitLayer, commitId, commitSession, fingerprint) = commit else { return XCTFail("Expected commit record") }
        XCTAssertEqual(commitLayer, .layer144)
        XCTAssertEqual(commitId, 19)
        XCTAssertEqual(commitSession, -20)
        XCTAssertEqual(fingerprint, Int64.min)
    }

    func testOperationEnvelopeNormalizesFlagsAndOnlyUpdatesDelivery() {
        let contents = SecretChatOutgoingOperationContents.clearHistory(layer: .layer8, actionGloballyUniqueId: 36)
        _ = checkStorage(contents) { fields in
            actionFields(fields, tag: 5, layer: 8, id: 36)
        }
        let legacy = PostboxEncoder()
        legacy.encodeObject(contents, forKey: "c")
        legacy.encodeInt32(-1, forKey: "m")
        let original = SecretChatOutgoingOperation(decoder: decoder(legacy))
        XCTAssertTrue(original.mutable)
        XCTAssertFalse(original.delivered)

        let updated = original.withUpdatedDelivered(true)
        let restored = checkStorage(updated) { fields in
            fields.encodeObject(contents, forKey: "c")
            fields.encodeInt32(1, forKey: "m")
            fields.encodeInt32(1, forKey: "d")
        }
        XCTAssertFalse(original.delivered)
        XCTAssertTrue(restored.mutable)
        XCTAssertTrue(restored.delivered)
        guard case let .clearHistory(layer, id) = restored.contents else { return XCTFail("Expected history clear") }
        XCTAssertEqual(layer, .layer8)
        XCTAssertEqual(id, 36)

        let defaults = PostboxEncoder()
        defaults.encodeObject(contents, forKey: "c")
        let missingFlags = SecretChatOutgoingOperation(decoder: decoder(defaults))
        XCTAssertFalse(missingFlags.mutable)
        XCTAssertFalse(missingFlags.delivered)
        _ = checkStorage(missingFlags) { fields in
            fields.encodeObject(contents, forKey: "c")
            fields.encodeInt32(0, forKey: "m")
            fields.encodeInt32(0, forKey: "d")
        }
    }

    private func actionFields(_ fields: PostboxEncoder, tag: Int32, layer: Int32, id: Int64) {
        fields.encodeInt32(tag, forKey: "r")
        fields.encodeInt32(layer, forKey: "l")
        fields.encodeInt64(id, forKey: "i")
    }

    private func decoder(_ encoder: PostboxEncoder) -> PostboxDecoder {
        PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))
    }

    private func checkStorage<Value: PostboxCoding>(
        _ value: Value, file: StaticString = #filePath, line: UInt = #line, fields: (PostboxEncoder) -> Void
    ) -> Value {
        let actual = PostboxEncoder()
        value.encode(actual)
        let expected = PostboxEncoder()
        fields(expected)
        XCTAssertEqual(actual.makeData(), expected.makeData(), file: file, line: line)
        return Value(decoder: decoder(actual))
    }

    private func checkJSON<Value: Codable>(_ value: Value, _ expected: String, file: StaticString = #filePath, line: UInt = #line) throws -> Value {
        let data = try JSONEncoder().encode(value)
        let actualFields = try JSONSerialization.jsonObject(with: data)
        let expectedFields = try JSONSerialization.jsonObject(with: Data(expected.utf8))
        XCTAssertEqual(
            try JSONSerialization.data(withJSONObject: actualFields, options: .sortedKeys),
            try JSONSerialization.data(withJSONObject: expectedFields, options: .sortedKeys), file: file, line: line
        )
        return try JSONDecoder().decode(Value.self, from: data)
    }

    private func syntheticFileBytes() -> SecretFileEncryptionKey {
        SecretFileEncryptionKey(aesKey: Data(repeating: 1, count: 32), aesIv: Data(repeating: 2, count: 32))
    }
}
