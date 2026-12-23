import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore

public enum ChatListControllerLocation: Equatable {
    case chatList(groupId: EngineChatList.Group)
    case forum(peerId: EnginePeer.Id)
    case savedMessagesChats(peerId: EnginePeer.Id)
}

public protocol ChatListController: ViewController {
    var context: AccountContext { get }
    var location: ChatListControllerLocation { get }
    var lockViewFrame: CGRect? { get }
    
    /// Set by a host that opens the list's threads itself (the chat side list). Called with the parent peer and thread a
    /// tap resolved to; returning true consumes the tap.
    var interceptPeerSelection: ((EnginePeer.Id, Int64?, EngineMessage.Id?) -> Bool)? { get set }
    
    var isSearchActive: Bool { get }
    func activateSearch(filter: ChatListSearchFilter, query: String?)
    func deactivateSearch(animated: Bool)
    func activateCompose()
    func maybeAskForPeerChatRemoval(peer: EngineRenderedPeer, joined: Bool, deleteGloballyIfPossible: Bool, completion: @escaping (Bool) -> Void, removed: @escaping () -> Void)
    
    func playSignUpCompletedAnimation()
    
    func navigateToFolder(folderId: Int32, completion: @escaping () -> Void)
    
    func openStories(peerId: EnginePeer.Id)
    func openStoriesFromNotification(peerId: EnginePeer.Id, storyId: Int32)
    
    func resetForumStackIfOpen()
    
    func activateEdit()
    func openEmojiStatusSetup()

    // What code outside the chat list reaches the screen for (the stack searches, the story upload, the chat side
    // list): every chat list screen offers it, so either one is found wherever the other is.

    /// A context-menu preview of the list, not a screen in the navigation stack.
    var previewing: Bool { get }
    /// The location shown: an inline forum's while one is open beside the root list, else `location`.
    var effectiveLocation: ChatListControllerLocation { get }
    /// The forum list open inline beside the root list, or nil.
    var inlineChatListLocation: ChatListControllerLocation? { get }
    func setInlineChatList(location: ChatListControllerLocation?, animated: Bool)
    /// Opens search in the list's own location (a forum's message search).
    func activateSearch(query: String?)

    var hasPendingStories: Signal<Bool, NoError> { get }
    func storyCameraTransitionOut() -> (Stories.PendingTarget?, Bool) -> StoryCameraTransitionOut?
    func scrollToStories(peerId: EnginePeer.Id?)

    /// The list is a chat's side list (`ChatControllerSideList`).
    var isSideList: Bool { get }
    var listContentsReady: Signal<Bool, NoError> { get }
    var sideListMoreAction: ((UIView, ContextGesture?) -> Void)? { get set }
    var subChatRemovalConfirmed: ((EnginePeer.Id, Int64) -> Void)? { get set }
    var subChatRemovalUndone: ((EnginePeer.Id, Int64) -> Void)? { get set }
}

/// What a support account's root controller and chat switch reach the chat list for. Both chat list screens offer it.
public protocol ChatListSupportHost: ChatListController {
    /// The list is shown beside an open chat.
    var supportShowsListOnly: Bool { get set }
    /// The list is folded into the narrow column beside this chat.
    var supportNarrowListPeerId: EnginePeer.Id? { get set }
    /// Scrolls the list to the chat when it is outside the list's safe zone.
    func supportRevealChat(peerId: EnginePeer.Id)
    /// Walks the open search's results one row down or up; false when no support search results are shown.
    func supportSelectSearchResult(downward: Bool) -> Bool
}

public protocol CommunityViewScreen: ViewController {
    
}
