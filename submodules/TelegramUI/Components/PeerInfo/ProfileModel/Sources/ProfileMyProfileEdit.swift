import Foundation

/// Who sees a part of the profile (today's `SelectivePrivacySettings`, read for the edit page's comments).
public enum ProfilePrivacyAudience: Equatable {
    case everyone
    case contacts
    case nobody
}

/// What My Profile's edit page reads (slice 7b, O §6.2), resolved by the screen from today's data, its privacy settings
/// and the session's drafts.
public struct ProfileMyProfileEditFacts: Equatable {
    /// The bio card waits for the cached data.
    public var hasCachedData: Bool
    /// The bio as the field holds it now is empty: its comment is the empty one.
    public var bioIsEmpty: Bool
    public var bioPrivacy: ProfilePrivacyAudience?
    /// The birthday as the draft or the data holds it, formatted; nil: "Add".
    public var birthday: String?
    /// The birthday's picker is open (the row's tap toggles it).
    public var isEditingBirthday: Bool
    public var phone: String
    public var username: String
    /// Its comment needs the privacy settings.
    public var birthdayPrivacy: ProfilePrivacyAudience?
    /// A personal channel is set, or the account has channels to pick from.
    public var showsPersonalChannel: Bool
    public var personalChannelTitle: String?
    /// The connected business bot's "@title"; nil: Off.
    public var automationBotTitle: String?

    public init(hasCachedData: Bool = true, bioIsEmpty: Bool = true, bioPrivacy: ProfilePrivacyAudience? = nil, birthday: String? = nil, isEditingBirthday: Bool = false, phone: String = "", username: String = "", birthdayPrivacy: ProfilePrivacyAudience? = nil, showsPersonalChannel: Bool = false, personalChannelTitle: String? = nil, automationBotTitle: String? = nil) {
        self.hasCachedData = hasCachedData
        self.bioIsEmpty = bioIsEmpty
        self.bioPrivacy = bioPrivacy
        self.birthday = birthday
        self.isEditingBirthday = isEditingBirthday
        self.phone = phone
        self.username = username
        self.birthdayPrivacy = birthdayPrivacy
        self.showsPersonalChannel = showsPersonalChannel
        self.personalChannelTitle = personalChannelTitle
        self.automationBotTitle = automationBotTitle
    }
}

/// The bio's comment (SI:419-433): the empty text for an empty bio or before the privacy settings load, else who sees it.
public enum ProfileBioPrivacyComment: Equatable {
    case empty
    case audience(ProfilePrivacyAudience)
}

public func profileBioPrivacyComment(bioIsEmpty: Bool, privacy: ProfilePrivacyAudience?) -> ProfileBioPrivacyComment {
    guard !bioIsEmpty, let privacy else {
        return .empty
    }
    return .audience(privacy)
}

/// My Profile's edit page in today's sections (SI:372-574): the bio card with its privacy comment; Birthday, its picker and
/// Remove while open, its privacy comment; Phone, Username, Your Colour, Personal Channel, Chat Automation and its comment.
/// Settings' Add Another Account and Log Out are not My Profile's (spec §4.9). The name fields and their help comment
/// are the page's own.
public func profileMyProfileEditSections(_ f: ProfileMyProfileEditFacts) -> [[ProfileEditRow]] {
    var sections: [[ProfileEditRow]] = []
    if f.hasCachedData {
        sections.append([.note, .myProfileBioPrivacy])
    }
    var birthday: [ProfileEditRow] = [.myProfileBirthday(text: f.birthday, isOpen: f.isEditingBirthday)]
    if f.isEditingBirthday && f.birthday != nil {
        birthday.append(.myProfileBirthdayPicker)
        birthday.append(.myProfileBirthdayRemove)
    }
    if f.birthdayPrivacy != nil {
        birthday.append(.myProfileBirthdayPrivacy)
    }
    sections.append(birthday)
    var info: [ProfileEditRow] = [.myProfilePhone(f.phone), .myProfileUsername(f.username), .myProfileColor]
    if f.showsPersonalChannel {
        info.append(.myProfilePersonalChannel(title: f.personalChannelTitle))
    }
    info.append(.myProfileChatAutomation(botTitle: f.automationBotTitle))
    info.append(.myProfileChatAutomationInfo)
    sections.append(info)
    return sections
}

/// What a row of My Profile's edit page does; nil for the comments and the picker.
public func profileMyProfileEditRowAction(_ row: ProfileEditRow) -> ProfileAction? {
    switch row {
    case .myProfileBirthday:
        return .toggleBirthdayEditing
    case .myProfileBirthdayRemove:
        return .removeBirthday
    case .myProfilePhone:
        return .editPhoneNumber
    case .myProfileUsername:
        return .editUsername
    case .myProfileColor:
        return .openUserAppearance
    case .myProfilePersonalChannel:
        return .openPersonalChannelSetup
    case .myProfileChatAutomation:
        return .openChatAutomation
    default:
        return nil
    }
}

/// How My Profile's Done ends (today's `PeerInfoScreen.swift:1760-1859`).
public enum ProfileMyProfileSave: Equatable {
    /// Nothing changed: leave edit mode.
    case leave
    /// The bio is over the limit: shake, the error haptic, stay.
    case invalidBio
    /// The first name is empty: shake it and stay (today's sends it and fails silently, O §11 #16: not ported).
    case invalidName
    /// Save what changed, then leave.
    case save(name: Bool, bio: Bool, birthday: Bool)
}

public func profileMyProfileSave(firstName: String, lastName: String, bio: String, bioLimit: Int, originalFirstName: String, originalLastName: String, originalBio: String, birthdayChanged: Bool) -> ProfileMyProfileSave {
    // Today's checks only a bio the user typed in (`updatingBio`): an untouched bio over a lowered limit saves the rest.
    if bio != originalBio && bio.count > bioLimit {
        return .invalidBio
    }
    if firstName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return .invalidName
    }
    let nameChanged = firstName != originalFirstName || lastName != originalLastName
    let bioChanged = bio != originalBio
    if !nameChanged && !bioChanged && !birthdayChanged {
        return .leave
    }
    return .save(name: nameChanged, bio: bioChanged, birthday: birthdayChanged)
}
