/// What a photo/video tab shows (`PeerInfoVisualMediaPaneNode.ContentType`'s three).
public enum ProfileMediaContent: Equatable {
    case photoOrVideo
    case photo
    case video
}

/// What the Media tab's More menu reads (report K §3.2).
public struct ProfileMediaMoreMenuInput: Equatable {
    public var canZoomIn: Bool
    public var canZoomOut: Bool
    /// The tab has a calendar (`calendarSource`).
    public var hasCalendar: Bool
    public var photoCount: Int
    public var videoCount: Int
    public var content: ProfileMediaContent

    public init(canZoomIn: Bool, canZoomOut: Bool, hasCalendar: Bool, photoCount: Int, videoCount: Int, content: ProfileMediaContent) {
        self.canZoomIn = canZoomIn
        self.canZoomOut = canZoomOut
        self.hasCalendar = hasCalendar
        self.photoCount = photoCount
        self.videoCount = videoCount
        self.content = content
    }
}

/// The Media tab's More menu: Zoom In and Zoom Out (disabled at their limits; the menu stays open), Show Calendar, and
/// with both photos and videos, Show Photos and Show Videos with checks.
public func profileMediaMoreMenu(_ input: ProfileMediaMoreMenuInput) -> [ProfileMenuEntry] {
    var entries: [ProfileMenuEntry] = [
        .item(ProfileMenuItem(kind: .zoomIn, action: .zoomMedia(isZoomIn: true), isEnabled: input.canZoomIn, keepsMenuOpen: true)),
        .item(ProfileMenuItem(kind: .zoomOut, action: .zoomMedia(isZoomIn: false), isEnabled: input.canZoomOut, keepsMenuOpen: true))
    ]
    if input.hasCalendar {
        entries.append(.item(ProfileMenuItem(kind: .showCalendar, action: .openMediaCalendar)))
    }
    if input.photoCount != 0 && input.videoCount != 0 {
        entries.append(.separator)
        entries.append(.item(ProfileMenuItem(kind: .showPhotos, action: .showMediaContent(profileMediaContent(afterShowing: .photo, from: input.content)), isChecked: input.content != .video)))
        entries.append(.item(ProfileMenuItem(kind: .showVideos, action: .showMediaContent(profileMediaContent(afterShowing: .video, from: input.content)), isChecked: input.content != .photo)))
    }
    return entries
}

/// An own bot's previews tab's More (slice 4b; today's `displayMediaGalleryContextMenu`,
/// `PeerInfoScreenDisplayMediaGalleryContextMenu.swift:47-105`): Add Preview below the bot's limit, Reorder with previews
/// to reorder, Select, and "Delete <language>" (destructive) on a translation. Each closes the menu, then acts.
public func profileBotPreviewsMenu(canAddMore: Bool, canReorder: Bool, languageName: String?) -> [ProfileMenuEntry] {
    var entries: [ProfileMenuEntry] = []
    if canAddMore {
        entries.append(.item(ProfileMenuItem(kind: .addBotPreview, action: .addBotPreview)))
    }
    if canReorder {
        entries.append(.item(ProfileMenuItem(kind: .reorderItems, action: .reorderBotPreviews)))
    }
    entries.append(.item(ProfileMenuItem(kind: .selectItems, action: .selectBotPreviews)))
    if let languageName {
        entries.append(.item(ProfileMenuItem(kind: .deleteBotPreviewLanguage(languageName), isDestructive: true, action: .deleteBotPreviewLanguage)))
    }
    return entries
}

/// The account's own stories tab's More (today's PMG:136-210, 7b review I3).
public func profileOwnStoriesMenu(hasAlbum: Bool, canReorder: Bool) -> [ProfileMenuEntry] {
    var entries: [ProfileMenuEntry] = [.item(ProfileMenuItem(kind: .addStories, action: .postStory))]
    if hasAlbum {
        entries.append(.item(ProfileMenuItem(kind: .shareStoryAlbum, action: .shareStoryAlbum)))
    }
    if canReorder {
        entries.append(.item(ProfileMenuItem(kind: .reorderItems, action: .reorderStories)))
    }
    if hasAlbum {
        entries.append(.item(ProfileMenuItem(kind: .deleteStoryAlbum, isDestructive: true, action: .deleteStoryAlbum)))
    }
    return entries
}

/// Show Photos or Show Videos toggles that kind, keeping at least one shown: today's transitions.
public func profileMediaContent(afterShowing toggled: ProfileMediaContent, from current: ProfileMediaContent) -> ProfileMediaContent {
    switch current {
    case .photoOrVideo:
        // Both shown: hide the toggled kind.
        return toggled == .photo ? .video : .photo
    case toggled:
        // Only the toggled kind shown: it stays.
        return current
    default:
        // Only the other kind shown: show both.
        return .photoOrVideo
    }
}

/// The gifts tab's filters (`ProfileGiftsContext.Filters`): four types and the two visibilities.
public enum ProfileGiftFilter: Hashable {
    case unlimited
    case limited
    case upgradable
    case unique
    case displayed
    case hidden
}

private let profileGiftTypeFilters: [ProfileGiftFilter] = [.unlimited, .limited, .upgradable, .unique]

/// Today's filter toggle (GCM:135-171): a tap toggles the filter, re-adding Unlimited when no type is left and keeping
/// one visibility; a long press (`only`) keeps that filter alone among its group.
public func profileGiftFilters(_ current: Set<ProfileGiftFilter>, toggling filter: ProfileGiftFilter, only: Bool) -> Set<ProfileGiftFilter> {
    var updated = current
    let isType = profileGiftTypeFilters.contains(filter)
    if only {
        if isType {
            for type in profileGiftTypeFilters {
                updated.remove(type)
            }
        } else {
            updated.remove(.displayed)
            updated.remove(.hidden)
        }
        updated.insert(filter)
        return updated
    }
    if updated.contains(filter) {
        updated.remove(filter)
    } else {
        updated.insert(filter)
    }
    if !profileGiftTypeFilters.contains(where: { updated.contains($0) }) {
        updated.insert(.unlimited)
    }
    if !updated.contains(.displayed) && !updated.contains(.hidden) {
        updated.insert(filter == .displayed ? .hidden : .displayed)
    }
    return updated
}

/// The Gifts tab's Sort menu for another user (K §3.3): Share Collection (a collection's link, when its owner has a
/// username), sorting in All, and the four type filters with checks (the menu stays open; a long press keeps one).
///
/// One who manages the gifts (`canManage`: a channel's owner or a poster, `sendSomething`; slice 6b, N §4f, PGM:57-215)
/// gets today's management first: Add Collection in All, else Add Gifts; Reorder with pinned gifts or in a collection;
/// a destructive Delete Collection; the collection's Share second. Displayed / Hidden follow the type filters.
public func profileGiftsSortMenu(shareCollectionLink: String?, isSortedByValue: Bool, isInAll: Bool, filters: Set<ProfileGiftFilter>, canManage: Bool = false, collectionId: Int32? = nil, canReorder: Bool = false) -> [ProfileMenuEntry] {
    var entries: [ProfileMenuEntry] = []
    if canManage {
        if isInAll {
            entries.append(.item(ProfileMenuItem(kind: .addGiftCollection, action: .createGiftCollection)))
        } else if let collectionId {
            entries.append(.item(ProfileMenuItem(kind: .addGiftsToCollection, action: .addGiftsToCollection(id: collectionId))))
        }
        if canReorder {
            entries.append(.item(ProfileMenuItem(kind: .reorderGifts, action: .reorderGifts)))
        }
        if let collectionId {
            entries.append(.item(ProfileMenuItem(kind: .deleteGiftCollection, isDestructive: true, action: .deleteGiftCollection(id: collectionId))))
        }
    }
    if let shareCollectionLink {
        let share: ProfileMenuEntry = .item(ProfileMenuItem(kind: .shareGiftCollection, action: .shareLink(shareCollectionLink)))
        // Today's: second when there are management items.
        if entries.isEmpty {
            entries.append(share)
        } else {
            entries.insert(share, at: 1)
        }
    }
    if !entries.isEmpty {
        entries.append(.separator)
    }
    if isInAll {
        entries.append(.item(ProfileMenuItem(kind: isSortedByValue ? .sortGiftsByDate : .sortGiftsByValue, action: .sortGifts(byValue: !isSortedByValue))))
        entries.append(.separator)
    }
    for filter in profileGiftTypeFilters {
        entries.append(.item(ProfileMenuItem(kind: .giftFilter(filter), action: .toggleGiftFilter(filter, only: false), isChecked: filters.contains(filter), keepsMenuOpen: true, longPressAction: .toggleGiftFilter(filter, only: true))))
    }
    if canManage {
        entries.append(.separator)
        for filter: ProfileGiftFilter in [.displayed, .hidden] {
            entries.append(.item(ProfileMenuItem(kind: .giftFilter(filter), action: .toggleGiftFilter(filter, only: false), isChecked: filters.contains(filter), keepsMenuOpen: true, longPressAction: .toggleGiftFilter(filter, only: true))))
        }
    }
    return entries
}
