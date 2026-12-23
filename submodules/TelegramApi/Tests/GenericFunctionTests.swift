import Foundation
import XCTest
@testable import TelegramApi

final class GenericFunctionTests: XCTestCase {
    private typealias Call = (FunctionDescription, Buffer, DeserializeFunctionResponse<Api.Bool>)

    private func bytes(_ hex: String) -> Data {
        let values = hex.split(separator: " ").map { UInt8($0, radix: 16)! }
        return Data(values)
    }

    func testEveryGenericWrapperPreservesWireBytesAndResponseParser() {
        let query = Api.functions.help.test()
        let cases: [(String, Call, String)] = [
            ("invokeAfterMsg", Api.functions.invokeAfterMsg(msgId: 0x0102030405060708, query: query), "2d 37 9f cb 08 07 06 05 04 03 02 01"),
            ("invokeAfterMsgs", Api.functions.invokeAfterMsgs(msgIds: [1, -1], query: query), "f0 b4 c4 3d 15 c4 b5 1c 02 00 00 00 01 00 00 00 00 00 00 00 ff ff ff ff ff ff ff ff"),
            ("initConnection", Api.functions.initConnection(flags: 0, apiId: 7, deviceModel: "d", systemVersion: "s", appVersion: "a", systemLangCode: "e", langPack: "p", langCode: "l", proxy: nil, params: nil, query: query), "a9 5e cd c1 00 00 00 00 07 00 00 00 01 64 00 00 01 73 00 00 01 61 00 00 01 65 00 00 01 70 00 00 01 6c 00 00"),
            ("invokeWithLayer", Api.functions.invokeWithLayer(layer: 234, query: query), "0d 0d 9b da ea 00 00 00"),
            ("invokeWithoutUpdates", Api.functions.invokeWithoutUpdates(query: query), "b7 59 94 bf"),
            ("invokeWithMessagesRange", Api.functions.invokeWithMessagesRange(range: .messageRange(.init(minId: 1, maxId: 2)), query: query), "f2 75 52 36 53 02 e3 0a 01 00 00 00 02 00 00 00"),
            ("invokeWithTakeout", Api.functions.invokeWithTakeout(takeoutId: -1, query: query), "2e fd a9 ac ff ff ff ff ff ff ff ff"),
            ("invokeWithBusinessConnection", Api.functions.invokeWithBusinessConnection(connectionId: "b", query: query), "8e 9f 28 dd 01 62 00 00"),
            ("invokeWithGooglePlayIntegrity", Api.functions.invokeWithGooglePlayIntegrity(nonce: "n", token: "t", query: query), "84 29 f9 1d 01 6e 00 00 01 74 00 00"),
            ("invokeWithApnsSecret", Api.functions.invokeWithApnsSecret(nonce: "n", secret: "s", query: query), "f8 54 ae 0d 01 6e 00 00 01 73 00 00"),
            ("invokeWithReCaptcha", Api.functions.invokeWithReCaptcha(token: "t", query: query), "94 0f bb ad 01 74 00 00")
        ]
        for (name, call, prefix) in cases {
            XCTAssertEqual(call.0.name, name)
            XCTAssertEqual(call.1.makeData(), bytes(prefix) + query.1.makeData(), name)
            XCTAssertTrue(call.2 === query.2, name)
            XCTAssertEqual(call.2.parse(Buffer(data: bytes("b5 75 72 99"))), .boolTrue, name)
            XCTAssertNil(call.2.parse(Buffer(data: Data())), name)
            XCTAssertEqual(call.0.parameters.last?.0, "query", name)
        }
    }

    func testConnectionOptionalFieldsFollowTheirFlags() {
        let query = Api.functions.help.test()
        for flags: Int32 in 0 ... 3 {
            let proxy: Api.InputClientProxy? = flags & 1 == 0 ? nil : .inputClientProxy(.init(address: "p", port: 443))
            let params: Api.JSONValue? = flags & 2 == 0 ? nil : .jsonNull
            let call = Api.functions.initConnection(flags: flags, apiId: 7, deviceModel: "", systemVersion: "", appVersion: "", systemLangCode: "", langPack: "", langCode: "", proxy: proxy, params: params, query: query)
            var expected = bytes("a9 5e cd c1")
            expected += Data([UInt8(flags), 0, 0, 0, 7, 0, 0, 0])
            expected += Data(repeating: 0, count: 24)
            if flags & 1 != 0 { expected += bytes("3f 8b 58 75 01 70 00 00 bb 01 00 00") }
            if flags & 2 != 0 { expected += bytes("68 7b 6d 3f") }
            expected += query.1.makeData()
            XCTAssertEqual(call.1.makeData(), expected, "flags=\(flags)")
        }
    }

    func testAppendedBufferLengthAndTrailingWrites() {
        let buffer = Buffer()
        buffer.appendInt32(1)
        let nested = Buffer()
        nested.appendInt32(2)
        buffer.appendBuffer(nested)
        buffer.appendInt32(3)
        XCTAssertEqual(buffer.makeData(), bytes("01 00 00 00 02 00 00 00 03 00 00 00"))
        XCTAssertEqual(nested.makeData(), bytes("02 00 00 00"))
    }

    func testNestedWrappersRetainTheConcreteResultType() {
        let query = Api.functions.invokeWithLayer(layer: 234, query: Api.functions.invokeWithoutUpdates(query: Api.functions.help.test()))
        XCTAssertEqual(query.1.makeData(), bytes("0d 0d 9b da ea 00 00 00 b7 59 94 bf f7 02 e2 c0"))
        XCTAssertEqual(query.2.parse(Buffer(data: bytes("37 97 79 bc"))), .boolFalse)
        XCTAssertEqual(query.0.parameters.last?.1.value as? String, "invokeWithoutUpdates")
    }
}
