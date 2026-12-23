import Foundation
import Display
import TelegramCore

/// The chat list screen as its menus need it (`ChatContextMenus.swift`): the actions a menu item starts on the screen
/// that presented the menu. `ChatListControllerImpl` and chat list v2's screen both provide them.
public protocol ChatListMenuHost: ViewController {
    func deletePeerChat(peerId: EnginePeer.Id, joined: Bool)
    func archiveChats(peerIds: [EnginePeer.Id])
    func ungroupCommunity(communityId: EnginePeer.Id)
    func toggleArchivedFolderHiddenByDefault()
    func deletePeerThread(peerId: EnginePeer.Id, threadId: Int64)
    func selectPeerThread(peerId: EnginePeer.Id, threadId: Int64)
}
