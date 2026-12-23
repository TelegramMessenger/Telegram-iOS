import Foundation
import TelegramCore

/// The v2 profile's flags for today's button sets, for a user or a secret chat (report K §3.1): the open tab, a
/// selection, Saved Messages tags, and (slice 3a) Edit for a profile that edits, X and the checkmark while editing; (slice
/// 4b) a tab reordering, and the previews tab's More for an own bot with previews; (slice 5b) Post Story where the
/// account may post the group's stories; (7b review) the account's own stories tab's More.
public func profileNavigationFlags(paneKey: PeerInfoPaneKey?, isSelecting: Bool, hasSavedMessageTags: Bool, canEdit: Bool = false, isEditing: Bool = false, isReordering: Bool = false, canEditBotPreviews: Bool = false, canPostStories: Bool = false, isOwnStories: Bool = false) -> PeerInfoNavigationFlags {
    var flags = PeerInfoNavigationFlags()
    flags.channelCanPostStories = canPostStories
    flags.paneKey = paneKey
    flags.isSelectingOrReordering = isSelecting || isReordering
    flags.hasSavedMessageTags = hasSavedMessageTags
    flags.canEdit = canEdit
    flags.isEditing = isEditing
    flags.canEditBotPreviews = canEditBotPreviews
    flags.isOwnStories = isOwnStories
    return flags
}

/// What the bar's Search searches on a tab: the Saved tab's own chat, Saved Messages' Chats list, the Members tab's
/// members (today's `ChannelMembersSearchContainerNode`), else the chat's messages of the tab's kind.
public enum ProfileSearchKind: Equatable {
    case savedChat
    /// Saved Messages' Chats tab: its list's own search (slice 7a).
    case savedChats
    case members
    case messages(EngineMessage.Tags)
}

public func profileSearchKind(_ key: PeerInfoPaneKey?) -> ProfileSearchKind {
    switch key {
    case .savedMessages:
        return .savedChat
    case .savedMessagesChats:
        return .savedChats
    case .members:
        return .members
    default:
        return .messages(profileSearchTag(key ?? .files))
    }
}

/// The messages a tab's search searches (today's `activateSearch`): link previews on Links, songs on Music, files
/// everywhere else.
public func profileSearchTag(_ key: PeerInfoPaneKey) -> EngineMessage.Tags {
    switch key {
    case .links:
        return .webPage
    case .music:
        return .music
    default:
        return .file
    }
}
