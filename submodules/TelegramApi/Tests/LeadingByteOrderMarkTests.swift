import Foundation
import XCTest
@testable import TelegramApi

/// A TL string is UTF-8 text, so a leading U+FEFF is a character of it, and the server counts it in the message's
/// entity offsets. A Foundation UTF-8 decoder may drop it as a byte order mark, which would shift every entity one
/// UTF-16 unit to the left (a code block would begin inside an emoji's surrogate pair).
final class LeadingByteOrderMarkTests: XCTestCase {
    private func tlString(_ bytes: [UInt8]) -> Buffer {
        let buffer = Buffer()
        serializeBytes(Buffer(data: Data(bytes)), buffer: buffer, boxed: false)
        return buffer
    }

    // MARK: - The engine (every Api object's string fields)

    func testEngineKeepsALeadingByteOrderMarkInMessageText() throws {
        let text = "\u{FEFF}\u{1F600}x"
        let value = Api.TextWithEntities.textWithEntities(.init(text: text, entities: [.messageEntityPre(.init(offset: 1, length: 3, language: "swift"))]))
        let output = Buffer()
        Api.serializeObject(value, buffer: output, boxed: true)
        let parsed = try XCTUnwrap(Api.parse(output) as? Api.TextWithEntities)
        guard case let .textWithEntities(data) = parsed else { return XCTFail("Wrong constructor") }
        XCTAssertEqual(Array(data.text.utf16), [0xFEFF, 0xD83D, 0xDE00, 0x78])
    }

    func testEngineKeepsOnlyTheMarksThatWereSent() throws {
        for text in ["\u{FEFF}\u{FEFF}x", "a\u{FEFF}b", "y\u{1F600}x", "", "\u{FEFF}"] {
            let value = Api.TextWithEntities.textWithEntities(.init(text: text, entities: []))
            let output = Buffer()
            Api.serializeObject(value, buffer: output, boxed: true)
            let parsed = try XCTUnwrap(Api.parse(output) as? Api.TextWithEntities)
            guard case let .textWithEntities(data) = parsed else { return XCTFail("Wrong constructor") }
            XCTAssertEqual(Array(data.text.utf16), Array(text.utf16), "\(Array(text.unicodeScalars))")
        }
    }

    func testEngineStillDecodesInvalidUtf8AsEmpty() throws {
        // textWithEntities, a string of two bytes that are not UTF-8, an empty vector.
        let output = Buffer()
        var constructor: Int32 = 0x751f3146
        output.appendBytes(&constructor, length: 4)
        serializeBytes(Buffer(data: Data([0xEF, 0xBB, 0xBF, 0xFF])), buffer: output, boxed: false)
        var vector: Int32 = 0x1cb5c415
        var count: Int32 = 0
        output.appendBytes(&vector, length: 4)
        output.appendBytes(&count, length: 4)
        let parsed = try XCTUnwrap(Api.parse(output) as? Api.TextWithEntities)
        guard case let .textWithEntities(data) = parsed else { return XCTFail("Wrong constructor") }
        XCTAssertEqual(data.text, "")
    }

    // MARK: - parseString (the secret chat layers)

    /// Whether the platform's decoder drops the mark or keeps it, the text comes back with exactly the marks it had.
    func testTheMarkIsPutBackOnlyWhenTheDecoderDroppedIt() {
        let oneMark = Data([0xEF, 0xBB, 0xBF, 0x78])
        XCTAssertEqual(Array(restoringDroppedLeadingByteOrderMark("x", decodedFrom: oneMark).utf16), [0xFEFF, 0x78])
        XCTAssertEqual(Array(restoringDroppedLeadingByteOrderMark("\u{FEFF}x", decodedFrom: oneMark).utf16), [0xFEFF, 0x78])
        let twoMarks = Data([0xEF, 0xBB, 0xBF, 0xEF, 0xBB, 0xBF, 0x78])
        XCTAssertEqual(Array(restoringDroppedLeadingByteOrderMark("\u{FEFF}x", decodedFrom: twoMarks).utf16), [0xFEFF, 0xFEFF, 0x78])
        XCTAssertEqual(Array(restoringDroppedLeadingByteOrderMark("\u{FEFF}\u{FEFF}x", decodedFrom: twoMarks).utf16), [0xFEFF, 0xFEFF, 0x78])
        XCTAssertEqual(restoringDroppedLeadingByteOrderMark("x", decodedFrom: Data([0x78])), "x")
    }

    func testParseStringKeepsALeadingByteOrderMark() {
        let parsed = parseString(BufferReader(self.tlString([0xEF, 0xBB, 0xBF, 0xF0, 0x9F, 0x98, 0x80, 0x78])))
        XCTAssertEqual(parsed.map { Array($0.utf16) }, [0xFEFF, 0xD83D, 0xDE00, 0x78])
    }

    func testParseStringKeepsBothOfTwoLeadingMarks() {
        let parsed = parseString(BufferReader(self.tlString([0xEF, 0xBB, 0xBF, 0xEF, 0xBB, 0xBF, 0x78])))
        XCTAssertEqual(parsed.map { Array($0.utf16) }, [0xFEFF, 0xFEFF, 0x78])
    }

    func testParseStringLeavesOtherTextUnchanged() {
        XCTAssertEqual(parseString(BufferReader(self.tlString(Array("y\u{1F600}x".utf8)))), "y\u{1F600}x")
        XCTAssertEqual(parseString(BufferReader(self.tlString(Array("a\u{FEFF}b".utf8)))).map { Array($0.utf16) }, [0x61, 0xFEFF, 0x62])
        XCTAssertEqual(parseString(BufferReader(self.tlString([]))), "")
        XCTAssertEqual(parseString(BufferReader(self.tlString([0xEF, 0xBB, 0xBF, 0xFF]))), "")
        XCTAssertEqual(parseString(BufferReader(self.tlString([0xFF, 0x41]))), "")
    }
}
