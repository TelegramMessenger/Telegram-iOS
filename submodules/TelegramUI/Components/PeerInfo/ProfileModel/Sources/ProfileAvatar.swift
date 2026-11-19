import CoreGraphics
import Foundation

/// What a tap on the round avatar does (slice 2c).
public enum ProfileAvatarTap: Equatable {
    /// The peer's stories, from the avatar.
    case openStories
    /// The photo expands (slice 2b).
    case expandPhoto
    /// The full-screen gallery, where the expanded photo does not fit.
    case openGallery
    /// A contact's custom avatar is uploading: the tap cancels it (slice 3b).
    case cancelUpload
    /// The editing avatar of a profile without photos that can set one (an own bot, slice 4b): the photo setup.
    case openPhotoSetup
    /// A forum topic's custom-emoji icon: its pack's toast (slice 5d).
    case openTopicIconPack
}

/// A forum topic's icon tap (today's `emojiTapped`, `PeerInfoHeaderNode.swift:428-430`): a custom emoji shows its pack;
/// General's icon and a letter take no tap.
public func profileTopicAvatarTap(_ icon: ProfileTopicIcon) -> ProfileAvatarTap? {
    if case .emoji = icon {
        return .openTopicIconPack
    }
    return nil
}

/// The editing avatar's tap (today's `initiateAvatarExpansion(gallery: true, first: true)`,
/// `PeerInfoHeaderNode.swift:520-537`): the gallery from the first photo; without photos, the photo setup where the
/// profile can set its photo (today's `requestOpenAvatarForEditing`, refused by `canEditPeerInfo` elsewhere), else
/// nothing.
public func profileEditAvatarTap(hasPhotos: Bool, canSetPhoto: Bool) -> ProfileAvatarTap? {
    if hasPhotos {
        return .openGallery
    }
    return canSetPhoto ? .openPhotoSetup : nil
}

/// While a custom avatar or an own bot's photo uploads, the avatar's tap cancels it, whatever it would do otherwise (today's
/// `initiateAvatarExpansion`, `PeerInfoScreen.swift:1627-1634`; in edit mode `PeerInfoHeaderNode.swift:432-433`): the
/// ring's cancel mark means that.
public func profileAvatarTapDuringUpload(isUploadingCustom: Bool, otherwise: ProfileAvatarTap?) -> ProfileAvatarTap? {
    return isUploadingCustom ? .cancelUpload : otherwise
}

/// Today's order (`PeerInfoScreen.swift:1636-1659`): stories whenever the peer has active ones, seen or not; nothing
/// without a photo; the gallery where the expanded photo does not fit (today's in portrait; v2 in landscape too); else
/// the photo expands. Only an unscrolled page's avatar takes the tap (2b's rule, at rest or in a stretch). nil: the
/// avatar takes no tap.
public func profileAvatarTap(hasStories: Bool, hasPhoto: Bool, fits: Bool, scroll: CGFloat) -> ProfileAvatarTap? {
    guard scroll <= 0.5 else {
        return nil
    }
    if hasStories {
        return .openStories
    }
    guard hasPhoto else {
        return nil
    }
    return fits ? .expandPhoto : .openGallery
}

/// The round avatar's story ring: the peer's active stories and how many are unread (`AvatarNode.StoryStats`).
public struct ProfileStoryRing: Equatable {
    public var totalCount: Int
    public var unseenCount: Int
    public var hasUnseenCloseFriends: Bool
    public var hasLiveItems: Bool

    public init(totalCount: Int, unseenCount: Int, hasUnseenCloseFriends: Bool, hasLiveItems: Bool) {
        self.totalCount = totalCount
        self.unseenCount = unseenCount
        self.hasUnseenCloseFriends = hasUnseenCloseFriends
        self.hasLiveItems = hasLiveItems
    }
}

/// Today's (`PeerInfoScreen.swift:2697-2705`): no ring without stories; the unread ones are those after `maxReadId`;
/// your own close-friends stories never count as unseen.
public func profileStoryRing(itemIds: [Int32], maxReadId: Int32, hasUnseenCloseFriends: Bool, hasLiveItems: Bool, isSelf: Bool) -> ProfileStoryRing? {
    guard !itemIds.isEmpty else {
        return nil
    }
    return ProfileStoryRing(
        totalCount: itemIds.count,
        unseenCount: itemIds.filter { $0 > maxReadId }.count,
        hasUnseenCloseFriends: hasUnseenCloseFriends && !isSelf,
        hasLiveItems: hasLiveItems
    )
}

/// The ring's geometry, `AvatarNode`'s (`AvatarNode.swift:1438-1442`) with today's profile widths
/// (`PeerInfoAvatarTransformContainerNode.swift:190-195`): the ring lies inside the avatar's square, inset by two line
/// widths a side, and the photo shrinks to fit inside it.
public enum ProfileStoryRingMetrics {
    public static let lineWidth: CGFloat = 3.0
    public static let inactiveLineWidth: CGFloat = 1.5

    public static func indicatorSide(avatarSide: CGFloat) -> CGFloat {
        return avatarSide - ProfileStoryRingMetrics.lineWidth * 4.0
    }

    public static func avatarScale(avatarSide: CGFloat) -> CGFloat {
        guard avatarSide > 0.0 else {
            return 1.0
        }
        return ProfileStoryRingMetrics.indicatorSide(avatarSide: avatarSide) / avatarSide
    }
}

/// The round avatar's long-press menu (today's `PeerInfoScreen.swift:2410-2444`): Report the profile photo or video;
/// none for a personal photo (one you set for this contact) or without a photo. The item keeps the menu open: Report
/// pushes its reasons into the same menu.
public func profileAvatarMenu(hasPhoto: Bool, isPersonal: Bool, isVideo: Bool, isOwnPhoto: Bool = false) -> [ProfileMenuEntry] {
    // Never your own photo: today's offers to report it (O §11 #8), not ported (slice 7b).
    guard hasPhoto, !isPersonal, !isOwnPhoto else {
        return []
    }
    return [.item(ProfileMenuItem(kind: isVideo ? .reportProfileVideo : .reportProfilePhoto, action: .reportProfilePhoto, keepsMenuOpen: true))]
}
