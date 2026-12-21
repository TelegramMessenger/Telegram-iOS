import Foundation
import Display
import TelegramCore

public enum ChatHistoryInitialSearchLocation: Equatable {
    case index(EngineMessage.Index)
    case id(EngineMessage.Id)
}

public struct MessageHistoryScrollToSubject: Equatable {
    public struct Quote: Equatable {
        public var string: String
        public var offset: Int?
        
        public init(string: String, offset: Int?) {
            self.string = string
            self.offset = offset
        }
    }
    
    public var index: EngineMessageHistoryAnchorIndex
    public var quote: Quote?
    public var subject: EngineMessageReplyInnerSubject?
    public var setupReply: Bool
    /// `ChatControllerSubject.message`'s `setupEdit`, for the scroll that lands on that message.
    public var setupEdit: Bool
    
    public init(index: EngineMessageHistoryAnchorIndex, quote: Quote? = nil, subject: EngineMessageReplyInnerSubject? = nil, setupReply: Bool = false, setupEdit: Bool = false) {
        self.index = index
        self.quote = quote
        self.subject = subject
        self.setupReply = setupReply
        self.setupEdit = setupEdit
    }
}

public struct MessageHistoryInitialSearchSubject: Equatable {
    public struct Quote: Equatable {
        public var string: String
        public var offset: Int?
        
        public init(string: String, offset: Int?) {
            self.string = string
            self.offset = offset
        }
    }
    
    public var location: ChatHistoryInitialSearchLocation
    public var quote: Quote?
    public var subject: EngineMessageReplyInnerSubject?
    /// `ChatControllerSubject.message`'s `setupEdit`: the search's landing starts editing the message it searched for.
    public var setupEdit: Bool
    
    public init(location: ChatHistoryInitialSearchLocation, quote: Quote? = nil, subject: EngineMessageReplyInnerSubject? = nil, setupEdit: Bool = false) {
        self.location = location
        self.quote = quote
        self.subject = subject
        self.setupEdit = setupEdit
    }
}

public enum ChatHistoryLocation: Equatable {
    case Initial(count: Int)
    case InitialSearch(subject: MessageHistoryInitialSearchSubject, count: Int, highlight: Bool, setupReply: Bool, cachedAnchor: Bool = false)
    case Navigation(index: EngineMessageHistoryAnchorIndex, anchorIndex: EngineMessageHistoryAnchorIndex, count: Int, highlight: Bool)
    case Scroll(subject: MessageHistoryScrollToSubject, anchorIndex: EngineMessageHistoryAnchorIndex, sourceIndex: EngineMessageHistoryAnchorIndex, scrollPosition: ListViewScrollPosition, animated: Bool, highlight: Bool, setupReply: Bool)
}

public struct ChatHistoryLocationInput: Equatable {
    public var content: ChatHistoryLocation
    public var id: Int32
    /// The messages the chat shows as it moves to this location: a `.Navigation`'s view never hides them under a hole
    /// added since (a channel's too-long answer under an open chat), and still fills that hole. Not part of equality: it
    /// changes with every view, and the chat compares locations to avoid making the same view twice.
    public var keptMessageIds: Set<EngineMessage.Id>

    public init(content: ChatHistoryLocation, id: Int32, keptMessageIds: Set<EngineMessage.Id> = Set()) {
        self.content = content
        self.id = id
        self.keptMessageIds = keptMessageIds
    }

    public static func ==(lhs: ChatHistoryLocationInput, rhs: ChatHistoryLocationInput) -> Bool {
        return lhs.content == rhs.content && lhs.id == rhs.id
    }
}
