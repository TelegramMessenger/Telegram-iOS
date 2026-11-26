import Foundation
import UIKit
import AVFoundation
import Display
import ComponentFlow
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import TextFormat
import AppBundle
import ChatPresentationInterfaceState
import ChatInputDictation
import ChatTextInputMediaRecordingButton
import ContextUI
import GlassBackgroundComponent
import EmojiTextAttachmentView
import AnimationCache

extension ChatTextInputPanelDictation {
    // MARK: - Enhance

    func showEnhance() {
        guard let panel = self.panel, panel.isAIEnabled, let context = panel.context, let overlay = panel.viewForOverlayContent else {
            return
        }
        if let enhance = self.enhance, !enhance.isDismissing {
            return
        }
        let view = ChatInputDictationEnhanceView()
        let enhance = Enhance(view: view)
        self.enhance = enhance
        overlay.addSubview(view)

        view.enhance = { [weak self] in
            self?.applyAI(style: nil)
        }
        view.openMenu = { [weak self] sourceView in
            self?.presentStyleMenu(sourceView: sourceView)
        }
        view.undo = { [weak self] in
            self?.undoAI()
        }

        self.layoutEnhance(transition: .immediate)
        if let entrance = self.enhanceEntrance {
            // It sets off from the second field's Enhance as the second field goes into the field, and goes down with
            // the two to its place over the field, coming into focus as that one fades.
            self.enhanceEntrance = nil
            let target = view.frame
            // On its transform: its own layout changes on the way (its "Enhancing…" state) animate its position, and
            // a position animation added later overrides an additive one added before it.
            if case let .animated(duration, curve) = entrance.transition {
                let offset = CATransform3DMakeTranslation(entrance.frame.minX - target.minX, entrance.frame.minY - target.minY, 0.0)
                view.layer.animate(from: NSValue(caTransform3D: offset), to: NSValue(caTransform3D: CATransform3DIdentity), keyPath: "transform", timingFunction: curve.timingFunction, duration: duration, mediaTimingFunction: curve.mediaTimingFunction, key: "dictationEntrance")
            }
            view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.18, delay: 0.06)
        } else if !self.raiseEnhance(enhance) {
            view.animateIn()
        }

        enhance.stylesDisposable = (context.engine.messages.composeAIMessageStyles()
        |> take(1)
        |> mapToSignal { styles -> Signal<[ChatInputDictationStyleItem], NoError> in
            var fileIds: [Int64] = []
            for style in styles {
                switch style.content {
                case let .standard(standard):
                    if let id = standard.emojiFileId {
                        fileIds.append(id)
                    }
                case let .custom(custom):
                    if let id = custom.emojiFileId {
                        fileIds.append(id)
                    }
                }
            }
            return context.engine.stickers.resolveInlineStickers(fileIds: fileIds)
            |> map { files -> [ChatInputDictationStyleItem] in
                return styles.map { style -> ChatInputDictationStyleItem in
                    let title: String
                    let emojiFileId: Int64?
                    let id: String
                    switch style.content {
                    case let .standard(standard):
                        title = standard.title
                        emojiFileId = standard.emojiFileId
                        id = "s_\(standard.type)"
                    case let .custom(custom):
                        title = custom.title
                        emojiFileId = custom.emojiFileId
                        id = "c_\(custom.id)"
                    }
                    return ChatInputDictationStyleItem(id: id, title: title, emojiFileId: emojiFileId, emojiFile: emojiFileId.flatMap { files[$0] }, reference: style.reference)
                }
            }
        }
        |> deliverOnMainQueue).startStrict(next: { [weak self, weak enhance] styles in
            guard let self, let enhance, self.enhance === enhance else {
                return
            }
            enhance.styles = styles
            self.layoutEnhance(transition: .immediate)
        })
    }

    /// The control comes out of the attachment button's island as a drop of its glass, shoots up and round the field's
    /// corner and, carried on by its momentum, spreads out into the control, which comes into focus on it. False
    /// where that cannot be done.
    private func raiseEnhance(_ enhance: Enhance) -> Bool {
        guard let panel = self.panel, let theme = panel.presentationInterfaceState?.theme, enhance.view.window != nil, let overlay = enhance.view.superview else {
            return false
        }
        let glassContainer = panel.glassBackgroundContainer.contentView
        let island = panel.attachmentButtonBackground
        guard island.superview === glassContainer, island.alpha > 0.0 else {
            return false
        }
        let fieldView = panel.textInputContainerBackgroundView
        let controlGlassFrame = enhance.view.convert(enhance.view.glassFrame, to: glassContainer)
        let drop = ChatInputDictationEnhanceDrop(theme: theme)
        glassContainer.insertSubview(drop, aboveSubview: island)
        drop.frame = glassContainer.bounds
        enhance.drop = drop
        enhance.view.prepareForUnfold()
        drop.rise(from: CGPoint(x: island.frame.midX, y: island.frame.minY), into: controlGlassFrame, fieldTop: fieldView.frame.minY, fieldLeft: fieldView.frame.minX, spreading: { [weak self, weak enhance, weak overlay] drop in
            guard let self, let enhance, self.enhance === enhance, !enhance.isDismissing, let overlay else {
                drop.stop()
                drop.removeFromSuperview()
                return
            }
            // Clear of the field by now, it leaves the field's glass container (it would merge with the field's
            // glass, a few points away) for the control's, under it.
            drop.reparent(to: overlay, below: enhance.view)
            drop.frame = overlay.bounds
            enhance.view.revealContent()
        }, completed: { [weak self, weak enhance] drop in
            drop.removeFromSuperview()
            guard let self, let enhance, self.enhance === enhance, !enhance.isDismissing else {
                return
            }
            if enhance.drop === drop {
                enhance.drop = nil
            }
            enhance.view.finishUnfold()
        })
        return true
    }

    func layoutEnhance(transition: ContainedViewLayoutTransition) {
        guard let panel = self.panel, let enhance = self.enhance, let interfaceState = panel.presentationInterfaceState, let fieldFrame = self.lastFieldFrame else {
            return
        }
        let strings = interfaceState.strings
        let texts = ChatInputDictationEnhanceView.Texts(
            enhance: strings.Chat_Dictation_Enhance,
            enhancing: strings.Chat_Dictation_Enhancing,
            undo: strings.Undo_Undo,
            menu: strings.TextProcessing_StyleTooltip
        )
        let size = enhance.view.update(theme: interfaceState.theme, texts: texts, canUndo: enhance.originalState != nil, transition: transition)
        // As far from the field as the attachment button beside it.
        let frame = CGRect(x: fieldFrame.minX, y: fieldFrame.minY - 6.0 - size.height, width: size.width, height: size.height)
        if enhance.view.bounds.size == .zero {
            enhance.view.frame = frame
        } else {
            transition.updateFrame(view: enhance.view, frame: frame)
        }
    }

    /// The style menu, out of the control's glass: the full style list on top, the styles, and the plain fix-up nearest
    /// to the control (the menu grows upwards, so its first choices are the closest).
    private func presentStyleMenu(sourceView: UIView) {
        guard let panel = self.panel, let context = panel.context, let interfaceState = panel.presentationInterfaceState, let enhance = self.enhance, !enhance.isProcessing else {
            return
        }
        self.haptic.impact(.light)
        let strings = interfaceState.strings
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }.withUpdated(theme: interfaceState.theme)

        var items: [ContextMenuItem] = []
        items.append(.action(ContextMenuActionItem(text: strings.Chat_Dictation_AllStyles, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/More"), color: theme.contextMenu.primaryColor)
        }, iconPosition: .left, action: { [weak self] _, f in
            f(.default)
            Queue.mainQueue().after(0.3) {
                self?.panel?.interfaceInteraction?.openAICompose()
            }
        })))
        if !enhance.styles.isEmpty {
            items.append(.separator)
        }
        for style in enhance.styles.reversed() {
            var icon: (PresentationTheme) -> UIImage? = { _ in nil }
            var iconSource: ContextMenuActionItemIconSource?
            if let file = style.emojiFile {
                iconSource = ContextMenuActionItemIconSource(size: CGSize(width: 24.0, height: 24.0), signal: chatInputDictationEmojiImage(context: context, file: file))
            } else {
                icon = { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Edit"), color: theme.contextMenu.primaryColor)
                }
            }
            items.append(.action(ContextMenuActionItem(text: style.title, icon: icon, iconSource: iconSource, iconPosition: .left, action: { [weak self] controller, f in
                self?.applyAIFromMenu(style: style.reference, controller: controller, dismiss: f)
            })))
        }
        items.append(.action(ContextMenuActionItem(text: strings.Chat_Dictation_Enhance, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Input/Text/InputAIIcon"), color: theme.contextMenu.primaryColor)
        }, iconPosition: .left, action: { [weak self] controller, f in
            self?.applyAIFromMenu(style: nil, controller: controller, dismiss: f)
        })))

        let controller = makeContextController(presentationData: presentationData, source: .reference(ChatInputDictationMenuReferenceSource(sourceView: sourceView)), items: .single(ContextController.Items(content: .list(items))), gesture: nil)
        panel.interfaceInteraction?.presentGlobalOverlayController(controller, nil)
    }

    /// A choice from the style menu. The control turns into its "Enhancing…" state at once, while the menu still covers
    /// it, so that the menu folds back into its new shape, and further changes of the control wait until the menu's
    /// morph has let go of it.
    private func applyAIFromMenu(style: TelegramComposeAIMessageMode.CloudStyle.Reference?, controller: ContextControllerProtocol?, dismiss: @escaping (ContextMenuActionResult) -> Void) {
        self.applyAI(style: style, fromMenu: true)
        guard let enhance = self.enhance, let controller else {
            dismiss(.default)
            return
        }
        let holdId = enhance.holdForMenu()
        controller.dismiss(result: .default, completion: { [weak enhance] in
            enhance?.releaseFromMenu(holdId)
        })
        // The completion comes about 1.6 s after the tap; a menu that was already closing reports none.
        Queue.mainQueue().after(2.5) { [weak enhance] in
            enhance?.releaseFromMenu(holdId)
        }
    }

    /// The control shows that the text is being rewritten.
    private func showProcessing(transition: ContainedViewLayoutTransition) {
        guard let enhance = self.enhance, enhance.isProcessing, enhance.view.mode != .processing else {
            return
        }
        enhance.view.setMode(.processing)
        self.layoutEnhance(transition: transition)
    }

    /// The control goes; not `animated`, it is handed back to be taken away (it stays where it is until then: Undo carries
    /// it up into the live card). Without `updatesHeight` the chat is left to lay out with the caller's own change.
    @discardableResult
    func dismissEnhance(animated: Bool = true, updatesHeight: Bool = true) -> ChatInputDictationEnhanceView? {
        guard let enhance = self.enhance else {
            return nil
        }
        self.enhance = nil
        enhance.isDismissing = true
        self.restoreCaret()
        if let drop = enhance.drop {
            enhance.drop = nil
            drop.stop()
            drop.removeFromSuperview()
        }
        enhance.processingDisposable.set(nil)
        self.glow?.setProcessing(false)
        self.textEffect.stopProcessingLight()
        if animated {
            enhance.view.animateOut(completion: { [weak enhance] in
                enhance?.view.removeFromSuperview()
            })
        }
        self.releaseGlowIfUnused()
        if updatesHeight {
            // The chat's floating buttons were lined up with it.
            self.panel?.updateHeight(true)
        }
        return animated ? nil : enhance.view
    }

    /// Rewrites the text in a style, or fixes it up without one, and turns the control into its "Enhancing…" state. A
    /// choice from the style menu (`fromMenu`) changes the control at once, while the menu still covers it and before
    /// the menu folds back, so that the menu folds into the control's new shape. Changed any later, the fold would end
    /// on the old shape and the control would snap to the new one when the menu's morph lets go of it, about a second
    /// after the fold looks done.
    func applyAI(style: TelegramComposeAIMessageMode.CloudStyle.Reference?, fromMenu: Bool = false) {
        guard let panel = self.panel, let context = panel.context, let enhance = self.enhance, !enhance.isProcessing else {
            return
        }
        let state = panel.inputTextState
        let plainText = state.content.plainText
        guard !plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            self.restoreCaret()
            return
        }
        let entities = generateChatInputTextEntities(state.inputText)

        self.haptic.impact(.light)
        self.hideCaret()
        enhance.isProcessing = true
        if self.glow == nil {
            // Taken in from the live card to be edited, the field has no light yet: it gets one for this.
            panel.requestLayout(transition: .immediate)
        }
        self.showProcessing(transition: fromMenu ? .immediate : .animated(duration: 0.45, curve: .customSpring(damping: 110.0, initialVelocity: 0.0)))
        // Sheens of light run through the glass and the text together.
        let lightStartTime = CACurrentMediaTime()
        self.glow?.setProcessing(true, lightStartTime: lightStartTime)
        self.textEffect.textView = panel.richTextInputNode?.glyphHostTextView
        self.textEffect.fieldView = panel.textInputContainerBackgroundView
        self.textEffect.startProcessingLight(text: plainText, location: 0, startTime: lightStartTime)

        let originalState = enhance.originalState ?? state
        // Without a style, the "voice" tone cleans up a transcript: filler words and repeats go, punctuation is fixed.
        let signal = context.engine.messages.composeMessageWithAI(text: plainText, entities: entities, changeStyle: style ?? .standard("voice"))
        enhance.processingDisposable.set((signal
        |> deliverOnMainQueue).startStrict(next: { [weak self, weak enhance] text, entities in
            guard let self, let enhance, self.enhance === enhance else {
                return
            }
            // The user changed the text while it was being enhanced: theirs stays, and the result goes.
            guard let panel = self.panel, panel.inputTextState.content.plainText == plainText else {
                self.dismissEnhance()
                return
            }
            enhance.isProcessing = false
            // The control shows the change (and its undo) once the style menu has let go of it.
            let isHeldByMenu = enhance.isHeldByMenu
            enhance.afterMenuRelease { [weak self, weak enhance] in
                guard let self, let enhance, self.enhance === enhance else {
                    return
                }
                enhance.originalState = originalState
                enhance.view.setMode(.collapsed)
                if isHeldByMenu {
                    self.layoutEnhance(transition: .animated(duration: 0.4, curve: .spring))
                }
            }
            let attributedText = chatInputStateStringWithAppliedEntities(text, entities: entities)
            self.replaceText(with: ChatTextInputState(inputText: attributedText))
            self.haptic.success()
        }, error: { [weak self, weak enhance] error in
            guard let self, let enhance, self.enhance === enhance else {
                return
            }
            enhance.isProcessing = false
            self.glow?.setProcessing(false)
            self.textEffect.stopProcessingLight()
            self.restoreCaret()
            enhance.afterMenuRelease { [weak self, weak enhance] in
                guard let self, let enhance, self.enhance === enhance else {
                    return
                }
                enhance.view.setMode(.collapsed)
                self.layoutEnhance(transition: .animated(duration: 0.35, curve: .spring))
            }
            guard let panel = self.panel, let strings = panel.presentationInterfaceState?.strings else {
                return
            }
            let text: String
            switch error {
            case .limitExceeded:
                text = strings.Chat_Dictation_EnhanceErrorLimit
            case .textTooLong:
                text = strings.Chat_Dictation_EnhanceErrorTooLong
            default:
                text = strings.Chat_Dictation_EnhanceErrorGeneric
            }
            self.haptic.error()
            panel.interfaceInteraction?.displayUndo(.info(title: nil, text: text, timeout: nil, customUndoText: nil))
        }))
    }

    func undoAI() {
        if self.isLiveMergeLanding {
            // Pressed as the second field is still going down into the field: it comes back out once it is in.
            self.undoAfterMerge = true
            return
        }
        guard let enhance = self.enhance, let originalState = enhance.originalState, !enhance.isProcessing else {
            return
        }
        if let stash = enhance.liveStash, self.live == nil {
            if let current = self.current {
                // Taken in to be edited and still being finished in the field: it goes back to being the voice, and
                // what the recognizer still has to say goes with it.
                self.current = nil
                current.session.cancel()
            }
            self.splitBackToVoice(stash)
            return
        }
        self.haptic.impact(.light)
        enhance.originalState = nil
        enhance.appliedPlainText = nil
        self.replaceText(with: originalState)
        self.layoutEnhance(transition: .animated(duration: 0.4, curve: .spring))
    }

    /// Swaps the whole text: the old one dissolves upwards, out of focus, while the new one is typed in word by word.
    /// The field keeps the height it had until the new text needs more, and grows as the typing reaches each new line.
    private func replaceText(with state: ChatTextInputState) {
        guard let panel = self.panel, let richTextInputNode = panel.richTextInputNode else {
            return
        }
        self.stopTyping()
        let nodeView = richTextInputNode.asNode.view
        if let snapshot = nodeView.snapshotView(afterScreenUpdates: false), let superview = nodeView.superview {
            snapshot.frame = nodeView.frame
            superview.insertSubview(snapshot, aboveSubview: nodeView)
            snapshot.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.28, removeOnCompletion: false, completion: { [weak snapshot] _ in
                snapshot?.removeFromSuperview()
            })
            snapshot.layer.animatePosition(from: CGPoint(), to: CGPoint(x: 0.0, y: -6.0), duration: 0.28, removeOnCompletion: false, additive: true)
            ComponentTransition(animation: .curve(duration: 0.28, curve: .easeInOut)).animateBlur(layer: snapshot.layer, fromRadius: 0.0, toRadius: 6.0)
        }

        self.glow?.setProcessing(false)
        self.textEffect.stopProcessingLight()
        // The caret stays away until the new text is all in and has settled.
        self.hideCaret()
        self.textFieldHeightFloor = panel.measuredTextFieldHeight()
        self.textEffect.textView = richTextInputNode.glyphHostTextView
        self.textEffect.playReveal(text: "", location: 0)

        let wordEnds = chatInputDictationWordEnds(state.content.plainText as NSString)
        let typing = Typing(target: state, basePlainText: panel.inputTextState.content.plainText, wordEnds: wordEnds, interval: wordEnds.isEmpty ? 0.0 : min(0.1, max(0.045, 1.6 / Double(wordEnds.count))))
        self.typing = typing
        self.typeWords()
        if self.typing === typing {
            typing.displayLink = SharedDisplayLinkDriver.shared.add { [weak self] _ in
                self?.typeWords()
            }
        }
    }

    /// Types the words whose turn has come. The chat lays the composer out for each step itself (its height animates
    /// as a new line starts); a layout of our own on top of that would move the field twice.
    private func typeWords() {
        guard let typing = self.typing, let panel = self.panel, let interfaceInteraction = panel.interfaceInteraction else {
            return
        }
        // Someone else changed the text (the user typed): what is there stays.
        if panel.inputTextState.content.plainText != (typing.writtenPlainText ?? typing.basePlainText) {
            self.stopTyping()
            return
        }
        let count: Int
        if typing.wordEnds.isEmpty {
            count = 0
        } else {
            count = min(typing.wordEnds.count, Int((CACurrentMediaTime() - typing.startTime) / typing.interval) + 1)
        }
        let isComplete = count == typing.wordEnds.count
        guard count > typing.typedCount || (isComplete && typing.writtenPlainText == nil) else {
            return
        }
        typing.typedCount = count
        let typedState: ChatTextInputState
        if isComplete {
            typedState = typing.target
        } else {
            // The words so far: the rest is cut off the end, the blocks before it kept as they are.
            let end = typing.wordEnds[count - 1]
            typedState = typing.target.replacingFlatRange(NSRange(location: end, length: typing.target.content.length - end), with: "")
        }
        interfaceInteraction.updateTextInputStateAndMode { _, inputMode in
            return (typedState, inputMode)
        }
        let plainText = panel.inputTextState.content.plainText
        typing.writtenPlainText = plainText
        self.textEffect.setText(typedState.content.plainText, volatileLength: 0, location: 0)
        if isComplete {
            self.typing = nil
            typing.displayLink?.invalidate()
            typing.displayLink = nil
            self.enhance?.appliedPlainText = plainText
            // The field fits the text from here on: smaller, if the new text is shorter.
            self.textFieldHeightFloor = nil
            panel.updateHeight(true)
            self.restoreCaret(at: self.textEffect.settleTime)
        }
    }

    /// Stops typing where it is.
    func stopTyping() {
        guard let typing = self.typing else {
            return
        }
        self.typing = nil
        typing.displayLink?.invalidate()
        typing.displayLink = nil
        if self.textFieldHeightFloor != nil {
            self.textFieldHeightFloor = nil
            self.panel?.updateHeight(true)
        }
        self.restoreCaret()
    }

    func hideCaret() {
        guard let richTextInputNode = self.panel?.richTextInputNode else {
            return
        }
        self.caretGeneration += 1
        if self.hiddenCaretColor == nil {
            self.hiddenCaretColor = richTextInputNode.inputCaretColor
        }
        richTextInputNode.inputCaretColor = .clear
    }

    /// Shows the caret again, at `time` (in `CACurrentMediaTime()`'s terms) or at once.
    func restoreCaret(at time: Double? = nil) {
        self.caretGeneration += 1
        let generation = self.caretGeneration
        let restore: () -> Void = { [weak self] in
            guard let self, self.caretGeneration == generation, let color = self.hiddenCaretColor else {
                return
            }
            self.hiddenCaretColor = nil
            self.panel?.richTextInputNode?.inputCaretColor = color
        }
        if let time, time > CACurrentMediaTime() {
            Queue.mainQueue().after(time - CACurrentMediaTime(), restore)
        } else {
            restore()
        }
    }
}

/// The source of a menu out of the dictation's controls (the Enhance control's styles, the live card's languages): the
/// control's glass, which the menu grows out of (upwards). The menu stays in the app's window with the control, under
/// the keyboard if one is up, and leaves the keyboard alone.
final class ChatInputDictationMenuReferenceSource: ContextReferenceContentSource {
    private let sourceView: UIView

    let forceDisplayBelowKeyboard = true

    init(sourceView: UIView) {
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: UIScreen.main.bounds, actionsPosition: .top)
    }
}

/// Where each word of `text` ends (UTF-16 offsets): a word is a run between whitespace.
private func chatInputDictationWordEnds(_ text: NSString) -> [Int] {
    var ends: [Int] = []
    var isInWord = false
    for i in 0 ..< text.length {
        let isSpace = (UnicodeScalar(text.character(at: i)).flatMap { CharacterSet.whitespacesAndNewlines.contains($0) }) ?? false
        if isSpace {
            if isInWord {
                ends.append(i)
                isInWord = false
            }
        } else {
            isInWord = true
        }
    }
    if isInWord {
        ends.append(text.length)
    }
    return ends
}

/// A custom emoji's first frame, for a menu icon.
private func chatInputDictationEmojiImage(context: AccountContext, file: TelegramMediaFile) -> Signal<UIImage?, NoError> {
    return Signal { subscriber in
        return context.animationRenderer.loadFirstFrameAsImage(cache: context.animationCache, itemId: file.resource.id.stringRepresentation, size: CGSize(width: 72.0, height: 72.0), fetch: animationCacheFetchFile(context: context, userLocation: .other, userContentType: .sticker, resource: .media(media: .standalone(media: file), resource: file.resource), type: AnimationCacheAnimationType(file: file), keyframeOnly: true, customColor: nil), completion: { image in
            guard let image else {
                return
            }
            subscriber.putNext(UIImage(cgImage: image, scale: 3.0, orientation: .up))
            subscriber.putCompletion()
        })
    }
    |> deliverOnMainQueue
}

/// `rect` of `view` in `target` as it is on screen right now: both are placed through the presentation values all
/// the way up, as anything on the way may be moving (the field grows and the panel with it while words come in).
