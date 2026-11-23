import Foundation

/// One of a list's top rows, as the pinned colour above the first row reads it.
public enum ChatListV2TopRow: Equatable {
    /// A chat or a forum's topic.
    case chat(isPinned: Bool)
    case archive(isPinned: Bool, hiddenByDefault: Bool)
    /// The side list's "All Messages" row, which sorts above everything without being pinned.
    case sideListAllMessages
    /// A header, a hole, a contact, a notice.
    case other
}

/// Whether the area above the first row takes the pinned rows' colour (`ChatListNode`'s
/// `keepTopItemOverscrollBackground`, CLN:3618-3657): any of the first three rows is a pinned chat or topic, or a pinned
/// archive row that is not hidden by default; every row takes one of the three slots. Never in the side list, which
/// does not colour its pinned rows.
public func chatListV2ShowsPinnedTopFill(topRows: [ChatListV2TopRow], isSideList: Bool) -> Bool {
    if isSideList {
        return false
    }
    for row in topRows.prefix(3) {
        switch row {
        case let .chat(isPinned):
            if isPinned {
                return true
            }
        case let .archive(isPinned, hiddenByDefault):
            if isPinned && !hiddenByDefault {
                return true
            }
        case .sideListAllMessages, .other:
            continue
        }
    }
    return false
}

