import XCTest
@testable import ProfileModel

/// The bar keys' menus for another user (report K §3.2–§3.3): Media's More and Gifts' Sort.
final class ProfileBarMenusTests: XCTestCase {
    private func items(_ entries: [ProfileMenuEntry]) -> [ProfileMenuItem] {
        return entries.compactMap { entry in
            if case let .item(item) = entry {
                return item
            }
            return nil
        }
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
        return self.items(entries).first(where: { $0.kind == kind })
    }

    private func mediaInput(canZoomIn: Bool = true, canZoomOut: Bool = true, hasCalendar: Bool = true, photoCount: Int = 3, videoCount: Int = 2, content: ProfileMediaContent = .photoOrVideo) -> ProfileMediaMoreMenuInput {
        return ProfileMediaMoreMenuInput(canZoomIn: canZoomIn, canZoomOut: canZoomOut, hasCalendar: hasCalendar, photoCount: photoCount, videoCount: videoCount, content: content)
    }

    // MARK: Media More (K §3.2)

    func test_mediaMore_zoomDisabledAtLimits() {
        let entries = profileMediaMoreMenu(self.mediaInput(canZoomIn: false, canZoomOut: true))
        guard let zoomIn = self.item(.zoomIn, in: entries), let zoomOut = self.item(.zoomOut, in: entries) else {
            return XCTFail("both zoom items")
        }
        XCTAssertFalse(zoomIn.isEnabled)
        XCTAssertTrue(zoomOut.isEnabled)
        XCTAssertEqual(zoomIn.action, .zoomMedia(isZoomIn: true))
        XCTAssertEqual(zoomOut.action, .zoomMedia(isZoomIn: false))
        // Zoom acts with the menu open; the menu redraws from its entries.
        XCTAssertTrue(zoomIn.keepsMenuOpen)
        XCTAssertTrue(zoomOut.keepsMenuOpen)
        XCTAssertEqual(Array(self.kinds(entries).prefix(2)), [.zoomIn, .zoomOut])

        let atOtherLimit = profileMediaMoreMenu(self.mediaInput(canZoomIn: true, canZoomOut: false))
        XCTAssertEqual(self.item(.zoomIn, in: atOtherLimit)?.isEnabled, true)
        XCTAssertEqual(self.item(.zoomOut, in: atOtherLimit)?.isEnabled, false)
    }

    func test_mediaMore_calendarOnlyWithSource() {
        let with = profileMediaMoreMenu(self.mediaInput(hasCalendar: true))
        XCTAssertEqual(self.item(.showCalendar, in: with)?.action, .openMediaCalendar)
        XCTAssertFalse(self.item(.showCalendar, in: with)?.keepsMenuOpen ?? true)
        XCTAssertNil(self.item(.showCalendar, in: profileMediaMoreMenu(self.mediaInput(hasCalendar: false))))
    }

    func test_mediaMore_contentItemsNeedBothCounts() {
        XCTAssertEqual(self.kinds(profileMediaMoreMenu(self.mediaInput())), [.zoomIn, .zoomOut, .showCalendar, nil, .showPhotos, .showVideos])
        for (photos, videos) in [(0, 2), (3, 0), (0, 0)] {
            XCTAssertEqual(self.kinds(profileMediaMoreMenu(self.mediaInput(photoCount: photos, videoCount: videos))), [.zoomIn, .zoomOut, .showCalendar], "\(photos), \(videos)")
        }
        // The checks follow what is shown, and each item shows its toggled content.
        let photoOnly = profileMediaMoreMenu(self.mediaInput(content: .photo))
        XCTAssertEqual(self.item(.showPhotos, in: photoOnly)?.isChecked, true)
        XCTAssertEqual(self.item(.showVideos, in: photoOnly)?.isChecked, false)
        XCTAssertEqual(self.item(.showPhotos, in: photoOnly)?.action, .showMediaContent(.photo))
        XCTAssertEqual(self.item(.showVideos, in: photoOnly)?.action, .showMediaContent(.photoOrVideo))
        let both = profileMediaMoreMenu(self.mediaInput(content: .photoOrVideo))
        XCTAssertEqual(self.item(.showPhotos, in: both)?.isChecked, true)
        XCTAssertEqual(self.item(.showVideos, in: both)?.isChecked, true)
    }

    func test_mediaContent_transitions() {
        // Photos: hides photos when both show, keeps the only one shown, shows them again beside videos.
        XCTAssertEqual(profileMediaContent(afterShowing: .photo, from: .photoOrVideo), .video)
        XCTAssertEqual(profileMediaContent(afterShowing: .photo, from: .photo), .photo)
        XCTAssertEqual(profileMediaContent(afterShowing: .photo, from: .video), .photoOrVideo)
        // Videos: the mirror.
        XCTAssertEqual(profileMediaContent(afterShowing: .video, from: .photoOrVideo), .photo)
        XCTAssertEqual(profileMediaContent(afterShowing: .video, from: .video), .video)
        XCTAssertEqual(profileMediaContent(afterShowing: .video, from: .photo), .photoOrVideo)
    }

    // MARK: Gift filters (K §3.3)

    func test_giftFilters_emptyReaddsUnlimited() {
        XCTAssertEqual(profileGiftFilters([.unique, .displayed], toggling: .unique, only: false), [.unlimited, .displayed])
        XCTAssertEqual(profileGiftFilters([.unlimited, .displayed], toggling: .limited, only: false), [.unlimited, .limited, .displayed])
        XCTAssertEqual(profileGiftFilters([.unlimited, .limited, .displayed], toggling: .unlimited, only: false), [.limited, .displayed])
    }

    func test_giftFilters_keepsOneVisibility() {
        XCTAssertEqual(profileGiftFilters([.unlimited, .displayed], toggling: .displayed, only: false), [.unlimited, .hidden])
        XCTAssertEqual(profileGiftFilters([.unlimited, .hidden], toggling: .hidden, only: false), [.unlimited, .displayed])
        XCTAssertEqual(profileGiftFilters([.unlimited, .displayed, .hidden], toggling: .hidden, only: false), [.unlimited, .displayed])
    }

    func test_giftFilters_longPressOnly() {
        XCTAssertEqual(profileGiftFilters([.unlimited, .limited, .upgradable, .unique, .displayed, .hidden], toggling: .upgradable, only: true), [.upgradable, .displayed, .hidden])
        XCTAssertEqual(profileGiftFilters([.unlimited, .displayed, .hidden], toggling: .hidden, only: true), [.unlimited, .hidden])
    }

    // MARK: Gifts Sort for another user (K §3.3)

    func test_giftsSort_anotherUser() {
        let all: Set<ProfileGiftFilter> = [.unlimited, .limited, .displayed, .hidden]
        let inAll = profileGiftsSortMenu(shareCollectionLink: nil, isSortedByValue: false, isInAll: true, filters: all)
        XCTAssertEqual(self.kinds(inAll), [.sortGiftsByValue, nil, .giftFilter(.unlimited), .giftFilter(.limited), .giftFilter(.upgradable), .giftFilter(.unique)])
        XCTAssertEqual(self.item(.sortGiftsByValue, in: inAll)?.action, .sortGifts(byValue: true))
        XCTAssertEqual(self.item(.sortGiftsByDate, in: profileGiftsSortMenu(shareCollectionLink: nil, isSortedByValue: true, isInAll: true, filters: all))?.action, .sortGifts(byValue: false))
        for filter: ProfileGiftFilter in [.unlimited, .limited, .upgradable, .unique] {
            guard let item = self.item(.giftFilter(filter), in: inAll) else {
                return XCTFail("\(filter)")
            }
            XCTAssertEqual(item.isChecked, all.contains(filter), "\(filter)")
            XCTAssertEqual(item.action, .toggleGiftFilter(filter, only: false))
            XCTAssertEqual(item.longPressAction, .toggleGiftFilter(filter, only: true))
            XCTAssertTrue(item.keepsMenuOpen)
        }

        // In a collection: Share Collection when the owner has a username, no sorting.
        let link = "https://t.me/someone/c/7"
        let inCollection = profileGiftsSortMenu(shareCollectionLink: link, isSortedByValue: false, isInAll: false, filters: all)
        XCTAssertEqual(self.kinds(inCollection), [.shareGiftCollection, nil, .giftFilter(.unlimited), .giftFilter(.limited), .giftFilter(.upgradable), .giftFilter(.unique)])
        XCTAssertEqual(self.item(.shareGiftCollection, in: inCollection)?.action, .shareLink(link))
        XCTAssertEqual(self.kinds(profileGiftsSortMenu(shareCollectionLink: nil, isSortedByValue: false, isInAll: false, filters: all)), [.giftFilter(.unlimited), .giftFilter(.limited), .giftFilter(.upgradable), .giftFilter(.unique)])
    }

    /// A channel's owner or a poster (`sendSomething`) in All (slice 6b, N §4f, PGM:57-215): Add Collection, Reorder (with
    /// pinned gifts), then sorting, the type filters, and Displayed / Hidden.
    func test_giftsSort_manager_inAll() {
        let all: Set<ProfileGiftFilter> = [.unlimited, .limited, .displayed, .hidden]
        let menu = profileGiftsSortMenu(shareCollectionLink: nil, isSortedByValue: false, isInAll: true, filters: all, canManage: true, collectionId: nil, canReorder: true)
        XCTAssertEqual(self.kinds(menu), [.addGiftCollection, .reorderGifts, nil, .sortGiftsByValue, nil, .giftFilter(.unlimited), .giftFilter(.limited), .giftFilter(.upgradable), .giftFilter(.unique), nil, .giftFilter(.displayed), .giftFilter(.hidden)])
        XCTAssertEqual(self.item(.addGiftCollection, in: menu)?.action, .createGiftCollection)
        XCTAssertEqual(self.item(.reorderGifts, in: menu)?.action, .reorderGifts)
        XCTAssertEqual(self.item(.giftFilter(.hidden), in: menu)?.isChecked, true)
        // No pinned gifts: no Reorder.
        let unpinned = profileGiftsSortMenu(shareCollectionLink: nil, isSortedByValue: false, isInAll: true, filters: all, canManage: true, collectionId: nil, canReorder: false)
        XCTAssertNil(self.item(.reorderGifts, in: unpinned))
    }

    /// In a collection: Add Gifts, the collection's Share second, Reorder, a destructive Delete Collection.
    func test_giftsSort_manager_inCollection() {
        let all: Set<ProfileGiftFilter> = [.unlimited, .displayed]
        let link = "https://t.me/news/c/5"
        let menu = profileGiftsSortMenu(shareCollectionLink: link, isSortedByValue: false, isInAll: false, filters: all, canManage: true, collectionId: 5, canReorder: true)
        XCTAssertEqual(self.kinds(menu), [.addGiftsToCollection, .shareGiftCollection, .reorderGifts, .deleteGiftCollection, nil, .giftFilter(.unlimited), .giftFilter(.limited), .giftFilter(.upgradable), .giftFilter(.unique), nil, .giftFilter(.displayed), .giftFilter(.hidden)])
        XCTAssertEqual(self.item(.addGiftsToCollection, in: menu)?.action, .addGiftsToCollection(id: 5))
        XCTAssertEqual(self.item(.deleteGiftCollection, in: menu)?.action, .deleteGiftCollection(id: 5))
        XCTAssertEqual(self.item(.deleteGiftCollection, in: menu)?.isDestructive, true)
    }

    // MARK: An own bot's previews (slice 4b)

    /// Today's order (`PeerInfoScreenDisplayMediaGalleryContextMenu.swift:47-105`): Add Preview, Reorder, Select, then
    /// "Delete <language>" (destructive), each acting once.
    func test_botPreviewsMenu_order() {
        let entries = profileBotPreviewsMenu(canAddMore: true, canReorder: true, languageName: "German")
        XCTAssertEqual(self.kinds(entries), [.addBotPreview, .reorderItems, .selectItems, .deleteBotPreviewLanguage("German")])
        XCTAssertEqual(self.items(entries).map(\.action), [.addBotPreview, .reorderBotPreviews, .selectBotPreviews, .deleteBotPreviewLanguage])
        XCTAssertEqual(self.items(entries).map(\.isDestructive), [false, false, false, true])
        XCTAssertFalse(self.items(entries).contains(where: \.keepsMenuOpen))
    }

    /// Add Preview only below the bot's limit, Reorder only with previews to reorder, Delete only on a translation;
    /// Select always.
    func test_botPreviewsMenu_conditions() {
        XCTAssertEqual(self.kinds(profileBotPreviewsMenu(canAddMore: false, canReorder: false, languageName: nil)), [.selectItems])
        XCTAssertEqual(self.kinds(profileBotPreviewsMenu(canAddMore: true, canReorder: false, languageName: nil)), [.addBotPreview, .selectItems])
        XCTAssertEqual(self.kinds(profileBotPreviewsMenu(canAddMore: false, canReorder: true, languageName: nil)), [.reorderItems, .selectItems])
        XCTAssertEqual(self.kinds(profileBotPreviewsMenu(canAddMore: false, canReorder: false, languageName: "French")), [.selectItems, .deleteBotPreviewLanguage("French")])
    }

    /// The account's own stories tab's More (today's PMG:136-210, 7b review I3): Add Stories, then on an album Share,
    /// Reorder when the tab can, then on an album Delete Album (destructive), each acting after the menu closes.
    func test_ownStoriesMenu_order() {
        let entries = profileOwnStoriesMenu(hasAlbum: true, canReorder: true)
        XCTAssertEqual(self.kinds(entries), [.addStories, .shareStoryAlbum, .reorderItems, .deleteStoryAlbum])
        XCTAssertEqual(self.items(entries).map(\.action), [.postStory, .shareStoryAlbum, .reorderStories, .deleteStoryAlbum])
        XCTAssertEqual(self.items(entries).map(\.isDestructive), [false, false, false, true])
    }

    /// Outside an album only Add Stories and Reorder; Reorder only when the tab can.
    func test_ownStoriesMenu_conditions() {
        XCTAssertEqual(self.kinds(profileOwnStoriesMenu(hasAlbum: false, canReorder: false)), [.addStories])
        XCTAssertEqual(self.kinds(profileOwnStoriesMenu(hasAlbum: false, canReorder: true)), [.addStories, .reorderItems])
        XCTAssertEqual(self.kinds(profileOwnStoriesMenu(hasAlbum: true, canReorder: false)), [.addStories, .shareStoryAlbum, .deleteStoryAlbum])
    }
}
