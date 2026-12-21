import Foundation
import UIKit
import Display
import AsyncDisplayKit
import TelegramCore
import SwiftSignalKit
import TelegramPresentationData
import AccountContext
import ComponentFlow
import GlassControls

/// The search's message selection panel: the chat's message selection panel's row of glass buttons (Delete, Share,
/// Forward), where the chat puts it.
final class ChatListSearchMessageSelectionPanelNode: ASDisplayNode {
    /// The gap between a stacked bottom row and the panel's buttons, as between the chat's bottom panels.
    static let rowSpacing: CGFloat = 8.0
    
    private let context: AccountContext
    
    private let deleteMessages: () -> Void
    private let shareMessages: () -> Void
    private let forwardMessages: () -> Void
    private let displayCopyProtectionTip: (UIView, Bool) -> Void
    
    private let deleteButton: GlassIconButtonView
    private let forwardButton: GlassIconButtonView
    private let shareButton: GlassIconButtonView
    
    private var actions: ChatAvailableMessageActions?
    
    private let canDeleteMessagesDisposable = MetaDisposable()
    
    private var validLayout: ContainerViewLayout?
    
    var chatAvailableMessageActions: ((Set<EngineMessage.Id>) -> Signal<ChatAvailableMessageActions, NoError>)?
    var selectedMessages = Set<EngineMessage.Id>() {
        didSet {
            if oldValue != self.selectedMessages {
                self.forwardButton.isEnabled = self.selectedMessages.count != 0
                
                let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
                if self.selectedMessages.isEmpty {
                    self.actions = nil
                    if let layout = self.validLayout {
                        let _ = self.update(layout: layout, presentationData: presentationData, transition: .immediate)
                    }
                    self.canDeleteMessagesDisposable.set(nil)
                } else {
                    if let chatAvailableMessageActions = self.chatAvailableMessageActions {
                        self.canDeleteMessagesDisposable.set((chatAvailableMessageActions(self.selectedMessages)
                        |> deliverOnMainQueue).startStrict(next: { [weak self] actions in
                            if let strongSelf = self {
                                strongSelf.actions = actions
                                if let layout = strongSelf.validLayout {
                                    let _ = strongSelf.update(layout: layout, presentationData: presentationData, transition: .immediate)
                                }
                            }
                        }))
                    }
                }
            }
        }
    }
    
    init(context: AccountContext, deleteMessages: @escaping () -> Void, shareMessages: @escaping () -> Void, forwardMessages: @escaping () -> Void, displayCopyProtectionTip: @escaping (UIView, Bool) -> Void) {
        self.context = context
        self.deleteMessages = deleteMessages
        self.shareMessages = shareMessages
        self.forwardMessages = forwardMessages
        self.displayCopyProtectionTip = displayCopyProtectionTip
        
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        
        self.deleteButton = GlassIconButtonView()
        self.deleteButton.icon = "Chat/Input/Accessory Panels/MessageSelectionTrash"
        self.deleteButton.isAccessibilityElement = true
        self.deleteButton.accessibilityLabel = presentationData.strings.VoiceOver_MessageContextDelete
        
        // Share and Forward take taps while dimmed, as before: a copy-protected selection explains itself.
        self.forwardButton = GlassIconButtonView()
        self.forwardButton.icon = "Chat/Input/Accessory Panels/MessageSelectionForward"
        self.forwardButton.isImplicitlyDisabledInteractive = true
        self.forwardButton.isAccessibilityElement = true
        self.forwardButton.accessibilityLabel = presentationData.strings.VoiceOver_MessageContextForward
        
        self.shareButton = GlassIconButtonView()
        self.shareButton.icon = "Chat/Input/Accessory Panels/MessageSelectionAction"
        self.shareButton.isImplicitlyDisabledInteractive = true
        self.shareButton.isAccessibilityElement = true
        self.shareButton.accessibilityLabel = presentationData.strings.VoiceOver_MessageContextShare
    
        super.init()
        
        self.view.addSubview(self.deleteButton)
        self.view.addSubview(self.shareButton)
        self.view.addSubview(self.forwardButton)
        
        self.deleteButton.isEnabled = false
        self.forwardButton.isImplicitlyDisabled = true
        self.shareButton.isImplicitlyDisabled = true
        
        self.deleteButton.button.addTarget(self, action: #selector(self.deleteButtonPressed), for: .touchUpInside)
        self.forwardButton.button.addTarget(self, action: #selector(self.forwardButtonPressed), for: .touchUpInside)
        self.shareButton.button.addTarget(self, action: #selector(self.shareButtonPressed), for: .touchUpInside)
    }
    
    deinit {
        self.canDeleteMessagesDisposable.dispose()
    }
    
    /// The panel's height, from the top of its buttons to the bottom edge: the row sits as the chat's bottom panels do,
    /// 8pt above the bottom inset.
    static func height(layout: ContainerViewLayout) -> CGFloat {
        return GlassIconButtonView.rowButtonSize.height + ChatListSearchMessageSelectionPanelNode.rowSpacing + layout.intrinsicInsets.bottom
    }
    
    /// The bottom inset of a bar stacked above the panel (the search's filter bar), which is `restingBottomInset` without
    /// the panel: `rowSpacing` above the buttons, or where it rests when that is higher (above the keyboard).
    static func stackedBottomInset(layout: ContainerViewLayout, restingBottomInset: CGFloat) -> CGFloat {
        return max(restingBottomInset, ChatListSearchMessageSelectionPanelNode.height(layout: layout) + ChatListSearchMessageSelectionPanelNode.rowSpacing)
    }
    
    /// The frames of the Delete, Share and Forward buttons in a panel laid out for `layout`.
    static func buttonFrames(layout: ContainerViewLayout) -> (delete: CGRect, share: CGRect, forward: CGRect) {
        // The bottom selection panel spans iPhone Duo's side strip; it keeps clear only of a corner block at the bottom.
        let bottomInsets = layout.bottomEdgeSideInsets()
        let rowSideInset = GlassIconButtonView.rowSideInset(bottomInset: layout.intrinsicInsets.bottom, deviceMetrics: layout.deviceMetrics)
        let frames = GlassIconButtonView.rowFrames(count: 3, width: layout.size.width, leftInset: bottomInsets.left + rowSideInset, rightInset: bottomInsets.right + rowSideInset)
        return (frames[0], frames[1], frames[2])
    }
    
    func update(layout: ContainerViewLayout, presentationData: PresentationData, transition: ContainedViewLayoutTransition) -> CGFloat {
        self.validLayout = layout
        
        if let actions = self.actions {
            self.forwardButton.isImplicitlyDisabled = !actions.options.contains(.forward)
            self.deleteButton.isEnabled = !actions.options.intersection([.deleteLocally, .deleteGlobally]).isEmpty
            self.shareButton.isImplicitlyDisabled = actions.options.intersection([.forward]).isEmpty
        } else {
            self.deleteButton.isEnabled = false
            self.forwardButton.isImplicitlyDisabled = true
            self.shareButton.isImplicitlyDisabled = true
        }
        
        let buttonFrames = ChatListSearchMessageSelectionPanelNode.buttonFrames(layout: layout)
        for (button, buttonFrame) in [(self.deleteButton, buttonFrames.delete), (self.shareButton, buttonFrames.share), (self.forwardButton, buttonFrames.forward)] {
            transition.updateFrame(view: button, frame: buttonFrame)
            button.update(theme: presentationData.theme, preferClearGlass: false, size: buttonFrame.size, transition: ComponentTransition(transition))
        }
    
        return ChatListSearchMessageSelectionPanelNode.height(layout: layout)
    }
    
    @objc func deleteButtonPressed() {
        self.deleteMessages()
    }
    
    @objc func forwardButtonPressed() {
        if let actions = self.actions, actions.isCopyProtected {
            self.displayCopyProtectionTip(self.forwardButton, false)
        } else {
            self.forwardMessages()
        }
    }
    
    @objc func shareButtonPressed() {
        if let actions = self.actions, actions.isCopyProtected {
            self.displayCopyProtectionTip(self.shareButton, true)
        } else {
            self.shareMessages()
        }
    }
}
