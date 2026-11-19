import XCTest
import Postbox
import TelegramApi
@testable import TelegramCore

/// `messageActionGramTransfer`'s `onramp_provider_name` (flags.2) is kept on `.gramTransfer` and survives the message
/// being stored and read back; a transfer stored before the field existed reads back without one.
final class GramTransferActionTests: XCTestCase {
    private func apiTransfer(onrampProviderName: String?) -> Api.MessageAction {
        var flags: Int32 = 1 << 0
        if onrampProviderName != nil {
            flags |= 1 << 2
        }
        return .messageActionGramTransfer(.init(flags: flags, amount: 5_000_000_000, peerAddress: "UQAddress", transactionId: "tx", comment: "hi", onrampProviderName: onrampProviderName))
    }

    private func roundTrip(_ action: TelegramMediaActionType) -> TelegramMediaActionType {
        let encoder = PostboxEncoder()
        action.encode(encoder)
        return TelegramMediaActionType(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
    }

    func testApiTransferCarriesTheOnrampProvider() {
        let action = telegramMediaActionFromApiAction(self.apiTransfer(onrampProviderName: "Provider"))?.action
        XCTAssertEqual(action, .gramTransfer(amount: 5_000_000_000, peerAddress: "UQAddress", transactionId: "tx", comment: "hi", commentEncrypted: false, onrampProviderName: "Provider"))
    }

    func testApiTransferWithoutTheFlagHasNoProvider() {
        let action = telegramMediaActionFromApiAction(self.apiTransfer(onrampProviderName: nil))?.action
        XCTAssertEqual(action, .gramTransfer(amount: 5_000_000_000, peerAddress: "UQAddress", transactionId: "tx", comment: "hi", commentEncrypted: false, onrampProviderName: nil))
    }

    func testTransferRoundTripsWithAndWithoutTheProvider() {
        for provider in ["Provider", nil] as [String?] {
            let action = TelegramMediaActionType.gramTransfer(amount: 1, peerAddress: "a", transactionId: "t", comment: nil, commentEncrypted: true, onrampProviderName: provider)
            XCTAssertEqual(self.roundTrip(action), action)
        }
    }

    // A row written before `onrampProviderName` existed: the same keys, without that one.
    func testTransferStoredWithoutTheKeyReadsBackWithoutAProvider() {
        let encoder = PostboxEncoder()
        encoder.encodeInt32(67, forKey: "_rawValue")
        encoder.encodeBool(false, forKey: "commentEncrypted")
        encoder.encodeInt64(7, forKey: "amount")
        encoder.encodeString("addr", forKey: "peerAddress")
        encoder.encodeString("tx", forKey: "transactionId")
        encoder.encodeNil(forKey: "comment")
        let decoded = TelegramMediaActionType(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
        XCTAssertEqual(decoded, .gramTransfer(amount: 7, peerAddress: "addr", transactionId: "tx", comment: nil, commentEncrypted: false, onrampProviderName: nil))
    }
}
