import XCTest
import TelegramApi
@testable import TelegramCore

/// `messages.getVoipModels`' answer as `TelegramEngine.Calls.getVoipModels` gives it (`engineVoipModels`).
final class VoipModelsTests: XCTestCase {
    private func document(id: Int64, size: Int64, fileName: String) -> Api.Document {
        return .document(.init(flags: 0, id: id, accessHash: 1, fileReference: Buffer(data: Data([1, 2, 3])), date: 1, mimeType: "application/octet-stream", size: size, thumbs: nil, videoThumbs: nil, dcId: 2, attributes: [.documentAttributeFilename(.init(fileName: fileName))]))
    }

    func testRecordsBecomeFilesWithTheirVersion() {
        let models = engineVoipModels([
            .voipModel(.init(document: self.document(id: 7, size: 1998208, fileName: "weights_blob.bin"), version: 1)),
            .voipModel(.init(document: self.document(id: 8, size: 512, fileName: "other.bin"), version: 2))
        ])
        XCTAssertEqual(models.map(\.version), [1, 2])
        XCTAssertEqual(models.map(\.document.fileId.id), [7, 8])
        XCTAssertEqual(models.first?.document.size, 1998208)
        XCTAssertEqual(models.first?.document.fileName, "weights_blob.bin")
        XCTAssertEqual(models.first?.document.mimeType, "application/octet-stream")
    }

    func testAnEmptyDocumentIsLeftOut() {
        let models = engineVoipModels([
            .voipModel(.init(document: .documentEmpty(.init(id: 9)), version: 1)),
            .voipModel(.init(document: self.document(id: 7, size: 1998208, fileName: "weights_blob.bin"), version: 1))
        ])
        XCTAssertEqual(models.map(\.document.fileId.id), [7])
        XCTAssertTrue(engineVoipModels([]).isEmpty)
    }
}
