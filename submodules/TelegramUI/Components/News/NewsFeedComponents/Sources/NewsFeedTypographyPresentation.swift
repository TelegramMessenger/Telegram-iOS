import Foundation
import TelegramPresentationData
import NewsFeedSupport

public extension NewsFeedTypography {
    /// The lists' text size: compact rows and the feed's other rows.
    init(lists presentationData: PresentationData) {
        self.init(baseSize: presentationData.listsFontSize.baseDisplaySize)
    }

    /// The chats' text size: an expanded post, whose text is a chat bubble.
    init(chats presentationData: PresentationData) {
        self.init(baseSize: presentationData.chatFontSize.baseDisplaySize)
    }
}

public extension NewsFeedPostExpandedContent {
    /// The expanded post's channel line follows its text: the chats' text size.
    var typography: NewsFeedTypography {
        return NewsFeedTypography(chats: self.presentationData)
    }
}
