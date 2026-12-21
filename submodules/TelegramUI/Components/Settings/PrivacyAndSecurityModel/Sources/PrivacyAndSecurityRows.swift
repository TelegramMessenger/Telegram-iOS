import Foundation

/// The rows of Settings ▸ Privacy and Security, in screen order. Raw values are the ItemList screen's `stableId`s
/// (24, a commented-out footer, is unused), so a row's identity survives the port. A new row takes the next free value
/// wherever it sits on screen (`simVerification`, 34).
public enum PrivacyAndSecurityRow: Int32, CaseIterable, Equatable {
    case blockedPeers = 1
    case activeSessions
    case passcode
    case twoStepVerification
    case passkeys
    case simVerification = 34
    case messageAutoremoveTimeout = 6
    case messageAutoremoveInfo
    case loginEmail
    case loginEmailInfo
    case privacyHeader
    case phoneNumber
    case lastSeen
    case profilePhoto
    case bio
    case gifts
    case birthday
    case savedMusic
    case forwards
    case calls
    case voiceMessages
    case messages
    case groups
    case groupsFooter
    case autoArchiveHeader = 25
    case autoArchive
    case autoArchiveInfo
    case accountHeader
    case accountTimeout
    case accountInfo
    case dataSettings
    case dataSettingsInfo
    case openLinksIn
}

/// What decides which rows show. Whether the settings have loaded changes the rows' values, never which rows show.
public struct PrivacyAndSecurityRowsInput: Equatable {
    public var activeWebsitesCount: Int
    public var displayPasskeys: Bool
    public var showsLoginEmail: Bool
    public var showsPremiumRows: Bool
    public var canAutoarchive: Bool
    /// SIM binding (Part 3, spec K): the server's SIM binding UI is on and the account's state says `required`.
    public var showsSimVerification: Bool

    public init(activeWebsitesCount: Int, displayPasskeys: Bool, showsLoginEmail: Bool, showsPremiumRows: Bool, canAutoarchive: Bool, showsSimVerification: Bool = false) {
        self.activeWebsitesCount = activeWebsitesCount
        self.displayPasskeys = displayPasskeys
        self.showsLoginEmail = showsLoginEmail
        self.showsPremiumRows = showsPremiumRows
        self.canAutoarchive = canAutoarchive
        self.showsSimVerification = showsSimVerification
    }
}

public func privacyAndSecurityRows(_ input: PrivacyAndSecurityRowsInput) -> [PrivacyAndSecurityRow] {
    return PrivacyAndSecurityRow.allCases.filter { row in
        switch row {
        case .activeSessions:
            return input.activeWebsitesCount != 0
        case .passkeys:
            return input.displayPasskeys
        case .simVerification:
            return input.showsSimVerification
        case .loginEmail, .loginEmailInfo:
            return input.showsLoginEmail
        case .voiceMessages, .messages:
            return input.showsPremiumRows
        case .autoArchiveHeader, .autoArchive, .autoArchiveInfo:
            return input.canAutoarchive
        default:
            return true
        }
    }
}

/// The login email row shows when the account has one, for a +7 phone number, or in Russian.
public func privacyAndSecurityShowsLoginEmail(loginEmail: String?, phone: String?, baseLanguageCode: String) -> Bool {
    if loginEmail != nil {
        return true
    } else if let phone, phone.hasPrefix("7") {
        return true
    } else {
        return baseLanguageCode == "ru"
    }
}

/// Whether the login email counts as set up, which picks the footer under it: non-nil and without a space, as the
/// ItemList screen decided.
public func privacyAndSecurityHasLoginEmail(_ loginEmail: String?) -> Bool {
    guard let loginEmail else {
        return false
    }
    return !loginEmail.contains(" ")
}

/// The SIM Verification row's value: this device is the main one, another device is, or none is.
public enum PrivacyAndSecuritySimVerificationValue: Equatable {
    case thisDevice
    case anotherDevice
    case notSetUp
}

public func privacyAndSecuritySimVerificationValue(bound: Bool, primary: Bool) -> PrivacyAndSecuritySimVerificationValue {
    guard bound else {
        return .notSetUp
    }
    return primary ? .thisDevice : .anotherDevice
}

public func privacyAndSecurityShowsPremiumRows(isPremiumDisabled: Bool, isPremium: Bool) -> Bool {
    return !isPremiumDisabled || isPremium
}

public enum PrivacyAndSecurityBlockedPeersValue: Equatable {
    case loading
    case none
    case count(Int)
}

public func privacyAndSecurityBlockedPeersValue(count: Int?) -> PrivacyAndSecurityBlockedPeersValue {
    guard let count else {
        return .loading
    }
    return count == 0 ? .none : .count(count)
}

/// The account's self-destruct period in whole months of 30 days, at least one.
public func privacyAndSecurityAccountTimeoutMonths(seconds: Int32) -> Int32 {
    return max(1, seconds / (60 * 60 * 24 * 30))
}
