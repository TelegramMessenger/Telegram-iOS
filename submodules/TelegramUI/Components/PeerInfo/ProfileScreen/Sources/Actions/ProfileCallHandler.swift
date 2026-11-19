import Foundation
import UIKit
import Display
import TelegramCore
import AccountContext
import ProfileModel

/// A user's voice and video calls (report I §1; today's `requestCall`, its user part).
final class ProfileCallHandler: ProfileActionHandler {
    private let environment: ProfileActionEnvironment

    init(environment: ProfileActionEnvironment) {
        self.environment = environment
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        guard case let .call(isVideo) = action else {
            return false
        }
        self.requestCall(isVideo: isVideo)
        return true
    }

    private func requestCall(isVideo: Bool) {
        let environment = self.environment
        guard !environment.presentAccountFrozenInfoIfNeeded() else {
            return
        }
        guard let peer = environment.userPeer, case let .user(user) = peer else {
            return
        }
        // The Call button shows before the cached data arrives (missing data counts as calls available), so a tap in
        // that window starts the call optimistically, as the chat does; the server enforces the privacy setting.
        if let cachedUserData = environment.data?.cachedData as? CachedUserData, cachedUserData.callsPrivate {
            environment.push(environment.context.sharedContext.makeSendInviteLinkScreen(context: environment.context, subject: .groupCall(.create), peers: [TelegramForbiddenInvitePeer(
                peer: .user(user),
                canInviteWithPremium: false,
                premiumRequiredToContact: false
            )], theme: environment.presentationData.theme))
            return
        }
        environment.context.requestCall(peerId: user.id, isVideo: isVideo, completion: {})
    }
}
