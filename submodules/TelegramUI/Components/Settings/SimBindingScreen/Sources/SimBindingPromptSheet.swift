import Foundation
import UIKit
import Display
import ComponentFlow
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import ViewControllerComponent
import SheetComponent
import BalancedTextComponent
import MultilineTextComponent
import ButtonComponent
import AccountContext
import SimBindRules
import SimBindingCore

/// The server's SIM prompt as a sheet (docs/superpowers/specs/2026-12-20-sim-binding-part3-design.md, I): its text
/// follows the prompt, its main button (`mainActionTitle`, SIM Verification's main action) calls `open`, Not Now closes
/// it. `dismissed` is called once, however it closes.
public func makeSimBindingPromptSheet(context: AccountContext, kind: SimBindPromptKind, phoneNumber: String, mainActionTitle: String, open: @escaping () -> Void, dismissed: @escaping () -> Void) -> ViewController {
    return SimBindingPromptSheetScreen(context: context, kind: kind, phoneNumber: phoneNumber, mainActionTitle: mainActionTitle, open: open, dismissed: dismissed)
}

private final class SimBindingPromptSheetContent: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let kind: SimBindPromptKind
    let phoneNumber: String
    let mainActionTitle: String
    let open: () -> Void
    let dismiss: () -> Void

    init(kind: SimBindPromptKind, phoneNumber: String, mainActionTitle: String, open: @escaping () -> Void, dismiss: @escaping () -> Void) {
        self.kind = kind
        self.phoneNumber = phoneNumber
        self.mainActionTitle = mainActionTitle
        self.open = open
        self.dismiss = dismiss
    }

    static func ==(lhs: SimBindingPromptSheetContent, rhs: SimBindingPromptSheetContent) -> Bool {
        return lhs.kind == rhs.kind && lhs.phoneNumber == rhs.phoneNumber && lhs.mainActionTitle == rhs.mainActionTitle
    }

    static var body: Body {
        let icon = Child(Image.self)
        let title = Child(BalancedTextComponent.self)
        let text = Child(MultilineTextComponent.self)
        let actionButton = Child(ButtonComponent.self)
        let closeButton = Child(ButtonComponent.self)

        let iconImage = UIImage(systemName: "simcard", withConfiguration: UIImage.SymbolConfiguration(pointSize: 56.0, weight: .regular))?.withRenderingMode(.alwaysTemplate)

        return { context in
            let environment = context.environment[EnvironmentType.self]
            let component = context.component
            let theme = environment.theme
            let texts = SimBindingTexts(strings: environment.strings)

            let textSideInset: CGFloat = 30.0 + environment.safeInsets.left
            let spacing: CGFloat = 16.0
            var contentSize = CGSize(width: context.availableSize.width, height: 36.0)

            let titleString: String
            let textString: String
            switch component.kind {
            case .bind:
                titleString = texts.string(.sheetBindTitle)
                textString = texts.string(.sheetBindText, component.phoneNumber)
            case .warning:
                titleString = texts.string(.sheetWarningTitle)
                textString = texts.string(.sheetWarningText, component.phoneNumber)
            case .permission:
                titleString = texts.string(.sheetPermissionTitle)
                textString = texts.string(.sheetPermissionText, component.phoneNumber)
            }

            let icon = icon.update(
                component: Image(image: iconImage, tintColor: theme.list.itemAccentColor, size: iconImage?.size),
                availableSize: CGSize(width: 100.0, height: 100.0),
                transition: .immediate
            )
            context.add(icon
                .position(CGPoint(x: context.availableSize.width / 2.0, y: contentSize.height + icon.size.height / 2.0))
            )
            contentSize.height += icon.size.height
            contentSize.height += spacing + 4.0

            let title = title.update(
                component: BalancedTextComponent(
                    text: .plain(NSAttributedString(string: titleString, font: Font.semibold(20.0), textColor: theme.actionSheet.primaryTextColor)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 0,
                    lineSpacing: 0.1
                ),
                availableSize: CGSize(width: context.availableSize.width - textSideInset * 2.0, height: context.availableSize.height),
                transition: .immediate
            )
            context.add(title
                .position(CGPoint(x: context.availableSize.width / 2.0, y: contentSize.height + title.size.height / 2.0))
            )
            contentSize.height += title.size.height
            contentSize.height += 10.0

            let text = text.update(
                component: MultilineTextComponent(
                    text: .plain(NSAttributedString(string: textString, font: Font.regular(15.0), textColor: theme.actionSheet.secondaryTextColor)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 0,
                    lineSpacing: 0.15
                ),
                availableSize: CGSize(width: context.availableSize.width - textSideInset * 2.0, height: context.availableSize.height),
                transition: .immediate
            )
            context.add(text
                .position(CGPoint(x: context.availableSize.width / 2.0, y: contentSize.height + text.size.height / 2.0))
            )
            contentSize.height += text.size.height
            contentSize.height += spacing + 12.0

            let buttonInsets = ContainerViewLayout.concentricInsets(bottomInset: environment.safeInsets.bottom, innerDiameter: 52.0, sideInset: 30.0)
            let actionString = NSAttributedString(string: component.mainActionTitle, font: Font.semibold(17.0), textColor: theme.list.itemCheckColors.foregroundColor, paragraphAlignment: .center)
            let actionButton = actionButton.update(
                component: ButtonComponent(
                    background: ButtonComponent.Background(
                        style: .glass,
                        color: theme.list.itemCheckColors.fillColor,
                        foreground: theme.list.itemCheckColors.foregroundColor,
                        pressedColor: theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.9)
                    ),
                    content: AnyComponentWithIdentity(
                        id: AnyHashable(0),
                        component: AnyComponent(MultilineTextComponent(text: .plain(actionString)))
                    ),
                    isEnabled: true,
                    displaysProgress: false,
                    action: {
                        component.dismiss()
                        component.open()
                    }
                ),
                availableSize: CGSize(width: context.availableSize.width - buttonInsets.left - buttonInsets.right, height: 52.0),
                transition: context.transition
            )
            context.add(actionButton
                .position(CGPoint(x: context.availableSize.width / 2.0, y: contentSize.height + actionButton.size.height / 2.0))
            )
            contentSize.height += actionButton.size.height
            contentSize.height += 8.0

            let closeString = NSAttributedString(string: texts.string(.sheetNotNow), font: Font.regular(17.0), textColor: theme.list.itemCheckColors.fillColor, paragraphAlignment: .center)
            let closeButton = closeButton.update(
                component: ButtonComponent(
                    background: ButtonComponent.Background(
                        style: .glass,
                        color: theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.1),
                        foreground: theme.list.itemCheckColors.fillColor,
                        pressedColor: theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.8)
                    ),
                    content: AnyComponentWithIdentity(
                        id: AnyHashable(1),
                        component: AnyComponent(MultilineTextComponent(text: .plain(closeString)))
                    ),
                    isEnabled: true,
                    displaysProgress: false,
                    action: {
                        component.dismiss()
                    }
                ),
                availableSize: CGSize(width: context.availableSize.width - buttonInsets.left - buttonInsets.right, height: 52.0),
                transition: context.transition
            )
            context.add(closeButton
                .position(CGPoint(x: context.availableSize.width / 2.0, y: contentSize.height + closeButton.size.height / 2.0))
            )
            contentSize.height += closeButton.size.height
            contentSize.height += buttonInsets.bottom

            return contentSize
        }
    }
}

private final class SimBindingPromptSheetContainer: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let kind: SimBindPromptKind
    let phoneNumber: String
    let mainActionTitle: String
    let open: () -> Void

    init(kind: SimBindPromptKind, phoneNumber: String, mainActionTitle: String, open: @escaping () -> Void) {
        self.kind = kind
        self.phoneNumber = phoneNumber
        self.mainActionTitle = mainActionTitle
        self.open = open
    }

    static func ==(lhs: SimBindingPromptSheetContainer, rhs: SimBindingPromptSheetContainer) -> Bool {
        return lhs.kind == rhs.kind && lhs.phoneNumber == rhs.phoneNumber && lhs.mainActionTitle == rhs.mainActionTitle
    }

    static var body: Body {
        let sheet = Child(SheetComponent<EnvironmentType>.self)
        let animateOut = StoredActionSlot(Action<Void>.self)
        let sheetExternalState = SheetComponent<EnvironmentType>.ExternalState()

        return { context in
            let environment = context.environment[EnvironmentType.self]
            let controller = environment.controller

            let sheet = sheet.update(
                component: SheetComponent<EnvironmentType>(
                    content: AnyComponent<EnvironmentType>(SimBindingPromptSheetContent(
                        kind: context.component.kind,
                        phoneNumber: context.component.phoneNumber,
                        mainActionTitle: context.component.mainActionTitle,
                        open: context.component.open,
                        dismiss: {
                            animateOut.invoke(Action { _ in
                                if let controller = controller() {
                                    controller.dismiss(completion: nil)
                                }
                            })
                        }
                    )),
                    style: .glass,
                    backgroundColor: .color(environment.theme.actionSheet.opaqueItemBackgroundColor),
                    followContentSizeChanges: true,
                    externalState: sheetExternalState,
                    animateOut: animateOut
                ),
                environment: {
                    environment
                    SheetComponentEnvironment(
                        metrics: environment.metrics,
                        deviceMetrics: environment.deviceMetrics,
                        isDisplaying: environment.value.isVisible,
                        isCentered: environment.presentsFloatingPanels,
                        hasInputHeight: !environment.inputHeight.isZero,
                        regularMetricsSize: CGSize(width: 430.0, height: 900.0),
                        dismiss: { animated in
                            if animated {
                                animateOut.invoke(Action { _ in
                                    if let controller = controller() {
                                        controller.dismiss(completion: nil)
                                    }
                                })
                            } else {
                                if let controller = controller() {
                                    controller.dismiss(completion: nil)
                                }
                            }
                        }
                    )
                },
                availableSize: context.availableSize,
                transition: context.transition
            )

            context.add(sheet
                .position(CGPoint(x: context.availableSize.width / 2.0, y: context.availableSize.height / 2.0))
            )

            if let controller = controller(), !controller.automaticallyControlPresentationContextLayout {
                let layout = ContainerViewLayout(
                    size: context.availableSize,
                    metrics: environment.metrics,
                    deviceMetrics: environment.deviceMetrics,
                    intrinsicInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: max(environment.safeInsets.bottom, sheetExternalState.contentHeight), right: 0.0),
                    safeInsets: UIEdgeInsets(top: 0.0, left: environment.safeInsets.left, bottom: 0.0, right: environment.safeInsets.right),
                    reservedCorners: environment.reservedCorners,
                    division: nil,
                    additionalInsets: .zero,
                    statusBarHeight: environment.fullStatusBarHeight,
                    inputHeight: nil,
                    inputHeightIsInteractivellyChanging: false,
                    inVoiceOver: false,
                    presentedInFormSheet: false
                )
                controller.presentationContext.containerLayoutUpdated(layout, transition: context.transition.containedViewLayoutTransition)
            }

            return context.availableSize
        }
    }
}

private final class SimBindingPromptSheetScreen: ViewControllerComponentContainer {
    private var dismissedCallback: (() -> Void)?

    init(context: AccountContext, kind: SimBindPromptKind, phoneNumber: String, mainActionTitle: String, open: @escaping () -> Void, dismissed: @escaping () -> Void) {
        self.dismissedCallback = dismissed
        super.init(
            context: context,
            component: SimBindingPromptSheetContainer(kind: kind, phoneNumber: phoneNumber, mainActionTitle: mainActionTitle, open: open),
            navigationBarAppearance: .none,
            statusBarStyle: .ignore,
            theme: .default
        )
        self.navigationPresentation = .flatModal
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        // A sheet removed without its own dismissal (the navigation replaced) still reports once.
        self.reportDismissed()
    }

    private func reportDismissed() {
        if let dismissedCallback = self.dismissedCallback {
            self.dismissedCallback = nil
            dismissedCallback()
        }
    }

    override func dismiss(completion: (() -> Void)? = nil) {
        super.dismiss(completion: completion)
        self.reportDismissed()
    }
}
