import Foundation
import UIKit
import Display
import ComponentFlow
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import TelegramNotices
import AccountContext
import ChatPresentationInterfaceState
import ChatInputDictation
import TextFormat
import GlassBackgroundComponent
import AlertComponent
import PremiumAlertController

/// "Always use in this chat" (the AI Editor's switch): a message sent in the chat is rewritten with the saved parameters
/// first, with a light going through the field and the plane in flight on the send button.
extension ChatTextInputPanelDictation {
    /// How far on its way a sheen is when a send tap sets it off (just coming into the field: `ChatInputDictationSheen`
    /// starts its fronts outside it).
    private static let sendSheenLeadIn: Double = 0.3
    /// How long the light takes to go out at the end of a rewrite on send.
    private static let sendLightFadeDuration: Double = 0.6
    /// How long before its text is at rest a message rewritten on send goes, and how long the light goes on after that,
    /// the chat taking about that long to start moving the bubble.
    private static let sendAheadOfSettle: Double = 0.1
    private static let sendLightFadeTail: Double = 0.2
    /// How long the words of a text rewritten on send take to come in, however many there are.
    private static let sendRevealDuration: Double = 0.7

    /// The chat's saved parameters changed, or were read when the chat opened (`isInitial`).
    func alwaysAISettingsUpdated(_ settings: TextProcessingAlwaysUseSettings?, isInitial: Bool) {
        let isFirst = !self.hasReceivedAlwaysAISettings
        self.hasReceivedAlwaysAISettings = true
        if self.alwaysAISettings == settings && !isFirst {
            return
        }
        if !isInitial, self.alwaysAISettings?.mode == nil, settings?.mode != nil {
            // Just turned on (in the AI Editor): the note over the send button says so, every time, as turning it
            // off does.
            self.hasCheckedAlwaysAIHint = false
            self.isAlwaysAIHintRequested = true
        } else if settings?.mode == nil {
            self.isAlwaysAIHintRequested = false
        }
        self.alwaysAISettings = settings
        if settings?.mode == nil {
            self.cancelAISend()
        } else {
            // The first rewrite should not wait for the light's shaders.
            prewarmChatInputDictationGlow()
        }
        self.panel?.requestLayout(transition: isFirst ? .immediate : .animated(duration: 0.4, curve: .spring))
    }

    /// Whether a send here is rewritten first: the chat has parameters that change the text, and the composer holds a
    /// new text message (not an edit, a voice draft or rich content the AI request cannot carry).
    private func rewritesOnSend(interfaceState: ChatPresentationInterfaceState) -> Bool {
        guard let panel = self.panel, panel.isAIEnabled, self.alwaysAISettings?.mode != nil, let richTextInputNode = panel.richTextInputNode else {
            return false
        }
        if richTextInputNode.usesNativeRichTextEngine {
            return false
        }
        if interfaceState.interfaceState.editMessage != nil || interfaceState.interfaceState.mediaDraftState != nil {
            return false
        }
        return true
    }

    /// The send button's face in a chat that rewrites what is sent: sparkles at rest, the plane in flight with the
    /// light round its edge while a message is being rewritten.
    func updateSendButtonFace(interfaceState: ChatPresentationInterfaceState) {
        guard let panel = self.panel else {
            return
        }
        let sendButtons = panel.sendActionButtons
        let bounds = sendButtons.sendContainerNode.bounds
        let glyphColor = chatInputDictationSendGlyphColor(theme: interfaceState.theme)

        // The flight keeps the button while it lasts (and while it lands or departs).
        if let flight = self.sendFlight {
            flight.frame = bounds
            // The button's own capsule (its background, inset in the container).
            let background = sendButtons.sendButtonBackgroundView
            let buttonFrame = CGRect(x: background.center.x - background.bounds.width * 0.5, y: background.center.y - background.bounds.height * 0.5, width: background.bounds.width, height: background.bounds.height)
            let tint = chatInputDictationSheenColors(accentColor: interfaceState.theme.chat.inputPanel.panelControlAccentColor, isDark: interfaceState.theme.overallDarkAppearance, forText: false).lead
            flight.update(size: bounds.size, color: glyphColor, tint: tint, icon: sendButtons.sendButton.imageNode.image, iconCenter: CGPoint(x: bounds.midX, y: bounds.midY), buttonFrame: buttonFrame)
        }

        let isShown = self.rewritesOnSend(interfaceState: interfaceState) && !self.isDictationOnSendButton && self.sendFlight == nil
        if !isShown && self.sendSparkles == nil {
            return
        }
        let sparkles: ChatInputDictationSendSparklesView
        if let current = self.sendSparkles {
            sparkles = current
        } else {
            sparkles = ChatInputDictationSendSparklesView()
            self.sendSparkles = sparkles
            sendButtons.sendContainerNode.view.addSubview(sparkles)
        }
        sparkles.frame = bounds
        sparkles.update(size: bounds.size, color: glyphColor, glyphCenter: CGPoint(x: bounds.midX, y: bounds.midY))
        // Only on a button that is showing (not into one fading out after a send).
        sparkles.setShown(isShown, animated: !sendButtons.sendContainerNode.alpha.isZero)
        self.showAlwaysAIHintIfNeeded(interfaceState: interfaceState, isShown: isShown)
    }

    /// A tap on send in a chat that rewrites what is sent: the plane takes off in the send button with a light running
    /// round its edge, the light goes through the field's glass and letters, the new text comes in, and the message
    /// goes with the plane. Returns true when handled; false lets the
    /// message go as it is.
    func rewriteAndSendIfNeeded() -> Bool {
        self.dismissAlwaysAINotice()
        if self.isSendingRewritten {
            return false
        }
        if self.aiSend != nil {
            // Already on its way: it goes once rewritten.
            return true
        }
        guard let panel = self.panel, let context = panel.context, let interfaceState = panel.presentationInterfaceState, self.rewritesOnSend(interfaceState: interfaceState), let mode = self.alwaysAISettings?.mode, let fieldFrame = self.lastFieldFrame else {
            return false
        }
        let state = panel.inputTextState
        let plainText = state.content.plainText
        if plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return false
        }
        if let bypass = self.aiSendBypassPlainText {
            self.aiSendBypassPlainText = nil
            if bypass == plainText {
                // The rewrite failed for this very text: the second tap sends it as it is.
                return false
            }
        }

        // An Enhance control left from dictation goes: the button shows this rewrite.
        if self.enhance != nil {
            self.stopTyping()
            self.dismissEnhance()
        }
        let aiSend = AISend(originalPlainText: plainText)
        self.aiSend = aiSend
        self.isRewritingToSend = true
        let _ = self.makeGlowIfNeeded(fieldFrame: fieldFrame, cornerRadius: self.lastCornerRadius, theme: interfaceState.theme)

        let sendButtons = panel.sendActionButtons
        if self.sendFlight == nil {
            let flight = ChatInputDictationSendFlightView()
            self.sendFlight = flight
            sendButtons.sendContainerNode.view.addSubview(flight)
            sendButtons.sendIconHidden = true
        }
        self.updateSendButtonFace(interfaceState: interfaceState)
        self.sendFlight?.start()

        self.haptic.impact(.light)
        // The sheens run through the glass from the tap on, until the message goes.
        self.startSendRewriteLight(plainText: plainText)

        let entities = generateChatInputTextEntities(state.inputText)
        let request = context.engine.messages.composeAIMessage(text: .plain(text: plainText, entities: entities), mode: mode)
        |> mapError { error -> RewriteError in
            switch error {
            case .nonPremiumFlood:
                return .limitExceeded
            case .generic:
                return .generic
            }
        }
        |> map { result -> (String, [MessageTextEntity]) in
            switch result.text {
            case let .plain(text, entities):
                return (text, entities)
            case let .rich(instantPage):
                return (instantPage.plainText, [])
            case .empty:
                return ("", [])
            }
        }
        aiSend.disposable.set((request
        |> deliverOnMainQueue).startStrict(next: { [weak self, weak aiSend] text, entities in
            guard let self, let aiSend, self.aiSend === aiSend else {
                return
            }
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.failAISend(aiSend, error: .generic)
                return
            }
            self.showRewrittenText(ChatTextInputState(inputText: chatInputStateStringWithAppliedEntities(text, entities: entities)), aiSend: aiSend)
            self.haptic.success()
        }, error: { [weak self, weak aiSend] error in
            guard let self, let aiSend, self.aiSend === aiSend else {
                return
            }
            self.failAISend(aiSend, error: error)
        }))
        return true
    }

    /// The answer to a rewrite on send. The new text goes into the field in one go, so that the chat lays out once and
    /// the field changes height once (it does not shrink before the send), and its words come in over it while the
    /// sheens go on through the glass: nothing stops before the message goes.
    private func showRewrittenText(_ state: ChatTextInputState, aiSend: AISend) {
        guard let panel = self.panel, let richTextInputNode = panel.richTextInputNode, let interfaceInteraction = panel.interfaceInteraction else {
            self.failAISend(aiSend, error: .generic)
            return
        }
        self.dissolveFieldText()
        self.hideCaret()
        self.textFieldHeightFloor = panel.measuredTextFieldHeight()
        interfaceInteraction.updateTextInputStateAndMode { _, inputMode in
            return (state, inputMode)
        }
        let plainText = panel.inputTextState.content.plainText
        self.textEffect.textView = richTextInputNode.glyphHostTextView
        self.textEffect.playQuickReveal(text: plainText, location: 0, duration: ChatTextInputPanelDictation.sendRevealDuration)
        self.sendRewritten(aiSend, plainText: plainText)
    }

    /// The new text is coming in: the message goes with the plane a moment before its last word has come into focus,
    /// as the chat takes that moment to start moving the bubble, and the light goes out gently meanwhile, by the time
    /// the bubble is on its way. Nothing stands still in between.
    private func sendRewritten(_ aiSend: AISend, plainText: String) {
        let now = CACurrentMediaTime()
        let sendTime = max(now, self.textEffect.settleTime - ChatTextInputPanelDictation.sendAheadOfSettle)
        let fadeEndTime = sendTime + ChatTextInputPanelDictation.sendLightFadeTail
        let fadeDuration = min(ChatTextInputPanelDictation.sendLightFadeDuration, fadeEndTime - now)
        Queue.mainQueue().after(fadeEndTime - now - fadeDuration) { [weak self] in
            guard let self, self.aiSend === aiSend else {
                return
            }
            self.glow?.fadeOut(duration: fadeDuration)
            self.sendFlight?.fadeOutLight(duration: fadeDuration)
        }
        Queue.mainQueue().after(sendTime - now) { [weak self] in
            guard let self, let panel = self.panel, self.aiSend === aiSend else {
                return
            }
            guard panel.inputTextState.content.plainText == plainText else {
                self.cancelAISend()
                return
            }
            self.aiSend = nil
            let send: () -> Void = { [weak self] in
                guard let self, let panel = self.panel else {
                    return
                }
                self.textEffect.clear()
                // The send lays the field out for what is left in it.
                self.textFieldHeightFloor = nil
                self.isSendingRewritten = true
                panel.sendButtonPressed()
                self.isSendingRewritten = false
                Queue.mainQueue().after(0.5) { [weak self] in
                    guard let self, self.aiSend == nil else {
                        return
                    }
                    self.isRewritingToSend = false
                }
                // The caret and the placeholder come back once the bubble has left the field.
                self.restoreCaret(at: CACurrentMediaTime() + 0.35)
                panel.textPlaceholderNode.layer.animateAlpha(from: 0.0, to: panel.textPlaceholderNode.alpha, duration: 0.2, delay: 0.25)
            }
            if let flight = self.sendFlight {
                flight.finish(departing: send, completion: { [weak self, weak flight] in
                    self?.landSendFlight(flight, revealsGlyph: true)
                })
            } else {
                send()
            }
        }
    }

    /// The flight is over: the button draws its own glyph again. After a departure the button is empty: by then it
    /// has usually turned into the microphone, and if it is still there (the message could not go), the glyph comes
    /// back into it softly.
    private func landSendFlight(_ flight: ChatInputDictationSendFlightView?, revealsGlyph: Bool = false) {
        guard let flight, self.sendFlight === flight else {
            return
        }
        self.sendFlight = nil
        flight.removeFromSuperview()
        if let sendButtons = self.panel?.sendActionButtons {
            sendButtons.sendIconHidden = false
            if revealsGlyph, sendButtons.sendContainerNode.alpha > 0.01 {
                let iconLayer = sendButtons.sendButton.imageNode.layer
                iconLayer.animateAlpha(from: 0.0, to: CGFloat(iconLayer.opacity), duration: 0.25)
                iconLayer.animateSpring(from: 0.6 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.5, damping: 70.0)
            }
        }
        if let interfaceState = self.panel?.presentationInterfaceState {
            self.updateSendButtonFace(interfaceState: interfaceState)
        }
    }

    /// The rewrite failed: nothing goes, the text stays as the user wrote it, and send now sends it as it is.
    private func failAISend(_ aiSend: AISend, error: RewriteError) {
        guard self.aiSend === aiSend, let panel = self.panel, let strings = panel.presentationInterfaceState?.strings else {
            return
        }
        self.cancelAISend()
        self.aiSendBypassPlainText = aiSend.originalPlainText

        let text: String
        switch error {
        case .limitExceeded:
            self.haptic.error()
            self.presentAlwaysAILimitAlert()
            return
        case .textTooLong:
            text = strings.Chat_AlwaysUseAI_ErrorTooLong
        case .generic:
            text = strings.Chat_AlwaysUseAI_ErrorGeneric
        }
        self.haptic.error()
        panel.interfaceInteraction?.displayUndo(.info(title: nil, text: text, timeout: nil, customUndoText: nil))
    }

    /// The AI limit is reached: an alert with the premium star offers Premium's higher limits, or to turn the chat's
    /// rewrite off. Closed either way, the text stays and the next tap on send sends it as it is.
    private func presentAlwaysAILimitAlert() {
        guard let panel = self.panel, let context = panel.context, let strings = panel.presentationInterfaceState?.strings else {
            return
        }
        let alert = premiumAlertController(
            context: context,
            title: strings.Chat_AlwaysUseAI_LimitTitle,
            text: strings.Chat_AlwaysUseAI_LimitText,
            actions: [
                AlertScreen.Action(title: strings.Chat_AlwaysUseAI_LimitGetPremium, type: .default, action: { [weak panel] in
                    // As the AI Editor does at its limit: the AI tools' page, then the subscription.
                    var replaceImpl: ((ViewController) -> Void)?
                    let controller = context.sharedContext.makePremiumDemoController(context: context, subject: .aiTools, forceDark: false, action: {
                        let controller = context.sharedContext.makePremiumIntroController(context: context, source: .aiTools, forceDark: false, dismissed: nil)
                        replaceImpl?(controller)
                    }, dismissed: nil)
                    replaceImpl = { [weak controller] c in
                        controller?.replace(with: c)
                    }
                    panel?.interfaceInteraction?.getNavigationController()?.pushViewController(controller)
                }),
                AlertScreen.Action(title: strings.Chat_SendMessageMenu_AIRewriteTurnOff, action: { [weak panel] in
                    panel?.turnOffAlwaysAI(noticeDelay: 0.3)
                })
            ],
            actionAlignment: .vertical
        )
        panel.interfaceInteraction?.presentController(alert, nil)
    }

    /// Stops a rewrite on send without sending: the plane lands and the field keeps what it has (a new text that has
    /// come stays as the draft).
    func cancelAISend() {
        guard let aiSend = self.aiSend else {
            return
        }
        self.aiSend = nil
        aiSend.disposable.set(nil)
        self.isRewritingToSend = false
        if self.textFieldHeightFloor != nil {
            self.textFieldHeightFloor = nil
            self.panel?.updateHeight(true)
        }
        self.glow?.setProcessing(false)
        self.textEffect.stopProcessingLight()
        self.textEffect.clear()
        self.restoreCaret()
        self.releaseGlowIfUnused()
        if let flight = self.sendFlight {
            flight.cancel(completion: { [weak self, weak flight] in
                self?.landSendFlight(flight)
            })
        }
    }

    /// Sheens of light run through the glass and the text together while the text is being rewritten. They have been
    /// on their way a moment already, so that the first one is coming into the field right away and the glow is up with
    /// it. The caret stays away until the message has gone.
    private func startSendRewriteLight(plainText: String) {
        guard let panel = self.panel else {
            return
        }
        self.hideCaret()
        let lightStartTime = CACurrentMediaTime() - ChatTextInputPanelDictation.sendSheenLeadIn
        self.glow?.setProcessing(true, lightStartTime: lightStartTime, risesQuickly: true)
        self.textEffect.textView = panel.richTextInputNode?.glyphHostTextView
        self.textEffect.fieldView = panel.textInputContainerBackgroundView
        self.textEffect.startQuickProcessingLight(text: plainText, location: 0, startTime: lightStartTime)
    }

    /// The field's text goes out of focus upwards and fades, over whatever replaces it.
    private func dissolveFieldText() {
        guard let nodeView = self.panel?.richTextInputNode?.asNode.view, let snapshot = nodeView.snapshotView(afterScreenUpdates: false), let superview = nodeView.superview else {
            return
        }
        snapshot.frame = nodeView.frame
        superview.insertSubview(snapshot, aboveSubview: nodeView)
        snapshot.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.28, removeOnCompletion: false, completion: { [weak snapshot] _ in
            snapshot?.removeFromSuperview()
        })
        snapshot.layer.animatePosition(from: CGPoint(), to: CGPoint(x: 0.0, y: -6.0), duration: 0.28, removeOnCompletion: false, additive: true)
        ComponentTransition(animation: .curve(duration: 0.28, curve: .easeInOut)).animateBlur(layer: snapshot.layer, fromRadius: 0.0, toRadius: 6.0)
    }
}

/// How many times a chat says over its send button that it rewrites what is sent.
public let chatInputAlwaysAIHintLimit: Int32 = 2

// MARK: - Notes

extension ChatTextInputPanelNode {
    /// Says over the send button, in a glass note, that the send menu turned the chat's rewrite off and how to turn it
    /// back on (the hint that it is on, the other way round).
    /// Turns the chat's "Always use in this chat" off, as the AI Editor's switch does (the chat keeps no style), and the
    /// note over the send button says so after `noticeDelay`; the hint that it is on is not needed any more.
    public func turnOffAlwaysAI(noticeDelay: Double) {
        guard let context = self.context, let peerId = self.presentationInterfaceState?.chatLocation.peerId else {
            return
        }
        Queue.mainQueue().after(noticeDelay) { [weak self] in
            self?.showAlwaysAITurnedOffNotice()
        }
        let _ = context.engine.messages.setAiComposeChatStyle(peerId: peerId, style: nil).startStandalone()
        let _ = ApplicationSpecificNotice.setAlwaysUseAIHint(accountManager: context.sharedContext.accountManager, peerId: peerId, count: chatInputAlwaysAIHintLimit).startStandalone()
    }

    /// The AI Editor has put this text into the field, rewritten as the chat's rewrite would: the next tap on send sends
    /// it as it is, unless it is changed first.
    public func skipAlwaysAIRewrite(forText plainText: String) {
        self.dictation.aiSendBypassPlainText = plainText
    }

    public func showAlwaysAITurnedOffNotice() {
        guard let interfaceState = self.presentationInterfaceState else {
            return
        }
        let strings = interfaceState.strings
        self.dictation.showAlwaysAINotice(text: ChatTextInputAlwaysAINoticeView.text(title: strings.Chat_AlwaysUseAI_HintOffTitle, text: strings.Chat_AlwaysUseAI_HintOffText))
    }
}

extension ChatTextInputPanelDictation {
    private static let noticeDuration: Double = 3.5
    /// How long the send button has been showing before the hint comes, so it does not come with the button.
    private static let hintDelay: Double = 0.5

    /// The first couple of times a chat that rewrites what is sent shows its send button (once per opening), a note over
    /// it says so and how to turn it off.
    func showAlwaysAIHintIfNeeded(interfaceState: ChatPresentationInterfaceState, isShown: Bool) {
        guard isShown, !self.hasCheckedAlwaysAIHint, let panel = self.panel, panel.view.window != nil, self.alwaysAINotice == nil else {
            return
        }
        if panel.inputTextState.content.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return
        }
        guard let context = panel.context, let peerId = interfaceState.chatLocation.peerId else {
            return
        }
        self.hasCheckedAlwaysAIHint = true
        self.showAlwaysAIHintWhenUncovered(context: context, peerId: peerId)
    }

    /// Once the send button has been showing for a moment and nothing covers it (the AI Editor turning the rewrite on
    /// is still over the chat when it does), the hint comes: just turned on, or the chat has not used up its times.
    private func showAlwaysAIHintWhenUncovered(context: AccountContext, peerId: EnginePeer.Id) {
        Queue.mainQueue().after(ChatTextInputPanelDictation.hintDelay) { [weak self] in
            guard let self, let panel = self.panel, let interfaceState = panel.presentationInterfaceState else {
                return
            }
            // Still a send button that rewrites, with nothing else going on.
            let sendButtons = panel.sendActionButtons
            guard self.rewritesOnSend(interfaceState: interfaceState), sendButtons.sendContainerNode.alpha > 0.01, self.sendFlight == nil, !self.isDictationOnSendButton, self.alwaysAINotice == nil, let window = panel.view.window else {
                self.hasCheckedAlwaysAIHint = false
                return
            }
            let button = sendButtons.sendContainerNode.view
            let center = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: window)
            guard let hit = window.hitTest(center, with: nil), hit.isDescendant(of: panel.view) else {
                self.showAlwaysAIHintWhenUncovered(context: context, peerId: peerId)
                return
            }
            // Turned on just now: it comes whatever the count. Otherwise only the chat's first couple of times.
            let isRequested = self.isAlwaysAIHintRequested
            self.isAlwaysAIHintRequested = false
            let _ = (ApplicationSpecificNotice.incrementAlwaysUseAIHint(accountManager: context.sharedContext.accountManager, peerId: peerId, limit: chatInputAlwaysAIHintLimit, force: isRequested)
            |> deliverOnMainQueue).startStandalone(next: { [weak self] shouldShow in
                guard let self, shouldShow, let panel = self.panel, let interfaceState = panel.presentationInterfaceState else {
                    return
                }
                let strings = interfaceState.strings
                self.showAlwaysAINotice(text: ChatTextInputAlwaysAINoticeView.text(title: strings.Chat_AlwaysUseAI_HintTitle, text: strings.Chat_AlwaysUseAI_HintText))
            })
        }
    }

    func showAlwaysAINotice(text: NSAttributedString) {
        guard let panel = self.panel, let overlay = panel.viewForOverlayContent, overlay.window != nil else {
            return
        }
        self.dismissAlwaysAINotice()

        let notice = ChatTextInputAlwaysAINoticeView(text: text)
        self.alwaysAINotice = notice

        // Over the send button, the tail on its middle, the plate kept on the screen.
        let button = panel.sendActionButtons.sendContainerNode.view
        let buttonFrame = button.convert(button.bounds, to: overlay)
        let size = notice.measure(maxWidth: min(320.0, overlay.bounds.width - 16.0))
        var x = buttonFrame.midX - size.width * 0.5
        x = max(8.0, min(x, overlay.bounds.width - 8.0 - size.width))
        notice.frame = CGRect(x: x, y: buttonFrame.minY - 6.0 - size.height, width: size.width, height: size.height)
        notice.tailX = buttonFrame.midX - x
        overlay.addSubview(notice)
        notice.animateIn()

        Queue.mainQueue().after(ChatTextInputPanelDictation.noticeDuration) { [weak self, weak notice] in
            guard let self, let notice, self.alwaysAINotice === notice else {
                return
            }
            self.dismissAlwaysAINotice()
        }
    }

    func dismissAlwaysAINotice() {
        guard let notice = self.alwaysAINotice else {
            return
        }
        self.alwaysAINotice = nil
        notice.animateOut(completion: { [weak notice] in
            notice?.removeFromSuperview()
        })
    }
}

/// A glass note with its tail pointing down at what it is about: the dictation hint's glass (a plain glass rectangle
/// masked to the outline, a light rim along it), materializing out of the tail's tip.
final class ChatTextInputAlwaysAINoticeView: UIView {
    private static let font = Font.regular(14.0)
    private static let boldFont = Font.semibold(14.0)
    private static let insets = UIEdgeInsets(top: 9.0, left: 14.0, bottom: 9.0, right: 14.0)
    private static let tailLength: CGFloat = 8.0
    private static let tailBase: CGFloat = 20.0

    private let glass: GlassBackgroundView
    private let outlineMaskView: UIView
    private let maskShape: SimpleShapeLayer
    private let rimLayer: SimpleShapeLayer
    private let label: UILabel
    private var size = CGSize()
    private var isShown = false
    /// Where the tail's tip is, from the left edge.
    var tailX: CGFloat = 0.0 {
        didSet {
            self.layoutGlass(transition: .immediate)
        }
    }

    /// A dark note in both themes: white text on dark glass.
    private static let textColor = UIColor.white

    /// A bold title line over a line of text.
    static func text(title: String, text: String) -> NSAttributedString {
        let result = NSMutableAttributedString(string: title + "\n", attributes: [
            .font: ChatTextInputAlwaysAINoticeView.boldFont,
            .foregroundColor: ChatTextInputAlwaysAINoticeView.textColor
        ])
        result.append(NSAttributedString(string: text, attributes: [
            .font: ChatTextInputAlwaysAINoticeView.font,
            .foregroundColor: ChatTextInputAlwaysAINoticeView.textColor
        ]))
        return result
    }

    init(text: NSAttributedString) {
        self.glass = GlassBackgroundView()
        self.outlineMaskView = UIView()
        self.maskShape = SimpleShapeLayer()
        self.maskShape.fillColor = UIColor.white.cgColor
        self.outlineMaskView.layer.addSublayer(self.maskShape)
        self.rimLayer = SimpleShapeLayer()
        self.rimLayer.fillColor = nil
        self.rimLayer.lineWidth = 1.0
        self.rimLayer.opacity = 0.0
        self.rimLayer.strokeColor = UIColor(white: 1.0, alpha: 0.18).cgColor
        self.label = UILabel()
        self.label.numberOfLines = 3
        self.label.alpha = 0.0
        self.label.attributedText = text

        super.init(frame: CGRect())

        self.isUserInteractionEnabled = false
        self.addSubview(self.glass)
        self.glass.mask = self.outlineMaskView
        self.layer.addSublayer(self.rimLayer)
        self.addSubview(self.label)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The note's size, tail included.
    func measure(maxWidth: CGFloat) -> CGSize {
        let insets = ChatTextInputAlwaysAINoticeView.insets
        let textSize = self.label.sizeThatFits(CGSize(width: maxWidth - insets.left - insets.right, height: .greatestFiniteMagnitude))
        self.size = CGSize(width: ceil(textSize.width) + insets.left + insets.right, height: ceil(textSize.height) + insets.top + insets.bottom + ChatTextInputAlwaysAINoticeView.tailLength)
        self.layoutGlass(transition: .immediate)
        return self.size
    }

    /// The plate with its tail under it at `tailX`, pointing down: soft shoulders and a rounded tip.
    private func outline(size: CGSize) -> CGPath {
        let tail = ChatTextInputAlwaysAINoticeView.tailLength
        let body = CGRect(x: 0.0, y: 0.0, width: size.width, height: size.height - tail)
        let radius = min(body.height * 0.5, 16.0)
        let halfBase = ChatTextInputAlwaysAINoticeView.tailBase * 0.5
        let midX = max(body.minX + radius + halfBase, min(body.maxX - radius - halfBase, self.tailX))
        let path = UIBezierPath()
        path.move(to: CGPoint(x: body.minX + radius, y: body.minY))
        path.addLine(to: CGPoint(x: body.maxX - radius, y: body.minY))
        path.addArc(withCenter: CGPoint(x: body.maxX - radius, y: body.minY + radius), radius: radius, startAngle: -.pi * 0.5, endAngle: 0.0, clockwise: true)
        path.addLine(to: CGPoint(x: body.maxX, y: body.maxY - radius))
        path.addArc(withCenter: CGPoint(x: body.maxX - radius, y: body.maxY - radius), radius: radius, startAngle: 0.0, endAngle: .pi * 0.5, clockwise: true)
        path.addLine(to: CGPoint(x: midX + halfBase, y: body.maxY))
        path.addCurve(to: CGPoint(x: midX + 1.2, y: body.maxY + tail - 0.8), controlPoint1: CGPoint(x: midX + halfBase * 0.45, y: body.maxY), controlPoint2: CGPoint(x: midX + 2.6, y: body.maxY + tail * 0.55))
        path.addQuadCurve(to: CGPoint(x: midX - 1.2, y: body.maxY + tail - 0.8), controlPoint: CGPoint(x: midX, y: body.maxY + tail + 0.6))
        path.addCurve(to: CGPoint(x: midX - halfBase, y: body.maxY), controlPoint1: CGPoint(x: midX - 2.6, y: body.maxY + tail * 0.55), controlPoint2: CGPoint(x: midX - halfBase * 0.45, y: body.maxY))
        path.addLine(to: CGPoint(x: body.minX + radius, y: body.maxY))
        path.addArc(withCenter: CGPoint(x: body.minX + radius, y: body.maxY - radius), radius: radius, startAngle: .pi * 0.5, endAngle: .pi, clockwise: true)
        path.addLine(to: CGPoint(x: body.minX, y: body.minY + radius))
        path.addArc(withCenter: CGPoint(x: body.minX + radius, y: body.minY + radius), radius: radius, startAngle: .pi, endAngle: .pi * 1.5, clockwise: true)
        path.close()
        return path.cgPath
    }

    private func layoutGlass(transition: ComponentTransition) {
        guard self.size.width > 0.0 else {
            return
        }
        let size = self.size
        let bounds = CGRect(origin: CGPoint(), size: size)
        let path = self.outline(size: size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.outlineMaskView.frame = bounds
        self.maskShape.frame = bounds
        self.maskShape.path = path
        self.rimLayer.frame = bounds
        self.rimLayer.path = path
        CATransaction.commit()
        self.glass.frame = bounds
        self.glass.update(size: size, cornerRadius: 0.0, isDark: true, tintColor: .init(kind: .custom(style: .default, color: UIColor(white: 0.0, alpha: 0.5))), isVisible: self.isShown, transition: transition)
        let body = CGRect(x: 0.0, y: 0.0, width: size.width, height: size.height - ChatTextInputAlwaysAINoticeView.tailLength)
        self.label.frame = body.inset(by: ChatTextInputAlwaysAINoticeView.insets)
    }

    /// The glass materializes as the note grows out of its tail's tip, and the text and rim come in with it.
    func animateIn() {
        self.isShown = true
        let duration = 0.36
        self.layoutGlass(transition: ComponentTransition(animation: .curve(duration: duration, curve: .spring)))
        UIView.animate(withDuration: duration * 0.7, delay: 0.0, options: [.curveEaseOut], animations: {
            self.label.alpha = 1.0
        })
        self.rimLayer.opacity = 1.0
        self.rimLayer.animateAlpha(from: 0.0, to: 1.0, duration: duration * 0.7)
        let scale: CGFloat = 0.6
        self.layer.animateSpring(from: scale as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.5, damping: 80.0)
        // Scaling about the center, the tip would travel: the offset keeps it in place.
        let tip = CGPoint(x: self.tailX - self.bounds.width * 0.5, y: self.bounds.height * 0.5)
        self.layer.animateSpring(from: NSValue(cgPoint: CGPoint(x: tip.x * (1.0 - scale), y: tip.y * (1.0 - scale))), to: NSValue(cgPoint: CGPoint()), keyPath: "position", duration: 0.5, damping: 80.0, additive: true)
    }

    /// The glass dematerializes, and the text and rim fade with it, on one curve.
    func animateOut(completion: @escaping () -> Void) {
        guard self.isShown else {
            completion()
            return
        }
        self.isShown = false
        let duration = 0.24
        self.layoutGlass(transition: ComponentTransition(animation: .curve(duration: duration, curve: .easeInOut)))
        UIView.animate(withDuration: duration, delay: 0.0, options: [.curveEaseInOut, .beginFromCurrentState], animations: {
            self.label.alpha = 0.0
        })
        let rimAlpha = CGFloat(self.rimLayer.presentation()?.opacity ?? self.rimLayer.opacity)
        self.rimLayer.opacity = 0.0
        self.rimLayer.animateAlpha(from: rimAlpha, to: 0.0, duration: duration)
        self.layer.animateScale(from: 1.0, to: 0.9, duration: duration, removeOnCompletion: false, completion: { _ in
            completion()
        })
    }
}

