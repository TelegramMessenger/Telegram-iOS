import Foundation
import XCTest
@testable import Postbox

/// Message text is stored as UTF-8 and read back with Foundation's decoder, which may drop a leading U+FEFF as a byte
/// order mark. That character is part of the text the server counted entity offsets in, so a stored string must come
/// back exactly as it was written.
final class LeadingByteOrderMarkStorageTests: XCTestCase {
    private var fixture: PostboxFixture!

    private let peerId = MessageHistoryTableFixture.peerId(260)
    private let namespace = PostboxFixture.messageNamespace

    override func setUp() {
        super.setUp()
        self.fixture = PostboxFixture(name: "LeadingByteOrderMarkStorageTests")
    }

    override func tearDown() {
        self.fixture.close()
        self.fixture = nil
        super.tearDown()
    }

    private func storedText(_ text: String, id: Int32) -> String? {
        let messageId = MessageId(peerId: self.peerId, namespace: self.namespace, id: id)
        let message = StoreMessage(id: messageId, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1000 + id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: text, attributes: [], media: [])
        return self.fixture.transaction { transaction -> String? in
            let _ = transaction.addMessages([message], location: .Random)
            return transaction.getMessage(messageId)?.text
        } ?? nil
    }

    func testMessageTextKeepsALeadingByteOrderMark() {
        XCTAssertEqual(self.storedText("\u{FEFF}\u{1F600}x", id: 1).map { Array($0.utf16) }, [0xFEFF, 0xD83D, 0xDE00, 0x78])
    }

    func testMessageTextIsOtherwiseUnchanged() {
        for (index, text) in ["y\u{1F600}x", "\u{FEFF}\u{FEFF}x", "a\u{FEFF}b", ""].enumerated() {
            XCTAssertEqual(self.storedText(text, id: Int32(10 + index)).map { Array($0.utf16) }, Array(text.utf16), "\(Array(text.unicodeScalars))")
        }
    }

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

    func testCodedStringsKeepALeadingByteOrderMark() {
        let text = "\u{FEFF}\u{1F600}x"
        let encoder = PostboxEncoder()
        encoder.encodeString(text, forKey: "s")
        encoder.encodeString(text, forKey: "o")
        encoder.encodeStringArray([text, "plain"], forKey: "a")
        let decoder = PostboxDecoder(buffer: encoder.makeReadBufferAndReset())
        XCTAssertEqual(Array(decoder.decodeStringForKey("s", orElse: "").utf16), Array(text.utf16))
        XCTAssertEqual(decoder.decodeOptionalStringForKey("o").map { Array($0.utf16) }, Array(text.utf16))
        XCTAssertEqual(decoder.decodeStringArrayForKey("a").map { Array($0.utf16) }, [Array(text.utf16), Array("plain".utf16)])
    }
}
