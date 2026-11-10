import XCTest
import Foundation
import TelegramApi
@testable import TelegramCore

final class WidgetWalletQueryTests: XCTestCase {
    private let stateInit = Data(base64Encoded: "te6ccgEBAQEAAgAAAA==")!

    func testDataQuerySetsOnlyTheWalletFlag() {
        for wantsWallet in [false, true] {
            guard case let .widgetQueryTypeData(value) = BotWidgetQueryType.data(withWallet: wantsWallet).apiType else { return XCTFail() }
            XCTAssertEqual(value.flags, wantsWallet ? 1 : 0)
        }
    }

    func testTransactionCarriesDeviceWalletProofAndExactNormalizedHash() {
        let key = Data(repeating: 42, count: 32)
        let wallet = BotWidgetUserWallet(address: "device-wallet", balance: 123456789, publicKey: key, stateInit: stateInit)
        guard case let .widgetQueryTypeSentTransaction(value) = BotWidgetQueryType.sentTransaction(wallet: wallet, messageHash: "normalised-hash==").apiType,
              case let .userWallet(device) = value.wallet else { return XCTFail() }
        XCTAssertEqual(value.msgHash, "normalised-hash==")
        XCTAssertEqual(device.address, "device-wallet")
        XCTAssertEqual(device.balance, 123456789)
        XCTAssertEqual(device.flags, 1)
        XCTAssertEqual(device.publicKey?.makeData(), key)
        XCTAssertEqual(device.stateInit?.makeData(), stateInit)
    }

    func testSignatureResultIsForwardedVerbatimWithBothProofFields() {
        let result = #"{"signature":"abc=","domain":"bot42","timestamp":123,"payload":{"type":"text","text":"Pay"}}"#
        let key = Data(repeating: 7, count: 32)
        let wallet = BotWidgetUserWallet(address: "local-wallet", balance: 7, publicKey: key, stateInit: stateInit)
        guard case let .widgetQueryTypeSignData(value) = BotWidgetQueryType.signData(wallet: wallet, data: result).apiType,
              case let .userWallet(device) = value.wallet,
              case let .dataJSON(json) = value.signData else { return XCTFail() }
        XCTAssertEqual(json.data, result)
        XCTAssertEqual(device.flags, 1)
        XCTAssertEqual(device.publicKey?.makeData(), key)
        XCTAssertEqual(device.stateInit?.makeData(), stateInit)
        XCTAssertEqual(device.address, "local-wallet")
    }

    func testWalletWithoutProofOmitsBothFieldsUnderTheSharedFlag() {
        let wallet = BotWidgetUserWallet(address: "local-wallet", balance: 7)
        guard case let .userWallet(device) = wallet.apiWallet else { return XCTFail() }
        XCTAssertEqual(device.flags, 0)
        XCTAssertNil(device.publicKey)
        XCTAssertNil(device.stateInit)
        XCTAssertNil(wallet.publicKey)
        XCTAssertNil(wallet.stateInit)
    }
}
