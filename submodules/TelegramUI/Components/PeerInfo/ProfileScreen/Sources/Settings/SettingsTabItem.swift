import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import TelegramNotices
import AccountContext
import AvatarNode
import ContextUI
import DeviceAccess
import PresentationDataUtils
import SettingsModel

/// What the Settings tab's item shows (today's `PeerInfoScreenImpl(isSettings: true)` tab item).
struct SettingsTabItemValue {
    var title: String
    var image: UIImage?
    var selectedImage: UIImage?
    var badgeValue: String?
    var badgeAccessibilityValue: String?
    var isAvatar: Bool
    var reduceMotion: Bool
}

/// Today's tab item (`PeerInfoScreen.swift:6813-6997`): with other accounts, the primary account's avatar (on a cold start
/// with several accounts first from the primary account alone, until every account is open) and their unread total when
/// the app shows notifications from all accounts; "!" for a notifications permission warning or a phone number or
/// password check (`settingsTabBadge`).
func settingsTabItemSignal(context: AccountContext, accountsAndPeers: Signal<((AccountContext, EnginePeer)?, [(AccountContext, EnginePeer, Int32)]), NoError>) -> Signal<SettingsTabItemValue, NoError> {
    let notificationsFromAllAccounts = context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.inAppNotificationSettings])
    |> map { sharedData -> Bool in
        let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.inAppNotificationSettings]?.get(InAppNotificationSettings.self) ?? InAppNotificationSettings.defaultSettings
        return settings.displayNotificationsFromAllAccounts
    }
    |> distinctUntilChanged

    let launchAvatarPeer: Signal<(Account, EnginePeer)?, NoError> = context.sharedContext.launchPrimaryAccountContext
    |> filter { launchPrimary in
        return launchPrimary?.account.id == context.account.id
    }
    |> take(1)
    |> mapToSignal { _ -> Signal<(Account, EnginePeer)?, NoError> in
        return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
        |> map { peer -> (Account, EnginePeer)? in
            return peer.flatMap { (context.account, $0) }
        }
    }
    let avatarPeerAndOthersBadge: Signal<((Account, EnginePeer)?, Int32?), NoError> = Signal { subscriber in
        // The launch value is dropped once `accountsAndPeers` has emitted; both are checked and sent under one lock, so a
        // late launch value cannot follow the accounts' one.
        let hasAccountsAndPeers = Atomic<Bool>(value: false)
        let disposables = DisposableSet()
        disposables.add(launchAvatarPeer.start(next: { value in
            hasAccountsAndPeers.with { hasAccountsAndPeers in
                if !hasAccountsAndPeers {
                    subscriber.putNext((value, nil))
                }
            }
        }))
        disposables.add(accountsAndPeers.start(next: { primaryAndOther in
            let (primary, other) = primaryAndOther
            var avatarPeer: (Account, EnginePeer)?
            var othersBadge: Int32 = 0
            if let primary, !other.isEmpty {
                avatarPeer = (primary.0.account, primary.1)
                othersBadge = other.reduce(into: 0, { result, next in
                    result += next.2
                })
            }
            let _ = hasAccountsAndPeers.modify { _ in
                subscriber.putNext((avatarPeer, othersBadge))
                return true
            }
        }))
        return disposables
    }

    let accountTabBarAvatarBadge: Signal<Int32, NoError> = combineLatest(notificationsFromAllAccounts, avatarPeerAndOthersBadge)
    |> map { notificationsFromAllAccounts, avatarPeerAndOthersBadge -> Int32 in
        if !notificationsFromAllAccounts {
            return 0
        }
        return avatarPeerAndOthersBadge.1 ?? 0
    }
    |> distinctUntilChanged

    let accountTabBarAvatar: Signal<(UIImage, UIImage)?, NoError> = combineLatest(avatarPeerAndOthersBadge, context.sharedContext.presentationData)
    |> map { avatarPeerAndOthersBadge, presentationData -> (Account, EnginePeer, PresentationTheme)? in
        if let (account, peer) = avatarPeerAndOthersBadge.0 {
            return (account, peer, presentationData.theme)
        } else {
            return nil
        }
    }
    |> distinctUntilChanged(isEqual: { $0?.0 === $1?.0 && $0?.1 == $1?.1 && $0?.2 === $1?.2 })
    |> mapToSignal { primary -> Signal<(UIImage, UIImage)?, NoError> in
        guard let primary else {
            return .single(nil)
        }
        let size = CGSize(width: 31.0, height: 31.0)
        let inset: CGFloat = 3.0
        if let signal = peerAvatarImage(account: primary.0, peerReference: PeerReference(primary.1), authorOfMessage: nil, representation: primary.1.profileImageRepresentations.first, displayDimensions: size, inset: 3.0, emptyColor: nil, synchronousLoad: false) {
            return signal
            |> map { imageVersions -> (UIImage, UIImage)? in
                if let image = imageVersions?.0 {
                    return (image.withRenderingMode(.alwaysOriginal), image.withRenderingMode(.alwaysOriginal))
                } else {
                    return nil
                }
            }
        } else {
            return Signal { subscriber in
                let avatarFont = avatarPlaceholderFont(size: 13.0)
                var displayLetters = primary.1.displayLetters
                if displayLetters.count == 2 && displayLetters[0].isSingleEmoji && displayLetters[1].isSingleEmoji {
                    displayLetters = [displayLetters[0]]
                }
                let image = generateImage(size, rotatedContext: { size, context in
                    context.clear(CGRect(origin: CGPoint(), size: size))
                    context.translateBy(x: inset, y: inset)
                    drawPeerAvatarLetters(context: context, size: CGSize(width: size.width - inset * 2.0, height: size.height - inset * 2.0), font: avatarFont, letters: displayLetters, peerId: primary.1.id, nameColor: primary.1.nameColor)
                })?.withRenderingMode(.alwaysOriginal)
                if let image {
                    subscriber.putNext((image, image))
                } else {
                    subscriber.putNext(nil)
                }
                subscriber.putCompletion()
                return EmptyDisposable
            }
            |> runOn(.concurrentDefaultQueue())
        }
    }
    |> distinctUntilChanged(isEqual: { lhs, rhs in
        if let lhs, let rhs {
            return lhs.0 === rhs.0 && lhs.1 === rhs.1
        }
        return (lhs == nil) == (rhs == nil)
    })

    let notificationsAuthorizationStatus: Signal<AccessType, NoError> = .single(.allowed)
    |> then(DeviceAccess.authorizationStatus(applicationInForeground: context.sharedContext.applicationBindings.applicationInForeground, subject: .notifications))

    let notificationsWarningSuppressed: Signal<Bool, NoError> = .single(true)
    |> then(context.sharedContext.accountManager.noticeEntry(key: ApplicationSpecificNotice.permissionWarningKey(permission: .notifications)!)
        |> map { noticeView -> Bool in
            let timestamp = noticeView.value.flatMap({ ApplicationSpecificNotice.getTimestampValue($0) })
            if let timestamp, timestamp > 0 {
                return true
            } else {
                return false
            }
        }
    )

    let icon: UIImage?
    if useSpecialTabBarIcons() {
        icon = UIImage(bundleImageName: "Chat List/Tabs/Holiday/IconSettings")
    } else {
        icon = UIImage(bundleImageName: "Chat List/Tabs/IconSettings")
    }

    return combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, notificationsAuthorizationStatus, notificationsWarningSuppressed, context.engine.notices.getServerProvidedSuggestions(), accountTabBarAvatar, accountTabBarAvatarBadge)
    |> map { presentationData, notificationsAuthorizationStatus, notificationsWarningSuppressed, suggestions, accountTabBarAvatar, accountTabBarAvatarBadge -> SettingsTabItemValue in
        let badge = settingsTabBadge(
            notificationsWarning: shouldDisplayNotificationsPermissionWarning(status: notificationsAuthorizationStatus, suppressed: notificationsWarningSuppressed),
            validatePhone: suggestions.contains(.validatePhoneNumber),
            validatePassword: suggestions.contains(.validatePassword),
            otherAccountsUnread: accountTabBarAvatarBadge
        )
        var badgeValue: String?
        var badgeAccessibilityValue: String?
        switch badge {
        case .none:
            break
        case .attention:
            // The numeric badge of the other accounts is read as it shows; the warning mark is not.
            badgeValue = "!"
            badgeAccessibilityValue = presentationData.strings.VoiceOver_TabBar_AttentionRequired
        case let .count(count):
            badgeValue = compactNumericCountString(Int(count), decimalSeparator: presentationData.dateTimeFormat.decimalSeparator)
        }
        return SettingsTabItemValue(title: presentationData.strings.Settings_Title, image: accountTabBarAvatar?.0 ?? icon, selectedImage: accountTabBarAvatar?.1 ?? icon, badgeValue: badgeValue, badgeAccessibilityValue: badgeAccessibilityValue, isAvatar: accountTabBarAvatar != nil, reduceMotion: presentationData.reduceMotion)
    }
}

/// Today's tab long-press menu source (`SettingsTabBarContextReferenceContentSource`): the tab item, the actions above it.
final class SettingsTabContextReferenceContentSource: ContextReferenceContentSource {
    let keepInPlace: Bool = true

    private let sourceView: ContextExtractedContentContainingView

    init(sourceView: ContextExtractedContentContainingView) {
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(
            referenceView: self.sourceView.contentView,
            contentAreaInScreenSpace: mainWindowScreenBounds,
            actionsPosition: .top
        )
    }
}
