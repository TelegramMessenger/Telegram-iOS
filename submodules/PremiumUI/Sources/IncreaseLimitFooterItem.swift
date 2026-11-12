import Foundation
import UIKit
import AsyncDisplayKit
import Display
import ComponentFlow
import TelegramPresentationData
import ItemListUI
import PresentationDataUtils
import AppBundle
import ButtonComponent
import BundleIconComponent
import EdgeEffect

public final class IncreaseLimitFooterItem: ItemListControllerFooterItem {
    let theme: PresentationTheme
    let title: String
    let colorful: Bool
    let action: () -> Void
    
    public init(theme: PresentationTheme, title: String, colorful: Bool, action: @escaping () -> Void) {
        self.theme = theme
        self.title = title
        self.colorful = colorful
        self.action = action
    }
    
    public func isEqual(to: ItemListControllerFooterItem) -> Bool {
        if let item = to as? IncreaseLimitFooterItem {
            return self.theme === item.theme && self.title == item.title && self.colorful == item.colorful
        } else {
            return false
        }
    }
    
    public func node(current: ItemListControllerFooterItemNode?) -> ItemListControllerFooterItemNode {
        if let current = current as? IncreaseLimitFooterItemNode {
            current.item = self
            return current
        } else {
            return IncreaseLimitFooterItemNode(item: self)
        }
    }
}

final class IncreaseLimitFooterItemNode: ItemListControllerFooterItemNode {
    private let edgeEffectView: EdgeEffectView
    private let button = ComponentView<Empty>()
    
    private var validLayout: ContainerViewLayout?
    private var buttonFrame: CGRect?
    
    var item: IncreaseLimitFooterItem {
        didSet {
            if let layout = self.validLayout {
                let _ = self.updateLayout(layout: layout, transition: .immediate)
            }
        }
    }
    
    init(item: IncreaseLimitFooterItem) {
        self.item = item
        
        self.edgeEffectView = EdgeEffectView()
        self.edgeEffectView.isUserInteractionEnabled = false
        
        super.init()
    }
    
    override func updateBackgroundAlpha(_ alpha: CGFloat, transition: ContainedViewLayoutTransition) {
        transition.updateAlpha(layer: self.edgeEffectView.layer, alpha: alpha)
    }
    
    override func updateLayout(layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) -> CGFloat {
        let hadLayout = self.validLayout != nil
        self.validLayout = layout
        
        let theme = self.item.theme
        
        let buttonHeight: CGFloat = 52.0
        let insets = layout.insets(options: [.input])
        let buttonInsets = ContainerViewLayout.concentricInsets(bottomInset: insets.bottom, innerDiameter: buttonHeight, sideInset: 30.0)
        let panelHeight: CGFloat = buttonHeight + buttonInsets.bottom
        
        let textColor: UIColor
        let backgroundColor: UIColor
        let gradient: ButtonComponent.Background.Gradient?
        var contentItems: [AnyComponentWithIdentity<Empty>] = []
        if self.item.colorful {
            textColor = .white
            let gradientColors: [UIColor] = [
                UIColor(rgb: 0x0077ff),
                UIColor(rgb: 0x6b93ff),
                UIColor(rgb: 0x8878ff),
                UIColor(rgb: 0xe46ace)
            ]
            backgroundColor = gradientColors[0]
            gradient = ButtonComponent.Background.Gradient(colors: gradientColors)
        } else {
            textColor = theme.list.itemCheckColors.foregroundColor
            backgroundColor = theme.list.itemCheckColors.fillColor
            gradient = nil
        }
        contentItems.append(AnyComponentWithIdentity(id: "title", component: AnyComponent(ButtonTextContentComponent(
            text: self.item.title,
            badge: 0,
            textColor: textColor,
            badgeBackground: textColor,
            badgeForeground: backgroundColor
        ))))
        if self.item.colorful {
            contentItems.append(AnyComponentWithIdentity(id: "icon", component: AnyComponent(BundleIconComponent(
                name: "Premium/X2",
                tintColor: textColor
            ))))
        }
        
        var buttonTransition: ComponentTransition = .easeInOut(duration: 0.2)
        if !hadLayout {
            buttonTransition = .immediate
        }
        let buttonSize = self.button.update(
            transition: buttonTransition,
            component: AnyComponent(ButtonComponent(
                background: ButtonComponent.Background(
                    style: .glass,
                    color: backgroundColor,
                    foreground: textColor,
                    pressedColor: backgroundColor.withMultipliedAlpha(0.9),
                    gradient: gradient
                ),
                content: AnyComponentWithIdentity(
                    id: AnyHashable("\(self.item.title)-\(self.item.colorful)"),
                    component: AnyComponent(HStack(contentItems, spacing: 4.0))
                ),
                isEnabled: true,
                action: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.item.action()
                }
            )),
            environment: {},
            containerSize: CGSize(width: layout.size.width - layout.safeInsets.left - layout.safeInsets.right - buttonInsets.left - buttonInsets.right, height: buttonHeight)
        )
        let buttonFrame = CGRect(origin: CGPoint(x: layout.safeInsets.left + buttonInsets.left, y: layout.size.height - buttonInsets.bottom - buttonSize.height), size: buttonSize)
        self.buttonFrame = buttonFrame
        if let buttonView = self.button.view {
            if buttonView.superview == nil {
                self.view.addSubview(buttonView)
            }
            transition.updateFrame(view: buttonView, frame: buttonFrame)
        }
        
        let edgeEffectHeight: CGFloat = buttonHeight + 36.0
        let edgeEffectFrame = CGRect(origin: CGPoint(x: 0.0, y: buttonFrame.minY - 36.0), size: CGSize(width: layout.size.width, height: layout.size.height - buttonFrame.minY + 36.0))
        transition.updateFrame(view: self.edgeEffectView, frame: edgeEffectFrame)
        self.edgeEffectView.update(
            content: theme.list.blocksBackgroundColor,
            blur: true,
            alpha: 1.0,
            rect: edgeEffectFrame,
            edge: .bottom,
            edgeSize: edgeEffectHeight,
            transition: ComponentTransition(transition)
        )
        if self.edgeEffectView.superview == nil {
            self.view.insertSubview(self.edgeEffectView, at: 0)
        }
        
        return panelHeight
    }
    
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard let validLayout = self.validLayout, let buttonFrame = self.buttonFrame else {
            return false
        }
        let panelFrame = CGRect(x: 0.0, y: buttonFrame.minY, width: validLayout.size.width, height: validLayout.size.height - buttonFrame.minY)
        return panelFrame.contains(point)
    }
}
