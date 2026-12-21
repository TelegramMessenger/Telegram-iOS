import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramPresentationData
import AppBundle
import ContextUI
import TelegramStringFormatting

public final class ChatSendAsPeerTitleContextItem: ContextMenuCustomItem {
    let text: String
    
    public init(text: String) {
        self.text = text
    }
    
    public func node(presentationData: PresentationData, getController: @escaping () -> ContextControllerProtocol?, actionSelected: @escaping (ContextMenuActionResult) -> Void) -> ContextMenuCustomNode {
        return ChatSendAsPeerTitleContextItemNode(presentationData: presentationData, item: self, getController: getController, actionSelected: actionSelected)
    }
}

private final class ChatSendAsPeerTitleContextItemNode: ASDisplayNode, ContextMenuCustomNode {
    private let item: ChatSendAsPeerTitleContextItem
    private let presentationData: PresentationData
    private let getController: () -> ContextControllerProtocol?
    private let actionSelected: (ContextMenuActionResult) -> Void
    
    private let textNode: ImmediateTextNode
    
    // The menu's 10pt above its first item; the header sits on the glass, without a fill of its own.
    let needsPadding: Bool = true
    
    init(presentationData: PresentationData, item: ChatSendAsPeerTitleContextItem, getController: @escaping () -> ContextControllerProtocol?, actionSelected: @escaping (ContextMenuActionResult) -> Void) {
        self.item = item
        self.presentationData = presentationData
        self.getController = getController
        self.actionSelected = actionSelected
        
        let textFont = Font.regular(presentationData.listsFontSize.baseDisplaySize * 12.0 / 17.0)
        
        self.textNode = ImmediateTextNode()
        self.textNode.isAccessibilityElement = false
        self.textNode.isUserInteractionEnabled = false
        self.textNode.displaysAsynchronously = false
        self.textNode.attributedText = NSAttributedString(string: item.text, font: textFont, textColor: presentationData.theme.contextMenu.secondaryColor)
        self.textNode.maximumNumberOfLines = 1
                
        super.init()
        
        self.addSubnode(self.textNode)
    }

    func updateLayout(constrainedWidth: CGFloat, constrainedHeight: CGFloat) -> (CGSize, (CGSize, ContainedViewLayoutTransition) -> Void) {
        // The side inset of the menu's rows (ContextControllerActionsListActionItemNode).
        let sideInset: CGFloat = 18.0
        let topInset: CGFloat = 4.0
        let bottomInset: CGFloat = 6.0

        let textSize = self.textNode.updateLayout(CGSize(width: constrainedWidth - sideInset - sideInset, height: .greatestFiniteMagnitude))
        let height: CGFloat = topInset + textSize.height + bottomInset
        
        return (CGSize(width: textSize.width + sideInset + sideInset, height: height), { size, transition in
            let textFrame = CGRect(origin: CGPoint(x: sideInset, y: topInset), size: textSize)
            transition.updateFrameAdditive(node: self.textNode, frame: textFrame)
        })
    }
    
    func updateTheme(presentationData: PresentationData) {
        let textFont = Font.regular(presentationData.listsFontSize.baseDisplaySize * 12.0 / 17.0)
        self.textNode.attributedText = NSAttributedString(string: self.textNode.attributedText?.string ?? "", font: textFont, textColor: presentationData.theme.contextMenu.secondaryColor)
    }
    
    func canBeHighlighted() -> Bool {
        return false
    }
    
    func updateIsHighlighted(isHighlighted: Bool) {
    }
    
    func performAction() {
    }
}
