import XCTest
import TelegramCore
@testable import TranslateUI

/// The pinned message panel asks for its message's translation on every update of the message; a request already out
/// is not sent again.
final class ChatTranslationRequestGateTests: XCTestCase {
    private let messageId = EngineMessage.Id(peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(1)), namespace: Namespaces.Message.Cloud, id: 67311)

    private func request(toLang: String = "pt", text: String = "Привет", page: InstantPage? = nil) -> ChatTranslationRequestGate.Request {
        return ChatTranslationRequestGate.Request(messageId: self.messageId, toLang: toLang, text: text, page: page)
    }

    private func page(_ text: String, views: Int32? = nil) -> InstantPage {
        return InstantPage(blocks: [.paragraph(.plain(text))], media: [:], isComplete: true, rtl: false, url: "", views: views)
    }

    func testTheSameRequestIsNotSentWhileItIsOut() {
        let gate = ChatTranslationRequestGate()
        XCTAssertTrue(gate.begin(self.request()))
        XCTAssertFalse(gate.begin(self.request()))
        gate.end(self.request())
        XCTAssertTrue(gate.begin(self.request()), "asked again once answered")
    }

    func testAnotherLanguageOrAnEditIsSent() {
        let gate = ChatTranslationRequestGate()
        XCTAssertTrue(gate.begin(self.request()))
        XCTAssertTrue(gate.begin(self.request(toLang: "de")))
        XCTAssertTrue(gate.begin(self.request(toLang: "de", text: "Привет!")))
    }

    // A rich message edited with the same plain text: its page changed, and its translation is of the page, so it is
    // asked for again while the old page's request is still out.
    func testAnEditedPageWithTheSameTextIsSent() {
        let gate = ChatTranslationRequestGate()
        XCTAssertTrue(gate.begin(self.request(page: self.page("Привет"))))
        XCTAssertFalse(gate.begin(self.request(page: self.page("Привет"))))
        XCTAssertTrue(gate.begin(self.request(page: self.page("Привет, мир"))))
    }

    // What is translated is the page's blocks (its texts, and its media by id). A copy differing elsewhere (here its view
    // count; a photo's refreshed file reference in practice) is the same request, or a history fill would send it twice.
    func testAPageCopyWithTheSameBlocksIsTheSameRequest() {
        let gate = ChatTranslationRequestGate()
        XCTAssertTrue(gate.begin(self.request(page: self.page("Привет"))))
        XCTAssertFalse(gate.begin(self.request(page: self.page("Привет", views: 7))))
    }

    // The older request's end, arriving after a newer one went out, leaves the newer one out.
    func testAnOlderRequestsEndLeavesTheNewerOneOut() {
        let gate = ChatTranslationRequestGate()
        XCTAssertTrue(gate.begin(self.request()))
        XCTAssertTrue(gate.begin(self.request(toLang: "de")))
        gate.end(self.request())
        XCTAssertFalse(gate.begin(self.request(toLang: "de")))
    }
}
