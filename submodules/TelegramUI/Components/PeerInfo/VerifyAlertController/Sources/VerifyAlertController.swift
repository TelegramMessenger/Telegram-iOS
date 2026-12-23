import Foundation
import UIKit
import SwiftSignalKit
import Display
import TelegramCore
import TelegramPresentationData
import AccountContext
import ComponentFlow
import AlertComponent
import AlertMultilineInputFieldComponent
import PremiumPeerShortcutComponent

/// The peer's capsule (avatar, verification mark, name), centered in the alert.
private final class VerifyAlertPeerComponent: Component {
    typealias EnvironmentType = AlertComponentEnvironment

    let context: AccountContext
    let peer: EnginePeer
    let icon: TelegramMediaFile?

    init(context: AccountContext, peer: EnginePeer, icon: TelegramMediaFile?) {
        self.context = context
        self.peer = peer
        self.icon = icon
    }

    static func ==(lhs: VerifyAlertPeerComponent, rhs: VerifyAlertPeerComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.peer != rhs.peer {
            return false
        }
        if lhs.icon?.fileId != rhs.icon?.fileId {
            return false
        }
        return true
    }

    final class View: UIView {
        private let shortcut = ComponentView<Empty>()

        func update(component: VerifyAlertPeerComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<AlertComponentEnvironment>, transition: ComponentTransition) -> CGSize {
            let environment = environment[AlertComponentEnvironment.self]

            let topInset: CGFloat = 4.0
            let shortcutSize = self.shortcut.update(
                transition: transition,
                component: AnyComponent(PremiumPeerShortcutComponent(
                    context: component.context,
                    theme: environment.theme,
                    peer: component.peer,
                    icon: component.icon,
                    iconPosition: .left
                )),
                environment: {},
                containerSize: CGSize(width: availableSize.width, height: 32.0)
            )
            if let shortcutView = self.shortcut.view {
                if shortcutView.superview == nil {
                    self.addSubview(shortcutView)
                }
                transition.setFrame(view: shortcutView, frame: CGRect(origin: CGPoint(x: floorToScreenPixels((availableSize.width - shortcutSize.width) / 2.0), y: topInset), size: shortcutSize))
            }
            return CGSize(width: availableSize.width, height: topInset + shortcutSize.height)
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<AlertComponentEnvironment>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

private func effectiveUpdatedPresentationData(context: AccountContext, _ updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?) -> (initial: PresentationData, signal: Signal<PresentationData, NoError>) {
    if let updatedPresentationData {
        return updatedPresentationData
    }
    return (context.sharedContext.currentPresentationData.with { $0 }, context.sharedContext.presentationData)
}

public func verifyAlertController(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)? = nil, peer: EnginePeer, verifierSettings: BotVerifierSettings, verifierIcon: TelegramMediaFile?, apply: @escaping (String, [MessageTextEntity]) -> Void) -> ViewController {
    let presentationData = effectiveUpdatedPresentationData(context: context, updatedPresentationData)
    let strings = presentationData.initial.strings

    let title: String
    let text: String
    if case let .user(user) = peer {
        if let _ = user.botInfo {
            title = strings.BotVerification_Verify_Bot_Title
            text = strings.BotVerification_Verify_Bot_Text
        } else {
            title = strings.BotVerification_Verify_User_Title
            text = strings.BotVerification_Verify_User_Text
        }
    } else if case let .channel(channel) = peer, case .broadcast = channel.info {
        title = strings.BotVerification_Verify_Channel_Title
        text = strings.BotVerification_Verify_Channel_Text
    } else {
        title = strings.BotVerification_Verify_Group_Title
        text = strings.BotVerification_Verify_Group_Text
    }

    let inputState = AlertMultilineInputFieldComponent.ExternalState()
    var presentImpl: ((ViewController) -> Void)?

    var content: [AnyComponentWithIdentity<AlertComponentEnvironment>] = []
    content.append(AnyComponentWithIdentity(id: "title", component: AnyComponent(AlertTitleComponent(title: title))))
    content.append(AnyComponentWithIdentity(id: "text", component: AnyComponent(AlertTextComponent(content: .plain(text)))))
    content.append(AnyComponentWithIdentity(id: "peer", component: AnyComponent(VerifyAlertPeerComponent(context: context, peer: peer, icon: verifierIcon))))

    if verifierSettings.canModifyDescription {
        var characterLimit: Int = 70
        if let data = context.currentAppConfiguration.with({ $0 }).data, let value = data["bot_verification_description_length_limit"] as? Double {
            characterLimit = Int(value)
        }
        let placeholder: String
        if let customDescription = verifierSettings.customDescription {
            placeholder = customDescription
        } else {
            placeholder = strings.BotVerification_Verify_Placeholder(verifierSettings.companyName).string
        }
        content.append(AnyComponentWithIdentity(id: "input", component: AnyComponent(AlertMultilineInputFieldComponent(
            context: context,
            placeholder: placeholder,
            characterLimit: characterLimit,
            emptyLineHandling: .oneConsecutive,
            isInitiallyFocused: true,
            externalState: inputState,
            present: { c in
                presentImpl?(c)
            }
        ))))
    }

    let alertController = AlertScreen(
        configuration: AlertScreen.Configuration(allowInputInset: true),
        contentSignal: .single(content),
        actionsSignal: .single([
            .init(title: strings.Common_Cancel),
            .init(title: strings.BotVerification_Verify_Verify, type: .default, action: {
                let (text, entities) = inputState.textAndEntities
                apply(text, entities)
            })
        ]),
        updatedPresentationData: presentationData
    )
    presentImpl = { [weak alertController] c in
        alertController?.present(c, in: .window(.root))
    }
    return alertController
}

public func removeVerificationAlertController(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)? = nil, peer: EnginePeer, verifierSettings: BotVerifierSettings, verifierIcon: TelegramMediaFile?, completion: @escaping () -> Void) -> ViewController {
    let presentationData = effectiveUpdatedPresentationData(context: context, updatedPresentationData)
    let strings = presentationData.initial.strings

    let text: String
    if case let .user(user) = peer {
        if let _ = user.botInfo {
            text = strings.BotVerification_Remove_Bot_Text
        } else {
            text = strings.BotVerification_Remove_User_Text
        }
    } else if case let .channel(channel) = peer, case .broadcast = channel.info {
        text = strings.BotVerification_Remove_Channel_Text
    } else {
        text = strings.BotVerification_Remove_Group_Text
    }

    let content: [AnyComponentWithIdentity<AlertComponentEnvironment>] = [
        AnyComponentWithIdentity(id: "title", component: AnyComponent(AlertTitleComponent(title: strings.BotVerification_Remove_Title))),
        AnyComponentWithIdentity(id: "text", component: AnyComponent(AlertTextComponent(content: .plain(text)))),
        AnyComponentWithIdentity(id: "peer", component: AnyComponent(VerifyAlertPeerComponent(context: context, peer: peer, icon: verifierIcon)))
    ]

    return AlertScreen(
        configuration: AlertScreen.Configuration(),
        contentSignal: .single(content),
        actionsSignal: .single([
            .init(title: strings.Common_Cancel),
            .init(title: strings.BotVerification_Remove_Remove, type: .defaultDestructive, action: {
                completion()
            })
        ]),
        updatedPresentationData: presentationData
    )
}
