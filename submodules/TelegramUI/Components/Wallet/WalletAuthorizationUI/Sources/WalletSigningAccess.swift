import AccountContext
import AlertComponent
import ComponentFlow
import Display
import PasscodeCore
import SwiftSignalKit
import TelegramPresentationData
import WalletContext

private final class WalletSigningRestoration: Disposable {
    private let walletContext: WalletContext
    let operationDisposable = MetaDisposable()
    private var session: PasscodeSession?
    private var isDisposed = false

    init(walletContext: WalletContext) {
        self.walletContext = walletContext
    }

    func authorization() -> Signal<PasscodeSession, WalletContext.WalletError> {
        if let session = self.session, session.isValid {
            return .single(session)
        }
        return self.walletContext.beginWalletFlow(reason: "Restore wallet")
        |> deliverOnMainQueue
        |> mapToSignal { [weak self] session -> Signal<PasscodeSession, WalletContext.WalletError> in
            guard let self, !self.isDisposed else {
                session.invalidate()
                return .fail(.authorizationCancelled)
            }
            self.session?.invalidate()
            self.session = session
            return .single(session)
        }
    }

    func finish() {
        self.session?.invalidate()
        self.session = nil
    }

    func dispose() {
        guard !self.isDisposed else { return }
        self.isDisposed = true
        self.operationDisposable.dispose()
        self.finish()
    }
}

private final class WeakControllerBox {
    weak var controller: ViewController?
}

/// Makes the wallet's key usable on this device before an action that needs it (TON Connect derives its session keys
/// from the wallet secret, so connecting, answering a request and disconnecting all need it). A wallet whose phrase is
/// in the server backup (`canExportPhrase`) is restored after the 2FA password; any other wallet opens recovery-phrase
/// entry. `completion(true)` comes once the key is usable (at once when it already is), `completion(false)` when the
/// password step is cancelled or fails. Leaving the phrase screen without importing reports nothing. Outside the
/// `.wallet` phase (still restoring, no wallet) it completes with `true` and leaves the decision to the wallet core.
public func requestWalletSigningAccess(
    context: AccountContext,
    walletContext: WalletContext,
    updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)? = nil,
    present: @escaping (ViewController) -> Void,
    push: @escaping (ViewController) -> Void,
    completion: @escaping (Bool) -> Void
) -> Disposable {
    guard case let .wallet(info) = walletContext.stateValue.phase else {
        completion(true)
        return EmptyDisposable
    }
    if info.canSign {
        completion(true)
        return EmptyDisposable
    }
    if !info.canExportPhrase {
        let box = WeakControllerBox()
        let importController = context.sharedContext.makeWalletImportScreen(
            context: context,
            mode: .enterRecoveryPhrase,
            completion: {
                box.controller?.dismiss(animated: true)
                completion(true)
            }
        )
        box.controller = importController
        push(importController)
        return EmptyDisposable
    }

    let presentationData = updatedPresentationData ?? (
        initial: context.sharedContext.currentPresentationData.with { $0 },
        signal: context.sharedContext.presentationData
    )
    let restoration = WalletSigningRestoration(walletContext: walletContext)
    restoration.operationDisposable.set(performWalletAuthorizedOperation(
        context: context,
        updatedPresentationData: updatedPresentationData,
        present: present,
        operation: { password -> Signal<[String], WalletContext.WalletError> in
            return restoration.authorization()
            |> mapToSignal { session in
                return walletContext.recoveryPhrase(password: password, session: session)
            }
        },
        next: { _ in
            restoration.finish()
            completion(true)
        },
        failed: { error in
            restoration.finish()
            if error != .authorizationCancelled {
                let strings = presentationData.initial.strings
                let message = walletAuthorizationErrorMessage(error, strings: strings)
                present(AlertScreen(
                    content: [
                        AnyComponentWithIdentity(id: "title", component: AnyComponent(AlertTitleComponent(title: message?.title ?? strings.Wallet_RestoreErrorTitle))),
                        AnyComponentWithIdentity(id: "text", component: AnyComponent(AlertTextComponent(content: .plain(message?.text ?? strings.Wallet_NetworkError))))
                    ],
                    actions: [AlertScreen.Action(title: strings.Common_OK, type: .default)],
                    updatedPresentationData: presentationData
                ))
            }
            completion(false)
        }
    ))
    return restoration
}
