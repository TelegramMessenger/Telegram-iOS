import Foundation

/// What one page update shows, as the animation policy reads it (`ChatListNode`'s processed view and state,
/// CLN:2697-2836).
public struct ChatListV2AnimationFacts<ItemId: Hashable>: Equatable {
    /// Every row's id.
    public var rows: Set<ItemId>
    /// The pinned chats (or a forum's pinned topics), in order.
    public var pinned: [ItemId]
    /// The selected chats.
    public var selection: Set<ItemId>
    public var editing: Bool
    /// No rows to animate from: none at all, a lone hole or header, or nothing while loading (CLN:2697-2711; Trans:186).
    public var isEmptyOrPlaceholder: Bool
    /// The only row is the header the empty state shows (Trans:170-185).
    public var isSingleHeader: Bool
    public var isLoading: Bool
    /// The archive row is listed, and whether it is hidden by default.
    public var includesArchive: Bool
    public var archiveHiddenByDefault: Bool
    /// A hidden topic (General hidden) is listed.
    public var includesHiddenThread: Bool
    /// The hidden archive or topic is revealed for now (`hiddenItemShouldBeTemporaryRevealed`).
    public var hiddenItemRevealed: Bool
    /// The archive setting: hidden by default.
    public var hidesArchiveByDefault: Bool

    public init(rows: Set<ItemId>, pinned: [ItemId], selection: Set<ItemId>, editing: Bool, isEmptyOrPlaceholder: Bool, isSingleHeader: Bool, isLoading: Bool, includesArchive: Bool, archiveHiddenByDefault: Bool, includesHiddenThread: Bool, hiddenItemRevealed: Bool, hidesArchiveByDefault: Bool) {
        self.rows = rows
        self.pinned = pinned
        self.selection = selection
        self.editing = editing
        self.isEmptyOrPlaceholder = isEmptyOrPlaceholder
        self.isSingleHeader = isSingleHeader
        self.isLoading = isLoading
        self.includesArchive = includesArchive
        self.archiveHiddenByDefault = archiveHiddenByDefault
        self.includesHiddenThread = includesHiddenThread
        self.hiddenItemRevealed = hiddenItemRevealed
        self.hidesArchiveByDefault = hidesArchiveByDefault
    }
}

/// How the folder a page reads changed since its previous update (`ChatListViewTransition`, Trans:186-199).
public enum ChatListV2FolderChange: Equatable {
    case same
    /// Only the folder's pinned chats changed: a pin or unpin inside a folder, which animates.
    case pinnedChatsOnly
    case other
}

/// Whether a page's update animates its rows (`disableAnimations`, CLN:2738-2836, and the options of
/// `preparedChatListNodeViewTransition`, Trans:75-208): user-driven changes do (edit mode, the pinned order, the selection,
/// the row a user action names coming or going, the archive's and hidden topics' reveal and setting); data traffic, a
/// reload (`isInteractive` false: a new view, `.UpdateVisible`, `.FillHole`), going into loading and a changed folder do
/// not, nor does the first content after nothing or a placeholder.
public func chatListV2AnimatesUpdate<ItemId: Hashable>(previous: ChatListV2AnimationFacts<ItemId>?, current: ChatListV2AnimationFacts<ItemId>, removing: ItemId?, isInteractive: Bool, folderChange: ChatListV2FolderChange) -> Bool {
    guard let previous, !previous.isEmptyOrPlaceholder else {
        return false
    }
    if !previous.isLoading && current.isLoading {
        return false
    }
    // A changed folder is read as a new view, never interactive; a pin inside it animates whatever the reason
    // (Trans:186-192 inserts `.AnimateInsertion` after the reason's options).
    switch folderChange {
    case .other:
        return false
    case .pinnedChatsOnly:
        return true
    case .same:
        break
    }
    guard isInteractive else {
        return false
    }
    if current.isSingleHeader && !previous.isSingleHeader {
        return true
    }
    if previous.editing != current.editing {
        return true
    }
    if previous.pinned != current.pinned {
        return true
    }
    if previous.selection != current.selection {
        return true
    }
    if let removing, previous.rows.contains(removing) != current.rows.contains(removing) {
        return true
    }
    if current.hidesArchiveByDefault && previous.hiddenItemRevealed != current.hiddenItemRevealed && current.includesArchive {
        return true
    }
    if previous.archiveHiddenByDefault != current.archiveHiddenByDefault {
        return true
    }
    if previous.hiddenItemRevealed != current.hiddenItemRevealed && current.includesHiddenThread {
        return true
    }
    if previous.includesHiddenThread != current.includesHiddenThread {
        return true
    }
    if previous.hidesArchiveByDefault != current.hidesArchiveByDefault {
        return true
    }
    return false
}

/// A page's window requests (`ChatListV2PageData`). They go through a promise that drops a request equal to the last
/// one, so such a request is not made (nothing would end its wait); and the wait ends with a view of the last request
/// made, not one an earlier request still had on its way.
public struct ChatListV2RequestTracker<Request: Equatable> {
    public private(set) var last: Request
    public private(set) var isPending: Bool = false

    public init(initial: Request) {
        self.last = initial
    }

    /// Makes `request` the one to wait for; false when it is the last one again (then nothing is to be sent).
    public mutating func make(_ request: Request) -> Bool {
        if request == self.last {
            return false
        }
        self.last = request
        self.isPending = true
        return true
    }

    /// A view read for `request` arrived.
    public mutating func received(_ request: Request) {
        if request == self.last {
            self.isPending = false
        }
    }
}

/// Latest-wins for deferred work (the folder state a removed selected folder's switch applies when it is done): each
/// source event takes a token at its start, and the work of an event applies only while its token is the latest, which
/// it is from the moment it is taken (the switch can finish inside the same event).
public struct ChatListV2LatestToken {
    private var current: Int = 0

    public init() {
    }

    public mutating func take() -> Int {
        self.current += 1
        return self.current
    }

    public func isLatest(_ token: Int) -> Bool {
        return token == self.current
    }
}
