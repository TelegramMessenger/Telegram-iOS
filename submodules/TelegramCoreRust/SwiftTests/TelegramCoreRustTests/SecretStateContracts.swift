import Foundation
import Postbox
import XCTest
@testable import TelegramCore

final class SecretStateContracts: XCTestCase {
    func testReplay() throws {
        try replay("secret-state", evaluate: observeSecretState)
    }

    func testKeychainPersistsOrderedKeysAndBytesIndependentlyOfEquality() throws {
        let indefinite = SecretChatKeyValidity.indefinite
        let range = SecretChatKeyValidity.sequenceBasedIndexRange(fromCanonicalIndex: -5)
        let key = SecretChatKey(fingerprint: Int64.min, key: self.buffer([0, 255, 8]), validity: indefinite, useCount: 12)
        let differentBytes = SecretChatKey(fingerprint: Int64.min, key: self.buffer([1, 2]), validity: indefinite, useCount: 12)
        let newer = SecretChatKey(fingerprint: 9_007_199_254_740_993, key: self.buffer([5, 7]), validity: range, useCount: 16)
        XCTAssertEqual(key, differentBytes)
        XCTAssertNotEqual(self.encode(key), self.encode(differentBytes))
        let chain = SecretChatKeychain(keys: [key, newer])
        let wire = self.fields(self.encode(chain))
        let persisted: [SecretChatKey] = wire.decodeObjectArrayWithDecoderForKey("k")
        XCTAssertEqual(persisted.map(\.fingerprint), [Int64.min, 9_007_199_254_740_993])
        XCTAssertEqual(persisted.map { $0.key.makeData() }, [Data([0, 255, 8]), Data([5, 7])])
        XCTAssertEqual(persisted.map(\.useCount), [12, 16])
        XCTAssertEqual(persisted.map(\.validity), [.indefinite, .sequenceBasedIndexRange(fromCanonicalIndex: -5)])

        let decoded = self.roundTrip(chain)
        XCTAssertEqual(decoded, chain)
        XCTAssertEqual(decoded.indefinitelyValidKey()?.fingerprint, Int64.min)
        XCTAssertEqual(decoded.latestKey(validForSequenceBasedCanonicalIndex: -6)?.fingerprint, Int64.min)
        XCTAssertEqual(decoded.latestKey(validForSequenceBasedCanonicalIndex: -5)?.fingerprint, 9_007_199_254_740_993)
        let updated = decoded.withUpdatedKey(fingerprint: key.fingerprint) { $0?.withIncrementedUseCount() }
        XCTAssertEqual(updated.keys.map(\.useCount), [13, 16])
        XCTAssertEqual(updated.keys.first?.key.makeData(), Data([0, 255, 8]))
        XCTAssertEqual(decoded.keys.first?.useCount, 12)

        let record = self.fields(self.encode(newer))
        XCTAssertEqual(record.decodeOptionalInt64ForKey("f"), 9_007_199_254_740_993)
        XCTAssertEqual(record.decodeBytesForKey("k")?.makeData(), Data([5, 7]))
        XCTAssertEqual(record.decodeOptionalInt32ForKey("u"), 16)
        let validity = try self.nested(record, "v", as: SecretChatKeyValidity.self)
        XCTAssertEqual(validity, range)
        let bounds = self.fields(self.encode(validity))
        XCTAssertEqual(bounds.decodeOptionalInt32ForKey("r"), 1)
        XCTAssertEqual(bounds.decodeOptionalInt32ForKey("l"), -5)
        let noBounds = self.fields(self.encode(indefinite))
        XCTAssertEqual(noBounds.decodeOptionalInt32ForKey("r"), 0)
        XCTAssertFalse(noBounds.containsKey("l"))
    }

    func testHandshakeAndEmbeddedPhaseDiscriminantsRoundTrip() throws {
        let p = self.buffer([0, 8, 255])
        let a = self.buffer([87, 6, 0, 90])
        let requested = SecretChatHandshakeState.requested(g: 7, p: p, a: a)
        let accepting = SecretChatHandshakeState.accepting
        let requestedRecord = self.fields(self.encode(requested))
        XCTAssertEqual(requestedRecord.decodeOptionalInt32ForKey("r"), 1)
        XCTAssertEqual(requestedRecord.decodeOptionalInt32ForKey("g"), 7)
        XCTAssertEqual(requestedRecord.decodeBytesForKey("p")?.makeData(), Data([0, 8, 255]))
        XCTAssertEqual(requestedRecord.decodeBytesForKey("a")?.makeData(), Data([87, 6, 0, 90]))
        let acceptingRecord = self.fields(self.encode(accepting))
        XCTAssertEqual(acceptingRecord.decodeOptionalInt32ForKey("r"), 0)
        XCTAssertFalse(acceptingRecord.containsKey("g"))
        XCTAssertFalse(acceptingRecord.containsKey("p"))
        XCTAssertFalse(acceptingRecord.containsKey("a"))
        XCTAssertEqual(self.roundTrip(accepting), .accepting)
        guard case let .requested(g, decodedP, decodedA) = self.roundTrip(requested) else {
            return XCTFail("Expected the stored requested handshake")
        }
        XCTAssertEqual(g, 7)
        XCTAssertEqual(decodedP.makeData(), Data([0, 8, 255]))
        XCTAssertEqual(decodedA.makeData(), Data([87, 6, 0, 90]))

        let sequence = self.sequence(layer: .layer101)
        let phases: [(SecretChatEmbeddedState, Int32, SecretChatEmbeddedPeerState, Bool)] = [
            (.terminated, 0, .terminated, false),
            (.handshake(accepting), 1, .handshake, true),
            (.handshake(requested), 1, .handshake, true),
            (.basicLayer, 2, .active, false),
            (.sequenceBasedLayer(sequence), 3, .active, true)
        ]
        for (phase, tag, peerState, hasRecord) in phases {
            let record = self.fields(self.encode(phase))
            XCTAssertEqual(record.decodeOptionalInt32ForKey("r"), tag)
            XCTAssertEqual(record.containsKey("s"), hasRecord)
            let decoded = self.roundTrip(phase)
            XCTAssertEqual(decoded, phase)
            XCTAssertEqual(decoded.peerState, peerState)
        }
        let handshakeRecord = self.fields(self.encode(SecretChatEmbeddedState.handshake(requested)))
        XCTAssertEqual(try self.nested(handshakeRecord, "s", as: SecretChatHandshakeState.self), requested)
    }

    func testRekeySessionPersistsEveryPhaseAndRequestedConfiguration() throws {
        let requestBytes = self.buffer([0, 76, 255])
        let config = SecretChatEncryptionConfig(g: 7, p: self.buffer([0, 22, 95]), version: -11)
        let altered = SecretChatEncryptionConfig(g: 4, p: self.buffer([4, 15]), version: -12)
        let request = SecretChatRekeySessionData.requested(a: requestBytes, config: config)
        let changedConfiguration = SecretChatRekeySessionData.requested(a: requestBytes, config: altered)
        XCTAssertEqual(request, changedConfiguration)
        XCTAssertNotEqual(self.encode(request), self.encode(changedConfiguration))
        let phases: [(Int32, SecretChatRekeySessionData)] = [
            (0, .requesting), (1, request), (2, .accepting),
            (3, .accepted(key: self.buffer([0, 128, 255]), keyFingerprint: -9_007_199_254_740_993))
        ]
        for (tag, data) in phases {
            let session = SecretChatRekeySessionState(id: Int64.max, data: data)
            let sessionRecord = self.fields(self.encode(session))
            XCTAssertEqual(sessionRecord.decodeOptionalInt64ForKey("i"), Int64.max)
            let decodedData = try self.nested(sessionRecord, "d", as: SecretChatRekeySessionData.self)
            let record = self.fields(self.encode(decodedData))
            XCTAssertEqual(record.decodeOptionalInt32ForKey("r"), tag)
            XCTAssertEqual(self.roundTrip(session), session)
            switch decodedData {
            case .requesting, .accepting:
                for key in ["a", "c", "k", "f"] {
                    XCTAssertFalse(record.containsKey(key))
                }
            case let .requested(a, config):
                XCTAssertEqual(a.makeData(), Data([0, 76, 255]))
                XCTAssertEqual(record.decodeBytesForKey("a")?.makeData(), Data([0, 76, 255]))
                XCTAssertEqual(config.g, 7)
                XCTAssertEqual(config.p.makeData(), Data([0, 22, 95]))
                XCTAssertEqual(config.version, -11)
                let storedConfig = try self.nested(record, "c", as: SecretChatEncryptionConfig.self)
                let configRecord = self.fields(self.encode(storedConfig))
                XCTAssertEqual(configRecord.decodeOptionalInt32ForKey("g"), 7)
                XCTAssertEqual(configRecord.decodeBytesForKey("p")?.makeData(), Data([0, 22, 95]))
                XCTAssertEqual(configRecord.decodeOptionalInt32ForKey("v"), -11)
            case let .accepted(key, fingerprint):
                XCTAssertEqual(key.makeData(), Data([0, 128, 255]))
                XCTAssertEqual(fingerprint, -9_007_199_254_740_993)
                XCTAssertEqual(record.decodeBytesForKey("k")?.makeData(), Data([0, 128, 255]))
                XCTAssertEqual(record.decodeOptionalInt64ForKey("f"), -9_007_199_254_740_993)
            }
        }
    }

    func testSequenceLayerDecodesLegacyFallbackAndDistinguishesZeroFromMissing() throws {
        for (raw, layer) in [(46, SecretChatSequenceBasedLayer.layer46), (73, .layer73), (101, .layer101), (144, .layer144)] {
            let original = self.sequence(layer: layer, top: 0)
            let record = self.fields(self.encode(original))
            XCTAssertEqual(record.decodeOptionalInt32ForKey("bi"), -14)
            XCTAssertEqual(record.decodeOptionalInt32ForKey("bo"), 203)
            XCTAssertEqual(record.decodeOptionalInt32ForKey("pi"), 0)
            XCTAssertTrue(record.decodeNilForKey("rs"))
            let negotiation = try self.nested(record, "ln", as: SecretChatLayerNegotiationState.self)
            let negotiationRecord = self.fields(self.encode(negotiation))
            XCTAssertEqual(negotiationRecord.decodeOptionalInt32ForKey("a"), Int32(raw))
            XCTAssertEqual(negotiationRecord.decodeOptionalInt32ForKey("lr"), 0)
            XCTAssertTrue(negotiationRecord.decodeNilForKey("rr"))
            let decoded = self.roundTrip(original)
            XCTAssertEqual(decoded, original)
            XCTAssertEqual(decoded.layerNegotiationState.activeLayer.secretChatLayer.rawValue, Int32(raw))
            XCTAssertEqual(decoded.topProcessedCanonicalIncomingOperationIndex, 0)
            XCTAssertEqual(decoded.canonicalIncomingOperationIndex(-20), -6)
            XCTAssertEqual(decoded.canonicalOutgoingOperationIndex(211), 8)
            XCTAssertEqual(decoded.outgoingOperationIndexFromCanonicalOperationIndex(-8), 195)
        }

        let unsupported = self.fields(self.record { encoder in
            encoder.encodeInt32(999, forKey: "a")
            encoder.encodeInt32(-17, forKey: "rr")
        })
        let fallback = SecretChatLayerNegotiationState(decoder: unsupported)
        XCTAssertEqual(fallback.activeLayer, .layer73)
        XCTAssertNil(fallback.locallyRequestedLayer)
        XCTAssertEqual(fallback.remotelyRequestedLayer, -17)
        let unversioned = SecretChatLayerNegotiationState(decoder: self.fields(Data()))
        XCTAssertEqual(unversioned.activeLayer, .layer73)
        XCTAssertNil(unversioned.remotelyRequestedLayer)
        let sparse = SecretChatSequenceBasedLayerState(decoder: self.fields(self.record { $0.encodeObject(fallback, forKey: "ln") }))
        XCTAssertEqual(sparse.baseIncomingOperationIndex, 0)
        XCTAssertEqual(sparse.baseOutgoingOperationIndex, 0)
        XCTAssertNil(sparse.rekeyState)
        XCTAssertNil(sparse.topProcessedCanonicalIncomingOperationIndex)
        let sparseRecord = self.fields(self.encode(sparse))
        XCTAssertTrue(sparseRecord.decodeNilForKey("pi"))
        XCTAssertTrue(sparseRecord.decodeNilForKey("rs"))
    }

    func testSecretStateKeepsNestedFieldsAndFingerprintBytesAndSupportsSparseRecords() throws {
        let key = SecretChatKey(fingerprint: -49, key: self.buffer([90, 0, 91]), validity: .indefinite, useCount: 6)
        let sha1Bytes = Data((1 ... 20).map { UInt8($0) })
        let sha256Bytes = Data((21 ... 52).map { UInt8($0) })
        let fingerprint = SecretChatKeyFingerprint(sha1: .init(digest: sha1Bytes), sha256: .init(digest: sha256Bytes))
        let accepted = SecretChatRekeySessionState(id: -900, data: .accepted(key: self.buffer([3, 4, 0]), keyFingerprint: -51))
        let layer = self.sequence(layer: .layer144, top: 708).withUpdatedRekeyState(accepted)
        let state = SecretChatState(role: .participant, embeddedState: .sequenceBasedLayer(layer), keychain: .init(keys: [key]), keyFingerprint: fingerprint, messageAutoremoveTimeout: 0)
        let decoded = self.roundTrip(state)
        XCTAssertTrue(state.equals(decoded))
        XCTAssertFalse(state.equals(RegularChatState(invalidatedPts: nil)))
        XCTAssertEqual(decoded.role, .participant)
        XCTAssertEqual(decoded.messageAutoremoveTimeout, 0)
        XCTAssertEqual(decoded.keychain.keys.first?.key.makeData(), Data([90, 0, 91]))
        let storedFingerprint = try XCTUnwrap(decoded.keyFingerprint)
        XCTAssertEqual(storedFingerprint.sha1.data(), sha1Bytes)
        XCTAssertEqual(storedFingerprint.sha256.data(), sha256Bytes)
        XCTAssertEqual(storedFingerprint.sha1.k0, 0x0807060504030201)
        XCTAssertEqual(storedFingerprint.sha1.k1, 0x100f0e0d0c0b0a09)
        XCTAssertEqual(storedFingerprint.sha1.k2, 0x14131211)
        XCTAssertEqual(storedFingerprint.sha256.k0, 0x1c1b1a1918171615)
        XCTAssertEqual(storedFingerprint.sha256.k1, 0x24232221201f1e1d)
        XCTAssertEqual(storedFingerprint.sha256.k2, 0x2c2b2a2928272625)
        XCTAssertEqual(storedFingerprint.sha256.k3, 0x34333231302f2e2d)

        let outer = self.fields(self.encode(state))
        XCTAssertEqual(outer.decodeOptionalInt32ForKey("r"), 1)
        XCTAssertEqual(outer.decodeOptionalInt32ForKey("a"), 0)
        XCTAssertEqual(try self.nested(outer, "k", as: SecretChatKeychain.self).keys.first?.fingerprint, -49)
        XCTAssertEqual(try self.nested(outer, "f", as: SecretChatKeyFingerprint.self), fingerprint)
        guard case let .sequenceBasedLayer(storedLayer) = try self.nested(outer, "s", as: SecretChatEmbeddedState.self),
              case let .accepted(storedKey, storedKeyFingerprint)? = storedLayer.rekeyState?.data else {
            return XCTFail("Expected a persisted accepted rekey session")
        }
        XCTAssertEqual(storedLayer.rekeyState?.id, -900)
        XCTAssertEqual(storedLayer.topProcessedCanonicalIncomingOperationIndex, 708)
        XCTAssertEqual(storedKey.makeData(), Data([3, 4, 0]))
        XCTAssertEqual(storedKeyFingerprint, -51)

        let clearedFingerprint = state.withUpdatedKeyFingerprint(nil)
        XCTAssertEqual(clearedFingerprint, state)
        XCTAssertNotEqual(self.encode(clearedFingerprint), self.encode(state))
        XCTAssertNil(self.roundTrip(clearedFingerprint).keyFingerprint)
        let clearedTimeout = clearedFingerprint.withUpdatedMessageAutoremoveTimeout(nil)
        XCTAssertNotEqual(clearedTimeout, state)
        let nilFields = self.fields(self.encode(clearedTimeout))
        XCTAssertTrue(nilFields.decodeNilForKey("f"))
        XCTAssertTrue(nilFields.decodeNilForKey("a"))

        let legacy = SecretChatState(decoder: self.fields(self.record {
            $0.encodeObject(SecretChatEmbeddedState.basicLayer, forKey: "s")
            $0.encodeObject(SecretChatKeychain(keys: []), forKey: "k")
        }))
        XCTAssertEqual(legacy.role, .creator)
        XCTAssertEqual(legacy.embeddedState, .basicLayer)
        XCTAssertTrue(legacy.keychain.keys.isEmpty)
        XCTAssertNil(legacy.keyFingerprint)
        XCTAssertNil(legacy.messageAutoremoveTimeout)
    }

    private func sequence(layer: SecretChatSequenceBasedLayer, top: Int32? = nil) -> SecretChatSequenceBasedLayerState {
        let negotiation = SecretChatLayerNegotiationState(activeLayer: layer, locallyRequestedLayer: 0, remotelyRequestedLayer: nil)
        return SecretChatSequenceBasedLayerState(layerNegotiationState: negotiation, rekeyState: nil, baseIncomingOperationIndex: -14, baseOutgoingOperationIndex: 203, topProcessedCanonicalIncomingOperationIndex: top)
    }

    private func buffer(_ bytes: [UInt8]) -> MemoryBuffer {
        return MemoryBuffer(data: Data(bytes))
    }

    private func record(_ write: (PostboxEncoder) -> Void) -> Data {
        let encoder = PostboxEncoder()
        write(encoder)
        return encoder.makeData()
    }

    private func encode(_ value: PostboxCoding) -> Data {
        return self.record(value.encode)
    }

    private func fields(_ data: Data) -> PostboxDecoder {
        return PostboxDecoder(buffer: MemoryBuffer(data: data))
    }

    private func roundTrip<T: PostboxCoding>(_ value: T) -> T {
        return T(decoder: self.fields(self.encode(value)))
    }

    private func nested<T: PostboxCoding>(_ fields: PostboxDecoder, _ key: String, as _: T.Type) throws -> T {
        return try XCTUnwrap(fields.decodeObjectForKey(key, decoder: { T(decoder: $0) }) as? T)
    }
}
