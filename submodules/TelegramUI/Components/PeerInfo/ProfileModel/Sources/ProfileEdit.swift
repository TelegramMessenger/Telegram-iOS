import Foundation

/// Who is offered Edit: today's `peerInfoCanEdit`'s user branch (`PeerInfoData.swift:2866-2877`). A deleted account
/// never; a bot when it is the account's own (`.canEdit`, slice 4b); otherwise a contact, an unknown status counting as
/// one.
public func profileCanEdit(isDeleted: Bool, isBot: Bool, isEditableBot: Bool, isContact: Bool?) -> Bool {
    if isDeleted {
        return false
    }
    if isBot {
        return isEditableBot
    }
    return isContact ?? true
}

/// A row of a user's edit mode (today's `editingItems`' user branch, `PeerInfoProfileItems.swift:1090-1169`). The
/// contact's photo rows are slice 3b's.
public enum ProfileEditRow: Equatable {
    /// The note field (`"note_edit"`).
    case note
    /// "Notes are only visible to you."
    case noteInfo
    /// "Suggest Date of Birth".
    case suggestBirthday
    /// "Suggest Photo for …" (slice 3b).
    case suggestPhoto
    /// "Set Photo for …", or "Change Photo for …" with a personal photo or an upload running.
    case customPhoto(isChange: Bool)
    /// Reset to the original photo or video, or remove the custom one.
    case resetPhoto(ProfilePhotoResetTitle)
    /// "You can replace … photo with another photo that only you will see."
    case customPhotoInfo
    /// "Delete Contact", destructive.
    case deleteContact
    /// An own bot's rows (slice 4b): Username (`"@name"`, a bare "@" without one), the affiliate program, Verify
    /// Accounts, the BotFather rows and their comment, the community's rows and comment.
    case botUsername(String?)
    case botAffiliate(ProfileBotAffiliateEdit)
    case botVerifyAccounts
    case botEditIntro
    case botEditCommands
    case botChangeSettings
    case botFatherInfo
    case botCommunity
    case botRemoveFromCommunity
    case botAddToCommunity
    case botCommunityInfo
    /// A group's rows (slice 5c, `profileGroupEditSections`), carrying what their labels show.
    case groupType(isPublic: Bool)
    case groupChatHistory(isVisible: Bool)
    case groupInviteLinks(count: Int)
    case groupLinkedChannel(title: String)
    case groupReactions(ProfileGroupReactionsLabel)
    case groupWelcomeMessages(text: String?)
    case groupAppearance(needsBoost: Bool)
    case groupTopics(isEnabled: Bool, limit: ProfileTopicsLimit?)
    case groupTopicsInfo
    case groupMembers(count: Int?)
    case groupPermissions(active: Int?, total: Int)
    case groupAdmins(count: Int?)
    case groupMemberRequests(count: Int)
    case groupRemovedUsers(count: Int?)
    case groupRecentActions
    case groupCommunity
    case groupRemoveFromCommunity
    case groupAddToCommunity
    case groupAddToCommunityInfo
    case deleteGroup
    // A broadcast's own rows (slice 6c, PIT:1172-1461); the rest are the group's.
    case channelType(isPublic: Bool)
    case channelDiscussion(ProfileChannelDiscussionLabel)
    case channelReactions(ProfileGroupReactionsLabel)
    case channelAppearance(needsBoost: Bool)
    case channelAutoTranslate(isOn: Bool, isLocked: Bool)
    case channelDirectMessages(ProfileChannelDirectMessagesLabel)
    /// The direct messages card (slice 6d): today's personal-channel row holding the monoforum.
    case channelDirectMessagesCard
    case channelSubscribers(count: Int?)
    case channelStatistics
    case channelAffiliatePrograms
    case channelRemoveFromCommunity
    case channelAddToCommunity
    case channelAddToCommunityInfo
    case deleteChannel
    // My Profile's (slice 7b, SI:372-574): the bio card's privacy comment, Birthday with its picker, Remove and privacy
    // comment, Phone, Username, Your Colour, Personal Channel, Chat Automation and its comment.
    case myProfileBioPrivacy
    case myProfileBirthday(text: String?, isOpen: Bool)
    case myProfileBirthdayPicker
    case myProfileBirthdayRemove
    case myProfileBirthdayPrivacy
    case myProfilePhone(String)
    case myProfileUsername(String)
    case myProfileColor
    case myProfilePersonalChannel(title: String?)
    case myProfileChatAutomation(botTitle: String?)
    case myProfileChatAutomationInfo
}

/// What the photo rows depend on (slice 3b; today's `PeerInfoProfileItems.swift:1106-1160`).
public struct ProfileEditPhotoState: Equatable {
    /// Suggest Photo: the user's cached data, without paid messages.
    public var canSuggest: Bool
    /// The user's first photo is the viewer's custom one.
    public var hasPersonalPhoto: Bool
    /// A custom photo is uploading (today's `updatingAvatar`): the page sets it.
    public var isUploadingCustom: Bool
    /// The original photo's video flag, when the cached data knows the original.
    public var originalIsVideo: Bool?
    /// The personal photo has a video.
    public var personalIsVideo: Bool

    public init(canSuggest: Bool, hasPersonalPhoto: Bool, isUploadingCustom: Bool, originalIsVideo: Bool?, personalIsVideo: Bool) {
        self.canSuggest = canSuggest
        self.hasPersonalPhoto = hasPersonalPhoto
        self.isUploadingCustom = isUploadingCustom
        self.originalIsVideo = originalIsVideo
        self.personalIsVideo = personalIsVideo
    }
}

/// The Reset row's title (today's: Reset to the original's kind when the original is known, else Remove by the personal
/// photo's kind).
public enum ProfilePhotoResetTitle: Equatable {
    case resetPhoto
    case resetVideo
    case removePhoto
    case removeVideo
}

public func profilePhotoResetTitle(originalIsVideo: Bool?, personalIsVideo: Bool) -> ProfilePhotoResetTitle {
    if let originalIsVideo {
        return originalIsVideo ? .resetVideo : .resetPhoto
    }
    return personalIsVideo ? .removeVideo : .removePhoto
}

/// The avatar picker's delete in custom mode: only over a personal photo (today's `openAvatarForEditing`).
public func profileAvatarPickerCanDelete(hasPersonalPhoto: Bool) -> Bool {
    return hasPersonalPhoto
}

/// The avatar flows edit mode runs: a contact's custom photo only the viewer sees, or a suggestion (slice 3b); the
/// peer's own photo, which an own bot's owner sets (slice 4b; today's `.generic`).
public enum ProfileAvatarEditMode: Equatable {
    case custom
    case suggest
    case generic
    /// The account's public photo, which those its photo's privacy hides it from see (today's `.fallback`, from the
    /// Privacy screen through Settings).
    case fallback
    /// A photo another user suggested, accepted from the chat as the account's photo (today's `.accept`).
    case accept

    /// The upload shows on the avatar under its ring (today's `setupProfilePhotoUpload`): a custom photo, the peer's own
    /// photo and an accepted suggestion; a suggestion and the public photo show the global overlay instead.
    public var showsUploadOnAvatar: Bool {
        switch self {
        case .custom, .generic, .accept:
            return true
        case .suggest, .fallback:
            return false
        }
    }
}

/// Whether the emoji editor starts from the current photo's emoji markup: an own bot's, as today's; a contact's custom
/// photo and a suggestion start empty (slice 3b's ruling).
public func profileEmojiEditorStartsFromCurrentPhoto(mode: ProfileAvatarEditMode) -> Bool {
    // The public photo's too, as today's Settings (it reads the header's current item in every mode).
    return mode == .generic || mode == .fallback
}

/// The names card's fields: a user's first and last name, an own bot's name alone (slice 4b).
public enum ProfileEditNameField: Equatable {
    case first
    case last
}

public func profileEditNameFields(isBot: Bool) -> [ProfileEditNameField] {
    return isBot ? [.first] : [.first, .last]
}

/// What Return does on a names-card field: the next field, or nil when the keyboard closes.
public func profileEditNameReturn(from field: ProfileEditNameField, isBot: Bool) -> ProfileEditNameField? {
    let fields = profileEditNameFields(isBot: isBot)
    guard let index = fields.firstIndex(of: field), index + 1 < fields.count else {
        return nil
    }
    return fields[index + 1]
}

/// An avatar upload's progress: a fraction, or indefinite (an emoji avatar whose video is not uploaded).
public enum ProfileAvatarUploadProgress: Equatable {
    case value(CGFloat)
    case indefinite
}

/// A user's edit rows in today's sections (note, data, settings), empty sections dropped. The support user gets only
/// Delete Contact (today's `!user.flags.contains(.isSupport)`); the note needs the user's cached data, as today's item
/// (`PeerInfoProfileItems.swift:1093`); Suggest Date of Birth needs no paid messages and no birthday
/// (`canSuggestBirthday`); the photo rows follow (`photo`, slice 3b); Delete Contact, a contact.
public func profileUserEditSections(isSupport: Bool, isContact: Bool, canSuggestBirthday: Bool, hasCachedData: Bool, photo: ProfileEditPhotoState) -> [[ProfileEditRow]] {
    var note: [ProfileEditRow] = []
    var data: [ProfileEditRow] = []
    var settings: [ProfileEditRow] = []
    if !isSupport {
        if hasCachedData {
            note = [.note, .noteInfo]
        }
        if canSuggestBirthday {
            data.append(.suggestBirthday)
        }
        if photo.canSuggest {
            data.append(.suggestPhoto)
        }
        let hasCustom = photo.hasPersonalPhoto || photo.isUploadingCustom
        data.append(.customPhoto(isChange: hasCustom))
        if hasCustom {
            data.append(.resetPhoto(profilePhotoResetTitle(originalIsVideo: photo.originalIsVideo, personalIsVideo: photo.personalIsVideo)))
        }
        data.append(.customPhotoInfo)
    }
    if isContact {
        settings.append(.deleteContact)
    }
    return [note, data, settings].filter { !$0.isEmpty }
}

/// A contact's first and last names.
public struct ProfileContactName: Equatable {
    public var first: String
    public var last: String

    public init(first: String, last: String) {
        self.first = first
        self.last = last
    }
}

/// What Done does with a contact's drafts.
public enum ProfileContactSave<Note: Equatable>: Equatable {
    /// Nothing changed: edit mode closes.
    case unchanged
    /// Both names are empty: the first-name field shakes and edit mode stays.
    case invalidName
    /// Save what changed (nil: unchanged), the name and the note in parallel.
    case save(name: ProfileContactName?, note: Note?)
}

/// Today's Done for a contact (`PeerInfoScreen.swift:1903-1925`): a name changed when either part differs; a note when
/// a draft exists and differs; both names empty is refused only when something changed; a last name alone saves.
public func profileContactSave<Note: Equatable>(firstName: String, lastName: String, originalFirstName: String, originalLastName: String, note: Note?, originalNote: Note?) -> ProfileContactSave<Note> {
    let nameChanged = firstName != originalFirstName || lastName != originalLastName
    var noteChanged = false
    if let note {
        noteChanged = note != originalNote
    }
    if !nameChanged && !noteChanged {
        return .unchanged
    }
    if firstName.isEmpty && lastName.isEmpty {
        return .invalidName
    }
    return .save(name: nameChanged ? ProfileContactName(first: firstName, last: lastName) : nil, note: noteChanged ? note : nil)
}

/// The soft edge over the edit page (slice 3a, Decision 3): the page does not collapse, so the edge fades in over the
/// collapsed header's 20 pt from the top instead of from the collapse.
public func profileEditPocketAlpha(scroll: CGFloat) -> CGFloat {
    return ProfileCurve.smooth(ProfileCurve.ramp(scroll, 0.0, ProfileCollapseMetrics.pocketFade))
}

/// Where the edit page scrolls so a focused field and `margin` around it sit between the bar (`topInset`) and the
/// keyboard (slice 3a, Task 4), within `0 ... maxOffset`; nil when it already does. A field taller than the room keeps
/// its bottom, where the caret is while typing.
public func profileEditFocusOffset(offset: CGFloat, fieldMinY: CGFloat, fieldMaxY: CGFloat, viewportHeight: CGFloat, topInset: CGFloat, keyboardHeight: CGFloat, margin: CGFloat, maxOffset: CGFloat) -> CGFloat? {
    var target = offset
    if fieldMinY - margin < target + topInset {
        target = fieldMinY - margin - topInset
    }
    let roomHeight = viewportHeight - keyboardHeight
    if fieldMaxY + margin > target + roomHeight {
        target = fieldMaxY + margin - roomHeight
    }
    target = min(max(0.0, target), max(0.0, maxOffset))
    return abs(target - offset) > 0.5 ? target : nil
}

/// Whether the note field takes the note the data now holds (`incoming`): on its first layout, and whenever it differs
/// from the one the field last took (`applied`), typed in or not, as today's (`PeerInfoScreenNoteListItem.swift:72-75`).
/// A cached record can arrive before the full user and its note; a draft typed in that window is replaced rather than
/// saved over a note the user never saw.
public func profileNoteTakesUpdate<Note: Equatable>(applied: Note?, incoming: Note) -> Bool {
    guard let applied else {
        return true
    }
    return incoming != applied
}

/// Whether two lists hold the same elements as many times each, in any order. A note's entities come out of a walk of
/// each run's attributes, a dictionary whose order can differ between two builds of the same note, so they compare as
/// a multiset.
public func profileSameElements<Element: Equatable>(_ lhs: [Element], _ rhs: [Element]) -> Bool {
    if lhs.count != rhs.count {
        return false
    }
    var remaining = rhs
    for element in lhs {
        guard let index = remaining.firstIndex(of: element) else {
            return false
        }
        remaining.remove(at: index)
    }
    return true
}
