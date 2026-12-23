import XCTest
import ChatListV2Model

/// `ChatListNode`'s `disableAnimations` (CLN:2738-2836) and the transition's options (`ChatListViewTransition`,
/// Trans:75-208): user-driven changes animate, data traffic, reloads, loading and folder changes do not.
final class ChatListV2AnimationPolicyTests: XCTestCase {
    private func facts(
        rows: Set<String> = ["a", "b", "c"],
        pinned: [String] = [],
        selection: Set<String> = [],
        editing: Bool = false,
        isEmptyOrPlaceholder: Bool = false,
        isSingleHeader: Bool = false,
        isLoading: Bool = false,
        includesArchive: Bool = false,
        archiveHiddenByDefault: Bool = false,
        includesHiddenThread: Bool = false,
        hiddenItemRevealed: Bool = false,
        hidesArchiveByDefault: Bool = false
    ) -> ChatListV2AnimationFacts<String> {
        return ChatListV2AnimationFacts(
            rows: rows,
            pinned: pinned,
            selection: selection,
            editing: editing,
            isEmptyOrPlaceholder: isEmptyOrPlaceholder,
            isSingleHeader: isSingleHeader,
            isLoading: isLoading,
            includesArchive: includesArchive,
            archiveHiddenByDefault: archiveHiddenByDefault,
            includesHiddenThread: includesHiddenThread,
            hiddenItemRevealed: hiddenItemRevealed,
            hidesArchiveByDefault: hidesArchiveByDefault
        )
    }

    private func animates(_ previous: ChatListV2AnimationFacts<String>?, _ current: ChatListV2AnimationFacts<String>, removing: String? = nil, isInteractive: Bool = true, folderChange: ChatListV2FolderChange = .same) -> Bool {
        return chatListV2AnimatesUpdate(previous: previous, current: current, removing: removing, isInteractive: isInteractive, folderChange: folderChange)
    }

    func test_dataTraffic_doesNotAnimate() {
        XCTAssertFalse(self.animates(self.facts(rows: ["a", "b"]), self.facts(rows: ["a", "b", "c"])))
    }

    func test_editModeChange_animates() {
        XCTAssertTrue(self.animates(self.facts(), self.facts(editing: true)))
    }

    func test_pinnedOrderChange_animates() {
        XCTAssertTrue(self.animates(self.facts(pinned: ["a", "b"]), self.facts(pinned: ["b", "a"])))
        XCTAssertTrue(self.animates(self.facts(pinned: ["a"]), self.facts(pinned: ["a", "b"])))
    }

    func test_selectionChange_animates() {
        XCTAssertTrue(self.animates(self.facts(editing: true), self.facts(selection: ["a"], editing: true)))
    }

    /// The row a user action names (`currentRemovingItemId`, reference 11.3) leaving or coming back animates.
    func test_removingItemLeavingOrReturning_animates() {
        XCTAssertTrue(self.animates(self.facts(rows: ["a", "b"]), self.facts(rows: ["a"]), removing: "b"))
        XCTAssertTrue(self.animates(self.facts(rows: ["a"]), self.facts(rows: ["a", "b"]), removing: "b"))
    }

    func test_anotherRowLeaving_whileARemovalIsNamed_doesNotAnimate() {
        XCTAssertFalse(self.animates(self.facts(rows: ["a", "b", "c"]), self.facts(rows: ["a", "b"]), removing: "a"))
    }

    func test_archiveReveal_animatesOnlyWithTheArchiveHiddenByDefaultAndListed() {
        XCTAssertTrue(self.animates(self.facts(includesArchive: true, hidesArchiveByDefault: true), self.facts(includesArchive: true, hiddenItemRevealed: true, hidesArchiveByDefault: true)))
        XCTAssertFalse(self.animates(self.facts(includesArchive: true), self.facts(includesArchive: true, hiddenItemRevealed: true)))
        XCTAssertFalse(self.animates(self.facts(hidesArchiveByDefault: true), self.facts(hiddenItemRevealed: true, hidesArchiveByDefault: true)))
    }

    func test_archiveHiddenByDefaultFlagOrSettingChange_animates() {
        XCTAssertTrue(self.animates(self.facts(includesArchive: true), self.facts(includesArchive: true, archiveHiddenByDefault: true)))
        XCTAssertTrue(self.animates(self.facts(), self.facts(hidesArchiveByDefault: true)))
    }

    func test_hiddenTopicRevealOrPresence_animates() {
        XCTAssertTrue(self.animates(self.facts(includesHiddenThread: true), self.facts(includesHiddenThread: true, hiddenItemRevealed: true)))
        XCTAssertTrue(self.animates(self.facts(), self.facts(includesHiddenThread: true)))
    }

    func test_fromNothing_aPlaceholderOrEmpty_doesNotAnimate() {
        XCTAssertFalse(self.animates(nil, self.facts(editing: true)))
        XCTAssertFalse(self.animates(self.facts(isEmptyOrPlaceholder: true), self.facts(editing: true)))
    }

    /// A reload (`.UpdateVisible`, `.FillHole`) or a new view (`.Initial`) never animates.
    func test_notInteractive_doesNotAnimate() {
        XCTAssertFalse(self.animates(self.facts(), self.facts(editing: true), isInteractive: false))
    }

    func test_goingIntoLoading_doesNotAnimate() {
        XCTAssertFalse(self.animates(self.facts(), self.facts(editing: true, isLoading: true)))
    }

    /// A folder's changed definition does not animate, unless only its pinned chats changed (Trans:186-192). A changed
    /// definition is read as a new view, whose first update is never interactive (`.Initial`, `.UpdateVisible`): the old
    /// list re-requested `.initial` too and still animated the pin.
    func test_folderChange_animatesOnlyForPinnedChats_asANewView() {
        XCTAssertFalse(self.animates(self.facts(), self.facts(editing: true), isInteractive: false, folderChange: .other))
        XCTAssertTrue(self.animates(self.facts(pinned: ["a"]), self.facts(pinned: ["b", "a"]), isInteractive: false, folderChange: .pinnedChatsOnly))
    }

    /// Going into loading still wins over a pinned-only folder change (Trans:205-208), and nothing animates from no rows.
    func test_folderPinnedChange_intoLoadingOrFromNothing_doesNotAnimate() {
        XCTAssertFalse(self.animates(self.facts(), self.facts(isLoading: true), isInteractive: false, folderChange: .pinnedChatsOnly))
        XCTAssertFalse(self.animates(self.facts(rows: [], isEmptyOrPlaceholder: true), self.facts(), isInteractive: false, folderChange: .pinnedChatsOnly))
        XCTAssertFalse(self.animates(nil, self.facts(), isInteractive: false, folderChange: .pinnedChatsOnly))
    }

    /// Content giving way to the lone header (the empty state's) is an animated insertion (Trans:176-185).
    func test_contentToSingleHeader_animates() {
        XCTAssertTrue(self.animates(self.facts(), self.facts(rows: [], isSingleHeader: true)))
    }
}
