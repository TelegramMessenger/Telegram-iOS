import XCTest
import UIKit
import Display
import PeerInfoPaneNode

/// The v2 profile's bar keys for a user (report K §3.1): today's flags, through today's sets.
final class ProfileNavigationFlagsTests: XCTestCase {
    private func expanded(_ paneKey: PeerInfoPaneKey?, isSelecting: Bool = false, hasSavedMessageTags: Bool = false) -> [PeerInfoHeaderNavigationButtonKey] {
        let sets = peerInfoNavigationButtonSets(profileNavigationFlags(paneKey: paneKey, isSelecting: isSelecting, hasSavedMessageTags: hasSavedMessageTags))
        XCTAssertEqual(sets.expanded.left, [])
        return sets.expanded.right
    }

    func test_flags_userPanes() {
        for key: PeerInfoPaneKey in [.files, .music, .links] {
            XCTAssertEqual(self.expanded(key), [.search], "\(key)")
        }
        XCTAssertEqual(self.expanded(.media), [.more])
        XCTAssertEqual(self.expanded(.gifts), [.sort])
        XCTAssertEqual(self.expanded(.savedMessages, hasSavedMessageTags: true), [.searchWithTags])
        XCTAssertEqual(self.expanded(.savedMessages, hasSavedMessageTags: false), [.search])
        for key: PeerInfoPaneKey in [.stories, .voice, .gifs, .polls, .groupsInCommon] {
            XCTAssertEqual(self.expanded(key), [], "\(key)")
        }
        XCTAssertEqual(self.expanded(nil), [])
    }

    /// The account's own stories tab has More (today's `isOwnStories`, PIS:6224; 7b review I3); anyone else's has none.
    func test_flags_ownStories_more() {
        let own = peerInfoNavigationButtonSets(profileNavigationFlags(paneKey: .stories, isSelecting: false, hasSavedMessageTags: false, isOwnStories: true))
        XCTAssertEqual(own.expanded.right, [.more])
        XCTAssertEqual(self.expanded(.stories), [])
    }

    func test_flags_selecting_isDone() {
        for key: PeerInfoPaneKey? in [.media, .files, .links, .gifts, .savedMessages, .groupsInCommon, nil] {
            XCTAssertEqual(self.expanded(key, isSelecting: true), [.selectionDone], "\(String(describing: key))")
        }
    }

    // Slice 3a: Edit for a profile that edits; X and the checkmark while editing; neither, an empty normal set.
    func test_flags_edit() {
        for key: PeerInfoPaneKey? in [.media, .files, .savedMessages, nil] {
            let none = peerInfoNavigationButtonSets(profileNavigationFlags(paneKey: key, isSelecting: false, hasSavedMessageTags: true, canEdit: false, isEditing: false))
            XCTAssertEqual(none.normal, PeerInfoNavigationButtonSet(left: [], right: []))
            let canEdit = peerInfoNavigationButtonSets(profileNavigationFlags(paneKey: key, isSelecting: false, hasSavedMessageTags: true, canEdit: true, isEditing: false))
            XCTAssertEqual(canEdit.normal, PeerInfoNavigationButtonSet(left: [], right: [.edit]))
            let editing = peerInfoNavigationButtonSets(profileNavigationFlags(paneKey: key, isSelecting: false, hasSavedMessageTags: true, canEdit: false, isEditing: true))
            XCTAssertEqual(editing.normal, PeerInfoNavigationButtonSet(left: [.cancel], right: [.done]))
        }
    }

    // Slice 4b: the previews tab's More only for an own bot with previews (today's `canEditBotPreviews`).
    func test_botPreviewsFlags_moreNeedsItemsAndOwner() {
        let owner = peerInfoNavigationButtonSets(profileNavigationFlags(paneKey: .botPreview, isSelecting: false, hasSavedMessageTags: false, canEditBotPreviews: true))
        XCTAssertEqual(owner.expanded.right, [.more])
        let other = peerInfoNavigationButtonSets(profileNavigationFlags(paneKey: .botPreview, isSelecting: false, hasSavedMessageTags: false, canEditBotPreviews: false))
        XCTAssertEqual(other.expanded.right, [])
        // Another tab's keys ignore it.
        let media = peerInfoNavigationButtonSets(profileNavigationFlags(paneKey: .media, isSelecting: false, hasSavedMessageTags: false, canEditBotPreviews: true))
        XCTAssertEqual(media.expanded.right, [.more])
    }

    // Slice 4b: previews selected or being reordered show Done instead.
    func test_botPreviewsFlags_doneWhileSelectingOrReordering() {
        let reordering = peerInfoNavigationButtonSets(profileNavigationFlags(paneKey: .botPreview, isSelecting: false, hasSavedMessageTags: false, isReordering: true, canEditBotPreviews: true))
        XCTAssertEqual(reordering.expanded.right, [.selectionDone])
        let selecting = peerInfoNavigationButtonSets(profileNavigationFlags(paneKey: .botPreview, isSelecting: true, hasSavedMessageTags: false, canEditBotPreviews: true))
        XCTAssertEqual(selecting.expanded.right, [.selectionDone])
    }

    /// The bar's Search per tab (slice 5a's review): the Saved tab searches its chat, the Members tab its members (today's
    /// `ChannelMembersSearchContainerNode`), the others the chat's messages of their kind.
    func test_searchKind_perTab() {
        XCTAssertEqual(profileSearchKind(.savedMessages), .savedChat)
        // Saved Messages' Chats tab searches its own list (today's `PeerInfoChatListPaneNode.activateSearch`; 7a review I1).
        XCTAssertEqual(profileSearchKind(.savedMessagesChats), .savedChats)
        XCTAssertEqual(profileSearchKind(.members), .members)
        XCTAssertEqual(profileSearchKind(.links), .messages(.webPage))
        XCTAssertEqual(profileSearchKind(.music), .messages(.music))
        XCTAssertEqual(profileSearchKind(.files), .messages(.file))
        XCTAssertEqual(profileSearchKind(nil), .messages(.file))
    }

    /// A group whose admins may post stories (today's `channelCanPostStories`, slice 5b): Post Story leads the bar's
    /// right keys; otherwise it is absent, and editing has only X and the checkmark.
    func test_postStoryKey_whenAllowed() {
        let allowed = peerInfoNavigationButtonSets(profileNavigationFlags(paneKey: nil, isSelecting: false, hasSavedMessageTags: false, canPostStories: true))
        XCTAssertEqual(allowed.normal.right.first, .postStory)
        let notAllowed = peerInfoNavigationButtonSets(profileNavigationFlags(paneKey: nil, isSelecting: false, hasSavedMessageTags: false))
        XCTAssertFalse(notAllowed.normal.right.contains(.postStory))
        let editing = peerInfoNavigationButtonSets(profileNavigationFlags(paneKey: nil, isSelecting: false, hasSavedMessageTags: false, isEditing: true, canPostStories: true))
        XCTAssertFalse(editing.normal.right.contains(.postStory))
    }
}
