import Foundation
import TelegramCore

/// The kinds of profile (spec `2026-11-10-profile-v2-design.md`, §5.2): each honours its own entries (`profileEntry`).
/// Every kind opens the v2 screen since slice 10; the branch's routing table is gone.
public enum ProfileV2Kind: Hashable, CaseIterable {
    case user
    case bot
    /// The viewer's own bot (`botInfo.flags ∋ .canEdit`): Bot Settings and its edit mode (slice 4b).
    case ownBot
    case secretChat
    /// The account's own profile (My Profile, Saved Messages).
    case accountPeer
    case legacyGroup
    /// Supergroups, forums and gigagroups.
    case group
    /// Broadcast channels.
    case channel
    /// A channel's direct messages (`isMonoForum`): its own profile, reachable only as a fallback (N §7), is a group's page
    /// (slice 6d).
    case monoforum

    /// Nil for a community, which has no peer info screen (today's factory opened none for it).
    public init?(peer: EnginePeer, accountPeerId: EnginePeer.Id) {
        switch peer {
        case .community:
            return nil
        case let .user(user):
            if user.id == accountPeerId {
                self = .accountPeer
            } else if let botInfo = user.botInfo {
                self = botInfo.flags.contains(.canEdit) ? .ownBot : .bot
            } else {
                self = .user
            }
        case .secretChat:
            self = .secretChat
        case .legacyGroup:
            self = .legacyGroup
        case let .channel(channel):
            if channel.isMonoForum {
                self = .monoforum
            } else if case .broadcast = channel.info {
                self = .channel
            } else {
                self = .group
            }
        }
    }
}
