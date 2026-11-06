import TelegramCore
import Foundation
import Display
import SwiftSignalKit
import AccountContext
import WalletContext
import WalletAuthorizationUI

private let walletTonConnectSigningAccessDisposable = MetaDisposable()

/// TON Connect derives its session keys from the wallet secret: without the phrase on this device nothing can be
/// connected or answered, so a link or request first restores it (2FA password for a server backup, otherwise
/// recovery-phrase entry) and only then reaches the wallet core. A newer link replaces a pending restore.
func openWalletTonConnect(context: AccountContext, _ action: @escaping (WalletContext) -> Void) {
    guard let walletContext = context.walletContext else { return }
    walletTonConnectSigningAccessDisposable.set(requestWalletSigningAccess(
        context: context,
        walletContext: walletContext,
        present: { [weak context] controller in
            context?.sharedContext.presentGlobalController(controller, nil)
        },
        push: { [weak context] controller in
            (context?.sharedContext.mainWindow?.viewController as? NavigationController)?.pushViewController(controller)
        },
        completion: { [weak walletContext] granted in
            guard granted, let walletContext else { return }
            action(walletContext)
        }
    ))
}

func walletTonConnectRequestRoute(message: EngineMessage, accountPeerId: EnginePeer.Id) -> WalletTonConnectRequestMessage? {
    let message = message._asMessage()
    let servicePeerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(777000))
    guard message.id.namespace == Namespaces.Message.Cloud,
          message.id.peerId == servicePeerId,
          message.author?.id == servicePeerId,
          message.effectivelyIncoming(accountPeerId) else {
        return nil
    }
    for media in message.media {
        if let action = media as? TelegramMediaAction,
           case let .walletTonConnectRequest(flags, sessionId, expires, topic, traceId, dappName) = action.action {
            return WalletTonConnectRequestMessage(messageId: message.id, flags: flags, sessionId: sessionId,
                expires: expires, topic: topic, traceId: traceId, dappName: dappName)
        }
    }
    return nil
}

/// A notification must not be replaced by a later tap while selecting its account.
struct WalletTonConnectNotificationQueue<AccountId: Equatable, MessageId: Equatable> {
    struct Route {
        let accountId: AccountId?
        let messageId: MessageId
        let alwaysKeepMessageId: Bool
    }
    private var routes: [Route] = []
    private var selectingAccount = false

    @discardableResult mutating func enqueue(accountId: AccountId?, messageId: MessageId, alwaysKeepMessageId: Bool) -> Bool {
        guard !self.routes.contains(where: { $0.accountId == accountId && $0.messageId == messageId }) else { return false }
        self.routes.append(Route(accountId: accountId, messageId: messageId, alwaysKeepMessageId: alwaysKeepMessageId))
        return true
    }

    mutating func next() -> Route? {
        guard !self.selectingAccount, let route = self.routes.first else { return nil }
        self.selectingAccount = true
        return route
    }

    mutating func complete() {
        guard self.selectingAccount else { return }
        self.routes.removeFirst()
        self.selectingAccount = false
    }
}
