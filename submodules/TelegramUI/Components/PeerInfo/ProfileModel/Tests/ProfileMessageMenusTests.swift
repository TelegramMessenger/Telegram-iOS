import XCTest
@testable import ProfileModel

/// The tabs' message menus (report K §1.2–§1.4) and the selection panel's delete sheet (K §5.3).
final class ProfileMessageMenusTests: XCTestCase {
    private let message = ProfileMessageRef(peerId: 42, namespace: 0, id: 7)

    private func input(
        style: ProfileMessageMenuStyle = .listRow,
        linkForCopying: String? = nil,
        isCopyProtected: Bool = false,
        isSecretChat: Bool = false,
        hasAutoremoveTimeout: Bool = false,
        containsSecretMedia: Bool = false,
        canDeleteGlobally: Bool = true,
        canDeleteLocally: Bool = true,
        deleteNaming: ProfileDeleteNaming? = .user(name: "Peter"),
        isSearching: Bool = false
    ) -> ProfileMessageMenuInput {
        return ProfileMessageMenuInput(message: self.message, style: style, linkForCopying: linkForCopying, isCopyProtected: isCopyProtected, isSecretChat: isSecretChat, hasAutoremoveTimeout: hasAutoremoveTimeout, containsSecretMedia: containsSecretMedia, canDeleteGlobally: canDeleteGlobally, canDeleteLocally: canDeleteLocally, deleteNaming: deleteNaming, isSearching: isSearching)
    }

    private func kinds(_ entries: [ProfileMenuEntry]) -> [ProfileMenuItemKind?] {
        return entries.map { entry in
            if case let .item(item) = entry {
                return item.kind
            }
            return nil
        }
    }

    private func item(_ kind: ProfileMenuItemKind, in entries: [ProfileMenuEntry]) -> ProfileMenuItem? {
        for entry in entries {
            if case let .item(item) = entry, item.kind == kind {
                return item
            }
        }
        return nil
    }

    // MARK: List rows (K §1.3)

    func test_listRow_items() {
        let withLink = profileMessageMenu(self.input(linkForCopying: "https://telegram.org"))
        XCTAssertEqual(self.kinds(withLink), [.viewInChat, .copyLink, .forward, .delete, nil, .select(inPreview: false)])
        XCTAssertEqual(self.item(.viewInChat, in: withLink)?.action, .viewMessageInChat(self.message))
        XCTAssertEqual(self.item(.copyLink, in: withLink)?.action, .copyLink("https://telegram.org"))
        XCTAssertEqual(self.item(.forward, in: withLink)?.action, .forwardMessages([self.message]))
        XCTAssertEqual(self.item(.select(inPreview: false), in: withLink)?.action, .selectMessage(self.message))

        let withoutLink = profileMessageMenu(self.input())
        XCTAssertEqual(self.kinds(withoutLink), [.viewInChat, .forward, .delete, nil, .select(inPreview: false)])
    }

    func test_listRow_forwardHidden() {
        for input in [self.input(isCopyProtected: true), self.input(isSecretChat: true), self.input(hasAutoremoveTimeout: true)] {
            XCTAssertFalse(self.kinds(profileMessageMenu(input)).contains(.forward), "\(input)")
        }
        // Secret media does not hide a list row's Forward (today's list menu does not check it).
        XCTAssertTrue(self.kinds(profileMessageMenu(self.input(containsSecretMedia: true))).contains(.forward))
    }

    func test_listRow_selectHiddenWhileSearching() {
        let entries = profileMessageMenu(self.input(isSearching: true))
        XCTAssertEqual(self.kinds(entries), [.viewInChat, .forward, .delete])
    }

    // MARK: Grid previews (K §1.4)

    func test_gridPreview_items() {
        let entries = profileMessageMenu(self.input(style: .gridPreview, linkForCopying: "https://telegram.org", isSearching: true))
        XCTAssertEqual(self.kinds(entries), [.viewInChat, .forward, .delete, nil, .select(inPreview: true)])
        XCTAssertEqual(self.item(.select(inPreview: true), in: entries)?.action, .selectMessage(self.message))
    }

    func test_gridPreview_forwardHidden() {
        for input in [
            self.input(style: .gridPreview, isCopyProtected: true),
            self.input(style: .gridPreview, containsSecretMedia: true),
            self.input(style: .gridPreview, isSecretChat: true)
        ] {
            XCTAssertFalse(self.kinds(profileMessageMenu(input)).contains(.forward), "\(input)")
        }
        // An autoremove timeout does not hide a preview's Forward (today's preview menu does not check it).
        XCTAssertTrue(self.kinds(profileMessageMenu(self.input(style: .gridPreview, hasAutoremoveTimeout: true))).contains(.forward))
    }

    // MARK: Delete (K §1.2)

    func test_delete_unknownMessagePeer_noDelete() {
        // Today's Delete looks the message's peer up when opened and lists nothing without it; v2 offers no Delete.
        for style in [ProfileMessageMenuStyle.listRow, .gridPreview] {
            let entries = profileMessageMenu(self.input(style: style, deleteNaming: nil))
            XCTAssertFalse(self.kinds(entries).contains(.delete), "\(style)")
            XCTAssertTrue(self.kinds(entries).contains(.viewInChat), "\(style)")
        }
    }

    func test_delete_isAReplacingSubmenu() {
        for style in [ProfileMessageMenuStyle.listRow, .gridPreview] {
            guard let delete = self.item(.delete, in: profileMessageMenu(self.input(style: style, deleteNaming: .user(name: "Peter")))) else {
                return XCTFail("delete for \(style)")
            }
            XCTAssertTrue(delete.isDestructive)
            XCTAssertTrue(delete.replacesMenu)
            XCTAssertNil(delete.action)
            XCTAssertEqual(delete.submenu, [
                .item(ProfileMenuItem(kind: .deleteMessagesFor(name: "Peter"), isDestructive: true, action: .deleteMessages([self.message], forEveryone: true))),
                .item(ProfileMenuItem(kind: .deleteMessagesForMe, isDestructive: true, action: .deleteMessages([self.message], forEveryone: false)))
            ])
        }

        for naming in [ProfileDeleteNaming.broadcastChannel, .other] {
            let delete = self.item(.delete, in: profileMessageMenu(self.input(canDeleteLocally: false, deleteNaming: naming)))
            XCTAssertEqual(delete?.submenu, [
                .item(ProfileMenuItem(kind: .deleteMessagesForEveryone, isDestructive: true, action: .deleteMessages([self.message], forEveryone: true)))
            ], "\(naming)")
        }

        let localOnly = self.item(.delete, in: profileMessageMenu(self.input(canDeleteGlobally: false)))
        XCTAssertEqual(localOnly?.submenu, [
            .item(ProfileMenuItem(kind: .deleteMessagesForMe, isDestructive: true, action: .deleteMessages([self.message], forEveryone: false)))
        ])

        XCTAssertFalse(self.kinds(profileMessageMenu(self.input(canDeleteGlobally: false, canDeleteLocally: false))).contains(.delete))
        XCTAssertFalse(self.kinds(profileMessageMenu(self.input(style: .gridPreview, canDeleteGlobally: false, canDeleteLocally: false))).contains(.delete))
    }

    // MARK: The selection panel's sheet (K §5.3)

    func test_deleteSheet_panelNaming() {
        let messages = [self.message, ProfileMessageRef(peerId: 42, namespace: 0, id: 8)]
        // A broadcast channel's global button says "for me" on the panel's sheet, unlike the menus.
        XCTAssertEqual(profileDeleteSheet(messages: messages, naming: .broadcastChannel, canDeleteGlobally: true, canDeleteLocally: true), [
            ProfileMenuItem(kind: .deleteMessagesForMe, isDestructive: true, action: .deleteMessages(messages, forEveryone: true)),
            ProfileMenuItem(kind: .deleteMessagesForMe, isDestructive: true, action: .deleteMessages(messages, forEveryone: false))
        ])
        XCTAssertEqual(profileDeleteSheet(messages: messages, naming: .user(name: "Peter"), canDeleteGlobally: true, canDeleteLocally: false), [
            ProfileMenuItem(kind: .deleteMessagesFor(name: "Peter"), isDestructive: true, action: .deleteMessages(messages, forEveryone: true))
        ])
        XCTAssertEqual(profileDeleteSheet(messages: messages, naming: .other, canDeleteGlobally: true, canDeleteLocally: false), [
            ProfileMenuItem(kind: .deleteMessagesForEveryone, isDestructive: true, action: .deleteMessages(messages, forEveryone: true))
        ])
        XCTAssertEqual(profileDeleteSheet(messages: messages, naming: .other, canDeleteGlobally: false, canDeleteLocally: false), [])
    }
}
