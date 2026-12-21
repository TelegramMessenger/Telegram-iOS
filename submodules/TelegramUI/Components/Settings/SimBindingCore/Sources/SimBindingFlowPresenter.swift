import Foundation
import UIKit
import MessageUI
import SwiftSignalKit
import Display
import TelegramCore
import AccountContext
import AlertComponent

/// Flow B's composer for one account (one per authorized context): it watches the account's flow and opens the SMS
/// composer once per `presentationId` (the recipient the challenge's number, the body exactly its token), then tells the
/// flow how it closed: sent or failed starts the polling, cancelled keeps the challenge for Open Messages Again. A
/// composer still up when the flow moves on (cancelled, expired, replaced) is closed without an answer. Screens reopen
/// the composer through the engine (`reopenSimBindComposer()`), never through the presenter.
///
/// In DEBUG builds with "Simulate SMS Capability" the composer is an alert with the number and the token, Sent and
/// Cancel.
public final class SimBindingFlowPresenter: NSObject, MFMessageComposeViewControllerDelegate {
    private let context: AccountContext
    private let present: (UIViewController) -> Void
    private var disposable: Disposable?

    /// The last `presentationId` presented: each opens once.
    private var lastPresentedId: Int64?
    private var presented: (id: Int64, controller: UIViewController)?

    public init(context: AccountContext, present: @escaping (UIViewController) -> Void) {
        self.context = context
        self.present = present

        super.init()

        self.disposable = (context.engine.accountData.simBindProgress()
        |> deliverOnMainQueue).startStrict(next: { [weak self] progress in
            self?.update(progress.flow)
        })
    }

    deinit {
        self.disposable?.dispose()
        // The account's context is going (a logout, another account opened from a notification): the composer's
        // delegate is this presenter, held weakly, so without it Send and Cancel would leave the composer over the app.
        if let presented = self.presented {
            self.presented = nil
            Self.dismiss(presented.controller)
        }
    }

    private static func dismiss(_ controller: UIViewController) {
        if let controller = controller as? ViewController {
            // A Display controller in a presentation context (the debug stand-in): UIKit's dismiss does not reach it.
            controller.dismiss(completion: nil)
        } else {
            controller.dismiss(animated: true)
        }
    }

    /// Whether `controller` is the composer (or its debug stand-in) this presenter put up.
    public func ownsPresentedController(_ controller: UIViewController) -> Bool {
        return self.presented?.controller === controller
    }

    private func update(_ flow: EngineSimBindFlowState) {
        var waiting: EngineSimBindSmsChallenge?
        if case let .waitingForSms(challenge) = flow, !challenge.polling {
            waiting = challenge
        }
        if let presented = self.presented, presented.id != waiting?.presentationId {
            // The flow moved on while the composer was up.
            self.presented = nil
            Self.dismiss(presented.controller)
        }
        guard let challenge = waiting, challenge.presentationId != self.lastPresentedId else {
            return
        }
        self.lastPresentedId = challenge.presentationId
        #if DEBUG
        if SimBindingCoreDebug.simulatesSmsCapability && !MFMessageComposeViewController.canSendText() {
            self.presentDebugComposer(challenge)
            return
        }
        #endif
        guard MFMessageComposeViewController.canSendText() else {
            Logger.shared.log("SimBind", "composer: this device cannot send SMS")
            self.context.engine.accountData.simBindComposerFinished(presentationId: challenge.presentationId, sent: false)
            return
        }
        let composer = MFMessageComposeViewController()
        composer.messageComposeDelegate = self
        composer.recipients = [challenge.number]
        composer.body = challenge.token
        self.presented = (challenge.presentationId, composer)
        Logger.shared.log("SimBind", "composer: open")
        self.present(composer)
    }

    public func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
        controller.dismiss(animated: true)
        guard let presented = self.presented, presented.controller === controller else {
            return
        }
        self.presented = nil
        let sent: Bool
        switch result {
        case .sent, .failed:
            // A failed send may still go out later from Messages: the flow asks the server either way.
            sent = true
        case .cancelled:
            sent = false
        @unknown default:
            sent = false
        }
        Logger.shared.log("SimBind", "composer: closed (\(sent ? "sent" : "cancelled"))")
        self.context.engine.accountData.simBindComposerFinished(presentationId: presented.id, sent: sent)
    }

    #if DEBUG
    private func presentDebugComposer(_ challenge: EngineSimBindSmsChallenge) {
        let presentationId = challenge.presentationId
        let finish: (Bool) -> Void = { [weak self] sent in
            guard let self, let presented = self.presented, presented.id == presentationId else {
                return
            }
            self.presented = nil
            self.context.engine.accountData.simBindComposerFinished(presentationId: presentationId, sent: sent)
        }
        let controller = AlertScreen(context: self.context, title: "SMS (Debug)", text: "To: \(challenge.number)\n\n\(challenge.token)", actions: [
            AlertScreen.Action(title: "Cancel", action: {
                finish(false)
            }),
            AlertScreen.Action(title: "Sent", type: .default, action: {
                finish(true)
            })
        ])
        self.presented = (presentationId, controller)
        self.present(controller)
    }
    #endif
}
