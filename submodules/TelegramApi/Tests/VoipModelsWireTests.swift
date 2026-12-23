import Foundation
import XCTest
@testable import TelegramApi

/// `messages.getVoipModels` (layer 235): the call engine's model files, Opus DRED's neural weights among them.
final class VoipModelsWireTests: XCTestCase {
    private func bytes(_ hex: String) -> Data {
        return Data(hex.split(separator: " ").map { UInt8($0, radix: 16)! })
    }

    func testVoipModelRequestAndVectorResponse() throws {
        let (_, payload, response) = Api.functions.messages.getVoipModels(version: 1)
        XCTAssertEqual(payload.makeData(), bytes("0b e4 8d 20 01 00 00 00"))
        let empty = try XCTUnwrap(response.parse(Buffer(data: bytes("15 c4 b5 1c 00 00 00 00"))))
        XCTAssertTrue(empty.isEmpty)

        let raw = bytes("15 c4 b5 1c 01 00 00 00 ce ae 36 17 71 c8 f8 36 2a 00 00 00 00 00 00 00 01 00 00 00")
        let models = try XCTUnwrap(response.parse(Buffer(data: raw)))
        XCTAssertEqual(models.count, 1)
        guard case let .voipModel(model) = models.first,
              case let .documentEmpty(document) = model.document else {
            return XCTFail("Expected the fixture VoIP model")
        }
        XCTAssertEqual(document.id, 42)
        XCTAssertEqual(model.version, 1)
        XCTAssertNil(response.parse(Buffer(data: Data(raw.dropLast()))))

        let buffer = Buffer()
        models[0].serialize(buffer, true)
        XCTAssertEqual(buffer.makeData(), Data(raw.dropFirst(8)))
    }
}
