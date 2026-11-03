import XCTest
import Postbox
import TelegramApi
@testable import TelegramCore

final class GramTransferOnrampWireTests: XCTestCase {
    private func appendString(_ value: String, to buffer: Buffer) {
        let bytes = Array(value.utf8)
        var data = Data()
        if bytes.count < 254 {
            data.append(UInt8(bytes.count))
            data.append(contentsOf: bytes)
            while data.count % 4 != 0 {
                data.append(0)
            }
        } else {
            data.append(254)
            data.append(UInt8(bytes.count & 0xff))
            data.append(UInt8((bytes.count >> 8) & 0xff))
            data.append(UInt8((bytes.count >> 16) & 0xff))
            data.append(contentsOf: bytes)
            while data.count % 4 != 0 {
                data.append(0)
            }
        }
        data.withUnsafeBytes { raw in
            buffer.appendBytes(raw.baseAddress!, length: UInt(raw.count))
        }
    }

    private func parse(constructor: UInt32, flags: Int32, comment: String?, provider: String?) -> TelegramMediaActionType? {
        let buffer = Buffer()
        buffer.appendInt32(Int32(bitPattern: constructor))
        buffer.appendInt32(flags)
        buffer.appendInt64(1_500_000_000)
        self.appendString("UQAddress", to: buffer)
        self.appendString("tx-1", to: buffer)
        if let comment {
            self.appendString(comment, to: buffer)
        }
        if let provider {
            self.appendString(provider, to: buffer)
        }
        guard let parsed = Api.parse(buffer) as? Api.MessageAction else {
            return nil
        }
        return telegramMediaActionFromApiAction(parsed)?.action
    }

    func testCurrentLayoutCarriesTheOnrampProvider() {
        let action = self.parse(constructor: 0x34f87469, flags: (1 << 0) | (1 << 2), comment: "hi", provider: "MoonPay")
        guard case let .gramTransfer(amount, peerAddress, transactionId, comment, commentEncrypted, onrampProviderName)? = action else {
            return XCTFail("not a gram transfer: \(String(describing: action))")
        }
        XCTAssertEqual(amount, 1_500_000_000)
        XCTAssertEqual(peerAddress, "UQAddress")
        XCTAssertEqual(transactionId, "tx-1")
        XCTAssertEqual(comment, "hi")
        XCTAssertFalse(commentEncrypted)
        XCTAssertEqual(onrampProviderName, "MoonPay")
    }

    func testCurrentLayoutWithoutAProvider() {
        let action = self.parse(constructor: 0x34f87469, flags: 1 << 1, comment: nil, provider: nil)
        guard case let .gramTransfer(_, _, _, comment, commentEncrypted, onrampProviderName)? = action else {
            return XCTFail("not a gram transfer: \(String(describing: action))")
        }
        XCTAssertNil(comment)
        XCTAssertTrue(commentEncrypted)
        XCTAssertNil(onrampProviderName)
    }

    func testLegacyLayoutStillParses() {
        let action = self.parse(constructor: 0x9329ea33, flags: 1 << 0, comment: "old", provider: nil)
        guard case let .gramTransfer(amount, _, transactionId, comment, _, onrampProviderName)? = action else {
            return XCTFail("not a gram transfer: \(String(describing: action))")
        }
        XCTAssertEqual(amount, 1_500_000_000)
        XCTAssertEqual(transactionId, "tx-1")
        XCTAssertEqual(comment, "old")
        XCTAssertNil(onrampProviderName)
    }

    func testTheProviderIsStored() {
        let original = TelegramMediaAction(action: .gramTransfer(amount: 5, peerAddress: "a", transactionId: "t", comment: nil, commentEncrypted: false, onrampProviderName: "Mercuryo"))
        let encoder = PostboxEncoder()
        original.encode(encoder)
        let decoded = TelegramMediaAction(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
        guard case let .gramTransfer(_, _, _, _, _, onrampProviderName) = decoded.action else {
            return XCTFail("not a gram transfer")
        }
        XCTAssertEqual(onrampProviderName, "Mercuryo")

        let plain = TelegramMediaAction(action: .gramTransfer(amount: 5, peerAddress: "a", transactionId: "t", comment: nil, commentEncrypted: false))
        let plainEncoder = PostboxEncoder()
        plain.encode(plainEncoder)
        let plainDecoded = TelegramMediaAction(decoder: PostboxDecoder(buffer: MemoryBuffer(data: plainEncoder.makeData())))
        guard case let .gramTransfer(_, _, _, _, _, plainProvider) = plainDecoded.action else {
            return XCTFail("not a gram transfer")
        }
        XCTAssertNil(plainProvider)
    }
}
