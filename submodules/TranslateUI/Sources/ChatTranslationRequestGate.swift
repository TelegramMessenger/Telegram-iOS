import Foundation
import TelegramCore

/// One translation request at a time for one asker: asking again for the same message, language and text while that
/// request is out sends nothing. The pinned message panel asks on every update of its message, and a history fill
/// re-stores it: its second request cancelled the first, already sent, so the server translated the same rich message
/// twice per fill (Simulator C's log, 2026-12-17: `send #602`, `cancel #602` 8 ms later, `send #604`).
public final class ChatTranslationRequestGate {
    public struct Request: Equatable {
        public var messageId: EngineMessage.Id
        public var toLang: String
        /// The text asked about: an edit asks again.
        public var text: String
        /// A rich message's page's blocks (`RichTextMessageAttribute.instantPage`), which are what it translates: an edit
        /// of the page with the same plain text asks again too. Only the blocks (texts, and media by id): a copy of the
        /// page differing elsewhere (a photo's refreshed file reference) is the same request.
        public var pageBlocks: [InstantPageBlock]?

        public init(messageId: EngineMessage.Id, toLang: String, text: String, page: InstantPage?) {
            self.messageId = messageId
            self.toLang = toLang
            self.text = text
            self.pageBlocks = page?.blocks
        }
    }

    /// The request out, if any. A new one replaces it: the asker's next request cancels the one out.
    private var pending: Request?

    public init() {
    }

    /// Whether to send `request`: not while the same request is out.
    public func begin(_ request: Request) -> Bool {
        if self.pending == request {
            return false
        }
        self.pending = request
        return true
    }

    /// `request` was answered, or given up. An older request's end leaves a newer one out.
    public func end(_ request: Request) {
        if self.pending == request {
            self.pending = nil
        }
    }
}
