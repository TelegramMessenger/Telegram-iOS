import Foundation
import UIKit
import Display
import ComponentFlow
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext
import ChatPresentationInterfaceState
import ChatInputDictation
import TextFormat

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

    /// The chat's saved parameters changed (or were read when the chat opened).
    func alwaysAISettingsUpdated(_ settings: TextProcessingAlwaysUseSettings?) {
        let isFirst = !self.hasReceivedAlwaysAISettings
        self.hasReceivedAlwaysAISettings = true
        if self.alwaysAISettings == settings && !isFirst {
            return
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
    }

    /// A tap on send in a chat that rewrites what is sent: the plane takes off in the send button with a light running
    /// round its edge, the light goes through the field's glass and letters, the new text comes in, and the message
    /// goes with the plane. Returns true when handled; false lets the
    /// message go as it is.
    func rewriteAndSendIfNeeded() -> Bool {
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
            text = strings.Chat_AlwaysUseAI_ErrorLimit
        case .textTooLong:
            text = strings.Chat_AlwaysUseAI_ErrorTooLong
        case .generic:
            text = strings.Chat_AlwaysUseAI_ErrorGeneric
        }
        self.haptic.error()
        panel.interfaceInteraction?.displayUndo(.info(title: nil, text: text, timeout: nil, customUndoText: nil))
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
