import Foundation
import UIKit
import Display
import ComponentFlow
import AccountContext
import TelegramCore
import TelegramPresentationData
import ChatPresentationInterfaceState
import ChatEntityKeyboardInputNode
import SwiftSignalKit

/// Hosts the emoji keyboard while it rides above the system keyboard as the caption's input accessory.
private final class ShareScreenEmojiSearchAccessoryView: UIInputView {
    var layout: (() -> Void)?
    var movedToWindow: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        self.layout?()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        self.movedToWindow?()
    }
}

// A real inputView keeps UIKit's keyboard geometry and interactive dismissal in sync with the sheet.
//
// Emoji search needs the system keyboard, which an inputView cannot give it: UIKit keeps the current input views when
// the new first responder is inside them, so the focused search field would get this panel and no keyboard. While the
// field is focused the keyboard therefore moves into the caption's input accessory, above the system keyboard, showing
// the search bar and a strip of results as the chat input does. When the field ends editing (Return, scrolling the
// results, Cancel) it moves back, in place of the keyboard.
//
// The search field is in the keyboard's window, so the caption stays its own window's first responder throughout:
// the caption's input views change through `reloadInputViews`, not `becomeFirstResponder`.
final class ShareScreenEmojiInputView: UIInputView {
    private let context: AccountContext
    private let metrics: LayoutMetrics
    private let deviceMetrics: DeviceMetrics
    private let captionTextView: () -> UITextView?
    private let data = Promise<ChatEntityKeyboardInputNode.InputData>()
    private let disposable = MetaDisposable()
    private let stateContext = ChatEntityKeyboardInputNode.StateContext()
    private var node: ChatEntityKeyboardInputNode?
    // A separate view: UIKit pins an inputView's height, which would keep this one at the keyboard's height.
    private let searchAccessory: ShareScreenEmojiSearchAccessoryView

    /// The keyboard is in the caption's input accessory, above the system keyboard, while the search field has focus.
    private(set) var isAboveKeyboard = false
    /// The caption's input views changed: its owner passes them to the caption's text field component.
    var captionInputViewsUpdated: (() -> Void)?
    private var isEnteringSearch = false
    private var isSwitchingResponder = false
    // Tells a stale switch's fallback timer from the current one.
    private var switchGeneration = 0
    private weak var pendingSearchField: UITextField?
    private weak var searchField: UITextField?

    private var keyboardHeight: CGFloat {
        return self.deviceMetrics.standardInputHeight(inLandscape: false)
    }

    init(context: AccountContext, metrics: LayoutMetrics, deviceMetrics: DeviceMetrics, captionTextView: @escaping () -> UITextView?, insertText: @escaping (NSAttributedString) -> Void, deleteBackward: @escaping () -> Void, switchToText: @escaping () -> Void) {
        self.context = context
        self.metrics = metrics
        self.deviceMetrics = deviceMetrics
        self.captionTextView = captionTextView
        self.searchAccessory = ShareScreenEmojiSearchAccessoryView(frame: CGRect(x: 0.0, y: 0.0, width: 0.0, height: 1.0), inputViewStyle: .keyboard)
        self.searchAccessory.clipsToBounds = true
        super.init(frame: CGRect(x: 0.0, y: 0.0, width: 0.0, height: deviceMetrics.standardInputHeight(inLandscape: false)), inputViewStyle: .keyboard)
        self.data.set(ChatEntityKeyboardInputNode.inputData(context: context, chatPeerId: nil, areCustomEmojiEnabled: true, hasTrending: false, hasSearch: true, hasStickers: false, hasGifs: false, hideBackground: false, maskEdge: .none, sendGif: nil))
        let interaction = ChatEntityKeyboardInputNode.Interaction(
            sendSticker: { _, _, _, _, _, _, _, _, _ in false }, sendEmoji: { _, _, _ in }, sendGif: { _, _, _, _, _ in false }, sendBotContextResultAsGif: { _, _, _, _, _, _ in false }, editGif: { _, _ in }, updateChoosingSticker: { _ in },
            switchToTextInput: switchToText, dismissTextInput: switchToText, insertText: insertText, backwardsDeleteText: deleteBackward,
            openStickerEditor: {}, presentController: { _, _ in }, presentGlobalOverlayController: { _, _ in }, getNavigationController: { nil }, requestLayout: { [weak self] _ in
                self?.setNeedsLayout()
                self?.searchAccessory.setNeedsLayout()
            }
        )
        self.disposable.set((self.data.get() |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self, self.node == nil else { return }
            let node = ChatEntityKeyboardInputNode(context: context, currentInputData: data, updatedInputData: self.data.get(), defaultToEmojiTab: true, opaqueTopPanelBackground: true, useOpaqueTheme: false, interaction: interaction, chatPeerId: nil, stateContext: self.stateContext)
            node.externalTopPanelContainerImpl = nil
            // The pack icon row is laid out inside the keyboard: it gets the panel's background and the content is
            // clipped at its bottom, or the content scrolled up behind it (a pack's emoji, a locked pack's "Unlock"
            // button) would show through it.
            node.clipContentToTopPanel = true
            node.clipsToBounds = true
            self.node = node
            self.addSubview(node.view)
            self.setNeedsLayout()
        }))
        self.searchAccessory.layout = { [weak self] in
            guard let self, let node = self.node, node.view.superview === self.searchAccessory, self.searchAccessory.bounds.width > 0.0 else { return }
            let height = self.layoutNode(width: self.searchAccessory.bounds.width)
            node.frame = CGRect(origin: .zero, size: CGSize(width: self.searchAccessory.bounds.width, height: height))
        }
        self.searchAccessory.movedToWindow = { [weak self] in
            DispatchQueue.main.async {
                self?.focusPendingSearchField()
            }
        }

        NotificationCenter.default.addObserver(self, selector: #selector(self.textFieldDidBeginEditing(_:)), name: UITextField.textDidBeginEditingNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(self.textFieldDidEndEditing(_:)), name: UITextField.textDidEndEditingNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(self.keyboardDidChangeFrame(_:)), name: UIResponder.keyboardDidChangeFrameNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.disposable.dispose() }

    private func isSearchField(_ object: Any?) -> UITextField? {
        guard let field = object as? UITextField, field.isDescendant(of: self) || field.isDescendant(of: self.searchAccessory) else {
            return nil
        }
        return field
    }

    @objc private func textFieldDidBeginEditing(_ notification: Notification) {
        guard !self.isSwitchingResponder, !self.isAboveKeyboard, !self.isEnteringSearch, let field = self.isSearchField(notification.object), self.bounds.width > 0.0 else {
            return
        }
        self.isEnteringSearch = true
        self.isSwitchingResponder = true
        self.switchGeneration += 1
        let generation = self.switchGeneration
        // Out of the field's `becomeFirstResponder`: the field gives focus back to the caption, which takes its new
        // input views, and takes it again once they are up, keeping them since it is inside them.
        DispatchQueue.main.async { [weak self, weak field] in
            guard let self else {
                return
            }
            guard self.isEnteringSearch, let field, let node = self.node, let caption = self.captionTextView() else {
                self.isEnteringSearch = false
                self.isSwitchingResponder = false
                return
            }
            self.isEnteringSearch = false
            self.isAboveKeyboard = true
            field.resignFirstResponder()
            // The chat input lays the keyboard out taller while searching and lets the system keyboard cover all but
            // the top of it.
            let width = self.bounds.width
            let height = self.layoutNode(width: width)
            self.searchAccessory.frame = CGRect(x: 0.0, y: 0.0, width: width, height: max(1.0, height - self.keyboardHeight))
            self.searchAccessory.addSubview(node.view)
            node.frame = CGRect(origin: .zero, size: CGSize(width: width, height: height))
            caption.inputView = nil
            caption.inputAccessoryView = self.searchAccessory
            caption.reloadInputViews()
            self.captionInputViewsUpdated?()
            self.searchField = field
            self.pendingSearchField = field
            Queue.mainQueue().after(0.6) { [weak self] in
                guard let self, self.switchGeneration == generation, self.isSwitchingResponder else { return }
                self.focusPendingSearchField()
                // Not up yet: the caption keeps focus above the keyboard and a tap on the field focuses it.
                self.pendingSearchField = nil
                self.isSwitchingResponder = false
            }
        }
    }

    @objc private func keyboardDidChangeFrame(_ notification: Notification) {
        self.focusPendingSearchField()
    }

    private func focusPendingSearchField() {
        guard let field = self.pendingSearchField, self.isAboveKeyboard, self.searchAccessory.window != nil else {
            return
        }
        self.pendingSearchField = nil
        field.becomeFirstResponder()
        self.isSwitchingResponder = false
    }

    @objc private func textFieldDidEndEditing(_ notification: Notification) {
        guard !self.isSwitchingResponder, self.isAboveKeyboard, self.isSearchField(notification.object) != nil else {
            return
        }
        // Return, scrolling the results or Cancel: the keyboard goes back in place of the system keyboard, its search
        // results kept.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isAboveKeyboard else { return }
            self.restoreInputView()
            // UIKit hands focus back to the caption when the field resigns; a caption without it means another field
            // (the sheet's own search) has taken it.
            if let caption = self.captionTextView(), caption.isFirstResponder {
                caption.reloadInputViews()
            }
        }
    }

    /// Moves the keyboard back in place of the system keyboard and ends the search field's editing without reloading
    /// the caption's input views, for when the owner switches to the text keyboard or drops the input.
    func dismissSearchKeyboard() {
        self.switchGeneration += 1
        if self.isEnteringSearch {
            self.isEnteringSearch = false
            self.isSwitchingResponder = false
        }
        guard self.isAboveKeyboard else {
            return
        }
        self.pendingSearchField = nil
        self.isSwitchingResponder = true
        // Not `endEditing`: the keyboard's window does not register the field as its first responder.
        self.searchField?.resignFirstResponder()
        self.restoreInputView()
        self.isSwitchingResponder = false
    }

    private func restoreInputView() {
        self.isAboveKeyboard = false
        if let node = self.node, node.view.superview !== self {
            self.addSubview(node.view)
        }
        if let caption = self.captionTextView() {
            caption.inputAccessoryView = nil
            caption.inputView = self
        }
        self.setNeedsLayout()
        self.captionInputViewsUpdated?()
    }

    private func layoutNode(width: CGFloat) -> CGFloat {
        guard let node = self.node else {
            return self.keyboardHeight
        }
        let data = self.context.sharedContext.currentPresentationData.with { $0 }
        let interfaceState = ChatPresentationInterfaceState(chatWallpaper: .builtin(WallpaperSettings()), theme: data.theme, preferredGlassType: .default, strings: data.strings, dateTimeFormat: data.dateTimeFormat, nameDisplayOrder: data.nameDisplayOrder, limitsConfiguration: self.context.currentLimitsConfiguration.with { $0 }, fontSize: data.chatFontSize, bubbleCorners: data.chatBubbleCorners, accountPeerId: self.context.account.peerId, mode: .standard(.default), chatLocation: .peer(id: self.context.account.peerId), subject: nil, greetingData: nil, pendingUnpinnedAllMessages: false, activeGroupCallInfo: nil, hasActiveGroupCall: false, threadData: nil, isGeneralThreadClosed: nil, replyMessage: nil, accountPeerColor: nil, businessIntro: nil)
        // In place of the system keyboard the keyboard keeps its height, search results included: "expanded" is what
        // stops the node from growing by the search strip there.
        let isSearchActive = !node.followsDefaultHeight
        let standardHeight = self.isAboveKeyboard || self.bounds.height.isZero ? self.keyboardHeight : self.bounds.height
        let (height, _) = node.updateLayout(width: width, leftInset: 0.0, rightInset: 0.0, bottomInset: self.isAboveKeyboard ? 0.0 : self.safeAreaInsets.bottom, standardInputHeight: standardHeight, inputHeight: 0.0, maximumHeight: standardHeight, inputPanelHeight: 0.0, transition: .immediate, interfaceState: interfaceState, layoutMetrics: self.metrics, deviceMetrics: self.deviceMetrics, isVisible: true, isExpanded: isSearchActive && !self.isAboveKeyboard)
        return height
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let node = self.node, node.view.superview === self, self.bounds.width > 0.0 else { return }
        let _ = self.layoutNode(width: self.bounds.width)
        node.frame = self.bounds
    }
}
