import Foundation

/// A forum topic's icon in the avatar's place (today's `PeerInfoAvatarTransformContainerNode.swift:366-405`): General's,
/// the topic's custom emoji, or its title's first letter on its colour.
public enum ProfileTopicIcon: Equatable {
    case general
    case emoji(fileId: Int64)
    case letter(String, color: Int32)
}

/// A forum topic's profile (slice 5d, M §7): the topic's title, icon and link; whether the account may edit it (today's
/// `peerInfoCanEdit` for a thread: the owner, the topic's creator, or `manageTopics`).
public struct ProfileTopic: Equatable {
    public var threadId: Int64
    public var title: String
    public var icon: ProfileTopicIcon
    public var link: String
    /// The group has a username: no private-share comment under the link.
    public var isPublic: Bool
    public var canEdit: Bool

    /// General (thread 1): its own icon, and its own edit mode (no icon, Show General).
    public var isGeneral: Bool {
        return self.threadId == 1
    }

    public init(threadId: Int64, title: String, icon: ProfileTopicIcon, link: String, isPublic: Bool, canEdit: Bool) {
        self.threadId = threadId
        self.title = title
        self.icon = icon
        self.link = link
        self.isPublic = isPublic
        self.canEdit = canEdit
    }
}

/// Today's topic link (`PeerInfoProfileItems.swift:643-654`): `https://t.me/<username>/<thread>`, a private group's
/// `https://t.me/c/<channel id>/<thread>`.
public func profileTopicLink(username: String?, channelId: Int64, threadId: Int64) -> String {
    let main = username ?? "c/\(channelId)"
    return "https://t.me/\(main)/\(threadId)"
}
