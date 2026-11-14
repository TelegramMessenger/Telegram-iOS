import Foundation
import UIKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import PeerInfoData
import PhoneNumberFormat
import ProfileModel

extension ProfileSnapshot {
    /// The account's media-only profiles (slice 7a, O §2, §8): Saved Messages, or a Saved sub-chat (`thread`), whose header
    /// shows the saved peer (`savedMessagesPeer`). No rows, no buttons, no Edit; the status is blank under the pane status.
    init(mediaOnlyData data: PeerInfoScreenData, context: AccountContext, presentationData: PresentationData, thread: ChatReplyThreadMessage?) {
        let strings = presentationData.strings
        let headerPeer = data.savedMessagesPeer ?? data.peer
        let isAccount = headerPeer?.id == context.account.peerId
        let titleKind = profileSavedMessagesTitle(isAccount: isAccount, isThread: thread != nil, isAnonymous: headerPeer?.id.isAnonymousSavedMessages ?? false)

        // Today's title (`PeerInfoHeaderNode.swift:1282-1313`): fillers stripped; a blank one falls back to the phone, the
        // username, "_".
        var title: String
        switch titleKind {
        case .savedMessages:
            title = strings.Conversation_SavedMessages
        case .myNotes:
            title = strings.Conversation_MyNotes
        case .authorHidden:
            title = strings.ChatList_AuthorHidden
        case .savedPeer:
            title = headerPeer?.displayTitle(strings: strings, displayOrder: presentationData.nameDisplayOrder) ?? ""
        }
        title = title.replacingOccurrences(of: "\u{1160}", with: "").replacingOccurrences(of: "\u{3164}", with: "")
        if title.replacingOccurrences(of: "\u{fe0e}", with: "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if case let .user(user) = headerPeer, let phone = user.phone {
                title = formatPhoneNumber(context: context, number: phone)
            } else if let addressName = headerPeer?.addressName {
                title = "@\(addressName)"
            } else {
                title = "_"
            }
        }

        // The account's marks drop fake, scam, the status and Premium (verified and the bot verification stay); a saved
        // peer's are its own (`PeerInfoHeaderNode.swift:713-733`).
        var emojiStatusFileId: Int64?
        if !isAccount, let emojiStatus = headerPeer?.emojiStatus {
            switch emojiStatus.content {
            case let .emoji(fileId):
                emojiStatusFileId = fileId
            case let .starGift(_, fileId, _, _, _, _, _, _, _):
                emojiStatusFileId = fileId
            }
        }
        let premiumConfiguration = PremiumConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 })
        let badges = profileBadges(
            isVerified: headerPeer?.isVerified ?? false,
            isFake: isAccount ? false : (headerPeer?.isFake ?? false),
            isScam: isAccount ? false : (headerPeer?.isScam ?? false),
            emojiStatusFileId: emojiStatusFileId,
            isPremium: isAccount ? false : (headerPeer?.isPremium ?? false),
            isPremiumEnabled: !premiumConfiguration.isPremiumDisabled,
            isOwnPeer: isAccount,
            isSuspiciousPeer: false,
            verificationIconFileId: headerPeer?.verificationIconFileId
        )

        self.init(
            title: title,
            statusText: "",
            level: nil,
            badge: badges.credibility,
            look: .standard,
            buttons: [],
            isContact: false,
            isSupport: false,
            isDeleted: false,
            isBot: false,
            isFake: false,
            isScam: false,
            isBlocked: false,
            phone: nil,
            usernames: nil,
            birthday: nil,
            about: nil,
            note: nil,
            headerHasMore: false,
            canReport: false,
            hasEncryptionKey: false
        )
        self.isMediaOnly = true
        self.savedMessagesTitle = titleKind
        self.emojiStatusFileId = badges.emojiStatusFileId
        self.verificationIconFileId = badges.verificationIconFileId
        self.canEdit = false
    }
}
