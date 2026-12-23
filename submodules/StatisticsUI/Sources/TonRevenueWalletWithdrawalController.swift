import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import PresentationDataUtils
import AccountContext
import PasswordSetupUI
import ComponentFlow
import AlertComponent
import AlertInputFieldComponent

/// How a direct TON revenue withdrawal to the user's Gram Wallet ended.
public enum TonRevenueWalletWithdrawalResult {
    /// The withdrawal was signed and sent; the transaction stays pending until the chain confirms it.
    case sent
    /// The server answered after the withdrawal request, but not with a result, so it may have been sent.
    case outcomeUnknown
    /// Direct withdrawal is not enabled for this user: withdraw via Fragment instead.
    case unavailable
}

private let pathFont = Font.regular(15.0)

private func pathIcon(_ name: String, color: UIColor?) -> UIImage? {
    guard let image = color.flatMap({ generateTintedImage(image: UIImage(bundleImageName: name), color: $0) }) ?? UIImage(bundleImageName: name) else {
        return nil
    }
    let side: CGFloat = 18.0
    let scale = min(side / max(1.0, image.size.width), side / max(1.0, image.size.height))
    return generateScaledImage(image: image, size: CGSize(width: floor(image.size.width * scale), height: floor(image.size.height * scale)), opaque: false)
}

/// "The Grams will go to your self-custodial wallet (⚙ Settings → 💎 Money)."
private func walletWithdrawalText(presentationData: PresentationData) -> NSAttributedString {
    let strings = presentationData.strings
    let theme = presentationData.theme
    let textColor = theme.actionSheet.primaryTextColor
    let accentColor = theme.actionSheet.controlAccentColor

    let path = NSMutableAttributedString()
    let items: [(icon: String, title: String, tinted: Bool)] = [
        ("Wallet/PathSettings", strings.Settings_Title, true),
        ("Wallet/PathGram", strings.Settings_Money, false)
    ]
    for (i, item) in items.enumerated() {
        if i != 0 {
            path.append(NSAttributedString(string: "\u{00A0}→ ", font: pathFont, textColor: textColor))
        }
        if let icon = pathIcon(item.icon, color: item.tinted ? textColor : nil) {
            // Spaces around an attachment render narrower than in text, hence one before and two after it (as in
            // the gift move alert's path). No baseline offset: TextNode centres an attachment on its line, and an offset
            // only makes that line taller.
            path.append(NSAttributedString(string: "\u{00A0}", font: pathFont, textColor: textColor))
            path.append(NSAttributedString(string: "#", attributes: [.attachment: icon, .font: pathFont, .foregroundColor: item.tinted ? textColor : accentColor]))
            path.append(NSAttributedString(string: "\u{00A0}\u{00A0}", font: pathFont, textColor: textColor))
        }
        path.append(NSAttributedString(string: item.title.replacingOccurrences(of: " ", with: "\u{00A0}"), font: pathFont, textColor: textColor))
    }

    let formatted = strings.Ton_WithdrawToWallet_Text("")
    let result = NSMutableAttributedString(string: formatted.string, font: pathFont, textColor: textColor)
    if let range = formatted.ranges.first?.range {
        result.replaceCharacters(in: range, with: path)
    }
    return result
}

/// Asks to confirm withdrawing the whole available TON revenue (`amount`, in nanotons) to the user's Gram Wallet.
public func tonRevenueWalletWithdrawalConfirmationController(
    context: AccountContext,
    amount: Int64,
    commit: @escaping () -> Void
) -> ViewController {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = presentationData.strings

    let amountText = formatTonAmountText(amount, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: 3, formatString: strings.Currency_Grams)

    var content: [AnyComponentWithIdentity<AlertComponentEnvironment>] = []
    content.append(AnyComponentWithIdentity(
        id: "title",
        component: AnyComponent(
            AlertTitleComponent(title: strings.Ton_WithdrawToWallet_Title(amountText).string)
        )
    ))
    content.append(AnyComponentWithIdentity(
        id: "text",
        component: AnyComponent(
            AlertTextComponent(content: .attributed(walletWithdrawalText(presentationData: presentationData)))
        )
    ))

    return AlertScreen(
        context: context,
        configuration: AlertScreen.Configuration(),
        content: content,
        actions: [
            .init(title: strings.Common_Cancel),
            .init(title: strings.Ton_Withdraw, type: .default, action: {
                commit()
            })
        ]
    )
}

private func confirmTonRevenueWalletWithdrawalPasswordController(
    context: AccountContext,
    updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?,
    present: @escaping (ViewController, Any?) -> Void,
    completion: @escaping (TonRevenueWalletWithdrawalResult) -> Void
) -> ViewController {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = presentationData.strings

    let inputState = AlertInputFieldComponent.ExternalState()

    let doneIsEnabled: Signal<Bool, NoError> = inputState.valueSignal
    |> map { value in
        return !value.isEmpty
    }

    let doneInProgressPromise = ValuePromise<Bool>(false)

    var content: [AnyComponentWithIdentity<AlertComponentEnvironment>] = []
    content.append(AnyComponentWithIdentity(
        id: "title",
        component: AnyComponent(
            AlertTitleComponent(title: strings.Monetization_Withdraw_EnterPassword_Title)
        )
    ))
    content.append(AnyComponentWithIdentity(
        id: "text",
        component: AnyComponent(
            AlertTextComponent(content: .plain(strings.Monetization_Withdraw_EnterPassword_Text))
        )
    ))

    var applyImpl: (() -> Void)?
    content.append(AnyComponentWithIdentity(
        id: "input",
        component: AnyComponent(
            AlertInputFieldComponent(
                context: context,
                placeholder: strings.Channel_OwnershipTransfer_PasswordPlaceholder,
                isSecureTextEntry: true,
                isInitiallyFocused: true,
                externalState: inputState,
                returnKeyAction: {
                    applyImpl?()
                }
            )
        )
    ))

    let effectiveUpdatedPresentationData: (PresentationData, Signal<PresentationData, NoError>)
    if let updatedPresentationData {
        effectiveUpdatedPresentationData = updatedPresentationData
    } else {
        effectiveUpdatedPresentationData = (presentationData, context.sharedContext.presentationData)
    }

    let requestDisposable = MetaDisposable()
    var isInProgress = false

    var dismissImpl: (() -> Void)?
    let alertController = AlertScreen(
        configuration: AlertScreen.Configuration(allowInputInset: true),
        content: content,
        actions: [
            .init(title: strings.Common_Cancel),
            .init(title: strings.Monetization_Withdraw_EnterPassword_Done, type: .default, action: {
                applyImpl?()
            }, autoDismiss: false, isEnabled: doneIsEnabled, progress: doneInProgressPromise.get())
        ],
        updatedPresentationData: effectiveUpdatedPresentationData
    )
    alertController.dismissed = { _ in
        // Leaving the alert does not cancel a request already sent: the withdrawal may go through regardless,
        // and only its result handling is dropped.
        requestDisposable.dispose()
    }
    applyImpl = {
        guard !isInProgress, !inputState.value.isEmpty else {
            return
        }
        isInProgress = true
        doneInProgressPromise.set(true)

        requestDisposable.set((context.engine.payments.withdrawTonRevenueToWallet(password: inputState.value)
        |> deliverOnMainQueue).start(next: { _ in
            dismissImpl?()
            completion(.sent)
        }, error: { error in
            isInProgress = false
            doneInProgressPromise.set(false)

            let text: String
            switch error {
            case .invalidPassword:
                inputState.animateError()
                return
            case .unavailable:
                dismissImpl?()
                completion(.unavailable)
                return
            case .outcomeUnknown:
                dismissImpl?()
                completion(.outcomeUnknown)
                return
            case .limitExceeded:
                text = strings.TwoStepAuth_FloodError
            case .amountTooSmall:
                text = strings.Monetization_Withdraw_AmountTooSmallError
            case .amountTooLarge:
                text = strings.Ton_WithdrawToWallet_AmountTooLarge
            case .walletCreating:
                text = strings.Ton_WithdrawToWallet_WalletCreating
            case .walletUnavailable:
                text = strings.Ton_WithdrawToWallet_WalletUnavailable
            case .twoStepAuthMissing, .twoStepAuthTooFresh, .authSessionTooFresh:
                dismissImpl?()
                present(tonRevenueWalletWithdrawalSecurityController(context: context, updatedPresentationData: updatedPresentationData, error: error, present: present, completion: completion), nil)
                return
            case .temporaryPasswordRejected, .generic:
                text = strings.Login_UnknownError
            }
            dismissImpl?()
            present(textAlertController(context: context, title: nil, text: text, actions: [TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})]), nil)
        }))
    }
    dismissImpl = { [weak alertController] in
        alertController?.dismiss(completion: nil)
    }
    return alertController
}

private func tonRevenueWalletWithdrawalSecurityController(
    context: AccountContext,
    updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?,
    error: WithdrawTonRevenueToWalletError,
    present: @escaping (ViewController, Any?) -> Void,
    completion: @escaping (TonRevenueWalletWithdrawalResult) -> Void
) -> ViewController {
    let initialError: RequestStarsRevenueWithdrawalError
    switch error {
    case .twoStepAuthMissing:
        initialError = .twoStepAuthMissing
    case let .twoStepAuthTooFresh(value):
        initialError = .twoStepAuthTooFresh(value)
    case let .authSessionTooFresh(value):
        initialError = .authSessionTooFresh(value)
    default:
        initialError = .generic
    }
    return revenueWithdrawalErrorController(context: context, updatedPresentationData: updatedPresentationData, initialError: initialError, present: present, passwordController: {
        return confirmTonRevenueWalletWithdrawalPasswordController(context: context, updatedPresentationData: updatedPresentationData, present: present, completion: completion)
    })
}

/// Continues a direct TON revenue withdrawal after `checkStarsRevenueWithdrawalAvailability()` failed with
/// `initialError`: asks for the 2-Step Verification password, or explains why withdrawal is not possible yet.
public func tonRevenueWalletWithdrawalController(
    context: AccountContext,
    updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)? = nil,
    initialError: RequestStarsRevenueWithdrawalError,
    present: @escaping (ViewController, Any?) -> Void,
    completion: @escaping (TonRevenueWalletWithdrawalResult) -> Void
) -> ViewController {
    return revenueWithdrawalErrorController(context: context, updatedPresentationData: updatedPresentationData, initialError: initialError, present: present, passwordController: {
        return confirmTonRevenueWalletWithdrawalPasswordController(context: context, updatedPresentationData: updatedPresentationData, present: present, completion: completion)
    })
}
