import Foundation
import TelegramCore

/// The server switch that brings back today's profile screen (`PeerInfoScreenImpl`) for every profile in case Profile
/// v2 misbehaves: any value under this app configuration key, as with the app's other killswitches (`false` too). The
/// factory reads it at every profile open, so it takes effect at the next open; a profile already open stays as it is.
public enum ProfileV2Killswitch {
    public static let appConfigurationKey = "ios_killswitch_disable_profile_v2"

    /// `appConfigurationValue` looks a key up in the app configuration.
    public static func isActive(appConfigurationValue: (String) -> Any?) -> Bool {
        return appConfigurationValue(ProfileV2Killswitch.appConfigurationKey) != nil
    }

    /// Whether a profile opens on the v2 screen: by default (the user, 2026-12-09; it was off from 2026-11-17), unless
    /// Debug Settings ▸ "Profile: legacy screen" keeps today's screen on this device (`debugOptOut`,
    /// `ExperimentalUISettings.profileLegacy`); a bot whose profile is its widget page opens on v2 all the same
    /// (`botHasProfileWidget`: the page lives there; the user, 2026-11-18). The killswitch switches it all off.
    public static func opensProfileV2(debugOptOut: Bool, botHasProfileWidget: Bool, appConfigurationValue: (String) -> Any?) -> Bool {
        return (!debugOptOut || botHasProfileWidget) && !ProfileV2Killswitch.isActive(appConfigurationValue: appConfigurationValue)
    }
}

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
