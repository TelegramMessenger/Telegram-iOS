import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
import GlassBackgroundComponent
import SwiftSignalKit
import MultilineTextComponent

/// The text of the live field, laid out by its owner (the composer's own text view, so that the words come in exactly
/// as they come into the field when dictating: `ChatInputDictationTextEffect` draws them over it).
public protocol ChatInputDictationLiveCardText: AnyObject {
    var view: UIView { get }
    /// One line's height.
    var lineHeight: CGFloat { get }
    /// The text's height at `width`, one line at least.
    func height(forWidth width: CGFloat) -> CGFloat
    /// The view's frame has been set to `size`.
    func layout(size: CGSize)
    /// Where the caret goes after the text, in the view's own coordinates (scrolled).
    var endCaretRect: CGRect { get }
    /// The text shown.
    var string: String { get }
    /// The width the lines are laid out in (nil without text).
    var lineWidth: CGFloat? { get }
    /// Where the character at `index` is drawn, in the view's own coordinates (scrolled).
    func characterRect(at index: Int) -> CGRect?
    /// The place in the text nearest to `point` (in the view's own coordinates), where a caret put there would go.
    func characterIndex(at point: CGPoint) -> Int?
    /// Where each word is drawn (in the view's own coordinates), in order; a word that breaks across lines is left out.
    func wordFrames() -> [CGRect?]
    /// The text as it draws itself, its whole content from the top, for copies of its words.
    func drawnImage() -> UIImage?
}

/// What a locked voice recording is saying, written out live in a second field over the input field: the same glass
/// and type as the field under it, a caret after the last word, a line more at a time as the words come in, lit by the
/// dictation light while the voice goes on. Over it Enhance hangs the way the Enhance control hangs over the field. A
/// tap on the text takes it into the input field, to be edited and sent from there; a long press picks the language it
/// is recognized in.
///
/// The owner sets the frame (the chat above the input panel, down to the field's bottom) and gives the frame the field
/// goes in; only the field and Enhance take touches.
public final class ChatInputDictationLiveCard: UIView {
    public struct Texts: Equatable {
        /// Where the words will appear, while the voice is heard and nothing is written yet ("Listening…", or what the
        /// models' download has come to).
        public var listening: String
        /// The same once the voice is no longer heard (the recording paused or stopped): nil, nothing.
        public var paused: String?
        public var enhance: String
        /// VoiceOver: the send button, record more, and the text's actions (the tap edits it, the long press picks the
        /// language).
        public var send: String
        public var recordMore: String
        public var edit: String
        public var changeLanguage: String

        public init(listening: String, paused: String?, enhance: String, send: String, recordMore: String, edit: String, changeLanguage: String) {
            self.listening = listening
            self.paused = paused
            self.enhance = enhance
            self.send = send
            self.recordMore = recordMore
            self.edit = edit
            self.changeLanguage = changeLanguage
        }
    }

    /// What the field says before its first word: `texts.listening` while the voice is heard, `texts.paused` once it is
    /// not (a paused recording no one is listening to says nothing).
    public static func placeholderText(texts: Texts, isListening: Bool) -> String? {
        return isListening ? texts.listening : texts.paused
    }

    /// What VoiceOver finds on the card, top to bottom.
    enum AccessibilityItem: Equatable {
        case enhance
        case recordMore
        case text
        case send
    }

    /// The card's VoiceOver elements for its state: none while it goes; Enhance and the send button only with text;
    /// record more once it is in its row (not on its way out of the pause button or back into it); the text while it has
    /// words or a placeholder to read.
    static func accessibilityItems(isDismissing: Bool, isEnhanceVisible: Bool, isRecordMoreSettled: Bool, isTextEmpty: Bool, hasPlaceholder: Bool, isTextSendShown: Bool) -> [AccessibilityItem] {
        if isDismissing {
            return []
        }
        var items: [AccessibilityItem] = []
        if isEnhanceVisible && !isTextEmpty {
            items.append(.enhance)
        }
        if isRecordMoreSettled {
            items.append(.recordMore)
        }
        if !isTextEmpty || hasPlaceholder {
            items.append(.text)
        }
        if isTextSendShown && !isTextEmpty {
            items.append(.send)
        }
        return items
    }

    /// A tap on the text, with where in it (the caret goes there in the input field).
    public var edit: ((_ characterIndex: Int?) -> Void)?
    public var enhance: (() -> Void)?
    /// A long press on the field: asks the owner for the language menu out of `sourceView`, the field.
    public var changeLanguage: ((_ sourceView: UIView) -> Void)?
    /// The send button beside the field, which sends the text instead of the voice.
    public var sendText: (() -> Void)?
    /// The button at the end of Enhance's row over a voice draft (the one the composer has there without this field):
    /// the recording goes on.
    public var recordMore: (() -> Void)?
    /// The field has grown or shrunk by a line: the owner lays the chat out around it.
    public var heightChanged: (() -> Void)?
    /// AI is available to this account: the Enhance button is there.
    public var isEnhanceAvailable = true

    /// As far from the input field as the field's controls are from each other.
    private static let fieldSpacing: CGFloat = 8.0
    /// As far from the controls as the Enhance control is from the input field.
    private static let controlsSpacing: CGFloat = 6.0
    private static let controlHeight: CGFloat = 40.0
    /// The input field's own: one line, a capsule, and the text where the field puts its own.
    private static let minHeight: CGFloat = 40.0
    private static let maxCornerRadius: CGFloat = 20.0
    private static let textLeft: CGFloat = 12.0
    private static let lineStep: CGFloat = 21.0
    private static let textRight: CGFloat = 12.0
    /// While the voice is written out in it, it grows a line at a time up to three lines and a half: past that its text
    /// moves up under its top edge, the last line in sight and half a line above the rest still showing as it fades out.
    /// On its way into the input field it opens up to all of it, as tall as the input field shows it.
    private static let maxVisibleLines: CGFloat = 3.5
    /// How far down from the clip's top edge the text fades in while some of it is out of sight above.
    private static let fadeLength: CGFloat = 13.0

    private let fieldView: UIView
    private let glass: GlassBackgroundView
    private let glow: ChatInputDictationGlowView
    /// What the glass shows, apart from the glass's own content view.
    private let contentView: UIView
    private let textClip: UIView
    /// The clip's mask while text is out of sight above its top edge: a fade down from the edge (`fadeGradient`), solid
    /// below it (`fadeSolid`); without the fade the gradient is above the clip, out of it.
    private let fadeMask: CALayer
    private let fadeGradient: CAGradientLayer
    private let fadeSolid: CALayer
    private var isFadeMaskInstalled = false
    private var fadeMaskGeneration = 0
    /// Words on their way to the lines the text has been laid out in anew (`reflowText`): in a layer laid over the text
    /// (out of sight meanwhile), moved with it.
    private var reflowGlideLayer: CALayer?
    private var reflowGlideGeneration = 0
    /// "Listening…" until the first words are in, while the voice is heard (`updatePlaceholder`).
    private let placeholder = ComponentView<Empty>()
    private var placeholderLayout: (origin: CGPoint, width: CGFloat, lineHeight: CGFloat)?
    private var placeholderShownText: String?
    /// VoiceOver's element for the text (`accessibilityElements`): it reads everything from the card when asked.
    private lazy var textAccessibilityElement = ChatInputDictationLiveCardTextElement(card: self)
    /// What VoiceOver was last told the card lists, and whether its text was empty then (`updateAccessibilityLayout`).
    private var postedAccessibilityItems: [AccessibilityItem] = []
    private var postedAccessibilityTextEmpty = true
    private let caret: UIView
    /// The field's own Enhance control, without its style menu: it looks the same here as over the input field.
    private let enhanceButton: ChatInputDictationEnhanceView
    /// The field's send button, in its glass (so that the glass carries it as it grows and gives under a finger), in the
    /// column of the composer's own.
    private let textSendButton: ChatInputDictationLiveTextSendButton
    /// The composer's send button, in this view: the field's goes in its column.
    private var sendColumnFrame: CGRect?
    private var isTextSendShown = false
    /// While a drop of the send button's glass brings it.
    private var isTextSendGlassHidden = false
    /// The composer's own "record more" button, which this field covers over a voice draft: here at the end of
    /// Enhance's row, over the send buttons' column. It comes out of the recording's pause button and goes back into it.
    private let recordMoreButton: ChatInputDictationRecordMoreButton
    private var isRecordMoreShown = false
    private var isRecordMoreLaidOut = false
    /// It has come up out of the recording's pause button into its row, before the voice draft is in (when it is shown
    /// there for good); meanwhile it takes no touches.
    private var recordMoreRaised = false
    /// Where it is across while it comes up out of the pause button (the pause button's centre): straight up while the
    /// field is still where it was while recording; it goes over into the send buttons' column as the field moves over
    /// the voice draft's.
    private var recordMorePinnedX: CGFloat?
    /// The recording goes on: it is on its way into the pause button (its centre, in this view), turning back into it.
    private var recordMoreAway: CGPoint?
    private var recordMoreAwayGeneration = 0
    /// With no pause button to turn out of, it comes up out of the field's top edge as a drop of its glass: the field's
    /// glass and the drop, one surface in a glass container of their own while it does (the field's own glass stands
    /// down meanwhile); or it waits to (the field is on its way up out of the input field, on Undo).
    private final class RecordMoreEmergence {
        let container: GlassBackgroundContainerView
        let piece: GlassBackgroundView
        let drop: ChatInputDictationGlassSpring

        init(container: GlassBackgroundContainerView, piece: GlassBackgroundView, drop: ChatInputDictationGlassSpring) {
            self.container = container
            self.piece = piece
            self.drop = drop
        }
    }
    private var recordMoreEmergence: RecordMoreEmergence?
    private var recordMoreAwaitsEmergence = false
    /// It goes down with the field into the input field (its voice draft goes), rather than where it is.
    private var recordMoreLeavesWithField = false
    private static let recordMoreFlightDuration: Double = 0.45

    private var text: ChatInputDictationLiveCardText?
    private var isTextEmpty = true
    private var theme: PresentationTheme?
    private var texts: Texts?
    /// The input field, in this view.
    private var inputFieldFrame: CGRect?
    /// The height of the input field's one row: the field is taller by its accessory panel (a reply) above it.
    private var rowHeight: CGFloat?
    private var font = Font.regular(17.0)
    private var visibleLineCount = 1
    private var maxCornerRadius: CGFloat = 20.0
    private var scrollOffset: CGFloat = 0.0
    /// While it comes up out of the input field, and on its way back into it, a piece of glass outside it is its glass.
    private var isGlassHidden = false
    private var areControlsShown = true
    private var isListening = true
    private var isDismissing = false
    /// Enhance is offered once the recording is over (it waits as a draft), not while it is still being heard.
    private var isEnhanceShown = false
    /// While it goes down into the input field or comes up out of it: animations of its own move it, and its layout
    /// holds.
    private var isMoving = false
    /// The width the text is laid out in while it is laid out as the input field's is (on its way into it).
    private var textWidthOverride: CGFloat?
    /// The width the input field lays its text out in, when the text is to read here as it will there: at most this
    /// wide.
    private var fieldTextWidth: CGFloat?
    /// While the drop it comes out of opens out: the shape it has now (in this view). The text shows only inside it
    /// and the light runs round it, so neither gets ahead of the glass.
    private var riseShape: (frame: CGRect, cornerRadius: CGFloat)?
    /// The width the text was last laid out in.
    private var appliedTextWidth: CGFloat?
    private let riseMask = CAShapeLayer()

    override public init(frame: CGRect) {
        self.fieldView = UIView()
        self.glass = GlassBackgroundView()
        self.glow = ChatInputDictationGlowView()
        self.contentView = UIView()
        self.textClip = UIView()
        self.textClip.clipsToBounds = true
        self.textClip.isUserInteractionEnabled = false
        self.fadeMask = CALayer()
        self.fadeGradient = CAGradientLayer()
        self.fadeSolid = CALayer()
        self.caret = UIView()
        self.caret.isUserInteractionEnabled = false
        self.caret.layer.cornerRadius = 1.0
        self.enhanceButton = ChatInputDictationEnhanceView()
        self.enhanceButton.showsMenu = false
        self.textSendButton = ChatInputDictationLiveTextSendButton()
        self.recordMoreButton = ChatInputDictationRecordMoreButton()

        super.init(frame: frame)

        self.addSubview(self.fieldView)
        self.fieldView.addSubview(self.glass)
        self.glass.contentView.addSubview(self.glow.interiorView)
        self.glass.contentView.addSubview(self.contentView)
        self.contentView.addSubview(self.textClip)
        // The placeholder goes between the text and the caret once it is laid out (`relayout`).
        self.contentView.addSubview(self.caret)
        self.glass.contentView.addSubview(self.textSendButton)
        self.addSubview(self.glow)
        self.addSubview(self.enhanceButton)
        self.recordMoreButton.alpha = 0.0
        self.addSubview(self.recordMoreButton)
        self.recordMoreButton.action = { [weak self] in
            self?.recordMore?()
        }

        self.fadeGradient.colors = [UIColor(white: 0.0, alpha: 0.0).cgColor, UIColor.black.cgColor]
        self.fadeGradient.startPoint = CGPoint(x: 0.5, y: 0.0)
        self.fadeGradient.endPoint = CGPoint(x: 0.5, y: 1.0)
        self.fadeSolid.backgroundColor = UIColor.black.cgColor
        self.fadeMask.addSublayer(self.fadeGradient)
        self.fadeMask.addSublayer(self.fadeSolid)

        // Neither takes the send button's touches, now that it is in the field.
        let tap = UITapGestureRecognizer(target: self, action: #selector(self.fieldTapped(_:)))
        tap.delegate = self
        self.fieldView.addGestureRecognizer(tap)
        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(self.fieldLongPressed(_:)))
        longPress.minimumPressDuration = 0.4
        longPress.delegate = self
        self.fieldView.addGestureRecognizer(longPress)
        self.enhanceButton.enhance = { [weak self] in
            self?.enhance?()
        }
        self.textSendButton.action = { [weak self] in
            self?.sendText?()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override public func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard self.isUserInteractionEnabled, !self.isDismissing else {
            return nil
        }
        if self.isEnhanceVisible, !self.isTextEmpty, let result = self.enhanceButton.hitTest(self.convert(point, to: self.enhanceButton), with: event) {
            return result
        }
        if let result = self.textSendButton.hitTest(self.convert(point, to: self.textSendButton), with: event) {
            return result
        }
        // Not on its way out of the pause button or back into it.
        if self.isRecordMoreVisible, !self.recordMoreRaised, self.recordMoreAway == nil, let result = self.recordMoreButton.hitTest(self.convert(point, to: self.recordMoreButton), with: event) {
            return result
        }
        if self.fieldView.frame.contains(point) {
            return self.fieldView
        }
        return nil
    }

    /// VoiceOver reads what is in sight, top to bottom: Enhance and record more in the row over the field, the text, its
    /// send button. The text is one element: its activation edits it as a tap does, and the tap and the long press (the
    /// language) are its custom actions.
    override public var accessibilityElements: [Any]? {
        get {
            return self.currentAccessibilityItems.map { item -> Any in
                switch item {
                case .enhance:
                    return self.enhanceButton
                case .recordMore:
                    return self.recordMoreButton
                case .text:
                    return self.textAccessibilityElement
                case .send:
                    return self.textSendButton
                }
            }
        }
        set {
        }
    }

    private var currentAccessibilityItems: [AccessibilityItem] {
        guard let texts = self.texts else {
            return []
        }
        let placeholder = ChatInputDictationLiveCard.placeholderText(texts: texts, isListening: self.isListening)
        return ChatInputDictationLiveCard.accessibilityItems(
            isDismissing: self.isDismissing,
            isEnhanceVisible: self.isEnhanceVisible,
            isRecordMoreSettled: self.isRecordMoreVisible && !self.recordMoreRaised && self.recordMoreAway == nil,
            isTextEmpty: self.isTextEmpty,
            hasPlaceholder: !(placeholder ?? "").isEmpty,
            isTextSendShown: self.isTextSendShown && self.sendColumnFrame != nil
        )
    }

    /// VoiceOver is told when what the card lists changes (Enhance, record more or the send button come or go, the text
    /// empties or fills), not on every update: it reads the elements again then. The text element itself reads what it
    /// says from the card each time it is asked.
    private func updateAccessibilityLayout() {
        let items = self.currentAccessibilityItems
        guard items != self.postedAccessibilityItems || self.isTextEmpty != self.postedAccessibilityTextEmpty else {
            return
        }
        self.postedAccessibilityItems = items
        self.postedAccessibilityTextEmpty = self.isTextEmpty
        // Any assistive technology reading the tree (VoiceOver, Switch Control): not only while VoiceOver runs.
        if self.window != nil {
            UIAccessibility.post(notification: .layoutChanged, argument: nil)
        }
    }

    /// The text element's label: the words, or the placeholder while there are none.
    fileprivate var accessibilityTextLabel: String? {
        guard let texts = self.texts else {
            return nil
        }
        return self.isTextEmpty ? ChatInputDictationLiveCard.placeholderText(texts: texts, isListening: self.isListening) : self.text?.string
    }

    fileprivate var accessibilityTextTraits: UIAccessibilityTraits {
        return self.isListening ? [.staticText, .updatesFrequently] : .staticText
    }

    /// The field, on screen as it is now.
    fileprivate var accessibilityTextFrame: CGRect {
        return UIAccessibility.convertToScreenCoordinates(self.fieldView.bounds, in: self.fieldView)
    }

    /// The text's gestures: the tap (it goes into the input field to be edited) once there is text, and the long press
    /// (the language).
    fileprivate var accessibilityTextActions: [UIAccessibilityCustomAction] {
        guard let texts = self.texts else {
            return []
        }
        var actions: [UIAccessibilityCustomAction] = []
        if !self.isTextEmpty {
            actions.append(UIAccessibilityCustomAction(name: texts.edit, actionHandler: { [weak self] _ in
                return self?.accessibilityEditText() ?? false
            }))
        }
        actions.append(UIAccessibilityCustomAction(name: texts.changeLanguage, actionHandler: { [weak self] _ in
            guard let self, !self.isDismissing, let changeLanguage = self.changeLanguage else {
                return false
            }
            changeLanguage(self.fieldView)
            return true
        }))
        return actions
    }

    /// What activating the text does: what a tap on it does.
    fileprivate func accessibilityEditText() -> Bool {
        guard !self.isTextEmpty, !self.isDismissing, let edit = self.edit else {
            return false
        }
        edit(nil)
        return true
    }

    @objc private func fieldTapped(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, !self.isDismissing, !self.isTextEmpty else {
            return
        }
        var index: Int?
        if let text = self.text {
            index = text.characterIndex(at: recognizer.location(in: text.view))
        }
        self.edit?(index)
    }

    @objc private func fieldLongPressed(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began, !self.isDismissing else {
            return
        }
        HapticFeedback().impact(.light)
        self.changeLanguage?(self.fieldView)
    }

    /// The field's glass, in this view.
    public var glassFrame: CGRect {
        return self.fieldView.frame
    }

    /// The field, for the light that crosses it (`ChatInputDictationTextEffect.fieldView`).
    public var lightFieldView: UIView {
        return self.fieldView
    }

    /// How far above the input field it reaches, controls included.
    public var occupiedHeight: CGFloat {
        guard let inputFieldFrame = self.inputFieldFrame else {
            return 0.0
        }
        // With Enhance's row over it once it has one (Enhance, record more): none while the voice is still being heard.
        let controlsHeight = (self.isEnhanceVisible || self.isRecordMoreInRow) ? ChatInputDictationLiveCard.controlsSpacing + ChatInputDictationLiveCard.controlHeight : 0.0
        return inputFieldFrame.minY - (self.fieldView.frame.minY - controlsHeight)
    }

    public func setText(_ text: ChatInputDictationLiveCardText) {
        self.text?.view.removeFromSuperview()
        self.text = text
        self.textClip.addSubview(text.view)
        self.relayout(transition: .immediate)
    }

    /// The owner changed the text (`wordAppeared`: a word more came in).
    public func textUpdated(isEmpty: Bool, wordAppeared: Bool) {
        self.isTextEmpty = isEmpty
        if wordAppeared {
            // The caret holds still while the words come and blinks again in the pauses, as a field's does as one types.
            self.restartCaretBlink(delay: 0.5)
        }
        let previousLineCount = self.visibleLineCount
        self.relayout(transition: chatInputDictationLayoutTransition)
        if self.visibleLineCount != previousLineCount {
            self.heightChanged?()
        }
    }

    public func setLevel(_ level: CGFloat) {
        self.glow.setLevel(level)
        self.textSendButton.setVoiceLevel(level)
    }

    /// The voice has stopped (the recording was stopped or is over): the light calms down; the caret stays.
    public func setListening(_ isListening: Bool) {
        guard self.isListening != isListening else {
            return
        }
        self.isListening = isListening
        self.glow.setListening(isListening)
        // So is the send button's face: the voice's lines while it is heard, the paper plane once it is not.
        self.textSendButton.setVoiceWave(isActive: isListening)
        // The caret is the voice's too: over the voice draft there is none (a tap takes the text into the input field).
        if isListening {
            self.restartCaretBlink(delay: 0.0)
        } else {
            self.caret.layer.removeAnimation(forKey: "blink")
        }
        if !self.isDismissing && !self.isMoving {
            let caretAlpha: CGFloat = isListening ? 1.0 : 0.0
            if self.caret.alpha != caretAlpha {
                let from = CGFloat(self.caret.layer.presentation()?.opacity ?? Float(self.caret.alpha))
                self.caret.alpha = caretAlpha
                self.caret.layer.animateAlpha(from: from, to: caretAlpha, duration: 0.2)
            }
            // "Listening…" is the voice's too: a paused card with no text says nothing.
            self.updatePlaceholder(transition: .animated(duration: 0.2, curve: .easeInOut))
        }
        // The light is the voice's: with the recording stopped it goes, and comes back if it goes on.
        if self.riseShape == nil && !self.isDismissing {
            let alpha: CGFloat = isListening ? 1.0 : 0.0
            for view in [self.glow, self.glow.interiorView] as [UIView] {
                let from = CGFloat(view.layer.presentation()?.opacity ?? Float(view.alpha))
                view.alpha = alpha
                view.layer.animateAlpha(from: from, to: alpha, duration: isListening ? 0.3 : 0.5)
            }
        }
        // An empty card's placeholder comes or goes with the voice.
        self.updateAccessibilityLayout()
    }

    /// `inputFieldFrame` is the input field's, in this view; `fontSize` is the field's text size; `sendColumnFrame` the
    /// composer's send button's, in this view, where the field's own send button may go; `rowHeight` the height of the
    /// field's one row (the field is taller by a reply panel above it), which one line of the card is as tall as.
    public func update(theme: PresentationTheme, texts: Texts, inputFieldFrame: CGRect, fontSize: CGFloat, sendColumnFrame: CGRect?, rowHeight: CGFloat? = nil, sendIcon: UIImage?, sendGlyphColor: UIColor = .white, textWidth: CGFloat? = nil, transition: ContainedViewLayoutTransition) {
        self.sendColumnFrame = sendColumnFrame
        self.fieldTextWidth = textWidth
        self.textSendButton.update(theme: theme, icon: sendIcon, waveColor: sendGlyphColor)
        self.textSendButton.accessibilityText = texts.send
        self.recordMoreButton.accessibilityText = texts.recordMore
        if self.theme !== theme {
            self.caret.backgroundColor = theme.chat.inputPanel.panelControlAccentColor
        }
        self.theme = theme
        self.texts = texts
        self.inputFieldFrame = inputFieldFrame
        self.rowHeight = rowHeight
        self.font = Font.regular(fontSize)
        if self.caret.layer.animation(forKey: "blink") == nil, !self.isDismissing {
            self.restartCaretBlink(delay: 0.0)
        }
        self.relayout(transition: transition)
    }

    private func restartCaretBlink(delay: Double) {
        let layer = self.caret.layer
        layer.removeAnimation(forKey: "blink")
        guard self.isListening else {
            return
        }
        let blink = CAKeyframeAnimation(keyPath: "opacity")
        blink.values = [1.0, 1.0, 0.0, 0.0, 1.0] as [NSNumber]
        blink.keyTimes = [0.0, 0.42, 0.5, 0.92, 1.0] as [NSNumber]
        blink.duration = 1.0
        blink.repeatCount = .infinity
        blink.beginTime = layer.convertTime(CACurrentMediaTime() + delay, from: nil)
        blink.fillMode = .backwards
        blink.isRemovedOnCompletion = false
        layer.add(blink, forKey: "blink")
    }

    /// The text clip's mask for a clip of `size` (it was `fromSize`): fading in from the top edge while some of the text is
    /// out of sight above it (`fades`), on `transition`. The fade comes down into the clip and goes back up out of it (the
    /// mask is there only while it has to be).
    private func updateFadeMask(size: CGSize, fromSize: CGSize, fades: Bool, transition: ContainedViewLayoutTransition) {
        if !fades && !self.isFadeMaskInstalled {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {
            CATransaction.commit()
        }
        let length = min(ChatInputDictationLiveCard.fadeLength, floor(size.height * 0.4))
        if !self.isFadeMaskInstalled {
            // From no fade at all, the clip as it was.
            self.isFadeMaskInstalled = true
            self.fadeMask.frame = CGRect(origin: CGPoint(), size: fromSize)
            self.fadeGradient.frame = CGRect(x: 0.0, y: -length, width: fromSize.width, height: length)
            self.fadeSolid.frame = CGRect(origin: CGPoint(), size: fromSize)
            self.textClip.layer.mask = self.fadeMask
        }
        self.fadeMaskGeneration += 1
        let generation = self.fadeMaskGeneration
        let gradientFrame = CGRect(x: 0.0, y: fades ? 0.0 : -length, width: size.width, height: length)
        let solidTop = max(0.0, gradientFrame.maxY)
        transition.updateFrame(layer: self.fadeMask, frame: CGRect(origin: CGPoint(), size: size))
        transition.updateFrame(layer: self.fadeGradient, frame: gradientFrame)
        transition.updateFrame(layer: self.fadeSolid, frame: CGRect(x: 0.0, y: solidTop, width: size.width, height: max(0.0, size.height - solidTop)), completion: { [weak self] _ in
            guard let self, !fades, self.fadeMaskGeneration == generation, self.isFadeMaskInstalled else {
                return
            }
            self.isFadeMaskInstalled = false
            self.textClip.layer.mask = nil
        })
    }

    private func relayout(transition: ContainedViewLayoutTransition, force: Bool = false) {
        // Whatever changed before it (also while its layout holds).
        defer {
            self.updateAccessibilityLayout()
        }
        guard let theme = self.theme, let texts = self.texts, let inputFieldFrame = self.inputFieldFrame else {
            return
        }
        if self.isMoving && !force {
            return
        }
        let isDark = theme.overallDarkAppearance
        let width = inputFieldFrame.width
        // As wide as the field under it; over a voice draft its send button sits in it, over the composer's, and the
        // text keeps clear of it as the field's does.
        var textRight = ChatInputDictationLiveCard.textRight
        if let sendColumnFrame = self.sendColumnFrame {
            textRight = max(textRight, inputFieldFrame.maxX - sendColumnFrame.minX + 6.0)
        }
        var textWidth = max(40.0, width - ChatInputDictationLiveCard.textLeft - textRight)
        if let fieldTextWidth = self.fieldTextWidth, fieldTextWidth > 40.0 {
            textWidth = min(textWidth, fieldTextWidth)
        }
        if let textWidthOverride = self.textWidthOverride {
            textWidth = textWidthOverride
        }
        let lineStep = ChatInputDictationLiveCard.lineStep

        let oneLineHeight = self.text?.lineHeight ?? lineStep
        let contentHeight = max(oneLineHeight, self.isTextEmpty ? oneLineHeight : (self.text?.height(forWidth: textWidth) ?? oneLineHeight))
        // One line is as tall as the field under it (over a voice draft, its send button in it), with its corners.
        var minHeight = ChatInputDictationLiveCard.minHeight
        var maxCornerRadius = ChatInputDictationLiveCard.maxCornerRadius
        if self.sendColumnFrame != nil {
            minHeight = max(minHeight, self.rowHeight ?? inputFieldFrame.height)
            maxCornerRadius = floor(minHeight * 0.5)
        }
        self.maxCornerRadius = maxCornerRadius
        let verticalInset = floor((minHeight - oneLineHeight) * 0.5)

        // It grows up the chat, a line at a time, up to three lines and a half (as far as there is room above the field).
        let room = inputFieldFrame.minY - ChatInputDictationLiveCard.fieldSpacing - ChatInputDictationLiveCard.controlsSpacing - ChatInputDictationLiveCard.controlHeight - 16.0 - verticalInset * 2.0
        let maxVisibleHeight = max(oneLineHeight, min(oneLineHeight + lineStep * (ChatInputDictationLiveCard.maxVisibleLines - 1.0), oneLineHeight + floor((room - oneLineHeight) / lineStep) * lineStep))
        let visibleHeight = min(contentHeight, maxVisibleHeight)
        self.visibleLineCount = 1 + Int(round((visibleHeight - oneLineHeight) / lineStep))
        let height = max(minHeight, visibleHeight + verticalInset * 2.0)
        let cornerRadius = min(maxCornerRadius, height * 0.5)
        let fieldFrame = CGRect(x: inputFieldFrame.minX, y: inputFieldFrame.minY - ChatInputDictationLiveCard.fieldSpacing - height, width: width, height: height)

        if self.fieldView.bounds.size == .zero {
            self.fieldView.frame = fieldFrame
        } else {
            transition.updateFrame(view: self.fieldView, frame: fieldFrame)
        }
        transition.updateFrame(view: self.glass, frame: CGRect(origin: CGPoint(), size: fieldFrame.size))
        self.glass.update(size: fieldFrame.size, cornerRadius: cornerRadius, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: true, isVisible: !self.isGlassHidden, transition: ComponentTransition(transition))
        if let emergence = self.recordMoreEmergence {
            // The piece standing in for the field's glass goes where the field does.
            emergence.container.frame = self.bounds
            emergence.container.update(size: self.bounds.size, isDark: isDark, transition: .immediate)
            emergence.drop.frame = CGRect(origin: CGPoint(), size: self.bounds.size)
            transition.updateFrame(view: emergence.piece, frame: fieldFrame)
            emergence.piece.update(size: fieldFrame.size, cornerRadius: cornerRadius, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: true, transition: ComponentTransition(transition))
        }
        if self.riseShape == nil {
            self.layoutGlow(fieldFrame: fieldFrame, cornerRadius: cornerRadius, theme: theme, transition: transition)
        }
        transition.updateFrame(view: self.contentView, frame: CGRect(origin: CGPoint(), size: fieldFrame.size))

        let clipFrame = CGRect(x: ChatInputDictationLiveCard.textLeft, y: verticalInset, width: textWidth, height: visibleHeight)
        // The lines change with the width (the send button comes into the corner as the voice goes on, the field widens over
        // its draft, the keyboard goes and the field narrows): over a voice draft its words go to their new lines (see
        // `glideWords`); while the voice is heard (words may come in meanwhile) the text as it was fades into the text as it
        // is, both riding with the field.
        var pendingGlide: (oldImage: UIImage, oldFrames: [CGRect?], clipOrigin: CGPoint)?
        if let appliedTextWidth = self.appliedTextWidth, abs(appliedTextWidth - textWidth) > 0.5, transition.isAnimated, !self.isTextEmpty, self.riseShape == nil, self.textClip.window != nil {
            if !self.isListening, let text = self.text, let oldImage = text.drawnImage() {
                pendingGlide = (oldImage, text.wordFrames().map { $0.map { text.view.convert($0, to: self) } }, self.textClip.convert(CGPoint(), to: self))
            } else if let snapshot = self.textClip.snapshotView(afterScreenUpdates: false) {
                snapshot.isUserInteractionEnabled = false
                snapshot.frame = self.textClip.frame
                self.contentView.insertSubview(snapshot, aboveSubview: self.textClip)
                snapshot.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.24, removeOnCompletion: false, completion: { [weak snapshot] _ in
                    snapshot?.removeFromSuperview()
                })
                self.textClip.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.24)
            }
        }
        self.appliedTextWidth = textWidth
        let previousClipSize = self.textClip.bounds.size
        transition.updateFrame(view: self.textClip, frame: clipFrame)
        // Once the text is taller than the field, the last line stays in sight and the first ones go up under the top edge,
        // fading out there. The text is laid out whole and moved up in the clip (it is not scrolled): it moves on the
        // field's own transition as the field grows, and the field can open up round all of it on its way into the input
        // field (`moveIntoField`).
        let overflow = max(0.0, contentHeight - visibleHeight)
        if let text = self.text {
            let textFrame = CGRect(x: 0.0, y: -overflow, width: textWidth, height: max(visibleHeight, contentHeight))
            text.layout(size: textFrame.size)
            if text.view.bounds.size == .zero || !transition.isAnimated || abs(text.view.bounds.width - textFrame.width) > 0.5 {
                // At once when the lines change with the width: the text as it was fades into the text as it is.
                text.view.layer.removeAnimation(forKey: "position")
                text.view.layer.removeAnimation(forKey: "bounds")
                text.view.frame = textFrame
            } else {
                transition.updateFrame(view: text.view, frame: textFrame)
            }
            self.scrollOffset = overflow
            if let pendingGlide, let newImage = text.drawnImage() {
                let newFrames = text.wordFrames()
                if newFrames.count == pendingGlide.oldFrames.count, !newFrames.isEmpty {
                    // The clip moves on the transition from where it was: the words set off from where they were drawn.
                    let clipOrigin = self.textClip.convert(CGPoint(), to: self)
                    self.glideWords(text: text, oldImage: pendingGlide.oldImage, oldFrames: pendingGlide.oldFrames, newImage: newImage, newFrames: newFrames, startOffset: CGPoint(x: clipOrigin.x - pendingGlide.clipOrigin.x, y: clipOrigin.y - pendingGlide.clipOrigin.y))
                }
            }
        }
        self.updateFadeMask(size: clipFrame.size, fromSize: previousClipSize, fades: overflow > 0.0, transition: transition)

        // The caret after the last word, as in a field being typed into.
        let caretHeight = min(oneLineHeight, ceil(self.font.lineHeight))
        var caretPosition = CGPoint(x: clipFrame.minX + 4.0, y: clipFrame.minY + floor((oneLineHeight - caretHeight) * 0.5))
        if !self.isTextEmpty, let text = self.text {
            let rect = text.endCaretRect
            if !rect.isNull, !rect.isInfinite {
                // In the text's content: the text is scrolled to `overflow`.
                caretPosition = CGPoint(x: clipFrame.minX + min(textWidth, rect.minX + 1.0), y: clipFrame.minY + min(visibleHeight - caretHeight, max(0.0, rect.midY - overflow - caretHeight * 0.5)))
            }
        }
        let caretFrame = CGRect(origin: caretPosition, size: CGSize(width: 2.0, height: caretHeight))
        if self.caret.bounds.size == .zero {
            self.caret.frame = caretFrame
        } else {
            transition.updateFrame(view: self.caret, frame: caretFrame)
        }

        self.placeholderLayout = (CGPoint(x: clipFrame.minX + 7.0, y: verticalInset), textWidth, oneLineHeight)
        self.updatePlaceholder(transition: transition)

        let textColor = theme.chat.inputPanel.primaryTextColor
        let controlsY = fieldFrame.minY - ChatInputDictationLiveCard.controlsSpacing - ChatInputDictationLiveCard.controlHeight
        let _ = textColor
        let _ = isDark
        let enhanceSize = self.enhanceButton.update(theme: theme, texts: ChatInputDictationEnhanceView.Texts(enhance: texts.enhance, enhancing: texts.enhance), canUndo: false, transition: transition)
        self.enhanceButton.isHidden = !self.isEnhanceAvailable
        self.enhanceButton.isUserInteractionEnabled = !self.isTextEmpty
        if !self.isEnhanceUnfolding {
            transition.updateAlpha(layer: self.enhanceButton.layer, alpha: self.isEnhanceVisible ? 1.0 : 0.0)
        }
        let enhanceFrame = CGRect(origin: CGPoint(x: fieldFrame.minX, y: controlsY), size: enhanceSize)
        if self.enhanceButton.bounds.size == .zero {
            self.enhanceButton.frame = enhanceFrame
        } else {
            transition.updateFrame(view: self.enhanceButton, frame: enhanceFrame)
        }

        // The field's send button, in its top trailing corner, in the column of the composer's and as far from the
        // field's edge as that one is from its own field's. In the field's glass, so laid out in the field.
        let showsTextSend = self.isTextSendShown && !self.isTextEmpty && self.sendColumnFrame != nil && !self.isDismissing
        if let sendColumnFrame = self.sendColumnFrame {
            let side = sendColumnFrame.height
            let edgeInset = max(0.0, inputFieldFrame.maxY - sendColumnFrame.maxY)
            let sendFrame = CGRect(x: sendColumnFrame.minX - fieldFrame.minX, y: edgeInset, width: sendColumnFrame.width, height: side)
            if self.textSendButton.bounds.size == .zero {
                self.textSendButton.frame = sendFrame
            } else {
                transition.updateFrame(view: self.textSendButton, frame: sendFrame)
            }
        }
        self.textSendButton.setState(isShown: showsTextSend, isGlassHidden: self.isTextSendGlassHidden, isDark: isDark, transition: transition)

        // Record more: at the end of Enhance's row, in the send buttons' column (as the composer's stands over its send
        // button), moving with the field; where the pause button is while it takes its place or goes back into it.
        let recordMoreSize = self.recordMoreButton.update(theme: theme)
        if let sendColumnFrame = self.sendColumnFrame, !self.recordMoreLeavesWithField {
            let center = self.recordMoreAway ?? CGPoint(x: self.recordMorePinnedX ?? sendColumnFrame.midX, y: controlsY + ChatInputDictationLiveCard.controlHeight * 0.5)
            let layer = self.recordMoreButton.layer
            self.recordMoreButton.bounds = CGRect(origin: CGPoint(), size: recordMoreSize)
            if !self.isRecordMoreLaidOut {
                self.isRecordMoreLaidOut = true
                layer.position = center
            } else if layer.position != center {
                // A move of its own adds to a flight under way (both are additive).
                let previous = layer.position
                layer.position = center
                if transition.isAnimated {
                    transition.animatePositionAdditive(layer: layer, offset: CGPoint(x: previous.x - center.x, y: previous.y - center.y))
                }
            }
        }
        self.updateRecordMoreVisibility(animated: transition.isAnimated || self.animatesRecordMoreVisibility)
    }

    /// The light round a field at `fieldFrame` (in this view), and its inside, in the field's glass, filling the field.
    private func layoutGlow(fieldFrame: CGRect, cornerRadius: CGFloat, theme: PresentationTheme, transition: ContainedViewLayoutTransition) {
        let glowFrame = ChatInputDictationGlowView.frame(fieldFrame: fieldFrame)
        transition.updateFrame(view: self.glow, frame: glowFrame)
        transition.updateFrame(view: self.glow.interiorView, frame: CGRect(origin: CGPoint(), size: fieldFrame.size))
        self.glow.update(size: glowFrame.size, cornerRadius: cornerRadius, accentColor: theme.chat.inputPanel.panelControlAccentColor, isDark: theme.overallDarkAppearance, transition: transition)
    }

    /// The placeholder before the first word, on the first line (`placeholderLayout`: its top leading corner in the field,
    /// how wide it may be, the line's height): shown while the text is empty and the voice is heard (or the models still
    /// download), keeping the text it had as it fades out.
    private func updatePlaceholder(transition: ContainedViewLayoutTransition) {
        guard let theme = self.theme, let texts = self.texts, let layout = self.placeholderLayout else {
            return
        }
        let text = ChatInputDictationLiveCard.placeholderText(texts: texts, isListening: self.isListening)
        if let text {
            self.placeholderShownText = text
        }
        let size = self.placeholder.update(
            transition: .immediate,
            component: AnyComponent(MultilineTextComponent(
                text: .plain(NSAttributedString(string: self.placeholderShownText ?? texts.listening, font: self.font, textColor: theme.chat.inputPanel.inputPlaceholderColor))
            )),
            environment: {},
            containerSize: CGSize(width: layout.width, height: layout.lineHeight)
        )
        guard let placeholderView = self.placeholder.view else {
            return
        }
        if placeholderView.superview == nil {
            placeholderView.isUserInteractionEnabled = false
            self.contentView.insertSubview(placeholderView, belowSubview: self.caret)
        }
        placeholderView.frame = CGRect(origin: CGPoint(x: layout.origin.x, y: layout.origin.y + floor((layout.lineHeight - size.height) * 0.5)), size: CGSize(width: min(layout.width, size.width), height: size.height))
        transition.updateAlpha(layer: placeholderView.layer, alpha: self.isTextEmpty && text != nil ? 1.0 : 0.0)
    }

    /// Record more in its row (over a voice draft), which the field's height then counts.
    private var isRecordMoreInRow: Bool {
        return self.areControlsShown && self.isRecordMoreShown && self.sendColumnFrame != nil && !self.isDismissing && self.isRecordMoreLaidOut
    }

    private var isRecordMoreVisible: Bool {
        if self.recordMoreLeavesWithField {
            return true
        }
        if self.recordMoreAwaitsEmergence {
            return false
        }
        if self.recordMoreEmergence != nil {
            // There, its glass out of sight: the drop is its glass until it is in its place.
            return self.sendColumnFrame != nil && !self.isDismissing && self.isRecordMoreLaidOut
        }
        if self.recordMoreRaised || self.recordMoreAway != nil {
            return self.sendColumnFrame != nil && !self.isDismissing && self.isRecordMoreLaidOut
        }
        return self.isRecordMoreInRow
    }

    /// Record more is in sight (in its row, or on its way to it).
    public var isRecordMoreInSight: Bool {
        return self.isRecordMoreDisplayed && self.recordMoreButton.window != nil
    }
    private var isRecordMoreDisplayed = false
    /// While `setRecordMoreShown` lays it out: whether it comes or goes animated.
    private var animatesRecordMoreVisibility = false

    private func updateRecordMoreVisibility(animated: Bool) {
        defer {
            self.updateAccessibilityLayout()
        }
        let isVisible = self.isRecordMoreVisible
        guard self.isRecordMoreDisplayed != isVisible else {
            return
        }
        self.isRecordMoreDisplayed = isVisible
        let layer = self.recordMoreButton.layer
        let from = CGFloat(layer.presentation()?.opacity ?? layer.opacity)
        self.recordMoreButton.alpha = isVisible ? 1.0 : 0.0
        guard animated else {
            layer.removeAnimation(forKey: "opacity")
            return
        }
        if isVisible {
            // It pops up where it is, as the composer's does.
            layer.animateAlpha(from: from, to: 1.0, duration: 0.2)
            layer.animateSpring(from: 0.3 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.5, damping: 88.0)
        } else {
            layer.animateAlpha(from: from, to: 0.0, duration: 0.18)
            layer.animateScale(from: 1.0, to: 0.3, duration: 0.2)
        }
    }

    /// Over a voice draft the recording can go on: the button for it is at the end of Enhance's row. Shown animated (with
    /// no pause button it turned out of) it comes up out of the field's top edge as a drop of its glass; `emergesLater`:
    /// it does so once the field has come up out of the input field (`finishSplit`).
    public func setRecordMoreShown(_ isShown: Bool, animated: Bool, emergesLater: Bool = false) {
        if !isShown {
            self.recordMoreAwaitsEmergence = false
            self.cancelRecordMoreEmergence()
        }
        if isShown, emergesLater, !self.isRecordMoreShown, !self.recordMoreRaised {
            self.isRecordMoreShown = true
            self.recordMoreAwaitsEmergence = true
            if !self.isMoving {
                self.relayout(transition: .immediate)
            }
            return
        }
        if isShown, animated, !self.isRecordMoreShown, !self.recordMoreRaised, !self.isMoving {
            self.isRecordMoreShown = true
            self.recordMoreAwaitsEmergence = true
            self.relayout(transition: .immediate)
            self.emergeAwaitedRecordMore(attempt: 0)
            // What it covers of the chat grows by Enhance's row (the chat's fade goes with it).
            self.heightChanged?()
            return
        }
        if isShown, self.recordMoreRaised {
            // Already up out of the pause button: from here on it is in its row for good.
            self.recordMoreRaised = false
            self.isRecordMoreShown = true
            self.updateRecordMoreVisibility(animated: animated)
            if animated {
                self.heightChanged?()
            }
            return
        }
        if !isShown, self.recordMoreRaised || self.recordMorePinnedX != nil {
            self.recordMoreRaised = false
            self.recordMorePinnedX = nil
            if !self.isRecordMoreShown {
                // It was only on its way up out of the pause button: it goes.
                if !self.isMoving {
                    self.animatesRecordMoreVisibility = animated
                    self.relayout(transition: .immediate)
                    self.animatesRecordMoreVisibility = false
                }
                return
            }
        }
        guard self.isRecordMoreShown != isShown else {
            return
        }
        self.isRecordMoreShown = isShown
        if self.isMoving {
            return
        }
        self.animatesRecordMoreVisibility = animated
        self.relayout(transition: .immediate)
        self.animatesRecordMoreVisibility = false
        if animated {
            // What it covers of the chat grows or shrinks by Enhance's row (the chat's fade goes with it).
            self.heightChanged?()
        }
    }

    /// Record more waits to come up out of the field: it does now (or as soon as the field has settled where it is going,
    /// so that the piece of glass standing in for the field's is where the field's own is).
    private func emergeAwaitedRecordMore(attempt: Int) {
        guard self.recordMoreAwaitsEmergence, self.recordMoreEmergence == nil else {
            return
        }
        let isFieldSettled = (self.fieldView.layer.animationKeys() ?? []).isEmpty && (self.glass.layer.animationKeys() ?? []).isEmpty
        if !isFieldSettled && attempt < 8 {
            Queue.mainQueue().after(0.06, { [weak self] in
                self?.emergeAwaitedRecordMore(attempt: attempt + 1)
            })
            return
        }
        self.recordMoreAwaitsEmergence = false
        if !self.startRecordMoreEmergence() {
            // No glass to come out of: it pops up where it is.
            self.updateRecordMoreVisibility(animated: self.window != nil)
        }
    }

    private func startRecordMoreEmergence() -> Bool {
        guard let theme = self.theme, self.recordMoreEmergence == nil, !self.isMoving, !self.isDismissing, self.riseShape == nil, !self.isGlassHidden, self.window != nil, self.isRecordMoreShown, self.areControlsShown, let center = self.recordMoreRowCenter else {
            return false
        }
        let isDark = theme.overallDarkAppearance
        let fieldFrame = self.fieldView.frame
        guard fieldFrame.width > 0.0, fieldFrame.height > 0.0 else {
            return false
        }
        // Close enough to be one surface only while the drop is still coming out: it is apart from the field once it is
        // up (6 points over it).
        let container = GlassBackgroundContainerView(spacing: 3.0)
        container.isUserInteractionEnabled = false
        container.frame = self.bounds
        container.update(size: self.bounds.size, isDark: isDark, transition: .immediate)
        self.insertSubview(container, belowSubview: self.fieldView)
        let piece = GlassBackgroundView()
        piece.isUserInteractionEnabled = false
        piece.frame = fieldFrame
        piece.update(size: fieldFrame.size, cornerRadius: self.glassCornerRadius, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: true, transition: .immediate)
        container.contentView.addSubview(piece)
        let drop = ChatInputDictationGlassSpring(theme: theme, maxCornerRadius: 20.0)
        drop.frame = CGRect(origin: CGPoint(), size: self.bounds.size)
        container.contentView.addSubview(drop)
        let emergence = RecordMoreEmergence(container: container, piece: piece, drop: drop)
        self.recordMoreEmergence = emergence
        self.isGlassHidden = true
        self.updateGlassVisibility()
        // The button is in its place from the start, its glass and glyph out of sight.
        self.recordMoreButton.prepareForEmergence()
        self.recordMoreButton.layer.removeAllAnimations()
        self.recordMoreButton.layer.position = center
        self.updateRecordMoreVisibility(animated: false)

        // It swells out of the field's top edge in the send buttons' column, stretches up, pulls away and rounds into
        // the button's glass; the bottom edge comes last, so the two are joined a moment. Its glyph comes into focus as
        // it rounds.
        let side: CGFloat = 40.0
        let start = CGRect(x: center.x - 9.0, y: fieldFrame.minY + 1.0, width: 18.0, height: 10.0)
        drop.run(from: start, to: { [weak self] drop in
            guard let self, let center = self.recordMoreRowCenter else {
                return drop.glassFrame
            }
            return CGRect(x: center.x - side * 0.5, y: center.y - side * 0.5, width: side, height: side)
        }, springs: [
            ChatInputDictationGlassSpring.Spring(response: 0.34, damping: 0.88, delay: 0.02),
            ChatInputDictationGlassSpring.Spring(response: 0.27, damping: 0.84),
            ChatInputDictationGlassSpring.Spring(response: 0.34, damping: 0.88, delay: 0.02),
            ChatInputDictationGlassSpring.Spring(response: 0.36, damping: 0.92, delay: 0.05)
        ], completed: { [weak self] _ in
            self?.finishRecordMoreEmergence()
        })
        Queue.mainQueue().after(0.17, { [weak self, weak emergence] in
            guard let self, let emergence, self.recordMoreEmergence === emergence else {
                return
            }
            self.recordMoreButton.revealGlyph()
        })
        // Close enough is there: the last half point of a spring is not worth waiting for.
        Queue.mainQueue().after(0.42, { [weak self, weak emergence] in
            guard let self, let emergence, self.recordMoreEmergence === emergence else {
                return
            }
            self.finishRecordMoreEmergence()
        })
        return true
    }

    /// The drop is where the button is: the button's own glass takes over, its glyph coming into focus, and the field's
    /// own glass is back.
    private func finishRecordMoreEmergence() {
        guard let emergence = self.recordMoreEmergence else {
            return
        }
        self.recordMoreEmergence = nil
        emergence.drop.stop()
        self.isGlassHidden = false
        self.updateGlassVisibility()
        self.recordMoreButton.showGlass()
        self.recordMoreButton.revealGlyph()
        self.updateRecordMoreVisibility(animated: false)
        emergence.container.removeFromSuperview()
    }

    /// Something else happens to the field: the drop goes and the field's own glass is back at once.
    private func cancelRecordMoreEmergence() {
        guard let emergence = self.recordMoreEmergence else {
            return
        }
        self.recordMoreEmergence = nil
        emergence.drop.stop()
        emergence.container.removeFromSuperview()
        self.isGlassHidden = false
        self.updateGlassVisibility()
        self.recordMoreButton.resetAppearance()
        self.updateAccessibilityLayout()
    }

    /// The locked recording's pause button (`frame`, in this view) goes as the recording pauses: record more takes its
    /// place at once, as that very button (the same glass circle and bars), and comes straight up out of it into its row,
    /// over the field's corner, turning into itself on the way. Its owner keeps the field where it was while recording
    /// only until the voice draft is in the composer, then moves it over the draft's field at once with the composer's
    /// change (`releaseRecordMorePin()`): quick off the mark, it is up out of the way as the field's send button comes over.
    public func raiseRecordMore(from frame: CGRect) {
        guard !self.isDismissing, !self.isMoving, self.sendColumnFrame != nil, self.isRecordMoreLaidOut else {
            return
        }
        self.recordMoreAwaitsEmergence = false
        self.cancelRecordMoreEmergence()
        let from = CGPoint(x: frame.midX, y: frame.midY)
        self.recordMoreAway = nil
        self.recordMoreAwayGeneration += 1
        self.recordMoreRaised = true
        self.recordMorePinnedX = from.x
        guard let target = self.recordMoreRowCenter else {
            return
        }
        let layer = self.recordMoreButton.layer
        layer.removeAllAnimations()
        layer.position = target
        self.recordMoreButton.glyph.setProgress(0.0)
        // At once, as the pause button is, and up out of its place.
        self.updateRecordMoreVisibility(animated: false)
        self.animateRecordMoreFlight(from: from, to: target, rising: true)
        self.recordMoreButton.glyph.animate(to: 1.0, duration: ChatInputDictationLiveCard.recordMoreFlightDuration)
    }

    /// The field moves over the voice draft's: record more goes over into the send buttons' column with it, in the same
    /// layout.
    public func releaseRecordMorePin() {
        self.recordMorePinnedX = nil
    }

    /// Where the voice draft's send once stands over the card (the user, 2026-11-26): over record more in its row,
    /// centred on it, as far above it as record more is above the field's glass. In this view; nil before the card has
    /// its send column.
    public func sendOnceFrame(size: CGSize) -> CGRect? {
        guard let center = self.recordMoreRowCenter else {
            return nil
        }
        let recordMoreHeight = self.recordMoreButton.bounds.height > 0.0 ? self.recordMoreButton.bounds.height : ChatInputDictationLiveCard.controlHeight
        let recordMoreTop = center.y - recordMoreHeight * 0.5
        let gap = self.fieldView.frame.minY - (center.y + recordMoreHeight * 0.5)
        return CGRect(x: center.x - size.width * 0.5, y: recordMoreTop - gap - size.height, width: size.width, height: size.height)
    }

    /// Where record more is in its row (at the end of Enhance's), over the field as it is laid out.
    private var recordMoreRowCenter: CGPoint? {
        guard let sendColumnFrame = self.sendColumnFrame else {
            return nil
        }
        let controlsY = self.fieldView.frame.minY - ChatInputDictationLiveCard.controlsSpacing - ChatInputDictationLiveCard.controlHeight
        return CGPoint(x: self.recordMorePinnedX ?? sendColumnFrame.midX, y: controlsY + ChatInputDictationLiveCard.controlHeight * 0.5)
    }

    /// The recording goes on: record more goes back into its pause button (`frame`, in this view), turning back into it,
    /// and is gone once there, when `completion` hands over to the real one. False when it is not in sight to go.
    public func flyRecordMoreAway(to frame: CGRect, completion: @escaping () -> Void) -> Bool {
        if self.recordMoreEmergence != nil {
            // Still coming up out of the field: it is there at once, then goes.
            self.finishRecordMoreEmergence()
        }
        self.recordMoreAwaitsEmergence = false
        guard self.isRecordMoreDisplayed, !self.isDismissing, !self.isMoving, self.recordMoreButton.window != nil, self.sendColumnFrame != nil else {
            return false
        }
        let layer = self.recordMoreButton.layer
        let from = layer.presentation()?.position ?? layer.position
        let to = CGPoint(x: frame.midX, y: frame.midY)
        self.recordMoreRaised = false
        self.recordMorePinnedX = nil
        self.recordMoreAway = to
        self.recordMoreAwayGeneration += 1
        let generation = self.recordMoreAwayGeneration
        self.isRecordMoreShown = false
        layer.removeAllAnimations()
        self.recordMoreButton.alpha = 1.0
        layer.position = to
        self.animateRecordMoreFlight(from: from, to: to, rising: false)
        self.recordMoreButton.glyph.animate(to: 0.0, duration: ChatInputDictationLiveCard.recordMoreFlightDuration)
        // Its row goes (the chat's fade comes down with it).
        self.heightChanged?()
        Queue.mainQueue().after(ChatInputDictationLiveCard.recordMoreFlightDuration, { [weak self] in
            guard let self, self.recordMoreAwayGeneration == generation, self.recordMoreAway != nil else {
                return
            }
            // There: the real pause button takes over, and this one goes at once.
            completion()
            self.recordMoreAway = nil
            let layer = self.recordMoreButton.layer
            layer.removeAllAnimations()
            self.isRecordMoreDisplayed = false
            self.recordMoreButton.alpha = 0.0
            if let center = self.recordMoreRowCenter {
                layer.position = center
            }
            self.recordMoreButton.glyph.setProgress(1.0)
            self.updateAccessibilityLayout()
        })
        // It is no longer an element while it flies.
        self.updateAccessibilityLayout()
        return true
    }

    /// Between the pause button and its own place: sideways on the islands' curve; up out of the pause button quickly
    /// (the field widens under it as the voice draft comes in), down into it late (the field narrows out of its way).
    private func animateRecordMoreFlight(from: CGPoint, to: CGPoint, rising: Bool) {
        let layer = self.recordMoreButton.layer
        let duration = ChatInputDictationLiveCard.recordMoreFlightDuration
        let curves: [(String, CGFloat, CAMediaTimingFunction)] = [
            ("position.x", from.x - to.x, CAMediaTimingFunction(controlPoints: 0.25, 0.2, 0.15, 1.0)),
            ("position.y", from.y - to.y, rising ? CAMediaTimingFunction(controlPoints: 0.2, 0.75, 0.3, 1.0) : CAMediaTimingFunction(controlPoints: 0.55, 0.0, 0.25, 1.0))
        ]
        for (keyPath, offset, curve) in curves {
            guard abs(offset) > 0.1 else {
                continue
            }
            let animation = CABasicAnimation(keyPath: keyPath)
            animation.fromValue = offset as NSNumber
            animation.toValue = 0.0 as NSNumber
            animation.isAdditive = true
            animation.duration = duration
            animation.timingFunction = curve
            animation.fillMode = .both
            layer.add(animation, forKey: "recordMoreFlight." + keyPath)
        }
    }

    private var isEnhanceVisible: Bool {
        return self.areControlsShown && self.isEnhanceAvailable && self.isEnhanceShown
    }
    /// While Enhance unfolds out of a drop of glass (`ChatInputDictationEnhanceDrop`), which is its glass meanwhile.
    private var isEnhanceUnfolding = false

    /// Enhance is offered (the recording is over) or not (it goes on). `byDrop`: it is to unfold out of a drop of glass
    /// the owner brings (`revealEnhance()`, then `finishEnhance()`); otherwise it grows out of the field's corner.
    public func setEnhanceShown(_ isShown: Bool, animated: Bool, byDrop: Bool = false) {
        guard self.isEnhanceShown != isShown else {
            return
        }
        self.isEnhanceShown = isShown
        if self.isMoving || self.isDismissing {
            self.updateAccessibilityLayout()
            return
        }
        if isShown && byDrop {
            self.isEnhanceUnfolding = true
            self.relayout(transition: .immediate)
            self.enhanceButton.prepareForUnfold()
            // What it covers of the chat grows by Enhance (the chat's fade goes up with it).
            self.heightChanged?()
            return
        }
        self.relayout(transition: animated ? .animated(duration: 0.2, curve: .easeInOut) : .immediate)
        if isShown && animated && self.isEnhanceVisible {
            self.enhanceButton.animateIn()
        }
        if animated {
            self.heightChanged?()
        }
    }

    /// Where Enhance's glass is, in `view`.
    public func enhanceGlassFrame(in view: UIView) -> CGRect {
        return self.enhanceButton.convert(self.enhanceButton.glassFrame, to: view)
    }

    /// The drop spreads out into Enhance's shape: its content comes into focus on it.
    public func revealEnhance() {
        self.enhanceButton.revealContent()
    }

    /// The drop has settled: Enhance's own glass is there.
    public func finishEnhance() {
        self.isEnhanceUnfolding = false
        self.enhanceButton.finishUnfold()
    }

    /// Where the field's send button is, in this view.
    public var textSendFrame: CGRect {
        return self.textSendButton.convert(self.textSendButton.bounds, to: self)
    }

    /// The field's send button comes in; `byDrop`: a drop of the composer's send button brings its glass, and only its
    /// glyph shows until `textSendLanded()`.
    public func showTextSend(byDrop: Bool, animated: Bool = true) {
        guard !self.isTextSendShown else {
            return
        }
        self.isTextSendShown = true
        self.isTextSendGlassHidden = byDrop
        self.textSendButton.setVoiceWave(isActive: self.isListening)
        self.relayout(transition: .immediate, force: true)
        if !byDrop {
            if animated {
                self.textSendButton.appearAsWhenTyping()
            } else {
                self.textSendButton.showIcon()
            }
        }
    }

    /// The drop has settled where the button is: its glass and its glyph take over.
    public func textSendLanded(from point: CGPoint?) {
        guard self.isTextSendGlassHidden else {
            return
        }
        self.isTextSendGlassHidden = false
        self.relayout(transition: .immediate)
        self.textSendButton.revealIcon()
        if let point, let superview = self.textSendButton.superview {
            // It goes on from where the drop let go (`point` is in this view; it is in the field's glass), swelling into
            // its size.
            let layer = self.textSendButton.layer
            layer.animateSpring(from: NSValue(cgPoint: self.convert(point, to: superview)), to: NSValue(cgPoint: layer.position), keyPath: "position", duration: 0.5, damping: 134.0)
            layer.animateSpring(from: 0.7 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.5, damping: 134.0)
        }
    }

    public func hideTextSend(animated: Bool = true) {
        guard self.isTextSendShown else {
            return
        }
        self.isTextSendShown = false
        self.isTextSendGlassHidden = false
        self.relayout(transition: animated ? .animated(duration: 0.2, curve: .easeInOut) : .immediate)
    }

    private func updateGlassVisibility() {
        guard let theme = self.theme else {
            return
        }
        let size = self.fieldView.bounds.size
        self.glass.update(size: size, cornerRadius: min(self.maxCornerRadius, size.height * 0.5), isDark: theme.overallDarkAppearance, tintColor: .init(kind: .panel), isInteractive: true, isVisible: !self.isGlassHidden, transition: .immediate)
    }

    /// It comes up out of the input field as a drop of the field's glass (`ChatInputDictationLiveDrop`), which is its
    /// glass meanwhile: its own is hidden, and nothing in it is shown yet.
    public func prepareForRise() {
        self.recordMoreAwaitsEmergence = false
        self.cancelRecordMoreEmergence()
        self.isGlassHidden = true
        self.areControlsShown = false
        self.contentView.alpha = 0.0
        self.glow.alpha = 0.0
        self.relayout(transition: .immediate)
        self.updateGlassVisibility()
    }

    /// The drop opens out: the text comes into focus on it, the light sets off from the field's bottom edge, and the
    /// controls grow out of its top.
    public func revealContent(showsText: Bool = true) {
        let contentLayer = self.contentView.layer
        if showsText {
            self.contentView.alpha = 1.0
            contentLayer.animateAlpha(from: 0.0, to: 1.0, duration: 0.24)
            contentLayer.animateScale(from: 0.92, to: 1.0, duration: 0.4)
            chatInputDictationAnimateBlur(layer: contentLayer, from: 6.0, to: 0.0, duration: 0.32)
        }
        if self.isListening {
            self.glow.alpha = 1.0
            self.glow.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
        }

        self.areControlsShown = true
        self.relayout(transition: chatInputDictationLayoutTransition)
        let fieldFrame = self.fieldView.frame
        self.glow.start(origin: self.convert(CGPoint(x: fieldFrame.midX, y: fieldFrame.maxY), to: self.glow))
    }

    /// The drop it comes out of has moved: the text and the light follow its shape (`frame` in this view).
    public func followRise(frame: CGRect, cornerRadius: CGFloat) {
        guard let theme = self.theme else {
            return
        }
        self.riseShape = (frame, cornerRadius)
        let fieldFrame = self.fieldView.frame
        let local = frame.offsetBy(dx: -fieldFrame.minX, dy: -fieldFrame.minY)
        self.riseMask.path = UIBezierPath(roundedRect: local, cornerRadius: cornerRadius).cgPath
        if self.fieldView.layer.mask !== self.riseMask {
            self.fieldView.layer.mask = self.riseMask
        }
        self.layoutGlow(fieldFrame: frame, cornerRadius: cornerRadius, theme: theme, transition: .immediate)
        // The light's inside belongs in the field's glass, where the drop is now.
        var interiorFrame = self.glow.interiorView.frame
        interiorFrame.origin = local.origin
        self.glow.interiorView.frame = interiorFrame
    }

    /// The drop has settled into its shape: from here on its own glass is there.
    public func finishRise() {
        self.riseShape = nil
        self.fieldView.layer.mask = nil
        self.isGlassHidden = false
        self.updateGlassVisibility()
        self.relayout(transition: .immediate)
    }

    // MARK: - Into the input field and out of it

    /// The corner radius its glass has.
    public var glassCornerRadius: CGFloat {
        return min(self.maxCornerRadius, self.fieldView.bounds.height * 0.5)
    }

    /// The width the text's lines are laid out in (nil without text).
    public var textLineWidth: CGFloat? {
        return self.isTextEmpty ? nil : self.text?.lineWidth
    }

    /// The text is taller than the field: its first lines are scrolled out of sight.
    public var isTextScrolled: Bool {
        return self.scrollOffset > 0.5
    }

    /// Where the text's first (or last) character that is not a space is drawn, in `view`.
    public func textCharacterFrame(last: Bool, in view: UIView) -> CGRect? {
        guard !self.isTextEmpty, let text = self.text, let index = chatInputDictationVisibleCharacterIndex(text.string as NSString, last: last), let rect = text.characterRect(at: index) else {
            return nil
        }
        return text.view.convert(rect, to: view)
    }

    /// Where Enhance is, in `view`; nil when it is not shown.
    public func enhanceFrame(in view: UIView) -> CGRect? {
        guard self.isEnhanceAvailable, self.isEnhanceShown, self.areControlsShown, !self.isDismissing else {
            return nil
        }
        return self.convert(self.enhanceButton.frame, to: view)
    }

    /// Where its send button is, in `view`; nil when it is not shown.
    public func textSendFrame(in view: UIView) -> CGRect? {
        guard self.isTextSendShown, !self.isTextEmpty, self.sendColumnFrame != nil else {
            return nil
        }
        return self.textSendButton.convert(self.textSendButton.bounds, to: view)
    }

    /// It is about to go down into the input field: its own glass goes (a piece of the field's carries it from here),
    /// the light and the caret go, it takes no touches and its layout holds.
    public func beginMerge() {
        self.recordMoreAwaitsEmergence = false
        self.cancelRecordMoreEmergence()
        // Record more goes down with the field (its voice draft goes), rather than vanishing where it is.
        self.recordMoreLeavesWithField = self.isRecordMoreDisplayed
        // A layout change still on its way (the text just changed) is done at once: the move goes from where it ends.
        self.settleLayoutAnimations()
        self.isDismissing = true
        self.isMoving = true
        self.isUserInteractionEnabled = false
        self.isGlassHidden = true
        self.updateGlassVisibility()
        // Its text leaves its glass (the piece carries it from here): on the way down it opens up past the glass's edges,
        // to all of it.
        self.takeContentOutOfGlass()
        self.glow.setListening(false)
        for view in [self.glow, self.glow.interiorView] as [UIView] {
            let from = CGFloat(view.layer.presentation()?.opacity ?? view.layer.opacity)
            view.alpha = 0.0
            view.layer.animateAlpha(from: from, to: 0.0, duration: 0.2)
        }
        self.caret.layer.removeAnimation(forKey: "blink")
        self.caret.alpha = 0.0
        // Going: nothing on it is an element any more.
        self.updateAccessibilityLayout()
    }

    /// While a piece of the input field's glass is its glass (on its way into the input field and out of it), what it shows
    /// is over its own glass rather than in it, so that it can be taller than the glass: the two lay out alike (the glass
    /// fills the field).
    private func takeContentOutOfGlass() {
        if self.contentView.superview !== self.fieldView {
            self.fieldView.addSubview(self.contentView)
        }
    }

    private func putContentBackInGlass() {
        if self.contentView.superview !== self.glass.contentView {
            self.glass.contentView.insertSubview(self.contentView, aboveSubview: self.glow.interiorView)
        }
    }

    /// The clip opens up (or closes in) to `rect` (in this view, where the text is seen once the field has moved by
    /// `offset`), as far across as it is, on `transition`; the text stays where it is in the field, so that what is out of
    /// sight above comes into sight (or goes out of it) at the edges as they move. With `fades` the top edge fades the
    /// text, as while it is written out.
    private func moveTextClip(to rect: CGRect, offset: CGPoint, fades: Bool, transition: ContainedViewLayoutTransition) {
        guard let text = self.text else {
            return
        }
        let inField = rect.offsetBy(dx: -self.fieldView.frame.minX - offset.x, dy: -self.fieldView.frame.minY - offset.y)
        let clip = self.textClip.frame
        let target = CGRect(x: clip.minX, y: inField.minY, width: clip.width, height: max(1.0, inField.height))
        let textFrame = text.view.frame.offsetBy(dx: clip.minX - target.minX, dy: clip.minY - target.minY)
        transition.updateFrame(view: self.textClip, frame: target)
        transition.updateFrame(view: text.view, frame: textFrame)
        if let glide = self.reflowGlideLayer {
            // Its words on their way to their lines stay over it.
            transition.updateFrame(layer: glide, frame: textFrame)
        }
        self.updateFadeMask(size: target.size, fromSize: clip.size, fades: fades, transition: transition)
    }

    /// The other way (out of the input field): the clip, laid out where it is going, sets off from `rect` (in this view,
    /// where the input field shows the text while this field is still `offset` away from its place), as far across as it
    /// is, unfaded, and closes in to its place on `transition`, the text staying where it is in the field. Returns where
    /// the clip sets off from, in the field.
    private func animateTextClip(from rect: CGRect, offset: CGPoint, transition: ContainedViewLayoutTransition) -> CGRect? {
        guard let text = self.text, transition.isAnimated else {
            return nil
        }
        let inField = rect.offsetBy(dx: -self.fieldView.frame.minX - offset.x, dy: -self.fieldView.frame.minY - offset.y)
        let clip = self.textClip.frame
        let start = CGRect(x: clip.minX, y: inField.minY, width: clip.width, height: max(1.0, inField.height))
        transition.animateFrame(layer: self.textClip.layer, from: start)
        transition.animateFrame(layer: text.view.layer, from: text.view.frame.offsetBy(dx: clip.minX - start.minX, dy: clip.minY - start.minY))
        if self.isFadeMaskInstalled {
            // The fade comes down into the clip from above it as the first lines go up under the edge.
            let length = self.fadeGradient.frame.height
            transition.animateFrame(layer: self.fadeMask, from: CGRect(origin: CGPoint(), size: start.size))
            transition.animateFrame(layer: self.fadeGradient, from: CGRect(x: 0.0, y: -length, width: start.width, height: length))
            transition.animateFrame(layer: self.fadeSolid, from: CGRect(origin: CGPoint(), size: start.size))
        }
        return start
    }

    /// Lays the text out in lines `lineWidth` wide (the input field's), so that it reads here as it is going to read
    /// there; its first line (its last, when it is scrolled) keeps its place, and a copy of the text as it was fades out
    /// over it, so that the words flow into their new lines.
    public func reflowText(lineWidth: CGFloat) {
        guard let text = self.text, let current = text.lineWidth, abs(current - lineWidth) > 0.5 else {
            return
        }
        let anchorIsLast = self.isTextScrolled
        let before = self.textCharacterFrame(last: anchorIsLast, in: self)
        // Where each word is now (in this view) and how the text draws it: the words go from there to their new lines.
        let oldImage = text.drawnImage()
        let oldFrames = text.wordFrames().map { $0.map { text.view.convert($0, to: self) } }
        let snapshot = self.textClip.snapshotView(afterScreenUpdates: false)
        let snapshotFrame = self.textClip.convert(self.textClip.bounds, to: self)
        self.textWidthOverride = self.textClip.bounds.width + (lineWidth - current)
        self.relayout(transition: .immediate, force: true)
        if let before, let after = self.textCharacterFrame(last: anchorIsLast, in: self) {
            self.fieldView.frame = self.fieldView.frame.offsetBy(dx: 0.0, dy: before.minY - after.minY)
        }
        if let oldImage, let newImage = text.drawnImage(), text.view.window != nil {
            let newFrames = text.wordFrames()
            if newFrames.count == oldFrames.count, !newFrames.isEmpty {
                self.glideWords(text: text, oldImage: oldImage, oldFrames: oldFrames, newImage: newImage, newFrames: newFrames)
                return
            }
        }
        if let snapshot {
            snapshot.isUserInteractionEnabled = false
            snapshot.frame = self.convert(snapshotFrame, to: self.fieldView)
            self.fieldView.addSubview(snapshot)
            snapshot.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak snapshot] _ in
                snapshot?.removeFromSuperview()
            })
            self.textClip.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
        }
    }

    /// The words of the text, laid out anew in other lines (`reflowText`), go from where they were (`oldFrames`, in this
    /// view) to their places (`newFrames`, in the text's own coordinates): along their line, or with all of it, they
    /// glide; one going over to another line leaves its line the way the words flow and comes into the other from its
    /// far side (as when the trim handles cut words). Copies of them do, in a layer laid over the text, which is out of
    /// sight until they are there.
    private func glideWords(text: ChatInputDictationLiveCardText, oldImage: UIImage, oldFrames: [CGRect?], newImage: UIImage, newFrames: [CGRect?], startOffset: CGPoint = CGPoint()) {
        self.reflowGlideLayer?.removeFromSuperlayer()
        let container = CALayer()
        container.frame = text.view.frame
        self.textClip.layer.addSublayer(container)
        self.reflowGlideLayer = container
        func makeCopy(_ image: UIImage, _ rect: CGRect) -> CALayer {
            let layer = CALayer()
            layer.contents = image.cgImage
            layer.contentsScale = image.scale
            layer.contentsRect = CGRect(x: rect.minX / image.size.width, y: rect.minY / image.size.height, width: rect.width / image.size.width, height: rect.height / image.size.height)
            layer.frame = rect
            container.addSublayer(layer)
            return layer
        }
        let transition = chatInputDictationLayoutTransition
        let lineHeight = text.lineHeight
        let flowDistance: CGFloat = 26.0
        for index in 0 ..< newFrames.count {
            guard let newRect = newFrames[index] else {
                continue
            }
            guard let oldFrame = oldFrames[index] else {
                let layer = makeCopy(newImage, newRect)
                layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.26)
                continue
            }
            // `startOffset`: how far the clip is from where it was drawn as the transition starts (it moves on it).
            let oldRect = self.convert(oldFrame, to: text.view).offsetBy(dx: startOffset.x, dy: startOffset.y)
            let dx = newRect.midX - oldRect.midX
            let dy = newRect.midY - oldRect.midY
            if abs(dy) > lineHeight * 0.5 && abs(dx) > 40.0 {
                let direction: CGFloat = dx > 0.0 ? 1.0 : -1.0
                let outgoing = makeCopy(oldImage, oldRect)
                outgoing.opacity = 0.0
                outgoing.animatePosition(from: CGPoint(), to: CGPoint(x: -direction * flowDistance, y: 0.0), duration: 0.3, removeOnCompletion: false, additive: true)
                outgoing.animateAlpha(from: 1.0, to: 0.0, duration: 0.22)
                let incoming = makeCopy(newImage, newRect)
                incoming.animateAlpha(from: 0.0, to: 1.0, duration: 0.26, delay: 0.06)
                transition.animatePositionAdditive(layer: incoming, offset: CGPoint(x: direction * flowDistance, y: 0.0))
            } else {
                let layer = makeCopy(newImage, newRect)
                if abs(dx) > 0.5 || abs(dy) > 0.5 {
                    transition.animatePositionAdditive(layer: layer, offset: CGPoint(x: -dx, y: -dy))
                }
            }
        }
        text.view.alpha = 0.0
        self.reflowGlideGeneration += 1
        let generation = self.reflowGlideGeneration
        Queue.mainQueue().after(0.46, { [weak self, weak container] in
            guard let self, self.reflowGlideGeneration == generation else {
                return
            }
            // There: the text itself, the same, takes over from its words.
            self.text?.view.alpha = 1.0
            container?.removeFromSuperlayer()
            self.reflowGlideLayer = nil
        })
    }

    /// Goes down into the input field on `transition`: the field (its text) by `offset`, Enhance by `enhanceOffset`, fading
    /// as the field's own control takes over from it (without one, Enhance just fades where it is). The send button goes
    /// down with the field (it is in its glass), out of focus as it fades (the input field has its own). `revealing`: where
    /// the input field shows its text (in this view), which the text opens up to on the way, from the three lines and a
    /// half it showed here to all of it there, the lines that were out of sight above coming down into sight.
    public func moveIntoField(offset: CGPoint, enhanceOffset: CGPoint?, revealing: CGRect? = nil, transition: ContainedViewLayoutTransition) {
        if let revealing {
            self.moveTextClip(to: revealing, offset: offset, fades: false, transition: transition)
        }
        transition.animatePositionAdditive(layer: self.fieldView.layer, offset: CGPoint(), to: offset, removeOnCompletion: false)
        // The light round the field goes with it while it fades, so that it never runs round a place the field has left.
        transition.animatePositionAdditive(layer: self.glow.layer, offset: CGPoint(), to: offset, removeOnCompletion: false)
        let sendLayer = self.textSendButton.layer
        sendLayer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false)
        sendLayer.animateScale(from: 1.0, to: 0.6, duration: 0.24, removeOnCompletion: false)
        chatInputDictationAnimateBlur(layer: sendLayer, from: 0.0, to: 4.0, duration: 0.2)
        // Record more goes down with the field, its glass going as glass does and its glyph out of focus (its voice draft
        // goes too).
        if self.recordMoreLeavesWithField {
            let recordMoreLayer = self.recordMoreButton.layer
            transition.animatePositionAdditive(layer: recordMoreLayer, offset: CGPoint(), to: offset, removeOnCompletion: false)
            recordMoreLayer.animateScale(from: 1.0, to: 0.7, duration: 0.3, removeOnCompletion: false)
            self.recordMoreButton.disappear(transition: .animated(duration: 0.25, curve: .easeInOut))
        }
        let enhanceLayer = self.enhanceButton.layer
        // From what it shows now: while the voice is still recorded there is no Enhance, and it must not flash up.
        let enhanceAlpha = CGFloat(enhanceLayer.presentation()?.opacity ?? enhanceLayer.opacity)
        if let enhanceOffset {
            transition.animatePositionAdditive(layer: enhanceLayer, offset: CGPoint(), to: enhanceOffset, removeOnCompletion: false)
            enhanceLayer.animateAlpha(from: enhanceAlpha, to: 0.0, duration: 0.14, removeOnCompletion: false)
        } else if enhanceAlpha > 0.0 {
            enhanceLayer.animateAlpha(from: enhanceAlpha, to: 0.0, duration: 0.2, removeOnCompletion: false)
            enhanceLayer.animateScale(from: 1.0, to: 0.8, duration: 0.25, removeOnCompletion: false)
        }
    }

    /// Its text fades over `duration` (the input field's own takes its place).
    public func fadeText(duration: Double) {
        let layer = self.contentView.layer
        layer.animateAlpha(from: CGFloat(layer.presentation()?.opacity ?? layer.opacity), to: 0.0, duration: duration, removeOnCompletion: false)
    }

    /// It is about to come up out of the input field (Undo): laid out where it goes, its glass hidden (a piece of the
    /// field's brings it), its text, its send button and Enhance shown, the caret not yet, its layout holding.
    public func prepareForSplit() {
        self.cancelRecordMoreEmergence()
        // The text was just put in (its lines growing the field on a spring): it is laid out at once instead, the move
        // starts from there.
        self.settleLayoutAnimations()
        self.isMoving = true
        self.isGlassHidden = true
        self.areControlsShown = true
        // Over its glass on the way up (it starts out as tall as the input field shows the text).
        self.takeContentOutOfGlass()
        self.contentView.alpha = 1.0
        for view in [self.glow, self.glow.interiorView] as [UIView] {
            view.alpha = 0.0
        }
        // No caret over a voice draft, not even fading (it was a new card's, which starts out listening).
        self.caret.layer.removeAllAnimations()
        self.caret.alpha = 0.0
        self.relayout(transition: .immediate, force: true)
        // Nor "Listening…", which a new card shows until its text is in: its fade would show on the way up.
        self.placeholder.view?.layer.removeAnimation(forKey: "opacity")
        self.updateGlassVisibility()
    }

    /// Comes up out of the input field on `transition`: the field (its text) from `offset` away, under `textSnapshot`
    /// (the input field's text as it was drawn there, framed in this view), which fades into it on the way (dissolving
    /// into it when it is another text: `dissolvesText`); its send button with it, coming into focus; Enhance from
    /// `enhanceOffset` away (where the field's control was), coming into focus as that control fades. The text starts
    /// out as tall as the input field showed it (`textSnapshot`'s frame) and closes in to its three lines and a half on
    /// the way, the first lines going up under the top edge as it does.
    public func moveOutOfField(offset: CGPoint, textSnapshot: UIView?, dissolvesText: Bool, enhanceOffset: CGPoint?, transition: ContainedViewLayoutTransition) {
        var clipStart: CGRect?
        if let textSnapshot, transition.isAnimated {
            clipStart = self.animateTextClip(from: textSnapshot.frame, offset: offset, transition: transition)
        }
        // With the clip closing in, the text fades in by itself: the field's copy is in the clip with it.
        let textLayer: CALayer = (clipStart != nil ? self.text?.view.layer : nil) ?? self.textClip.layer
        if let textSnapshot {
            // In the field where the field sets off from, so that it rides along.
            let frame = textSnapshot.frame
            textSnapshot.isUserInteractionEnabled = false
            let inField = CGRect(origin: CGPoint(x: frame.minX - self.fieldView.frame.minX - offset.x, y: frame.minY - self.fieldView.frame.minY - offset.y), size: frame.size)
            if let clipStart {
                // In the clip, so that it goes under the top edge as the clip closes in; where it is in the field as the
                // clip moves (as the text does).
                let clip = self.textClip.frame
                textSnapshot.frame = inField.offsetBy(dx: -clip.minX, dy: -clip.minY)
                self.textClip.addSubview(textSnapshot)
                transition.animateFrame(layer: textSnapshot.layer, from: inField.offsetBy(dx: -clipStart.minX, dy: -clipStart.minY))
            } else {
                textSnapshot.frame = inField
                self.fieldView.addSubview(textSnapshot)
            }
            if dissolvesText {
                // The rewritten text goes out of focus as it fades and the voice's comes into focus a moment later, so
                // that the two are never both legible in one place.
                textSnapshot.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak textSnapshot] _ in
                    textSnapshot?.removeFromSuperview()
                })
                chatInputDictationAnimateBlur(layer: textSnapshot.layer, from: 0.0, to: 8.0, duration: 0.2)
                textLayer.animateAlpha(from: 0.0, to: 1.0, duration: 0.28, delay: 0.08)
                chatInputDictationAnimateBlur(layer: textLayer, from: 8.0, to: 0.0, duration: 0.32, delay: 0.08)
            } else {
                textSnapshot.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.22, removeOnCompletion: false, completion: { [weak textSnapshot] _ in
                    textSnapshot?.removeFromSuperview()
                })
                textLayer.animateAlpha(from: 0.0, to: 1.0, duration: 0.22)
            }
        }
        transition.animatePositionAdditive(layer: self.fieldView.layer, offset: offset)
        // Its send button comes up with it (it is in its glass) and comes into focus in its corner once it is out of the
        // field.
        let sendLayer = self.textSendButton.layer
        sendLayer.animateAlpha(from: 0.0, to: 1.0, duration: 0.24, delay: 0.16)
        sendLayer.animateScale(from: 0.6, to: 1.0, duration: 0.34, delay: 0.16)
        chatInputDictationAnimateBlur(layer: sendLayer, from: 4.0, to: 0.0, duration: 0.26, delay: 0.16)
        // Record more comes back with the voice draft, once the field is out.
        if self.isRecordMoreDisplayed {
            let recordMoreLayer = self.recordMoreButton.layer
            recordMoreLayer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2, delay: 0.2, timingFunction: CAMediaTimingFunctionName.linear.rawValue)
            recordMoreLayer.animateSpring(from: 0.3 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.5, delay: 0.2, damping: 88.0)
        }
        if let enhanceOffset {
            transition.animatePositionAdditive(layer: self.enhanceButton.layer, offset: enhanceOffset)
            self.enhanceButton.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.22)
        }
    }

    private func settleLayoutAnimations() {
        var views: [UIView] = [self.fieldView, self.glass, self.contentView, self.textClip, self.caret, self.enhanceButton, self.textSendButton, self.glow]
        if let placeholderView = self.placeholder.view {
            views.append(placeholderView)
        }
        for view in views {
            view.layer.removeAnimation(forKey: "position")
            view.layer.removeAnimation(forKey: "bounds")
        }
        if let textView = self.text?.view {
            textView.layer.removeAnimation(forKey: "position")
            textView.layer.removeAnimation(forKey: "bounds")
        }
    }

    /// It is in its place: its own glass takes over from the piece that brought it, and the caret is back.
    public func finishSplit() {
        self.isMoving = false
        self.isGlassHidden = false
        self.putContentBackInGlass()
        self.caret.alpha = self.isListening ? 1.0 : 0.0
        self.restartCaretBlink(delay: 0.0)
        self.relayout(transition: .immediate)
        self.updateGlassVisibility()
        // Out of the input field: record more comes up out of it in turn.
        self.emergeAwaitedRecordMore(attempt: 0)
    }

    /// It goes (the voice was sent or thrown away): the glass dematerializes as the text and the controls fade.
    public func animateOut(completion: @escaping () -> Void) {
        self.recordMoreAwaitsEmergence = false
        self.cancelRecordMoreEmergence()
        self.isDismissing = true
        self.isUserInteractionEnabled = false
        self.isGlassHidden = true
        self.areControlsShown = false
        self.glow.setListening(false)
        self.caret.layer.removeAnimation(forKey: "blink")
        for view in [self.contentView, self.glow] as [UIView] {
            view.layer.animateAlpha(from: CGFloat(view.layer.presentation()?.opacity ?? view.layer.opacity), to: 0.0, duration: 0.2, removeOnCompletion: false)
        }
        for view in [self.fieldView, self.enhanceButton] as [UIView] {
            view.layer.animateScale(from: 1.0, to: 0.94, duration: 0.3, removeOnCompletion: false)
            view.layer.animatePosition(from: CGPoint(), to: CGPoint(x: 0.0, y: 8.0), duration: 0.3, removeOnCompletion: false, additive: true)
        }
        self.relayout(transition: .animated(duration: 0.3, curve: .easeInOut))
        Queue.mainQueue().after(0.4, {
            completion()
        })
    }
}

extension ChatInputDictationLiveCard: UIGestureRecognizerDelegate {
    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // The send button is in the field: a tap on it sends (it does not take the text into the input field), and
        // holding it does not ask for another language.
        if let view = touch.view, view.isDescendant(of: self.textSendButton) {
            return false
        }
        return true
    }
}

/// The live field's send button: the accent circle and paper plane of the composer's, drawn in the field's glass (no
/// glass of its own: it would be an island in the field's). While the voice is heard the plane gives way to the voice's
/// lines, as the composer's send button's does while dictating (`ChatInputDictationSendWaveView`).
final class ChatInputDictationLiveTextSendButton: UIView {
    var action: (() -> Void)?

    private let glass: UIView
    /// Its light, as the composer's send button has (tinted glass, drawn: real glass shows nothing in the field's).
    private let glassHighlightLayer: TintedGlassHighlightLayer
    private let iconView: UIImageView
    private let button: HighlightTrackingButton
    private var theme: PresentationTheme?
    private var isShown = false
    /// The voice's lines, over the glyph (hidden meanwhile), while the voice is heard and as they go back into it.
    private var waveView: ChatInputDictationSendWaveView?
    private var isWaveActive = false
    private var isWaveSettling = false
    private var waveColor: UIColor = .white

    override init(frame: CGRect) {
        self.glass = UIView()
        self.glass.isUserInteractionEnabled = false
        self.glassHighlightLayer = TintedGlassHighlightLayer()
        self.glass.layer.addSublayer(self.glassHighlightLayer)
        self.iconView = UIImageView()
        self.iconView.isUserInteractionEnabled = false
        self.button = HighlightTrackingButton()

        super.init(frame: frame)

        self.addSubview(self.glass)
        self.addSubview(self.iconView)
        self.addSubview(self.button)
        self.iconView.alpha = 0.0
        self.button.addTarget(self, action: #selector(self.pressed), for: .touchUpInside)
        self.button.highligthedChanged = { [weak self] highlighted in
            guard let self else {
                return
            }
            let transition: ContainedViewLayoutTransition = highlighted ? .immediate : .animated(duration: 0.2, curve: .easeInOut)
            transition.updateAlpha(layer: self.iconView.layer, alpha: highlighted ? 0.6 : (self.isShown ? 1.0 : 0.0))
            if let waveView = self.waveView {
                transition.updateAlpha(layer: waveView.layer, alpha: highlighted ? 0.6 : 1.0)
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard self.isShown, self.bounds.insetBy(dx: -4.0, dy: -4.0).contains(point) else {
            return nil
        }
        return self.button
    }

    func update(theme: PresentationTheme, icon: UIImage?, waveColor: UIColor) {
        self.theme = theme
        self.waveColor = waveColor
        if self.iconView.image !== icon {
            self.iconView.image = icon
        }
    }

    func setState(isShown: Bool, isGlassHidden: Bool, isDark: Bool, transition: ContainedViewLayoutTransition) {
        guard let theme = self.theme else {
            return
        }
        let wasShowingGlyph = self.isShowingGlyph
        let size = self.bounds.size
        self.glass.frame = CGRect(origin: CGPoint(), size: size)
        let isGlassVisible = isShown && !isGlassHidden
        self.glass.backgroundColor = theme.chat.inputPanel.actionControlFillColor
        self.glass.layer.cornerRadius = size.height * 0.5
        self.glass.isHidden = !isGlassVisible
        self.glassHighlightLayer.frame = CGRect(origin: CGPoint(), size: size)
        self.glassHighlightLayer.update(size: size, transition: .immediate)
        let iconSize = self.iconView.image?.size ?? CGSize()
        self.iconView.frame = CGRect(origin: CGPoint(x: floor((size.width - iconSize.width) * 0.5), y: floor((size.height - iconSize.height) * 0.5)), size: iconSize)
        self.button.frame = CGRect(origin: CGPoint(), size: size)
        if self.isShown != isShown {
            self.isShown = isShown
            if isShown {
                // Back (its text was gone for a moment): the glyph with it.
                if self.iconView.alpha < 1.0 && self.iconView.layer.animationKeys()?.isEmpty ?? true {
                    self.iconView.alpha = 1.0
                    self.iconView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                }
            } else {
                transition.updateAlpha(layer: self.iconView.layer, alpha: 0.0)
            }
        }
        self.updateWave(startsOnGlyph: wasShowingGlyph)
    }

    /// The paper plane is in sight (not the voice's lines).
    private var isShowingGlyph: Bool {
        return self.isShown && self.waveView == nil && !self.iconView.isHidden && self.iconView.alpha > 0.5
    }

    /// While the voice is heard its lines stand in for the paper plane (the plane comes back each time it falls silent),
    /// and draw back into it for good once it is no longer heard.
    func setVoiceWave(isActive: Bool) {
        guard self.isWaveActive != isActive else {
            return
        }
        let wasShowingGlyph = self.isShowingGlyph
        self.isWaveActive = isActive
        self.updateWave(startsOnGlyph: wasShowingGlyph)
    }

    func setVoiceLevel(_ level: CGFloat) {
        self.waveView?.setLevel(level)
    }

    /// `startsOnGlyph`: the plane is in sight, and the lines come out of it only once the voice is heard (the recording
    /// goes on after a pause); otherwise they grow in at once (the button comes in as the first words do).
    private func updateWave(startsOnGlyph: Bool) {
        if self.isWaveActive && self.isShown {
            let waveView: ChatInputDictationSendWaveView
            if let current = self.waveView {
                waveView = current
            } else {
                waveView = ChatInputDictationSendWaveView()
                self.insertSubview(waveView, belowSubview: self.button)
                self.waveView = waveView
                let size = self.bounds.size
                waveView.frame = CGRect(origin: CGPoint(), size: size)
                waveView.update(size: size, color: self.waveColor, icon: self.iconView.image, iconCenter: CGPoint(x: self.iconView.frame.midX, y: self.iconView.frame.midY))
                if startsOnGlyph {
                    waveView.startOnGlyph()
                }
            }
            self.isWaveSettling = false
            waveView.setListening(true)
            self.iconView.isHidden = true
        } else if let waveView = self.waveView, !self.isWaveActive, !self.isWaveSettling {
            // The lines go back into the paper plane, which then is the button's own again, the same image in the same
            // place.
            self.isWaveSettling = true
            waveView.settle(completion: { [weak self, weak waveView] in
                guard let self, let waveView, self.waveView === waveView, self.isWaveSettling else {
                    return
                }
                self.isWaveSettling = false
                self.waveView = nil
                waveView.removeFromSuperview()
                self.iconView.isHidden = false
            })
        }
        if let waveView = self.waveView {
            let size = self.bounds.size
            waveView.isHidden = !self.isShown
            waveView.frame = CGRect(origin: CGPoint(), size: size)
            waveView.update(size: size, color: self.waveColor, icon: self.iconView.image, iconCenter: CGPoint(x: self.iconView.frame.midX, y: self.iconView.frame.midY))
        }
    }

    /// The glyph is there at once.
    func showIcon() {
        self.iconView.layer.removeAllAnimations()
        self.iconView.alpha = 1.0
    }

    /// It comes in where it is as the composer's send button does once the first letter is typed: it fades in out of a
    /// blur while its paper plane flies in from below and to the left (the voice's lines grow in instead while it is
    /// heard).
    func appearAsWhenTyping() {
        self.iconView.layer.removeAllAnimations()
        self.iconView.alpha = 1.0
        self.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
        chatInputDictationAnimateBlur(layer: self.layer, from: 4.0, to: 0.0, duration: 0.18)
        ContainedViewLayoutTransition.animated(duration: 0.4, curve: .spring).animatePositionAdditive(layer: self.iconView.layer, offset: CGPoint(x: -22.0, y: 18.0))
    }

    /// The glyph comes into focus.
    func revealIcon() {
        self.iconView.alpha = 1.0
        self.iconView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
        self.iconView.layer.animateSpring(from: 0.4 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.5, damping: 80.0)
        chatInputDictationAnimateBlur(layer: self.iconView.layer, from: 5.0, to: 0.0, duration: 0.3)
    }

    /// VoiceOver's name for it.
    var accessibilityText: String? {
        get {
            return self.button.accessibilityLabel
        }
        set {
            self.button.accessibilityLabel = newValue
        }
    }

    @objc private func pressed() {
        self.action?()
    }
}

/// The live field's text as VoiceOver reads it (`ChatInputDictationLiveCard.accessibilityElements`): what it says, how,
/// where it is and its actions come from the card each time they are read (the words come in, the card moves);
/// activating it does what a tap on it does.
private final class ChatInputDictationLiveCardTextElement: UIAccessibilityElement {
    private weak var card: ChatInputDictationLiveCard?

    init(card: ChatInputDictationLiveCard) {
        self.card = card
        super.init(accessibilityContainer: card)
    }

    override var accessibilityLabel: String? {
        get {
            return self.card?.accessibilityTextLabel
        }
        set {
        }
    }

    override var accessibilityTraits: UIAccessibilityTraits {
        get {
            return self.card?.accessibilityTextTraits ?? .staticText
        }
        set {
        }
    }

    override var accessibilityFrame: CGRect {
        get {
            return self.card?.accessibilityTextFrame ?? .zero
        }
        set {
        }
    }

    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get {
            return self.card?.accessibilityTextActions
        }
        set {
        }
    }

    override func accessibilityActivate() -> Bool {
        return self.card?.accessibilityEditText() ?? false
    }
}

/// The curve the dictation's islands move and resize on: a critically damped spring's (a soft start, a long soft landing,
/// never past its place), as a cubic curve (within 1% of the spring). Core Animation, UIKit's glass morph and the
/// components draw a cubic curve alike; springs differ between them (the glass's ignores the mass), so on a spring the
/// text ran ahead of the glass's edge, buttons lagged behind it and the glass bounced.
public let chatInputDictationIslandCurve: ContainedViewLayoutTransitionCurve = .custom(0.25, 0.2, 0.15, 1.0)

/// How the second field goes down into the input field and comes up out of it, the input field's own change with it.
public let chatInputDictationMoveTransition: ContainedViewLayoutTransition = .animated(duration: 0.55, curve: chatInputDictationIslandCurve)

/// How the second field grows and shrinks with its text (and everything in it with it).
public let chatInputDictationLayoutTransition: ContainedViewLayoutTransition = .animated(duration: 0.45, curve: chatInputDictationIslandCurve)

/// `transition` for glass and components. A custom spring is carried over as the same spring (mass folded into its
/// stiffness and damping: the glass's spring has a mass of one); a cubic curve maps as it is.
public func chatInputDictationComponentTransition(_ transition: ContainedViewLayoutTransition) -> ComponentTransition {
    if case let .animated(duration, curve) = transition, case let .customSpring(mass, stiffness, damping, _) = curve, mass > 0.0 {
        return ComponentTransition(animation: .curve(duration: duration, curve: .bounce(stiffness: stiffness / mass, damping: damping / mass)))
    }
    return ComponentTransition(transition)
}

/// The index of the first (or last) character of `text` that is not a space or a line break.
public func chatInputDictationVisibleCharacterIndex(_ text: NSString, last: Bool) -> Int? {
    let whitespace = CharacterSet.whitespacesAndNewlines
    let indices: [Int] = last ? Array((0 ..< text.length).reversed()) : Array(0 ..< text.length)
    for index in indices {
        if let scalar = UnicodeScalar(text.character(at: index)), whitespace.contains(scalar) {
            continue
        }
        return index
    }
    return nil
}
