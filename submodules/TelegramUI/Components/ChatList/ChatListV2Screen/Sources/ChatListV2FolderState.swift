import Foundation
import TelegramCore
import ChatListUI
import ChatListFilterTabContainerNode
import ChatListV2Model

/// The root's folders (`ChatListControllerImpl.tabContainerData` and `ChatListContainerNode.availableFilters`).
struct ChatListV2FolderState {
    /// The pages, in order, All Chats included.
    let order: [ChatListV2FolderId]
    /// The folders' definitions, by id.
    let filters: [Int32: ChatListFilter]
    /// The tabs.
    let tabEntries: [ChatListFilterTabEntry]
    /// A non-premium account's folder limit (nil for premium).
    let limit: Int32?

    /// The last page a swipe reaches: past the limit (All Chats counts as one more) the premium screen opens instead.
    var maxIndex: Int {
        let limit = self.limit.map { Int($0) + 1 } ?? self.order.count
        return min(limit, self.order.count) - 1
    }

    /// The folder's index among the folders, All Chats not counted (`folderFilterIndex`, CLCN:1623-1639).
    func folderIndex(_ id: ChatListV2FolderId) -> Int? {
        var index = 0
        for entry in self.tabEntries {
            switch entry {
            case .all:
                if case .all = id {
                    return nil
                }
            case let .filter(entryId, _, _):
                if case .filter(entryId) = id {
                    return index
                }
                index += 1
            }
        }
        return nil
    }

    /// A folder past a non-premium account's limit.
    func isLocked(_ id: ChatListV2FolderId, isPremium: Bool) -> Bool {
        guard let limit = self.limit, !isPremium, let index = self.folderIndex(id) else {
            return false
        }
        return index >= Int(limit)
    }
}

extension ChatListV2FolderId {
    init(_ id: ChatListFilterTabEntryId) {
        switch id {
        case .all:
            self = .all
        case let .filter(value):
            self = .filter(value)
        }
    }

    var tabEntryId: ChatListFilterTabEntryId {
        switch self {
        case .all:
            return .all
        case let .filter(value):
            return .filter(value)
        }
    }

    var filterId: Int32? {
        if case let .filter(value) = self {
            return value
        }
        return nil
    }
}
