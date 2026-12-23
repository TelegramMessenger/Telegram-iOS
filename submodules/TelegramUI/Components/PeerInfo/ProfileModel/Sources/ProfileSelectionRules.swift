/// Today's message-selection toggle (report K §5.1): with a selection, insert or remove each id; without one, start from
/// `ids` when selecting and from nothing when deselecting, so a deselect also enters (empty) selection.
public func profileToggledSelection(_ current: Set<ProfileMessageRef>?, ids: [ProfileMessageRef], value: Bool) -> Set<ProfileMessageRef> {
    guard var selection = current else {
        return value ? Set(ids) : Set()
    }
    for id in ids {
        if value {
            selection.insert(id)
        } else {
            selection.remove(id)
        }
    }
    return selection
}

/// Whom the selection panel's copy-protection tip names (K §5.3): `Conversation_CopyProtection…Disabled{Bot,Channel,
/// Group,Secret}`. A plain user gets the secret-chat text, as today.
public enum ProfileCopyProtectionTipPeer: Equatable {
    case bot
    case channel
    case group
    case secret
}

/// A bot author among the selected messages names a bot; else the profile's peer does: a bot (not the verification-codes
/// one), a user, a broadcast channel, or a group.
public func profileCopyProtectionTipPeer(firstAuthorIsBot: Bool, peerIsBot: Bool, isVerificationCodes: Bool, isUser: Bool, isBroadcastChannel: Bool) -> ProfileCopyProtectionTipPeer {
    if firstAuthorIsBot {
        return .bot
    }
    if isUser {
        return peerIsBot && !isVerificationCodes ? .bot : .secret
    }
    if isBroadcastChannel {
        return .channel
    }
    return .group
}
