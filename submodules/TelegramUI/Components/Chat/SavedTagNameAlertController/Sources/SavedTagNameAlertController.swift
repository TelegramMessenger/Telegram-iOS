import Foundation
import UIKit
import SwiftSignalKit
import Display
import TelegramCore
import TelegramPresentationData
import AccountContext
import ComponentFlow
import EmojiStatusComponent
import AlertComponent
import AlertInputFieldComponent

/// The tag's emoji at the leading edge of the name field. It lays out as a 20pt square, while the animation of a
/// built-in reaction (whose select animation carries padding) is drawn at twice that, centered over it.
private final class SavedTagNameIconComponent: Component {
    let context: AccountContext
    let reaction: MessageReaction.Reaction
    let file: TelegramMediaFile
    let color: UIColor

    init(context: AccountContext, reaction: MessageReaction.Reaction, file: TelegramMediaFile, color: UIColor) {
        self.context = context
        self.reaction = reaction
        self.file = file
        self.color = color
    }

    static func ==(lhs: SavedTagNameIconComponent, rhs: SavedTagNameIconComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.reaction != rhs.reaction {
            return false
        }
        if lhs.file.fileId != rhs.file.fileId {
            return false
        }
        if lhs.color != rhs.color {
            return false
        }
        return true
    }

    final class View: UIView {
        private let icon = ComponentView<Empty>()

        func update(component: SavedTagNameIconComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            let size = CGSize(width: 20.0, height: 20.0)
            var visibleSize = size
            if case .builtin = component.reaction {
                visibleSize = CGSize(width: visibleSize.width * 2.0, height: visibleSize.height * 2.0)
            }
            let _ = self.icon.update(
                transition: .immediate,
                component: AnyComponent(EmojiStatusComponent(
                    context: component.context,
                    animationCache: component.context.animationCache,
                    animationRenderer: component.context.animationRenderer,
                    content: .animation(
                        content: .file(file: component.file),
                        size: visibleSize,
                        placeholderColor: component.color.withMultipliedAlpha(0.2),
                        themeColor: component.color,
                        loopMode: .forever
                    ),
                    isVisibleForAnimations: false,
                    useSharedAnimation: true,
                    action: nil,
                    emojiFileUpdated: nil
                )),
                environment: {},
                containerSize: visibleSize
            )
            if let iconView = self.icon.view {
                if iconView.superview == nil {
                    self.addSubview(iconView)
                }
                iconView.frame = visibleSize.centered(around: CGPoint(x: size.width * 0.5, y: size.height * 0.5))
            }
            return size
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}

public func savedTagNameAlertController(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)? = nil, text: String, subtext: String, value: String?, reaction: MessageReaction.Reaction, file: TelegramMediaFile, characterLimit: Int = 1000, apply: @escaping (String?) -> Void) -> AlertScreen {
    let presentationData = updatedPresentationData?.initial ?? context.sharedContext.currentPresentationData.with { $0 }
    let strings = presentationData.strings

    let effectiveUpdatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)
    if let updatedPresentationData {
        effectiveUpdatedPresentationData = updatedPresentationData
    } else {
        effectiveUpdatedPresentationData = (presentationData, context.sharedContext.presentationData)
    }

    let inputState = AlertInputFieldComponent.ExternalState()

    var applyImpl: (() -> Void)?

    let contentSignal = (Signal<PresentationData, NoError>.single(presentationData)
    |> then(effectiveUpdatedPresentationData.signal)
    |> map { presentationData -> UIColor in
        return presentationData.theme.actionSheet.primaryTextColor
    }
    |> distinctUntilChanged)
    |> map { iconColor -> [AnyComponentWithIdentity<AlertComponentEnvironment>] in
        var content: [AnyComponentWithIdentity<AlertComponentEnvironment>] = []
        content.append(AnyComponentWithIdentity(
            id: "title",
            component: AnyComponent(
                AlertTitleComponent(title: text)
            )
        ))
        content.append(AnyComponentWithIdentity(
            id: "text",
            component: AnyComponent(
                AlertTextComponent(content: .plain(subtext))
            )
        ))
        content.append(AnyComponentWithIdentity(
            id: "input",
            component: AnyComponent(
                AlertInputFieldComponent(
                    context: context,
                    initialValue: value,
                    placeholder: strings.Chat_EditTagTitle_Placeholder,
                    leadingIcon: AnyComponentWithIdentity(
                        id: "emoji",
                        component: AnyComponent(SavedTagNameIconComponent(
                            context: context,
                            reaction: reaction,
                            file: file,
                            color: iconColor
                        ))
                    ),
                    characterLimit: characterLimit,
                    isInitiallyFocused: true,
                    externalState: inputState,
                    shouldChangeText: { updatedText in
                        return updatedText.count <= characterLimit
                    },
                    returnKeyAction: {
                        applyImpl?()
                    }
                )
            )
        ))
        return content
    }

    let doneIsEnabled: Signal<Bool, NoError> = inputState.valueSignal
    |> map { value -> Bool in
        return value.count <= characterLimit
    }
    |> distinctUntilChanged

    let alertController = AlertScreen(
        configuration: AlertScreen.Configuration(allowInputInset: true),
        contentSignal: contentSignal,
        actionsSignal: .single([
            .init(title: strings.Common_Cancel, action: {
                apply(nil)
            }),
            .init(title: strings.Common_Done, type: .default, action: {
                applyImpl?()
            }, autoDismiss: false, isEnabled: doneIsEnabled)
        ]),
        updatedPresentationData: effectiveUpdatedPresentationData
    )
    applyImpl = { [weak alertController] in
        let value = inputState.value
        if value.count > characterLimit {
            inputState.animateError()
            return
        }
        alertController?.dismiss()
        apply(value)
    }
    return alertController
}
