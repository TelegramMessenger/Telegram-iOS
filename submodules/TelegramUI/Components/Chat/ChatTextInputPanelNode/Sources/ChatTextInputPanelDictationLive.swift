import Foundation
import UIKit
import Display
import ComponentFlow
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import TextFormat
import AppBundle
import ChatPresentationInterfaceState
import ChatInterfaceState
import ChatInputDictation
import ChatTextInputMediaRecordingButton
import ContextUI
import ChatInputTextNode
import GlassBackgroundComponent

/// A locked voice recording written out live over the chat: a second field (`ChatInputDictationLiveCard`) comes up out
/// of the input field and the recording's words come into it as they are said, heard on the device by a recognizer
/// listening to a fork of what the recording hears. The voice is sent as usual; Edit (a tap on the text) and Enhance
/// take the text into the field instead, as a finished dictation (the voice draft goes, Undo brings it back), its own
/// send button sends the text; a long press picks the language. Over the voice draft the words follow its trim handles.
extension ChatTextInputPanelDictation {
    // MARK: - From the panel

    /// Whether the chat holds a voice draft (a stopped recording waiting to be sent), and the part of it that is kept:
    /// the live card stays as long as the recording it wrote out does, with the words of that part.
    func voiceDraftUpdated(hasDraft: Bool, trimRange: Range<Double>?, duration: Double?) {
        self.hadVoiceDraft = hasDraft
        guard let live = self.live, live.isRecordingOver else {
            return
        }
        if hasDraft {
            live.hasSeenDraft = true
            live.draftDuration = duration
            if !live.hasTrimFromHandles, live.trimRange != trimRange {
                live.trimRange = trimRange
                self.showLiveText(live, crossfade: true)
            }
            if !live.didShowTextSend {
                Queue.mainQueue().justDispatch { [weak self, weak live] in
                    if let self, let live {
                        self.showLiveTextSendIfNeeded(live)
                    }
                }
            }
        } else if live.hasSeenDraft {
            self.endLive(live)
        }
    }

    /// The voice draft's trim handles moved. While they are dragged the words being cut off are selected where they
    /// are, as the waveform fades; once they are let go those words go.
    func voiceTrimUpdated(start: Double, end: Double, isFinal: Bool) {
        guard let live = self.live, live.isRecordingOver else {
            return
        }
        live.hasTrimFromHandles = true
        // The chat hands the change to its recorder (one made from the draft, if it had none): the recording goes on
        // trimmed so.
        live.trimReachedRecorder = true
        live.trimRange = start ..< end
        let all = Set(0 ..< live.transcript.segments.count)
        let kept = chatInputDictationKeptSegments(live.transcript, trimRange: live.trimRange) ?? all
        let displayed = live.displayedSegments ?? all
        if !isFinal {
            live.isTrimming = true
            // Words the handles take back in come back where they were, the others making room for them.
            if !kept.subtracting(displayed).isEmpty {
                self.scheduleLiveRestore(live)
            }
            // The ones they leave out are selected, ready to go.
            self.setLiveHighlights(live, segments: (live.displayedSegments ?? all).subtracting(kept))
        } else {
            live.isTrimming = false
            if live.isRestoreScheduled {
                // Let go of before the words taken back in came back: they come now.
                self.restoreLiveWords(live)
            }
            let displayed = live.displayedSegments ?? all
            let removed = displayed.subtracting(kept)
            if removed.isEmpty {
                self.setLiveHighlights(live, segments: [])
            } else {
                self.deleteLiveWords(live, removed: removed)
            }
        }
    }

    /// The recording is about to be sent as a voice message or thrown away: its card goes with it.
    func liveRecordingWillFinish() {
        if let live = self.live {
            self.endLive(live)
        }
    }

    func takeVoiceDraftPushOut() -> Bool {
        let value = self.voiceDraftPushOut
        self.voiceDraftPushOut = false
        return value
    }

    func takeVoiceDraftReturn() -> Bool {
        let value = self.voiceDraftReturn
        self.voiceDraftReturn = false
        return value
    }

    /// Undo's gathering runs faster than the break-up (0.5 s from all dust): the waveform is whole just as the field has
    /// shrunk back around it (its change takes 0.55 s and is all but done by then), and it shows there.
    static let voiceDraftGatherSpeed: Double = 1.4

    /// The voice draft's text came down into the field: its waveform (`view`, about to go, in the field's `container`)
    /// breaks up into dust where it is, drifting up and away behind the text (the dust goes under `below`, the text's
    /// clipping container). The field grows up by `offset` around it on `transition`, so the dust moves down in the
    /// field by as much and keeps still on screen. False when it cannot (the waveform is then pushed out of the field).
    func dissolveVoiceDraft(_ view: UIView, in container: UIView, below: UIView, offset: CGFloat, transition: ContainedViewLayoutTransition) -> Bool {
        guard view.window != nil, view.superview === container, below.superview === container else {
            return false
        }
        if let dust = self.voiceDraftDust, dust.superview === container, dust.isRunning, dust.isGathering {
            // Undo had it gathering: it breaks up again from where it is.
            transition.updateFrame(view: dust, frame: dust.frame.offsetBy(dx: 0.0, dy: offset))
            dust.disintegrate(completion: { [weak dust] in
                dust?.removeFromSuperview()
            })
            return true
        }
        guard let picture = ChatInputDictationDustView.picture(of: view) else {
            return false
        }
        self.voiceDraftDust?.removeFromSuperview()
        let dust = ChatInputDictationDustView(picture: picture, pictureFrame: view.frame)
        container.insertSubview(dust, belowSubview: below)
        transition.updateFrame(view: dust, frame: dust.frame.offsetBy(dx: 0.0, dy: offset))
        self.voiceDraftDust = dust
        self.voiceDraftPicture = picture
        dust.disintegrate(completion: { [weak dust] in
            dust?.removeFromSuperview()
        })
        return true
    }

    /// Undo gave the voice draft back: its waveform (`view`, just made, at `frame` in the field's `container`) gathers
    /// back out of the dust it broke up into, the break-up played backwards, and shows once it is whole; dust still
    /// breaking up turns back from where it is. The field shrinks back down by `offset` around it on `transition`, so the
    /// dust moves up in the field by as much and keeps still on screen. False when there is no dust to gather it from
    /// (the waveform then comes up into the field instead).
    func gatherVoiceDraft(_ view: UIView, tintMaskView: UIView, frame: CGRect, in container: UIView, below: UIView, offset: CGFloat, transition: ContainedViewLayoutTransition) -> Bool {
        guard let picture = self.voiceDraftPicture, below.superview === container else {
            return false
        }
        view.isHidden = true
        tintMaskView.isHidden = true
        let show: () -> Void = { [weak view, weak tintMaskView] in
            view?.isHidden = false
            tintMaskView?.isHidden = false
        }
        if let dust = self.voiceDraftDust, dust.superview === container, dust.isRunning, !dust.isGathering {
            transition.updateFrame(view: dust, frame: dust.frame.offsetBy(dx: 0.0, dy: -offset))
            dust.gather(speed: ChatTextInputPanelDictation.voiceDraftGatherSpeed, completion: { [weak dust] in
                show()
                dust?.removeFromSuperview()
            })
            return true
        }
        self.voiceDraftDust?.removeFromSuperview()
        let dust = ChatInputDictationDustView(picture: picture, pictureFrame: CGRect(origin: frame.origin, size: picture.size))
        container.insertSubview(dust, belowSubview: below)
        transition.animatePositionAdditive(layer: dust.layer, offset: CGPoint(x: 0.0, y: offset))
        self.voiceDraftDust = dust
        dust.gather(speed: ChatTextInputPanelDictation.voiceDraftGatherSpeed, completion: { [weak dust] in
            show()
            dust?.removeFromSuperview()
        })
        return true
    }

    /// The second field is up over a voice draft (or about to come up out of the field over it): it covers the draft's
    /// own buttons over the composer (view once, record more), which stay out of the way meanwhile.
    var coversVoiceDraftControls: Bool {
        return self.live?.isRecordingOver == true || self.isSplittingBack || self.isMergingIntoField
    }

    /// The voice draft's send once over the card, in `view`, while the card has settled over the draft (not going down
    /// into the field or coming up out of it): centred on record more, as far above it as record more is above the field's
    /// glass (the user, 2026-11-26; `ChatInputDictationLiveCard.sendOnceFrame`). Nil otherwise.
    func liveCardSendOnceFrame(size: CGSize, in view: UIView) -> CGRect? {
        guard let live = self.live, live.isRecordingOver, !self.isSplittingBack, !self.isMergingIntoField, live.card.window != nil, let frame = live.card.sendOnceFrame(size: size) else {
            return nil
        }
        return live.card.convert(frame, to: view)
    }

    /// The second field is going down into the field or coming up out of it: the field's corner button (expand) is out
    /// of sight meanwhile. It sits on the field's own edge, which grows the other way than the island coming down, so it
    /// would ride up across the merging glass; it comes back in its corner once the field has landed.
    var hidesCornerControls: Bool {
        return self.isMergingIntoField || self.isLiveMergeLanding || self.isSplittingBack
    }

    // MARK: - The live card

    /// The recording was locked: its words are written out over the chat from here on, everything said since it
    /// started first.
    func startLive() {
        guard let panel = self.panel, let recordingTap = self.recordingTap, let overlay = panel.viewForOverlayContent, self.current == nil else {
            return
        }
        self.dismissEnhance()
        // Debug builds: a launch-environment candidate list can stand in for the languages.
        let live = Live(recorder: recordingTap.recorder, source: recordingTap.tap, card: ChatInputDictationLiveCard(), languages: ChatInputDictationDebugOverrides.languages(self.dictationLanguages()))
        self.live = live
        self.presentLive(live, in: overlay)
        self.startLiveSession(live)
        self.showLiveMicFace(live)
    }

    /// The recording circle shows the paper plane while the recording is written out, as the field's send button does,
    /// and the voice's lines while it is speaking (the plane grows in as the circle's send icon would).
    private func showLiveMicFace(_ live: Live) {
        guard let panel = self.panel, let theme = panel.presentationInterfaceState?.theme else {
            return
        }
        let scale: CGFloat = 1.4
        let glyphColor = chatInputDictationSendGlyphColor(theme: theme)
        let face = ChatInputDictationSendWaveView(frame: CGRect(x: 0.0, y: 0.0, width: 72.0, height: 72.0), scale: scale)
        let size = face.bounds.size
        face.update(size: size, color: glyphColor, icon: chatInputDictationPaperPlaneImage(scale: scale, color: glyphColor), iconCenter: CGPoint(x: size.width * 0.5, y: size.height * 0.5))
        // The plane first: the lines come out of it once the voice is heard.
        face.startOnGlyph()
        live.micFace = face
        panel.mediaActionButtons.micButton.setLockedIconFace(face, animated: true)
    }

    /// While the voice is recorded the field's own send button is already in its corner once there is text to send, as
    /// the composer's comes in once the first letter is typed: the voice's lines while it is heard, the paper plane once
    /// it falls silent.
    private func showLiveTextSendWhileRecording(_ live: Live) {
        guard !live.isRecordingOver, !live.didShowTextSend, live.rise == nil, !live.isSplitting, self.live === live, !live.text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        live.didShowTextSend = true
        self.layoutLive(transition: .immediate)
        live.card.showTextSend(byDrop: false, animated: live.card.window != nil)
    }

    /// A paused recording goes on: the card is the recording's again (listening, no Enhance, no record more), its text
    /// stays (heard again from the start it comes back the same, then goes on: see `heldText`), and its send button stays
    /// in its corner, the voice's lines again while it is heard. `cut`: the recording was trimmed to it as it went on (the
    /// card's words are rebased on it); `trimAfter`: the part of the recording the words stay kept to (a trim of the
    /// start alone, which the recorder keeps).
    func resumeLive(_ live: Live, cut: Range<Double>?, trimAfter: Range<Double>?) {
        let card = live.card
        if let cut {
            // Times from here on count from the cut's start (`ChatInputDictationRecordingTap.cut`, the seed): so do the
            // words', the ones a recognizer that cannot hear them all again keeps (`sessionTranscript`).
            live.transcript = chatInputDictationLiveTranscript(live.transcript, keeping: cut)
        }
        live.trimRange = trimAfter
        live.hasTrimFromHandles = false
        // The words shown stay until the recognizer has caught up (`heldText`); what they are in the transcript now.
        let built = chatInputDictationBuildText(live.transcript, kept: chatInputDictationKeptSegments(live.transcript, trimRange: live.trimRange))
        if built.text == live.text.string {
            live.displayedSegments = chatInputDictationKeptSegments(live.transcript, trimRange: live.trimRange)
            live.displayedWordRanges = built.wordRanges
            live.displayedPieceRanges = built.pieceRanges
        }
        live.isRecordingOver = false
        live.keepsRecordingWidth = false
        live.hasSeenDraft = false
        live.didShowEnhance = false
        live.enhanceDrop?.stop()
        live.enhanceDrop?.removeFromSuperview()
        live.enhanceDrop = nil
        card.setEnhanceShown(false, animated: true)
        if let micButton = self.panel?.mediaActionButtons.micButton, card.isRecordMoreInSight {
            // Record more goes back into the pause button, turning back into it; the recording's own pause button stays
            // hidden until it is there. Once the microphone is laid out where it is while recording.
            micButton.holdsLockPanel = true
            Queue.mainQueue().justDispatch { [weak card, weak micButton] in
                guard let micButton else {
                    return
                }
                guard let card else {
                    micButton.revealLockPanel()
                    return
                }
                if !card.flyRecordMoreAway(to: micButton.lockedPauseFrame(in: card), completion: { [weak micButton] in
                    micButton?.revealLockPanel()
                }) {
                    micButton.revealLockPanel()
                    card.setRecordMoreShown(false, animated: true)
                }
            }
        } else {
            card.setRecordMoreShown(false, animated: true)
        }
        self.landLiveWords(live, animated: false)
        self.setLiveHighlights(live, segments: [])
        self.startLiveSession(live, keepingText: true)
        self.showLiveTextSendWhileRecording(live)
        self.showLiveMicFace(live)
    }

    /// What a tap on the second field does, at once, or once it has come out of the field if it still is (Undo).
    private func performLiveAction(_ live: Live?, _ action: @escaping () -> Void) {
        guard let live, self.live === live else {
            return
        }
        if live.isSplitting {
            live.pendingAction = action
        } else {
            action()
        }
    }

    /// Puts the card up, out of the field.
    private func presentLive(_ live: Live, in overlay: UIView, split: LiveSplit? = nil) {
        guard let panel = self.panel else {
            return
        }
        let card = live.card
        card.isEnhanceAvailable = panel.isAIEnabled
        // Nothing of it shows before the drop it comes out of.
        card.prepareForRise()
        overlay.addSubview(card)
        card.setText(live.text)
        let textView = live.text.textView
        live.textEffect.textView = textView
        live.textEffect.fieldView = card.lightFieldView
        live.textEffect.apply = { [weak self, weak live] runs in
            guard let self, let live else {
                return
            }
            live.effectRuns = runs
            self.applyLiveColors(live)
        }
        live.textEffect.wordAppeared = { [weak card] in
            card?.textUpdated(isEmpty: false, wordAppeared: true)
        }
        card.edit = { [weak self, weak live] index in
            self?.performLiveAction(live) { [weak self] in
                self?.takeLiveIntoFieldForEditing(caretIndex: index)
            }
        }
        card.enhance = { [weak self, weak live] in
            self?.performLiveAction(live) { [weak self] in
                self?.takeLiveIntoField(enhancing: true)
            }
        }
        card.changeLanguage = { [weak self] sourceView in
            self?.presentLanguageMenu(sourceView: sourceView)
        }
        card.sendText = { [weak self, weak live] in
            self?.performLiveAction(live) { [weak self] in
                self?.sendLiveText()
            }
        }
        card.recordMore = { [weak self, weak live] in
            self?.performLiveAction(live) { [weak self] in
                self?.panel?.interfaceInteraction?.resumeMediaRecording()
            }
        }
        card.heightChanged = { [weak self] in
            // The chat's fade at the bottom keeps up with it.
            self?.panel?.updateHeight(true)
        }
        self.layoutLive(transition: .immediate)
        if let split {
            card.setListening(false)
            self.showLiveText(live, crossfade: false)
            self.splitLive(live, split)
        } else if !self.riseLive(live) {
            card.revealContent()
            card.finishRise()
        }
        Queue.mainQueue().justDispatch { [weak self] in
            self?.panel?.updateHeight(true)
        }
    }

    /// Undo: the second field comes up out of the input field (see `splitBackToVoice`).
    private func splitLive(_ live: Live, _ split: LiveSplit) {
        let card = live.card
        guard let panel = self.panel, let theme = panel.presentationInterfaceState?.theme, let overlay = card.superview, card.window != nil else {
            split.control?.removeFromSuperview()
            card.revealContent()
            card.finishRise()
            return
        }
        let transition = split.transition
        let glassContainer = panel.glassBackgroundContainer.contentView
        card.setEnhanceShown(true, animated: false)
        card.showTextSend(byDrop: false, animated: false)
        // It comes up out of the second field once that is out of the input field.
        card.setRecordMoreShown(true, animated: false, emergesLater: true)
        card.prepareForSplit()
        live.isSplitting = true

        // A piece of the field's glass, one surface with it, rises out of it to the second field's place, where the
        // second field's own glass takes over.
        let target = card.convert(card.glassFrame, to: glassContainer)
        let isDark = theme.overallDarkAppearance
        let piece = GlassBackgroundView()
        piece.isUserInteractionEnabled = false
        piece.frame = split.fieldRect
        piece.update(size: split.fieldRect.size, cornerRadius: min(card.glassCornerRadius, split.fieldRect.height * 0.5), isDark: isDark, tintColor: .init(kind: .panel), transition: .immediate)
        glassContainer.addSubview(piece)
        piece.update(size: target.size, cornerRadius: card.glassCornerRadius, isDark: isDark, tintColor: .init(kind: .panel), transition: ComponentTransition(transition))
        transition.updateFrame(view: piece, frame: target, completion: { [weak self, weak live, weak card, weak piece] _ in
            card?.finishSplit()
            piece?.removeFromSuperview()
            if let panel = self?.panel, panel.isFocused {
                // Back out of the field it was being edited in, with the keyboard up: the keyboard goes as it came, the
                // second field going down with the panel, its words going over to its lines as the field narrows.
                panel.ensureUnfocused()
            }
            if let live {
                live.isSplitting = false
                // A tap on it on its way out is done now.
                if let action = live.pendingAction {
                    live.pendingAction = nil
                    action()
                }
            }
        })

        // The text sets off from where it is in the field: from its start, or its end when the field is scrolled (the
        // second field sets off as tall as the field shows the text, and closes in to its three lines and a half).
        var textOffset = CGPoint(x: 0.0, y: split.fieldRect.minY - target.minY)
        if let frames = split.fieldTextFrames {
            let useLast = split.isFieldScrolled
            if let from = card.textCharacterFrame(last: useLast, in: overlay) {
                let to = useLast ? frames.last : frames.first
                textOffset = CGPoint(x: to.minX - from.minX, y: to.minY - from.minY)
            }
        }
        if let snapshot = split.textSnapshot {
            snapshot.frame = overlay.convert(snapshot.frame, to: card)
        }
        // Enhance comes from where the field's control is, which goes up there (the send button comes up in the field).
        var enhanceOffset: CGPoint?
        if let control = split.control {
            if let to = card.enhanceFrame(in: overlay), control.superview === overlay {
                let from = control.frame
                let offset = CGPoint(x: from.minX - to.minX, y: from.minY - to.minY)
                enhanceOffset = offset
                transition.animatePositionAdditive(layer: control.layer, offset: CGPoint(), to: CGPoint(x: -offset.x, y: -offset.y), removeOnCompletion: false, completion: { [weak control] _ in
                    control?.removeFromSuperview()
                })
                control.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.22, removeOnCompletion: false)
            } else {
                control.animateOut(completion: { [weak control] in
                    control?.removeFromSuperview()
                })
            }
        }
        let dissolvesText = split.fieldText.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) != live.text.string.trimmingCharacters(in: .whitespacesAndNewlines) } ?? true
        card.moveOutOfField(offset: textOffset, textSnapshot: split.textSnapshot, dissolvesText: dissolvesText, enhanceOffset: enhanceOffset, transition: transition)
    }

    /// Once the recording waits as a draft: the field's own send button comes in where it is, as the composer's does when
    /// the first letter is typed, and Enhance comes out of the attachment button's island as a drop of its glass that
    /// shoots up round the fields' corner and spreads out into it.
    private func showLiveTextSendIfNeeded(_ live: Live) {
        guard live.isRecordingOver, live.hasSeenDraft, live.rise == nil, !live.isSplitting, self.live === live else {
            return
        }
        if !live.didShowTextSend, !chatInputDictationKeptText(live.transcript, trimRange: live.trimRange).isEmpty {
            live.didShowTextSend = true
            self.layoutLive(transition: .immediate)
            live.card.showTextSend(byDrop: false, animated: live.card.window != nil)
        }
        // The recording can go on from here, as from the composer's own button the field covers.
        live.card.setRecordMoreShown(true, animated: live.card.window != nil)
        if !live.didShowEnhance {
            live.didShowEnhance = true
            self.raiseLiveEnhance(live)
        }
    }

    private func raiseLiveEnhance(_ live: Live) {
        let card = live.card
        guard let panel = self.panel, let theme = panel.presentationInterfaceState?.theme, card.window != nil, let overlay = card.superview else {
            card.setEnhanceShown(true, animated: false)
            return
        }
        let glassContainer = panel.glassBackgroundContainer.contentView
        let island = panel.attachmentButtonBackground
        guard panel.isAIEnabled, island.superview === glassContainer, island.alpha > 0.0 else {
            card.setEnhanceShown(true, animated: true)
            return
        }
        card.setEnhanceShown(true, animated: false, byDrop: true)
        let target = card.enhanceGlassFrame(in: glassContainer)
        let cardField = card.convert(card.glassFrame, to: glassContainer)
        let drop = ChatInputDictationEnhanceDrop(theme: theme)
        glassContainer.insertSubview(drop, aboveSubview: island)
        // It draws its glass where it is in its superview, whose bounds it is given.
        drop.frame = glassContainer.bounds
        live.enhanceDrop = drop
        drop.rise(from: CGPoint(x: island.frame.midX, y: island.frame.minY), into: target, fieldTop: cardField.minY, fieldLeft: cardField.minX, spreading: { [weak card, weak overlay] drop in
            guard let card, let overlay else {
                drop.stop()
                drop.removeFromSuperview()
                return
            }
            // Clear of the fields, it leaves their glass container (it would merge with their glass) for the card's,
            // under it.
            drop.reparent(to: overlay, below: card)
            drop.frame = overlay.bounds
            card.revealEnhance()
        }, completed: { [weak live, weak card] drop in
            drop.removeFromSuperview()
            if let live, live.enhanceDrop === drop {
                live.enhanceDrop = nil
            }
            card?.finishEnhance()
        })
    }

    /// The second field comes up out of the input field: a drop of the field's glass swells out of its top edge, the
    /// two one surface (they share a glass container) until it pinches off, flies up a little past the second field's
    /// place and opens out into it. False where that cannot be done.
    private func riseLive(_ live: Live) -> Bool {
        guard let panel = self.panel, let theme = panel.presentationInterfaceState?.theme, let overlay = live.card.superview, live.card.window != nil else {
            return false
        }
        let glassContainer = panel.glassBackgroundContainer.contentView
        let fieldView = panel.textInputContainerBackgroundView
        guard fieldView.superview === glassContainer else {
            return false
        }
        let fieldRect = chatInputDictationOnScreenRect(CGRect(origin: CGPoint(), size: (fieldView.layer.presentation() ?? fieldView.layer).bounds.size), of: fieldView, in: glassContainer)
        guard fieldRect.width > 60.0 else {
            return false
        }
        let card = live.card
        card.prepareForRise()
        let rise = ChatInputDictationLiveDrop(theme: theme, maxCornerRadius: 20.0)
        rise.frameUpdated = { [weak card] rise in
            guard let card, let superview = rise.superview else {
                return
            }
            card.followRise(frame: card.convert(rise.glassFrame, from: superview), cornerRadius: rise.cornerRadius)
        }
        glassContainer.addSubview(rise)
        // It draws its glass where it is in its superview, whose bounds it is given.
        rise.frame = glassContainer.bounds
        live.rise = rise
        // Out of the middle of the recording's controls, over Cancel.
        var originX: CGFloat?
        if let cancel = panel.audioRecordingCancelIndicator, cancel.window != nil, cancel.alpha > 0.0 {
            originX = cancel.convert(CGPoint(x: cancel.bounds.midX, y: cancel.bounds.midY), to: glassContainer).x
        }
        rise.rise(fromTopOf: fieldRect, originX: originX, into: { [weak card] rise in
            guard let card, let superview = rise.superview else {
                return rise.glassFrame
            }
            return card.convert(card.glassFrame, to: superview)
        }, separated: { [weak card, weak overlay] rise in
            guard let card, let overlay else {
                return
            }
            // Clear of the field, it leaves the field's glass container for the card's, under its text.
            rise.reparent(to: overlay, below: card)
            rise.frame = overlay.bounds
        }, opening: { [weak card] _ in
            card?.revealContent()
        }, completed: { [weak self, weak live, weak card] rise in
            card?.finishRise()
            rise.removeFromSuperview()
            if let live, live.rise === rise {
                live.rise = nil
                // Its send button comes in once it has opened out (over a voice draft, out of the composer's).
                self?.showLiveTextSendWhileRecording(live)
                self?.showLiveTextSendIfNeeded(live)
            }
        })
        return true
    }

    /// A recognizer for the card's languages, from the recording's first moment (a language change starts over).
    private func startLiveSession(_ live: Live, keepingText: Bool = false) {
        live.session?.cancel()
        live.session = nil
        live.downloadProgress = nil
        // What is written so far, for the part of the recording the new recognizer may not hear (it hears what the tap
        // still keeps: the last `ChatInputDictationRecordingTap.maximumDuration`).
        let earlier: ChatInputDictationSession.Transcript? = live.transcript.segments.isEmpty ? nil : live.transcript
        if keepingText, !live.text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // Heard again from the start, the text would go and come back: it stays as it is until the recognizer has
            // caught up with it (and the transcript with it, for what is sent or edited meanwhile).
            live.heldText = live.text.string
            live.heldTranscript = nil
            live.heldReplacesText = false
            live.heldTextTimedOut = false
            live.heldTextGeneration += 1
        } else {
            live.heldText = nil
            live.heldTranscript = nil
            live.heldReplacesText = false
            live.heldTextTimedOut = false
            live.transcript = ChatInputDictationSession.Transcript(finalized: "", volatile: "")
            live.text.setText("")
            live.displayedSegments = nil
            live.displayedWordRanges = [:]
            live.displayedPieceRanges = [:]
            live.textEffect.resetText("", location: 0)
            live.card.textUpdated(isEmpty: true, wordAppeared: false)
        }
        live.card.setListening(!live.isRecordingOver)

        // A language picked from the menu is written as it is; otherwise tinylid picks among the candidates. The
        // person's languages go with it (an install it asks for never releases their Apple reservations).
        let languages = live.pickedLocale.map { live.languages.picked($0) } ?? live.languages
        // Debug builds: a launch-environment clip can stand in for the microphone.
        let audio = ChatInputDictationDebugOverrides.audio(live.source.fork())
        let session = ChatInputDictationSession(audio: audio, languages: languages)
        session.fileEncoder = self.panel?.context.map { ChatInputDictationModels.fileEncoder(context: $0) } ?? .own(reason: "no account")
        // One recording, one slot in Debug Settings ▸ "Record Dictation Audio", however many times it is heard again.
        session.archiveTake = live.archiveTake
        session.languageConfirmed = { [weak self] language in
            self?.panel?.recordDictationLanguage(language)
        }
        live.session = session
        // Where the recognizer starts hearing is settled once the fork is attached, before its first transcript.
        live.sessionTranscript = { transcript in
            return chatInputDictationLiveJoinedTranscript(earlier: earlier, heard: transcript, heardFrom: audio.handedOverStart)
        }
        let heldTextGeneration = live.heldTextGeneration
        session.started = { [weak self, weak live, weak session] in
            guard let self, let live, let session, live.session === session else {
                return
            }
            if live.heldText != nil, live.heldTextGeneration == heldTextGeneration {
                // Caught up or not by then: what it has heard is shown. It hears the recording again as fast as it can,
                // so the longer the recording, the longer it takes.
                Queue.mainQueue().after(chatInputDictationLiveHoldDuration(heardDuration: live.draftDuration), { [weak self, weak live] in
                    guard let self, let live, self.live === live, live.heldText != nil, live.heldTextGeneration == heldTextGeneration else {
                        return
                    }
                    if let transcript = live.heldTranscript {
                        self.showLiveTranscript(transcript, live: live, isFinal: true)
                    } else {
                        // Nothing written yet: the next update is the first after the hold, and comes in over the text
                        // shown by the release rule, not typed in from its first difference.
                        self.releaseHeldText(live)
                        live.heldTextTimedOut = true
                    }
                })
            }
        }
        session.downloadProgressUpdated = { [weak self, weak live, weak session] progress in
            guard let self, let live, self.live === live, live.session === session else {
                return
            }
            // Laid out again only when the whole percent shown changes.
            let percent = progress.map { Int((min(max($0, 0.0), 1.0) * 100.0).rounded(.down)) }
            let previous = live.downloadProgress.map { Int((min(max($0, 0.0), 1.0) * 100.0).rounded(.down)) }
            live.downloadProgress = progress
            if percent != previous {
                self.layoutLive(transition: .immediate)
            }
        }
        session.levelUpdated = { [weak live, weak session] level in
            guard let live, live.session === session else {
                return
            }
            live.card.setLevel(CGFloat(level))
            live.micFace?.setLevel(CGFloat(level))
        }
        session.transcriptUpdated = { [weak self, weak live, weak session] transcript, replacesText in
            guard let self, let live, let session, self.live === live, live.session === session else {
                return
            }
            live.heardLanguage = session.language ?? live.heardLanguage
            self.showLiveTranscript(live.sessionTranscript?(transcript) ?? transcript, live: live, replacesText: replacesText)
        }
        session.finished = { [weak self, weak live, weak session] transcript in
            guard let self, let live, let session, self.live === live, live.session === session else {
                return
            }
            live.heardLanguage = session.language ?? live.heardLanguage
            live.confirmedLanguage = session.confirmedLanguage ?? live.confirmedLanguage
            // The stop's pass over the whole recording may have written it anew: shown as it is now.
            self.showLiveTranscript(live.sessionTranscript?(transcript) ?? transcript, live: live, isFinal: true)
            live.session = nil
            let wasDownloading = live.downloadProgress != nil
            live.downloadProgress = nil
            live.card.setListening(false)
            let hasText = !live.transcript.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || live.heldText != nil
            switch chatInputDictationLiveFinalAction(hasText: hasText, awaitsText: live.awaitsTextForField) {
            case .endCard:
                // Nothing recognized: no card, no Enhance (the user, 2026-11-26); a voice draft keeps its own controls.
                self.endLive(live)
                return
            case .takeIntoField:
                self.takeLiveIntoField(enhancing: false)
                return
            case .keepCard:
                break
            }
            if wasDownloading {
                // The download line goes from an empty card.
                self.layoutLive(transition: .immediate)
            }
        }
        session.failed = { [weak self, weak live, weak session] failure in
            guard let self, let live, self.live === live, live.session === session else {
                return
            }
            dictationLog("live: failed (\(failure))")
            live.session = nil
            live.downloadProgress = nil
            live.card.setListening(false)
            if live.transcript.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, live.heldText == nil {
                // Nothing was written out: the card goes, quietly; the recording goes on as the voice message it is
                // (on-device only, an offline first lock fails to download the models).
                self.endLive(live)
            } else if live.awaitsTextForField {
                // A chat that doesn't accept voice, waiting for it: what was written goes into the field.
                self.takeLiveIntoField(enhancing: false)
            } else {
                self.layoutLive(transition: .immediate)
            }
        }
        session.start()
        if live.isRecordingOver {
            // A stopped recording: what was kept is all there is. The fork replays it (once the models are in) and then
            // ends, and the recognizer finishes.
            session.stop()
        }
    }

    /// `replacesText`: Apple's stand-in's text gives way to the pack's in one piece (the session's hand-over).
    private func showLiveTranscript(_ transcript: ChatInputDictationSession.Transcript, live: Live, isFinal: Bool = false, replacesText: Bool = false) {
        var replacesText = replacesText
        if live.heldText != nil || live.heldTextTimedOut {
            // Heard again from the start after a pause: what was shown stays until this has caught up with it (counted as
            // it would be shown). Let go (or the first update after the hold's timer let it go) over the text shown: as a
            // whole when a replacement was held, or when it parts from that text before its last word (Apple's text, then
            // tinyasr's, after Record more); typed in, those words would go and come back.
            let keptText = chatInputDictationKeptText(transcript, trimRange: live.trimRange)
            guard let releaseReplacesText = chatInputDictationLiveUpdateReplacesText(heldWordCount: live.heldText.map { chatInputDictationWordCount($0) }, releasedByTimer: live.heldTextTimedOut, shownText: live.text.string, text: keptText, isFinal: isFinal, replacesText: replacesText || live.heldReplacesText) else {
                live.heldTranscript = transcript
                // A replacement held is kept for the release: an update after it would otherwise type it in.
                live.heldReplacesText = live.heldReplacesText || replacesText
                return
            }
            replacesText = releaseReplacesText
            live.heldTextTimedOut = false
            if live.heldText != nil {
                self.releaseHeldText(live)
            }
        }
        live.transcript = transcript
        if replacesText {
            // The stand-in is transparent to the user: the pack's text blends in over Apple's as a whole, laid out at once
            // (trimmed as the handles leave it), and no word of it comes in again as dictated words do.
            self.showLiveText(live, crossfade: true)
            self.showLiveTextSendIfNeeded(live)
            return
        }
        if let trimRange = live.trimRange, trimRange.upperBound.isFinite {
            // Heard again (another language) with a part trimmed off: shown as it is, without words coming in.
            self.showLiveText(live, crossfade: false)
            return
        }
        if !live.wordFlight.isEmpty {
            // Words on their way to new places are the old text's: they land first.
            self.landLiveWords(live, animated: false)
        }
        // Without a trim, all of it; a trim of the start alone (a resumed recording's, `chatInputDictationLiveTrimAfterResume`)
        // keeps its first words off while the new ones come in at the end as dictated words do.
        let kept = chatInputDictationKeptSegments(transcript, trimRange: live.trimRange)
        let built = chatInputDictationBuildText(transcript, kept: kept)
        var text = built.text
        if kept == nil {
            // All of it, as the recognizer wrote it.
            text = transcript.text
            while text.hasPrefix(" ") {
                text.removeFirst()
            }
        }
        var volatileTail = transcript.volatile
        if let space = volatileTail.rangeOfCharacter(from: .whitespacesAndNewlines, options: .backwards) {
            volatileTail = String(volatileTail[space.upperBound...])
        }
        // The words that stay move from where they are now to where the new text puts them.
        live.textEffect.willChangeText(to: text, location: 0)
        live.text.setText(text)
        live.displayedSegments = kept
        live.displayedWordRanges = built.wordRanges
        live.displayedPieceRanges = built.pieceRanges
        live.textEffect.setText(text, volatileLength: min((volatileTail as NSString).length, (text as NSString).length), location: 0)
        live.card.textUpdated(isEmpty: text.isEmpty, wordAppeared: false)
        self.showLiveTextSendWhileRecording(live)
        self.showLiveTextSendIfNeeded(live)
    }

    /// The text held over a pause (`heldText`) gives way to what the recognizer hears now: the recording as it goes on,
    /// trimmed as its draft was (the card's trim was set for it as it went on, `resumeLive`).
    private func releaseHeldText(_ live: Live) {
        live.heldText = nil
        live.heldTranscript = nil
        live.heldReplacesText = false
        live.heldTextGeneration += 1
    }

    /// Shows the transcript as the trim handles leave it, without words coming in; `crossfade`: the old text fades out
    /// over the new (`chatInputDictationFadeOutText`), which is there at once at full strength, so the words both share
    /// don't dim. While the handles are being dragged every word shows, those they cut off selected (a final text that
    /// came in meanwhile has words of its own).
    private func showLiveText(_ live: Live, crossfade: Bool) {
        self.landLiveWords(live, animated: false)
        let kept = chatInputDictationKeptSegments(live.transcript, trimRange: live.trimRange)
        live.displayedSegments = live.isTrimming ? nil : kept
        if crossfade {
            chatInputDictationFadeOutText(of: live.text.textView)
        }
        self.renderLiveText(live, inserted: [])
        if live.isTrimming, let kept {
            self.setLiveHighlights(live, segments: Set(0 ..< live.transcript.segments.count).subtracting(kept))
        } else {
            self.setLiveHighlights(live, segments: [])
        }
    }

    /// Lays out the words shown; `inserted` (segment indices) come in as dictated words do, the rest stays still.
    private func renderLiveText(_ live: Live, inserted: Set<Int>) {
        let built = chatInputDictationBuildText(live.transcript, kept: live.displayedSegments)
        live.displayedWordRanges = built.wordRanges
        live.displayedPieceRanges = built.pieceRanges
        live.text.setText(built.text)
        if inserted.isEmpty {
            live.textEffect.resetText(built.text, location: 0)
        } else {
            live.textEffect.insertText(built.text, insertedRanges: inserted.compactMap { built.pieceRanges[$0] }, location: 0)
        }
        live.vanishingRanges = []
        live.card.textUpdated(isEmpty: built.text.isEmpty, wordAppeared: !inserted.isEmpty)
        self.showLiveTextSendWhileRecording(live)
    }

    /// Selects the words the trim handles are cutting off as text is selected: one stretch for each run of them, the
    /// spaces and punctuation between them included, on the selection's tinted ground; the words keep their color.
    private func setLiveHighlights(_ live: Live, segments: Set<Int>) {
        guard let theme = self.panel?.presentationInterfaceState?.theme else {
            return
        }
        let text = live.text.string as NSString
        let order = live.displayedWordRanges.sorted(by: { $0.value.location < $1.value.location })
        var ranges: [NSRange] = []
        var run: (start: Int, end: Int)?
        for (index, word) in order {
            if segments.contains(index) {
                // The word with its punctuation, not the space after it.
                var end = NSMaxRange(live.displayedPieceRanges[index] ?? word)
                while end > NSMaxRange(word), end <= text.length, let scalar = UnicodeScalar(text.character(at: end - 1)), CharacterSet.whitespacesAndNewlines.contains(scalar) {
                    end -= 1
                }
                run = (run?.start ?? word.location, end)
            } else if let current = run {
                ranges.append(NSRange(location: current.start, length: current.end - current.start))
                run = nil
            }
        }
        if let current = run {
            ranges.append(NSRange(location: current.start, length: current.end - current.start))
        }
        guard ranges != live.highlightedRanges else {
            return
        }
        live.highlightedRanges = ranges
        live.text.setHighlights(ranges, color: theme.chat.inputPanel.panelControlAccentColor.withMultipliedAlpha(0.22))
        self.applyLiveColors(live)
    }

    /// The trim handles were let go: the selected words lift off and dissolve, then the rest closes up.
    private func deleteLiveWords(_ live: Live, removed: Set<Int>) {
        let ranges = removed.compactMap { live.displayedWordRanges[$0] }
        let textView = live.text.textView
        // Words still on their way back (the handles let go of at once) go from where they are.
        for index in removed {
            if let layer = live.wordFlight.removeValue(forKey: index) {
                chatInputDictationDissolveWord(layer: layer)
            }
        }
        for range in ranges where textView.alpha > 0.0 {
            for rect in live.text.visibleRects(for: range) {
                guard let snapshot = textView.resizableSnapshotView(from: rect.insetBy(dx: -2.0, dy: -1.0), afterScreenUpdates: false, withCapInsets: .zero), let superview = textView.superview else {
                    continue
                }
                snapshot.frame = textView.convert(rect.insetBy(dx: -2.0, dy: -1.0), to: superview)
                superview.addSubview(snapshot)
                let layer = snapshot.layer
                layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false, completion: { [weak snapshot] _ in
                    snapshot?.removeFromSuperview()
                })
                layer.animateScale(from: 1.0, to: 0.7, duration: 0.3, removeOnCompletion: false)
                layer.animatePosition(from: CGPoint(), to: CGPoint(x: 0.0, y: -8.0), duration: 0.3, removeOnCompletion: false, additive: true)
                chatInputDictationAnimateBlur(layer: layer, from: 0.0, to: 6.0, duration: 0.26)
            }
        }
        // The words themselves give way to their dissolving copies.
        live.vanishingRanges = ranges
        live.text.setHighlights([], color: .clear)
        live.highlightedRanges = []
        self.applyLiveColors(live)
        // As they go, the words that stay close up: each glides from where it is to its place in the new lines. The
        // words kept are found when that happens: a final text may have come in meanwhile, with indices of its own.
        Queue.mainQueue().after(0.2, { [weak self, weak live] in
            guard let self, let live, self.live === live, !live.isTrimming else {
                return
            }
            self.reflowLiveText(live, to: chatInputDictationKeptSegments(live.transcript, trimRange: live.trimRange))
        })
    }

    /// Lays the words shown out anew as `segments` (nil: all of them), on the card's own transition. Words that stay on
    /// their line (or go up or down with all of it) glide to their new places: as the card grows or shrinks round the
    /// lines, that keeps them still on screen. Words that change lines leave the old one the way the words flow and come
    /// into the new one from its far side, and words coming back come into focus where they go. Copies of the words do
    /// it, drawn as the text draws them, the text itself hidden until they land.
    private func reflowLiveText(_ live: Live, to segments: Set<Int>?) {
        let textView = live.text.textView
        guard let container = textView.superview, textView.window != nil, textView.bounds.width > 1.0 else {
            self.landLiveWords(live, animated: false)
            live.displayedSegments = segments
            self.renderLiveText(live, inserted: [])
            self.applyLiveColors(live)
            return
        }
        let lineHeight = live.text.lineHeight
        // The text as drawn now, for copies of words leaving their lines.
        let oldImage = textView.alpha > 0.0 ? live.text.drawnImage() : nil
        // Where each word is now: on its way (its copy, as it is), or in the text.
        var sources: [Int: (layer: CALayer?, center: CGPoint, rect: CGRect?)] = [:]
        for index in live.displayedWordRanges.keys {
            if let layer = live.wordFlight.removeValue(forKey: index) {
                let presentation = layer.presentation() ?? layer
                let position = presentation.position
                let transform = presentation.transform
                let opacity = presentation.opacity
                layer.removeAllAnimations()
                layer.filters = nil
                layer.position = position
                layer.transform = transform
                layer.opacity = opacity
                sources[index] = (layer, position, nil)
            } else if textView.alpha > 0.0, let rect = live.text.wordRect(for: self.liveWordRange(live, index)) {
                let frame = textView.convert(rect, to: container)
                sources[index] = (nil, CGPoint(x: frame.midX, y: frame.midY), rect)
            }
        }
        for (_, layer) in live.wordFlight {
            chatInputDictationDissolveWord(layer: layer)
        }
        live.wordFlight = [:]

        live.displayedSegments = segments
        self.renderLiveText(live, inserted: [])
        self.applyLiveColors(live)
        guard let image = live.text.drawnImage() else {
            for (_, source) in sources {
                source.layer?.removeFromSuperlayer()
            }
            textView.alpha = 1.0
            return
        }
        func makeCopy(_ image: UIImage, _ rect: CGRect, center: CGPoint) -> CALayer {
            let layer = CALayer()
            chatInputDictationSetWordContents(layer: layer, image: image, rect: rect)
            layer.bounds = CGRect(origin: CGPoint(), size: rect.size)
            layer.position = center
            container.layer.addSublayer(layer)
            return layer
        }
        // The card's own transition (see `ChatInputDictationLiveCard.textUpdated`).
        let transition = chatInputDictationLayoutTransition
        let flowDistance: CGFloat = 26.0

        var flight: [Int: CALayer] = [:]
        for index in live.displayedWordRanges.keys {
            guard let rect = live.text.wordRect(for: self.liveWordRange(live, index)) else {
                continue
            }
            let target = textView.convert(rect, to: container)
            let center = CGPoint(x: target.midX, y: target.midY)
            guard let source = sources.removeValue(forKey: index) else {
                // Back where it was: it comes into focus there, as it went.
                let layer = makeCopy(image, rect, center: center)
                layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.26)
                layer.animateSpring(from: 0.7 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.5, stiffness: 900.0, damping: 110.0)
                layer.animatePosition(from: CGPoint(x: 0.0, y: -8.0), to: CGPoint(), duration: 0.4, additive: true)
                chatInputDictationAnimateBlur(layer: layer, from: 6.0, to: 0.0, duration: 0.3)
                flight[index] = layer
                continue
            }
            let dx = center.x - source.center.x
            let dy = center.y - source.center.y
            if abs(dy) > lineHeight * 0.5 && abs(dx) > 40.0 {
                // Off to another line: it leaves this one the way the words flow, and comes into the other from its far
                // side.
                let direction: CGFloat = dx > 0.0 ? 1.0 : -1.0
                var outgoing = source.layer
                if outgoing == nil, let oldImage, let oldRect = source.rect {
                    outgoing = makeCopy(oldImage, oldRect, center: source.center)
                }
                if let outgoing {
                    outgoing.animatePosition(from: CGPoint(), to: CGPoint(x: -direction * flowDistance, y: 0.0), duration: 0.3, removeOnCompletion: false, additive: true)
                    outgoing.animateAlpha(from: CGFloat(outgoing.opacity), to: 0.0, duration: 0.22, removeOnCompletion: false, completion: { [weak outgoing] _ in
                        outgoing?.removeFromSuperlayer()
                    })
                }
                let incoming = makeCopy(image, rect, center: center)
                incoming.animateAlpha(from: 0.0, to: 1.0, duration: 0.26, delay: 0.06)
                transition.animatePositionAdditive(layer: incoming, offset: CGPoint(x: direction * flowDistance, y: 0.0))
                flight[index] = incoming
                continue
            }
            // Along its line, or with all of it: it glides.
            let layer = source.layer ?? makeCopy(image, rect, center: center)
            // As the new lines draw it (a first word gets its capital).
            chatInputDictationSetWordContents(layer: layer, image: image, rect: rect)
            layer.bounds = CGRect(origin: CGPoint(), size: rect.size)
            layer.position = center
            if abs(dx) > 0.5 || abs(dy) > 0.5 {
                transition.animatePosition(layer: layer, from: source.center, to: center)
            }
            if layer.opacity < 1.0 {
                let opacity = CGFloat(layer.opacity)
                layer.opacity = 1.0
                layer.animateAlpha(from: opacity, to: 1.0, duration: 0.2)
            }
            let transform = layer.transform
            if !CATransform3DIsIdentity(transform) {
                let scale = sqrt(transform.m11 * transform.m11 + transform.m12 * transform.m12)
                layer.transform = CATransform3DIdentity
                layer.animateSpring(from: scale as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.4, stiffness: 900.0, damping: 110.0)
            }
            flight[index] = layer
        }
        // Words that went out of sight fade where they are.
        for (_, source) in sources {
            if let layer = source.layer {
                chatInputDictationDissolveWord(layer: layer)
            }
        }
        live.wordFlight = flight
        textView.alpha = 0.0
        live.wordFlightGeneration += 1
        let generation = live.wordFlightGeneration
        Queue.mainQueue().after(0.5, { [weak self, weak live] in
            guard let self, let live, live.wordFlightGeneration == generation else {
                return
            }
            self.landLiveWords(live, animated: true)
        })
    }

    /// Words the handles take back in come back together, a moment after the first of them: a drag over several brings
    /// them in one go, the rest of the text making room once.
    private func scheduleLiveRestore(_ live: Live) {
        guard !live.isRestoreScheduled else {
            return
        }
        live.isRestoreScheduled = true
        Queue.mainQueue().after(0.2, { [weak self, weak live] in
            guard let self, let live, self.live === live, live.isRestoreScheduled else {
                return
            }
            self.restoreLiveWords(live)
        })
    }

    private func restoreLiveWords(_ live: Live) {
        live.isRestoreScheduled = false
        let all = Set(0 ..< live.transcript.segments.count)
        let kept = chatInputDictationKeptSegments(live.transcript, trimRange: live.trimRange) ?? all
        let displayed = live.displayedSegments ?? all
        let added = kept.subtracting(displayed)
        guard !added.isEmpty else {
            return
        }
        let updated = displayed.union(added)
        self.reflowLiveText(live, to: updated == all ? nil : updated)
        if live.isTrimming {
            self.setLiveHighlights(live, segments: (live.displayedSegments ?? all).subtracting(kept))
        }
    }

    /// The words on their way are in place: the text shows again, and their copies go.
    private func landLiveWords(_ live: Live, animated: Bool) {
        live.wordFlightGeneration += 1
        let layers = live.wordFlight
        live.wordFlight = [:]
        live.text.textView.alpha = 1.0
        for (_, layer) in layers {
            if animated {
                // Over the text, in the very place: they fade off it.
                layer.animateAlpha(from: CGFloat(layer.opacity), to: 0.0, duration: 0.08, removeOnCompletion: false, completion: { [weak layer] _ in
                    layer?.removeFromSuperlayer()
                })
            } else {
                layer.removeFromSuperlayer()
            }
        }
    }

    /// A word shown with its punctuation, not the space after it.
    private func liveWordRange(_ live: Live, _ index: Int) -> NSRange {
        guard let word = live.displayedWordRanges[index] else {
            return NSRange(location: NSNotFound, length: 0)
        }
        let text = live.text.string as NSString
        var end = NSMaxRange(live.displayedPieceRanges[index] ?? word)
        while end > NSMaxRange(word), end <= text.length, let scalar = UnicodeScalar(text.character(at: end - 1)), CharacterSet.whitespacesAndNewlines.contains(scalar) {
            end -= 1
        }
        return NSRange(location: word.location, length: end - word.location)
    }

    /// The text effect's colors, with the dissolving words gone (selected ones keep theirs, as selected text does).
    private func applyLiveColors(_ live: Live) {
        var overrides: [(range: NSRange, color: UIColor)] = []
        for range in live.vanishingRanges {
            overrides.append((range, .clear))
        }
        var runs: [(range: NSRange, color: UIColor)] = []
        for run in live.effectRuns {
            var pieces = [run.range]
            for override in overrides {
                pieces = pieces.flatMap { chatInputDictationSubtract(override.range, from: $0) }
            }
            for piece in pieces {
                runs.append((piece, run.color))
            }
        }
        runs.append(contentsOf: overrides)
        runs.sort(by: { $0.range.location < $1.range.location })
        live.text.textView.setTransientTextColors(runs)
    }

    /// The recording stopped without being sent or thrown away: it is about to wait as a voice draft, and the card
    /// stays with what it heard. If no draft turns up (the recording was cut off), it goes.
    func liveRecordingStopped(_ live: Live) {
        live.isRecordingOver = true
        // A cut of the draft applies to what was recorded up to here (`ChatInputDictationRecordingTap.cut`).
        live.source.setPaused(true)
        live.card.setListening(false)
        // The circle goes with the recording, on the paper plane.
        live.micFace?.setListening(false)
        // Paused again before record more got back into the pause button: the button is there to turn into it again.
        self.releaseHeldLockPanel()
        if let micButton = self.panel?.mediaActionButtons.micButton, live.card.window != nil, live.rise == nil, !live.isSplitting, let frame = micButton.takePauseButton(in: live.card) {
            // The pause button turns into record more as it comes straight up out of its place into its row. The field
            // stays where it was while the voice was heard only until the voice draft is in the composer, and then moves
            // over the draft's field with the composer's own change, at once with it (see `layoutLive`); record more,
            // quick off the mark, is up out of the way of the field's corner as that comes over.
            live.keepsRecordingWidth = true
            live.card.raiseRecordMore(from: frame)
        }
        // The recognizer finishes from what it has (with the models still coming, from all that was kept, once they
        // are in): `finished` shows its last text.
        live.session?.stop()
        if !live.transcript.text.isEmpty {
            // A sheen crosses what was heard, as when dictation in the field ends.
            live.textEffect.playSweep(delay: 0.05)
        }
        Queue.mainQueue().after(1.0, { [weak self, weak live] in
            guard let self, let live, self.live === live else {
                return
            }
            if self.panel?.presentationInterfaceState?.interfaceState.mediaDraftState == nil {
                self.endLive(live)
            }
        })
    }

    /// The recording's pause button held hidden for record more to fly into (`resumeLive`) shows: the card that was to
    /// bring it is going, and its flight ends with it.
    private func releaseHeldLockPanel() {
        if let micButton = self.panel?.mediaActionButtons.micButton, micButton.holdsLockPanel {
            micButton.revealLockPanel()
        }
    }

    func endLive(_ live: Live) {
        guard self.live === live else {
            return
        }
        self.landLiveWords(live, animated: false)
        self.releaseHeldLockPanel()
        self.live = nil
        // Not again while this recording goes on (`chatInputDictationLiveStarts`).
        self.liveEndedRecorder = live.recorder
        // The next recording has its own icon again (this face goes with the circle it is on).
        if live.micFace != nil {
            live.micFace = nil
            self.panel?.mediaActionButtons.micButton.setLockedIconFace(nil, animated: false)
        }
        live.session?.cancel()
        live.session = nil
        live.rise?.stop()
        live.rise?.removeFromSuperview()
        live.rise = nil
        live.enhanceDrop?.stop()
        live.enhanceDrop?.removeFromSuperview()
        live.enhanceDrop = nil
        let card = live.card
        card.animateOut(completion: { [weak card] in
            card?.removeFromSuperview()
        })
        Queue.mainQueue().justDispatch { [weak self] in
            self?.panel?.updateHeight(true)
        }
    }

    /// The language the speech was found to be in leads the next dictation, once the card's text is sent or taken.
    private func recordLiveLanguage(_ live: Live) {
        if let language = live.session?.confirmedLanguage ?? live.confirmedLanguage {
            self.panel?.recordDictationLanguage(language)
        }
    }

    // MARK: - Into the field

    /// How the second field goes down into the input field and comes up out of it: the chat lays out its side of it
    /// (the field growing for the text or shrinking back to the voice draft, the draft's waveform) on the same
    /// transition, so that it all moves as one.
    static var liveMoveTransition: ContainedViewLayoutTransition {
        return chatInputDictationMoveTransition
    }

    /// The second field goes down into the input field as one piece: its glass (from here a piece of the field's, in
    /// the field's glass container, so that the two are one surface from where they touch) slides down onto the field
    /// as the field grows up to take the text; the text rides down with it to where it is in the field, pushing the
    /// voice draft's waveform out of the field's bottom edge; its send button goes down onto the composer's and Enhance
    /// down to its place over the field, where the field's own control takes over from it. Called before the chat
    /// changes: the closure it returns, called once the chat has (the field laid out with the text, the control there),
    /// sets it going on `transition`, the one the chat changes on. `landed` once it is in.
    private func mergeLive(_ live: Live, fieldTextLocation: Int?, transition: ContainedViewLayoutTransition, landed: @escaping () -> Void) -> () -> Void {
        guard self.live === live else {
            return {}
        }
        self.releaseHeldLockPanel()
        self.live = nil
        // Its text is the field's now: no card again for this recording (`chatInputDictationLiveStarts`).
        self.liveEndedRecorder = live.recorder
        live.rise?.stop()
        live.rise?.removeFromSuperview()
        live.rise = nil
        live.enhanceDrop?.stop()
        live.enhanceDrop?.removeFromSuperview()
        live.enhanceDrop = nil
        if live.micFace != nil {
            live.micFace = nil
            self.panel?.mediaActionButtons.micButton.setLockedIconFace(nil, animated: false)
        }
        let card = live.card
        guard let panel = self.panel, let theme = panel.presentationInterfaceState?.theme, let overlay = card.superview, card.window != nil, panel.textInputContainerBackgroundView.superview === panel.glassBackgroundContainer.contentView else {
            card.animateOut(completion: { [weak card] in
                card?.removeFromSuperview()
            })
            return {
                landed()
            }
        }
        let glassContainer = panel.glassBackgroundContainer.contentView
        let fieldView = panel.textInputContainerBackgroundView
        let fieldTextView = panel.richTextInputNode?.glyphHostTextView

        // A piece of the field's glass takes over from the second field's where it is.
        let start = card.convert(card.glassFrame, to: glassContainer)
        let cornerRadius = card.glassCornerRadius
        let isDark = theme.overallDarkAppearance
        let piece = GlassBackgroundView()
        piece.isUserInteractionEnabled = false
        piece.frame = start
        piece.update(size: start.size, cornerRadius: cornerRadius, isDark: isDark, tintColor: .init(kind: .panel), transition: .immediate)
        glassContainer.addSubview(piece)

        let enhanceStart = card.enhanceFrame(in: overlay)
        self.isMergingIntoField = true
        card.beginMerge()
        // The field's own text shows once this one has come down onto it.
        fieldTextView?.alpha = 0.0
        let hiddenTextView = fieldTextView
        // The field's Enhance control sets off from Enhance's place here.
        if let enhanceStart {
            self.enhanceEntrance = (enhanceStart, transition)
        }

        return { [weak self, weak card, weak piece, weak fieldView, weak overlay] in
            self?.isMergingIntoField = false
            // The chat may have given the field another text view for the text.
            let fieldTextView = self?.panel?.richTextInputNode?.glyphHostTextView ?? fieldTextView
            guard let self, let card, let piece, let fieldView, let overlay, self.panel != nil else {
                card?.removeFromSuperview()
                piece?.removeFromSuperview()
                fieldTextView?.alpha = 1.0
                landed()
                return
            }
            self.enhanceEntrance = nil
            if let hiddenTextView, hiddenTextView !== fieldTextView {
                hiddenTextView.alpha = 1.0
            }
            fieldTextView?.alpha = 0.0
            self.isLiveMergeLanding = true
            // The field's light (for Enhancing…) runs round the field alone, not round the two as they become one:
            // it comes in once they have.
            let fieldGlow = self.glow
            for view in [fieldGlow, fieldGlow?.interiorView].compactMap({ $0 }) as [UIView] {
                view.alpha = 0.0
            }

            // Where the field is going to be (it is on its way there now, on the same transition).
            let target = fieldView.frame
            piece.update(size: target.size, cornerRadius: min(cornerRadius, target.height * 0.5), isDark: isDark, tintColor: .init(kind: .panel), transition: ComponentTransition(transition))

            // The text, laid out in the field's lines, goes to where it is in the field: from there the field's own
            // text, the same, takes its place.
            var textOffset = CGPoint(x: 0.0, y: target.maxY - start.maxY)
            var isExact = false
            // Where the field shows its text: the second field opens up to it on the way, from its three lines and a half
            // to all of the text (as much as the field shows), the lines out of sight above coming down into sight.
            var revealing: CGRect?
            if let fieldTextView, let fieldTextLocation, fieldTextView.window != nil {
                if let lineWidth = chatInputDictationLineWidth(fieldTextView) {
                    card.reflowText(lineWidth: lineWidth)
                }
                revealing = fieldTextView.convert(fieldTextView.bounds, to: card)
                let fieldText = (fieldTextView.attributedText?.string ?? "") as NSString
                if fieldTextLocation < fieldText.length {
                    let tail = fieldText.substring(from: fieldTextLocation) as NSString
                    // It opens up to what the field shows: the words meet from the start, or from the end when the field
                    // is scrolled (it shows the end then).
                    let isScrolled = fieldTextView.contentSize.height > fieldTextView.bounds.height + 1.0
                    // Where the words are in sight: from the start, or from the end once the text is scrolled.
                    func fieldFrame(last: Bool) -> CGRect? {
                        guard let index = chatInputDictationVisibleCharacterIndex(tail, last: last), let rect = chatInputDictationCharacterRect(in: fieldTextView, at: fieldTextLocation + index) else {
                            return nil
                        }
                        return fieldTextView.convert(rect, to: overlay)
                    }
                    if let to = fieldFrame(last: isScrolled), let from = card.textCharacterFrame(last: isScrolled, in: overlay) {
                        textOffset = CGPoint(x: to.minX - from.minX, y: to.minY - from.minY)
                        // The two read alike if their other ends meet too.
                        if let otherTo = fieldFrame(last: !isScrolled), let otherFrom = card.textCharacterFrame(last: !isScrolled, in: overlay) {
                            isExact = abs(otherTo.minX - otherFrom.minX - textOffset.x) < 1.0 && abs(otherTo.minY - otherFrom.minY - textOffset.y) < 1.0
                        }
                    }
                }
            }

            // Enhance goes to where the field's control is (the send button goes down with the field, fading).
            var enhanceOffset: CGPoint?
            if let enhanceStart, let enhance = self.enhance, !enhance.isDismissing, enhance.view.superview === overlay {
                let to = enhance.view.frame
                enhanceOffset = CGPoint(x: to.minX - enhanceStart.minX, y: to.minY - enhanceStart.minY)
            }
            card.moveIntoField(offset: textOffset, enhanceOffset: enhanceOffset, revealing: revealing, transition: transition)

            if !isExact, case let .animated(duration, _) = transition {
                // Laid out differently there: the field's text comes into focus as this one goes, as it lands.
                Queue.mainQueue().after(max(0.0, duration - 0.22), { [weak card, weak fieldTextView] in
                    card?.fadeText(duration: 0.2)
                    if let fieldTextView, fieldTextView.alpha == 0.0 {
                        fieldTextView.alpha = 1.0
                        fieldTextView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                    }
                })
            }
            transition.updateFrame(view: piece, frame: target, completion: { [weak self, weak card, weak piece, weak fieldTextView, weak fieldGlow] _ in
                // Down: the field's glass and text take over in place.
                if let fieldTextView, fieldTextView.alpha == 0.0 {
                    fieldTextView.alpha = 1.0
                }
                card?.removeFromSuperview()
                piece?.removeFromSuperview()
                for view in [fieldGlow, fieldGlow?.interiorView].compactMap({ $0 }) as [UIView] where view.alpha == 0.0 {
                    view.alpha = 1.0
                    view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.25)
                }
                landed()
                if let self {
                    self.isLiveMergeLanding = false
                    self.panel?.updateCornerControlsAfterLiveMove()
                    if self.undoAfterMerge {
                        self.undoAfterMerge = false
                        self.undoAI()
                    }
                }
            })
        }
    }

    /// The text is taken instead of the voice: the recording goes (stopped and dropped, or its draft deleted).
    private func dropLiveRecording(_ live: Live) {
        guard let panel = self.panel, let interfaceInteraction = panel.interfaceInteraction else {
            return
        }
        if live.isRecordingOver {
            interfaceInteraction.deleteRecordedMedia()
            return
        }
        // As a recording turns into dictation: the blob folds into the send button that takes the microphone's place
        // and the recording's own controls give way to the text field.
        let micButton = panel.mediaActionButtons.micButton
        let micFrame = micButton.convert(micButton.bounds, to: panel.view)
        let sendSide: CGFloat = 40.0
        let _ = micButton.animateDecorationCollapse(into: CGRect(x: micFrame.midX - sendSide * 0.5, y: micFrame.midY - sendSide * 0.5, width: sendSide, height: sendSide), in: panel.view)
        let recordingLayers = [panel.audioRecordingInfoContainerNode?.layer, panel.audioRecordingDotView?.layer, panel.audioRecordingCancelIndicator?.layer].compactMap { $0 }
        for layer in recordingLayers {
            layer.animateAlpha(from: CGFloat(layer.presentation()?.opacity ?? layer.opacity), to: 0.0, duration: 0.12, removeOnCompletion: false)
        }
        interfaceInteraction.finishMediaRecording(.dictate)
        live.recorder.stop()
    }

    /// A recording in a chat that doesn't accept voice messages ends (the user, 2026-11-26: "The text drops into the
    /// message field and the audio is thrown away"): its stop (or pause) takes the card's text into the field, its send
    /// arrow sends the text, and with nothing heard it goes, card and all. Never the voice.
    func forbiddenVoiceRecordingEnded(_ exit: ChatInputDictationForbiddenVoiceExit) {
        guard let panel = self.panel, let interfaceInteraction = panel.interfaceInteraction else {
            return
        }
        let hasText = self.live.map { live in
            !chatInputDictationKeptText(live.transcript, trimRange: live.trimRange).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } ?? false
        let live = self.live
        switch chatInputDictationForbiddenVoiceAction(exit, hasText: hasText, isHearing: live?.session != nil) {
        case .takeIntoField:
            self.takeLiveIntoField(enhancing: false)
        case .sendText:
            self.sendLiveText()
        case .awaitText:
            if let live, let session = live.session {
                // The recording goes now (the audio is thrown away); the recognizer finishes what it heard, and its last
                // word decides (`session.finished`).
                live.awaitsTextForField = true
                live.card.setListening(false)
                self.dropLiveRecording(live)
                session.stop()
                return
            }
        case .discard:
            break
        }
        if let live, self.live === live {
            // Nothing heard, or the card couldn't go (its text kept off by a cut): the recording goes, the card with it.
            self.liveRecordingWillFinish()
            interfaceInteraction.finishMediaRecording(.dismiss)
        } else if live == nil {
            interfaceInteraction.finishMediaRecording(.dismiss)
        }
    }

    /// The field's own send button: the text goes as a message, the voice does not. The second field drops into the
    /// input field and the text goes from there, as typed text does.
    private func sendLiveText() {
        guard let panel = self.panel, let interfaceInteraction = panel.interfaceInteraction, let live = self.live else {
            return
        }
        self.landLiveWords(live, animated: false)
        var text = chatInputDictationKeptText(live.transcript, trimRange: live.trimRange)
        guard !text.isEmpty else {
            return
        }
        if let last = text.last, last == "," || last == ";" {
            text.removeLast()
        }
        self.recordLiveLanguage(live)
        let replaceVoiceDraft = live.isRecordingOver ? interfaceInteraction.replaceVoiceDraft : nil
        // Over a voice draft the draft is kept aside until the field shows that the message went (`checkLiveSend`): the
        // chat can stop the send (slow mode, a paid-message prompt, the schedule picker), and then the voice is offered
        // back, as after Edit.
        let liveSend: LiveSend? = (replaceVoiceDraft != nil ? panel.presentationInterfaceState?.interfaceState.mediaDraftState : nil).map { draft in
            return LiveSend(stash: LiveStash(draft: draft, fieldState: panel.inputTextState, recorder: live.recorder, source: live.source, languages: live.languages, pickedLocale: live.pickedLocale, heardLanguage: live.session?.language ?? live.heardLanguage, confirmedLanguage: live.session?.confirmedLanguage ?? live.confirmedLanguage, transcript: live.transcript, trimRange: live.trimRange, hasTrimFromHandles: live.hasTrimFromHandles))
        }
        live.session?.cancel()
        live.session = nil
        self.haptic.impact(.medium)

        let composition = ChatInputDictationComposition(initialState: panel.inputTextState)
        let state = composition.written(ChatInputDictationSession.Transcript(finalized: text, volatile: "")).state
        // On the islands' curve either way: the glass and what is in it move as one.
        let transition: ContainedViewLayoutTransition = ChatTextInputPanelDictation.liveMoveTransition
        let runMerge = self.mergeLive(live, fieldTextLocation: composition.transcriptLocation, transition: transition, landed: { [weak self, weak panel] in
            Queue.mainQueue().justDispatch {
                guard let panel else {
                    return
                }
                if let self, let liveSend {
                    self.liveSend = liveSend
                }
                panel.sendButtonPressed()
                if let self, let liveSend {
                    self.checkLiveSend(liveSend, attempt: 0)
                }
            }
        })
        if let replaceVoiceDraft {
            // The draft goes and the text comes in one update, so the field changes once; the text pushes the waveform
            // out of the field.
            self.voiceDraftPushOut = true
            replaceVoiceDraft(nil, state, transition)
        } else {
            self.dropLiveRecording(live)
            interfaceInteraction.updateTextInputStateAndMode { _, inputMode in
                return (state, inputMode)
            }
            panel.view.window?.layoutIfNeeded()
        }
        runMerge()
    }

    /// A moment after the card's text was sent in place of its voice draft, and every moment after until the chat has
    /// shown what became of it (`chatInputDictationLiveSendOutcome`). Taken to be sent (or the field emptied), the message
    /// went and so does the voice, for good; while the chat is rewriting it to send it, it waits. Stopped (refused when
    /// asked to send it, slow mode, the schedule picker at once; a prompt that holds it, such as a paid chat's
    /// confirmation, once it has not been taken for `chatInputDictationLiveSendStopWait`): the field's control comes with
    /// Undo, which brings the voice back as after Edit. A send that goes later (the prompt confirmed) is taken: from then
    /// on Undo brings nothing back and goes (`liveTextEnqueued`), and the control goes once the field empties. A rewrite
    /// that takes longer than about 20 s lets the voice go too, also when it then fails.
    private func checkLiveSend(_ liveSend: LiveSend, attempt: Int) {
        let delay = attempt == 0 ? 0.8 : 0.25
        Queue.mainQueue().after(delay, { [weak self] in
            guard let self, self.liveSend === liveSend, let panel = self.panel else {
                return
            }
            let isRewritingToSend = self.aiSend != nil || self.isRewritingToSend
            if !isRewritingToSend {
                liveSend.waited += delay
            }
            var isScheduledMessages = false
            if case .scheduledMessages = panel.presentationInterfaceState?.subject {
                isScheduledMessages = true
            }
            let isSlowMode = panel.presentationInterfaceState?.slowmodeState != nil
            let fieldIsEmpty = panel.richTextInputNode?.inputContentIsEmptyWhitespaceTrimmed ?? true
            switch chatInputDictationLiveSendOutcome(fieldIsEmpty: fieldIsEmpty, isEnqueued: liveSend.isEnqueued, isRefused: liveSend.isRefused, isRewritingToSend: isRewritingToSend, isSlowMode: isSlowMode, isScheduledMessages: isScheduledMessages, waited: liveSend.waited) {
            case .sent:
                self.liveSend = nil
            case .pending:
                if attempt < 80 {
                    self.checkLiveSend(liveSend, attempt: attempt + 1)
                } else {
                    self.liveSend = nil
                }
            case .kept:
                self.liveSend = nil
                self.offerLiveVoiceBack(liveSend.stash)
            }
        })
    }

    /// The chat has taken the field's text to be sent (past its refusals): one sent from the card in place of its voice
    /// draft went, however late the field empties. An Undo already offered with the voice behind it (a send the chat held
    /// and then let go, the prompt confirmed; or a text taken in by Edit or Enhance and sent) no longer brings anything
    /// back, the text went: it goes at once (the control itself goes once the field empties). Only the control is laid
    /// out: the chat has enqueued the messages and is done sending.
    func liveTextEnqueued() {
        self.liveSend?.isEnqueued = true
        if let enhance = self.enhance, enhance.liveStash != nil {
            enhance.liveStash = nil
            enhance.originalState = nil
            self.layoutEnhance(transition: .animated(duration: 0.2, curve: .easeInOut))
        }
    }

    /// The chat refused the field's text when asked to send it (in slow mode, a text it would split in several, or one
    /// with a forward; an alert says so): one sent from the card in place of its voice draft did not go, and its voice is
    /// offered back at the next look (`checkLiveSend`). An Undo already offered stays: the text is still there. Whether a
    /// voice is held behind the text (either of those): the chat then keeps the field as it is, the text with its reply
    /// and forward, rather than clearing it on the history's next update as if the message went.
    func liveTextRefused() -> Bool {
        self.liveSend?.isRefused = true
        return self.liveSend != nil || self.enhance?.liveStash != nil
    }

    /// The field's control, with Undo from the start: the voice the field's text was sent in place of comes back
    /// (`splitBackToVoice`). Without AI there is no control, and no Undo (as after Edit).
    private func offerLiveVoiceBack(_ stash: LiveStash) {
        guard let panel = self.panel, self.live == nil, self.current == nil else {
            return
        }
        self.showEnhance()
        guard let enhance = self.enhance, !enhance.isDismissing else {
            return
        }
        enhance.liveStash = stash
        enhance.originalState = stash.fieldState
        self.layoutEnhance(transition: .immediate)
        // The chat lines its floating buttons up with the control.
        panel.updateHeight(true)
    }

    /// "Edit" and "Enhance": what was heard goes into the field as a finished dictation, with the Enhance control (and
    /// for Enhance, the text then fixed up). A recognizer still finishing goes on in the field.
    private func takeLiveIntoField(enhancing: Bool, caretIndex: Int? = nil) {
        guard let panel = self.panel, let interfaceState = panel.presentationInterfaceState, let live = self.live, !live.transcript.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        var liveSession = live.session
        // What it reports, as the card's (the words kept for what it cannot hear of a long recording).
        var sessionTranscript = live.sessionTranscript
        var transcript = live.transcript
        switch chatInputDictationLiveTakeIn(trimRange: live.trimRange) {
        case .following:
            break
        case let .followingFrom(start):
            // A resumed recording whose draft's start was cut (still recording, or paused again before its draft is in):
            // the words being said still come into the field, the ones before the cut kept off as on the card.
            transcript = chatInputDictationLiveTranscript(live.transcript, from: start)
            guard !transcript.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return
            }
            let joined = live.sessionTranscript
            sessionTranscript = { reported in
                return chatInputDictationLiveTranscript(joined?(reported) ?? reported, from: start)
            }
        case .keptText:
            // What the trim handles kept is what goes into the field, finished.
            let trimmedText = chatInputDictationKeptText(live.transcript, trimRange: live.trimRange)
            guard !trimmedText.isEmpty else {
                return
            }
            transcript = ChatInputDictationSession.Transcript(finalized: trimmedText, volatile: "")
            liveSession?.cancel()
            liveSession = nil
        }
        // Words still on their way to their places are there at once: the text goes down as it reads.
        self.landLiveWords(live, animated: false)
        self.recordLiveLanguage(live)
        // The session is the field's from here on: the card going must not cancel it.
        live.session = nil
        // Over a voice draft the draft is kept aside: Undo brings it back.
        var stash: LiveStash?
        if live.isRecordingOver, let draft = interfaceState.interfaceState.mediaDraftState, panel.interfaceInteraction?.replaceVoiceDraft != nil {
            stash = LiveStash(draft: draft, fieldState: panel.inputTextState, recorder: live.recorder, source: live.source, languages: live.languages, pickedLocale: live.pickedLocale, heardLanguage: liveSession?.language ?? live.heardLanguage, confirmedLanguage: liveSession?.confirmedLanguage ?? live.confirmedLanguage, transcript: live.transcript, trimRange: live.trimRange, hasTrimFromHandles: live.hasTrimFromHandles)
        }
        let composition = ChatInputDictationComposition(initialState: panel.inputTextState)
        let written = composition.written(transcript)
        // On the islands' curve either way: the glass and what is in it move as one.
        let transition: ContainedViewLayoutTransition = ChatTextInputPanelDictation.liveMoveTransition
        let runMerge = self.mergeLive(live, fieldTextLocation: composition.transcriptLocation, transition: transition, landed: {})
        self.haptic.impact(.medium)

        // Never started when the recognizer had already finished: it only carries the text to its end.
        let session = liveSession ?? ChatInputDictationSession(audio: live.source.fork(), languages: live.languages)
        if liveSession == nil {
            session.fileEncoder = panel.context.map { ChatInputDictationModels.fileEncoder(context: $0) } ?? .own(reason: "no account")
        }
        let current = Session(session: session, recorder: live.recorder, composition: composition)
        current.showsListeningControls = false
        current.enhancesWhenFinished = enhancing
        current.phase = .listening
        if stash != nil, let replaceVoiceDraft = panel.interfaceInteraction?.replaceVoiceDraft {
            // The draft goes and the text comes in one update: the waveform breaks up as the second field falls into the
            // field. The text is the dictation's as written.
            self.voiceDraftPushOut = true
            replaceVoiceDraft(nil, written.state, transition)
            current.transcript = transcript
            current.writtenPlainText = written.state.content.plainText
        } else if !live.awaitsTextForField {
            self.dropLiveRecording(live)
        }
        self.current = current

        let textColor = interfaceState.theme.chat.inputPanel.primaryTextColor
        let accentColor = interfaceState.theme.chat.inputPanel.panelControlAccentColor
        self.textEffect.updateColors(baseColor: textColor, accentColor: accentColor)
        self.textEffect.textView = panel.richTextInputNode?.glyphHostTextView
        self.textEffect.resetText("", location: composition.transcriptLocation)
        if stash == nil {
            self.write(transcript, session: current)
        }
        // The words came down together, already there: none of them comes in again.
        self.textEffect.resetText(written.text, location: composition.transcriptLocation)
        if let caretIndex, let interfaceInteraction = panel.interfaceInteraction {
            // The caret goes where the text was tapped (the two read alike, so it is under the finger).
            let caret = min(composition.transcriptLocation + max(0, caretIndex), (panel.inputTextState.content.plainText as NSString).length)
            interfaceInteraction.updateTextInputStateAndMode { state, inputMode in
                return (ChatTextInputState(content: state.content, selectionRange: caret ..< caret), inputMode)
            }
        }
        // In: from here on the caret is the user's, and the recognizer finishing the text leaves it where it is.
        current.keepsUserSelection = true
        if liveSession != nil, live.heldText != nil {
            // The card was holding its text over a resumed recording that its recognizer hears again from the start: the
            // field holds it the same way, until the recognizer has caught up with it or is done.
            current.heldWordCount = chatInputDictationWordCount(transcript.text)
            // And a replacement it held meanwhile.
            current.heldReplacesText = live.heldReplacesText
        } else if liveSession != nil, live.heldTextTimedOut {
            // The hold's timer let it go with nothing written since: the field's first update comes in over the text taken
            // in by the release rule too. Zero words hold nothing (`chatInputDictationLiveHoldsText`), but the field's
            // `write` then lets that update go as a release.
            current.heldWordCount = 0
        }
        // Its light crosses the text once it is down.
        if case let .animated(duration, _) = transition {
            self.sweepDelay = duration
        }
        if !enhancing {
            // A tap on the text: it is edited in the field, as the field's own would be (focused already, see
            // `takeLiveIntoFieldForEditing`: the field is laid out with the keyboard).
            panel.ensureFocused()
        }
        // The chat lays its changes out with the next frame: now, so that everything below starts from where it is going.
        panel.view.window?.layoutIfNeeded()
        panel.requestLayout(transition: transition)

        if let liveSession {
            self.bind(liveSession, to: current, transform: sessionTranscript)
            // Stopped here; the recognizer finishes the text in the field, then the control is there.
            self.stop()
        } else {
            // It has already finished.
            self.finish(session: current)
        }
        self.sweepDelay = nil
        if let stash, let enhance = self.enhance {
            enhance.liveStash = stash
            if !enhancing {
                // Taken in to be edited, it can still go back to being the voice: the control has Undo from the start.
                enhance.originalState = composition.initialState
                self.layoutEnhance(transition: .immediate)
            }
        }
        // All laid out: off it goes.
        runMerge()
    }

    /// A tap on the text: it is to be edited in the field, with the keyboard, which lays the field out wider and further
    /// out. The field takes the keyboard first; once the chat has laid the panel out with it, the text goes down into the
    /// field's lines as they are there, the keyboard coming up with it (taken in first, the field widened under the text
    /// as it landed and its lines broke longer at once).
    private func takeLiveIntoFieldForEditing(caretIndex: Int?) {
        guard let panel = self.panel, let live = self.live else {
            return
        }
        // Over a voice draft only: while the voice is still recorded the field is not there to take the keyboard.
        guard live.isRecordingOver, !panel.isFocused else {
            self.takeLiveIntoField(enhancing: false, caretIndex: caretIndex)
            return
        }
        let layoutKey = self.keyboardLayoutKey
        panel.ensureFocused()
        guard let layoutKey, self.keyboardLayoutKey == layoutKey else {
            self.takeLiveIntoField(enhancing: false, caretIndex: caretIndex)
            return
        }
        self.keyboardAwaitGeneration += 1
        let generation = self.keyboardAwaitGeneration
        self.keyboardAwait = (generation, layoutKey, { [weak self, weak live] in
            guard let self, let live, self.live === live else {
                return
            }
            self.takeLiveIntoField(enhancing: false, caretIndex: caretIndex)
        })
        // Without the panel laid out anew (the keyboard lays nothing out differently), it goes anyway.
        Queue.mainQueue().after(0.35, { [weak self] in
            guard let self, let pending = self.keyboardAwait, pending.generation == generation else {
                return
            }
            self.keyboardAwait = nil
            pending.run()
        })
    }

    /// What the keyboard changes as it comes up: what the chat lays the panel out in, where the field is across in it, how
    /// wide the field lays its text out, and how much wider it lays it out once the voice draft gives way to the text
    /// (`voiceDraftTextWidthDelta`: with the field focused its buttons change; over the draft its frame does not).
    private var keyboardLayoutKey: [CGFloat]? {
        guard let panel = self.panel, let panelKey = panel.dictationLayoutKey, let fieldFrame = self.lastFieldFrame else {
            return nil
        }
        let textWidth = panel.richTextInputNode?.glyphHostTextView?.textContainer.size.width ?? 0.0
        return panelKey + [fieldFrame.minX, fieldFrame.width, textWidth, panel.voiceDraftTextWidthDelta]
    }

    /// The panel has just been laid out: a tap's text waiting for the keyboard goes once the chat is done laying it out.
    func runMergeIfKeyboardLaidOut() {
        guard let pending = self.keyboardAwait, let layoutKey = self.keyboardLayoutKey, layoutKey != pending.layoutKey else {
            return
        }
        self.keyboardAwait = nil
        Queue.mainQueue().justDispatch {
            pending.run()
        }
    }

    /// Undo after the text of a voice draft went into the field (Enhance, or a tap on it): the field gives the text back
    /// and the second field comes up out of it as one piece, its way in backwards. A piece of the field's glass rises out
    /// of it to the second field's place as the field shrinks back to the voice draft, whose waveform comes back up into
    /// it from under its bottom edge; the text rides up with it (the field's copy of it fading into the second field's on
    /// the way), the send button comes up off the composer's, and the field's Enhance control goes up to Enhance's place,
    /// where Enhance takes over from it.
    func splitBackToVoice(_ stash: LiveStash) {
        guard let panel = self.panel, let overlay = panel.viewForOverlayContent, let replaceVoiceDraft = panel.interfaceInteraction?.replaceVoiceDraft else {
            return
        }
        self.haptic.impact(.light)
        let transition = ChatTextInputPanelDictation.liveMoveTransition
        let glassContainer = panel.glassBackgroundContainer.contentView
        let fieldView = panel.textInputContainerBackgroundView
        // The field as it is before it gives the text back, and its text as it is drawn: the voice's starts where the
        // field's own text before it ended.
        let fieldRect = chatInputDictationOnScreenRect(CGRect(origin: CGPoint(), size: (fieldView.layer.presentation() ?? fieldView.layer).bounds.size), of: fieldView, in: glassContainer)
        // Whatever the text is doing (coming in after Enhance, lit while being rewritten) stops: it goes as it stands.
        self.stopTyping()
        self.textEffect.clear()
        // The field's light runs round the field alone: it goes at once, not round the two as they divide.
        if let glow = self.glow {
            self.glow = nil
            for view in [glow, glow.interiorView] as [UIView] {
                view.layer.animateAlpha(from: CGFloat(view.layer.presentation()?.opacity ?? view.layer.opacity), to: 0.0, duration: 0.15, removeOnCompletion: false, completion: { [weak view] _ in
                    view?.removeFromSuperview()
                })
            }
        }
        var textSnapshot: UIView?
        var fieldText: String?
        var fieldTextFrames: (first: CGRect, last: CGRect)?
        var isFieldScrolled = false
        var hiddenFieldTextView: UIView?
        if let fieldTextView = panel.richTextInputNode?.glyphHostTextView, fieldTextView.window != nil {
            // As drawn now: a copy made after the next screen update would show the field as the chat changes it.
            if let snapshot = fieldTextView.snapshotView(afterScreenUpdates: false) {
                snapshot.frame = fieldTextView.convert(fieldTextView.bounds, to: overlay)
                textSnapshot = snapshot
                // Its copy goes up with the second field; the field itself would show the old text for a moment
                // where it shrinks to.
                fieldTextView.alpha = 0.0
                hiddenFieldTextView = fieldTextView
            }
            isFieldScrolled = fieldTextView.contentSize.height > fieldTextView.bounds.height + 1.0
            let text = (fieldTextView.attributedText?.string ?? "") as NSString
            let location = (stash.fieldState.content.plainText as NSString).length
            if location < text.length {
                let tail = text.substring(from: location) as NSString
                fieldText = tail as String
                if let first = chatInputDictationVisibleCharacterIndex(tail, last: false), let last = chatInputDictationVisibleCharacterIndex(tail, last: true), let firstRect = chatInputDictationCharacterRect(in: fieldTextView, at: location + first), let lastRect = chatInputDictationCharacterRect(in: fieldTextView, at: location + last) {
                    fieldTextFrames = (fieldTextView.convert(firstRect, to: overlay), fieldTextView.convert(lastRect, to: overlay))
                }
            }
        }
        // The chat lays out the way back on the split's own transition: nothing else may ask it to first.
        let control = self.dismissEnhance(animated: false, updatesHeight: false)
        self.restoreCaret()
        self.voiceDraftReturn = true
        self.isSplittingBack = true
        replaceVoiceDraft(stash.draft, stash.fieldState, transition)
        self.isSplittingBack = false
        // The field's text area goes at once (the panel would fade it over the whole way, the old text sliding down
        // with the field's top): its copy is what goes up.
        if let textNode = panel.richTextInputNode?.asNode {
            textNode.layer.removeAnimation(forKey: "opacity")
            textNode.alpha = 0.0
        }

        let live = Live(recorder: stash.recorder, source: stash.source, card: ChatInputDictationLiveCard(), languages: stash.languages)
        live.pickedLocale = stash.pickedLocale
        live.heardLanguage = stash.heardLanguage
        live.confirmedLanguage = stash.confirmedLanguage
        live.transcript = stash.transcript
        live.trimRange = stash.trimRange
        live.hasTrimFromHandles = stash.hasTrimFromHandles
        // The draft's recorder went with it: a recording that goes on is made from the draft, and holds the trim only
        // once the handles have moved since.
        live.trimReachedRecorder = false
        live.isRecordingOver = true
        live.hasSeenDraft = true
        // Its send button and Enhance come with it.
        live.didShowTextSend = true
        live.didShowEnhance = true
        self.live = live
        self.presentLive(live, in: overlay, split: LiveSplit(fieldRect: fieldRect, textSnapshot: textSnapshot, fieldText: fieldText, fieldTextFrames: fieldTextFrames, isFieldScrolled: isFieldScrolled, control: control, transition: transition))
        if let hiddenFieldTextView {
            if case let .animated(duration, _) = transition {
                Queue.mainQueue().after(duration, { [weak hiddenFieldTextView] in
                    hiddenFieldTextView?.alpha = 1.0
                })
            } else {
                hiddenFieldTextView.alpha = 1.0
            }
        }
    }

    // MARK: - Language

    /// A long press on the card: the languages it can be heard in, the one it is heard in checked.
    private func presentLanguageMenu(sourceView: UIView) {
        guard let panel = self.panel, let context = panel.context, let interfaceState = panel.presentationInterfaceState, let live = self.live else {
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }.withUpdated(theme: interfaceState.theme)
        let menu = chatInputDictationLanguageMenu(candidates: live.languages.locales.map(\.identifier), remembered: live.languages.remembered, picked: live.pickedLocale?.identifier, heard: live.session?.language ?? live.heardLanguage, transcribed: ChatInputDictationLanguages.transcribedLanguages)
        guard !menu.isEmpty else {
            return
        }
        self.haptic.impact(.light)
        var items: [ContextMenuItem] = []
        for item in menu {
            let isChecked = item.isChecked
            let identifier = item.identifier
            items.append(.action(ContextMenuActionItem(text: chatInputDictationLanguageName(identifier), icon: { theme in
                // Every row has the check's room, so the names line up.
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: isChecked ? theme.contextMenu.primaryColor : .clear)
            }, action: { [weak self] _, f in
                f(.default)
                self?.changeLiveLanguage(identifier)
            }, accessibilityIsSelected: isChecked)))
        }
        let controller = makeContextController(presentationData: presentationData, source: .reference(ChatInputDictationMenuReferenceSource(sourceView: sourceView)), items: .single(ContextController.Items(content: .list(items))), gesture: nil)
        panel.interfaceInteraction?.presentGlobalOverlayController(controller, nil)
    }

    /// A language picked from the menu: the card is heard again from the recording's start in it alone.
    private func changeLiveLanguage(_ identifier: String) {
        guard let live = self.live else {
            return
        }
        let current = live.session?.language ?? live.heardLanguage ?? live.pickedLocale?.identifier ?? live.languages.locales.first?.identifier
        if let current, ChatInputDictationLanguages.isSameLanguage(current, identifier) {
            return
        }
        live.pickedLocale = Locale(identifier: identifier)
        // What was found in the other language does not lead the next dictation.
        live.heardLanguage = nil
        live.confirmedLanguage = nil
        self.layoutLive(transition: chatInputDictationLayoutTransition)
        self.startLiveSession(live)
    }

    // MARK: - Layout

    /// The card covers the chat from the navigation bar down to the field's bottom; its field sits over the input field.
    func layoutLive(transition: ContainedViewLayoutTransition) {
        guard let panel = self.panel, let live = self.live, let interfaceState = panel.presentationInterfaceState, let overlay = live.card.superview, let fieldFrame = self.lastFieldFrame else {
            return
        }
        let strings = interfaceState.strings
        var top = fieldFrame.minY - 480.0
        if let window = panel.view.window {
            top = min(fieldFrame.minY - 160.0, panel.view.convert(CGPoint(x: 0.0, y: window.safeAreaInsets.top + 52.0), from: nil).y)
        }
        let panelRect = CGRect(x: 0.0, y: top, width: panel.view.bounds.width, height: fieldFrame.maxY - top)
        let frame = panel.view.convert(panelRect, to: overlay)
        if live.card.bounds.size == .zero {
            live.card.frame = frame
        } else {
            transition.updateFrame(view: live.card, frame: frame)
        }
        if self.keyboardAwait != nil {
            // A tap's text is about to go down into the field as the keyboard lays the field out wider: the second field
            // stays as it is meanwhile, and goes from there (its lines break as the field's on the way).
            return
        }
        // "Downloading models… N%" while the session's models download (tinylid and the VAD, or a language's pack: the
        // user, 2026-11-26), where the words will appear.
        let listening: String
        if let progress = live.downloadProgress {
            listening = ChatInputDictationDownloadText.text(progress: progress, format: { strings.Chat_Dictation_DownloadingModels($0).string })
        } else {
            listening = strings.Chat_Dictation_Listening
        }
        // A paused card with no text says nothing, unless its models are still on their way.
        let texts = ChatInputDictationLiveCard.Texts(listening: listening, paused: live.downloadProgress != nil ? listening : nil, enhance: strings.Chat_Dictation_Enhance, send: strings.MediaPicker_Send, recordMore: strings.VoiceOver_Recording_RecordMore, edit: strings.Common_Edit, changeLanguage: strings.Translate_ChangeLanguage)
        // As wide as the field, short of the recording's blob, which spreads round the microphone while the voice is
        // heard. Over a voice draft there is no blob: the field is as wide as the input field, its send button in it in
        // the composer's column (the microphone's frame is no guide there: until the draft is in, it is still where the
        // microphone was, and would cut the field short of its own send button).
        var inputFieldFrame = fieldFrame.offsetBy(dx: -panelRect.minX, dy: -panelRect.minY)
        var narrowMaxX: CGFloat?
        var heldMinX: CGFloat?
        var releasesRecordingWidth = false
        if !live.isRecordingOver, let micFrame = self.lastMicFrame {
            narrowMaxX = micFrame.midX - 50.0 - panelRect.minX
            live.recordingFieldMaxX = narrowMaxX
            live.recordingFieldMinX = inputFieldFrame.minX
        } else if live.keepsRecordingWidth {
            if interfaceState.interfaceState.mediaDraftState != nil {
                // The voice draft is in: the field moves over the draft's field in this very layout of the composer's,
                // on its transition, both edges at once, as the bin and the draft's strip come in; record more goes over
                // into the send buttons' column with it.
                live.keepsRecordingWidth = false
                live.card.releaseRecordMorePin()
                releasesRecordingWidth = true
            } else {
                // The recording has stopped, its draft is not in yet: the field stays where it was while the voice was
                // heard, both edges. Until then the composer's field is in between (neither the recording's nor the
                // draft's, which starts further in, past the bin): following it would move the field twice, and taking
                // the draft's start alone would narrow it for a moment, its lines breaking shorter and back.
                narrowMaxX = live.recordingFieldMaxX
                heldMinX = live.recordingFieldMinX
            }
        }
        if let minX = heldMinX, let maxX = narrowMaxX, maxX > minX + 120.0 {
            inputFieldFrame.origin.x = minX
            inputFieldFrame.size.width = maxX - minX
        } else if let maxX = narrowMaxX, maxX < inputFieldFrame.maxX && maxX > inputFieldFrame.minX + 120.0 {
            inputFieldFrame.size.width = maxX - inputFieldFrame.minX
        }
        let fontSize = chatTextInputBaseFontSize(for: interfaceState.fontSize)
        let theme = interfaceState.theme
        // The field's own type: its lines then come out the same.
        let fieldTypingAttributes = (panel.richTextInputNode?.glyphHostTextView as? ChatInputTextView)?.typingAttributes
        live.text.update(textColor: theme.chat.inputPanel.primaryTextColor, font: (fieldTypingAttributes?[.font] as? UIFont) ?? Font.regular(fontSize), paragraphStyle: fieldTypingAttributes?[.paragraphStyle] as? NSParagraphStyle)
        live.textEffect.updateColors(baseColor: theme.chat.inputPanel.primaryTextColor, accentColor: theme.chat.inputPanel.panelControlAccentColor)
        // The field has a send button of its own, the composer's (its circle and plane), in its top trailing corner: as far
        // from the field's edges as the composer's is from its own field's, which over a voice draft is right over it, and
        // while the voice is heard in the field's own corner (it is short of the blob then). Not read off the composer's
        // button: as the draft comes in that one pops in, scaled down to nothing.
        let sendView = panel.sendActionButtons.sendButtonBackgroundView
        var sendSize = sendView.bounds.size
        if sendSize.width < 20.0 || sendSize.height < 20.0 {
            sendSize = CGSize(width: 40.0, height: 34.0)
        }
        // The field's row, not the field: over a reply (or an edit, a link preview) the field is taller by its panel,
        // which the card neither takes the height of nor centers its send button in.
        let rowHeight = min(inputFieldFrame.height, self.lastRowHeight ?? inputFieldFrame.height)
        let sendInset = max(0.0, floor((rowHeight - sendSize.height) * 0.5))
        let sendColumnFrame = CGRect(x: inputFieldFrame.maxX - sendInset - sendSize.width, y: inputFieldFrame.maxY - sendInset - sendSize.height, width: sendSize.width, height: sendSize.height)
        // Its text is laid out at most as wide as the input field's over the voice draft, so that it reads there as it does
        // here. While the voice is heard the field is short of the blob, with its send button in its corner, so its lines
        // may be shorter then (the card crossfades them as the width changes).
        var textWidth: CGFloat?
        if let fieldTextView = panel.richTextInputNode?.glyphHostTextView as? ChatInputTextView, fieldTextView.textContainer.size.width > 40.0 {
            textWidth = fieldTextView.textContainer.size.width + panel.voiceDraftTextWidthDelta - fieldTextView.defaultTextContainerInset.right + live.text.textView.defaultTextContainerInset.right
        }
        let previousOccupiedHeight = live.card.occupiedHeight
        live.card.update(theme: theme, texts: texts, inputFieldFrame: inputFieldFrame, fontSize: fontSize, sendColumnFrame: sendColumnFrame, rowHeight: rowHeight, sendIcon: panel.sendActionButtons.sendButton.imageNode.image, sendGlyphColor: chatInputDictationSendGlyphColor(theme: theme), textWidth: textWidth, transition: transition)
        if releasesRecordingWidth, abs(live.card.occupiedHeight - previousOccupiedHeight) > 0.5 {
            // Wider over the draft, its lines may be fewer: what it covers of the chat changes (the chat's fade goes with
            // it), once this layout of the composer's is done.
            Queue.mainQueue().justDispatch { [weak self] in
                self?.panel?.updateHeight(true)
            }
        } else if live.isRecordingOver, abs(live.card.occupiedHeight - previousOccupiedHeight) > 0.5 {
            // Over a voice draft the draft's send once stands above the card (`liveCardSendOnceFrame`): it moves with
            // the card's top, once this layout is done.
            Queue.mainQueue().justDispatch { [weak self] in
                self?.panel?.requestLayout(transition: .animated(duration: 0.2, curve: .easeInOut))
            }
        }
    }
}

/// A language's name in itself ("English", "Русский").
private func chatInputDictationLanguageName(_ identifier: String) -> String {
    let code = String(identifier.replacingOccurrences(of: "_", with: "-").split(separator: "-").first ?? Substring(identifier)).lowercased()
    let name = Locale(identifier: code).localizedString(forLanguageCode: code) ?? code
    return name.prefix(1).uppercased() + name.dropFirst()
}

/// Shows the part of `image` (the text as drawn) at `rect` (in the text's content) on `layer`.
private func chatInputDictationSetWordContents(layer: CALayer, image: UIImage, rect: CGRect) {
    layer.contents = image.cgImage
    layer.contentsScale = image.scale
    layer.contentsRect = CGRect(x: rect.minX / image.size.width, y: rect.minY / image.size.height, width: rect.width / image.size.width, height: rect.height / image.size.height)
}

/// A copy of a word goes where it is, as words the trim handles cut off do.
private func chatInputDictationDissolveWord(layer: CALayer) {
    let opacity = CGFloat(layer.presentation()?.opacity ?? layer.opacity)
    layer.animateAlpha(from: opacity, to: 0.0, duration: 0.24, removeOnCompletion: false, completion: { [weak layer] _ in
        layer?.removeFromSuperlayer()
    })
    layer.animateScale(from: 1.0, to: 0.7, duration: 0.3, removeOnCompletion: false)
    chatInputDictationAnimateBlur(layer: layer, from: 0.0, to: 6.0, duration: 0.24)
}

/// The live field's text: the composer's own text view, read-only, so that `ChatInputDictationTextEffect` brings the
/// words into it exactly as into the field while dictating.
final class ChatTextInputPanelLiveText: ChatInputDictationLiveCardText {
    let textView: ChatInputTextView
    private var attributes: [NSAttributedString.Key: Any] = [:]
    private var attributesKey: (color: UIColor, font: UIFont, paragraphStyle: NSParagraphStyle?)?
    private(set) var lineHeight: CGFloat = 20.0

    init() {
        self.textView = ChatInputTextView(disableTiling: false)
        self.textView.isEditable = false
        self.textView.isSelectable = false
        self.textView.isUserInteractionEnabled = false
        self.textView.isScrollEnabled = true
        self.textView.showsVerticalScrollIndicator = false
        self.textView.showsHorizontalScrollIndicator = false
        self.textView.scrollsToTop = false
        self.textView.backgroundColor = nil
    }

    var view: UIView {
        return self.textView
    }

    /// The field's typing attributes: its font and its paragraph style (none: the default one).
    func update(textColor: UIColor, font: UIFont, paragraphStyle: NSParagraphStyle?) {
        if let key = self.attributesKey, key.color.isEqual(textColor), key.font.isEqual(font), key.paragraphStyle == paragraphStyle {
            return
        }
        self.attributesKey = (textColor, font, paragraphStyle)
        self.attributes = [.font: font, .foregroundColor: textColor, .paragraphStyle: paragraphStyle ?? NSParagraphStyle.default]
        self.textView.typingAttributes = self.attributes
        self.lineHeight = ceil(("A" as NSString).boundingRect(with: CGSize(width: 1000.0, height: 1000.0), options: [.usesLineFragmentOrigin], attributes: self.attributes, context: nil).height)
        self.setText(self.textView.attributedText?.string ?? "")
    }

    func setText(_ text: String) {
        self.textView.attributedText = NSAttributedString(string: text, attributes: self.attributes)
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        return max(self.lineHeight, self.textView.textHeightForWidth(width, rightInset: 0.0))
    }

    func layout(size: CGSize) {
        self.textView.updateLayout(size: size)
    }

    var endCaretRect: CGRect {
        return self.textView.caretRect(for: self.textView.endOfDocument)
    }

    var string: String {
        return self.textView.attributedText?.string ?? ""
    }

    var lineWidth: CGFloat? {
        return chatInputDictationLineWidth(self.textView)
    }

    func characterRect(at index: Int) -> CGRect? {
        return chatInputDictationCharacterRect(in: self.textView, at: index)
    }

    func characterIndex(at point: CGPoint) -> Int? {
        let length = self.textView.attributedText?.length ?? 0
        guard length != 0 else {
            return nil
        }
        let layoutManager = self.textView.layoutManager
        let inset = self.textView.textContainerInset
        let location = CGPoint(x: point.x - inset.left, y: point.y - inset.top)
        var fraction: CGFloat = 0.0
        let index = layoutManager.characterIndex(for: location, in: self.textView.textContainer, fractionOfDistanceBetweenInsertionPoints: &fraction)
        // Past the middle of a character, the caret goes after it.
        return min(length, index + (fraction > 0.5 ? 1 : 0))
    }

    private var selectionLayer: CAShapeLayer?

    /// Where `range` is drawn, in the view's own coordinates (scrolled), a rect for each line it is on.
    func visibleRects(for range: NSRange) -> [CGRect] {
        let layoutManager = self.textView.layoutManager
        let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var rects: [CGRect] = []
        let inset = self.textView.textContainerInset
        layoutManager.enumerateEnclosingRects(forGlyphRange: glyphRange, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: self.textView.textContainer, using: { rect, _ in
            rects.append(rect.offsetBy(dx: inset.left, dy: inset.top))
        })
        return rects
    }

    /// Where a word (on one line) is drawn, a little wider than its glyphs for what overhangs them, on whole pixels; nil
    /// when it is out of sight.
    func wordRect(for range: NSRange) -> CGRect? {
        guard range.location != NSNotFound, range.length > 0, NSMaxRange(range) <= (self.textView.attributedText?.length ?? 0) else {
            return nil
        }
        guard let rect = self.visibleRects(for: range).first(where: { $0.width > 0.5 && $0.height > 0.5 }) else {
            return nil
        }
        let visible = self.textView.bounds
        guard rect.intersects(visible) else {
            return nil
        }
        let scale = self.textView.window?.screen.scale ?? UIScreen.main.scale
        let padded = rect.insetBy(dx: -2.0, dy: 0.0)
        let minX = max(0.0, floor(padded.minX * scale) / scale)
        let minY = max(0.0, floor(padded.minY * scale) / scale)
        let maxX = ceil(padded.maxX * scale) / scale
        let maxY = ceil(padded.maxY * scale) / scale
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Where each run of text between spaces is drawn (a word with its punctuation), in order.
    func wordFrames() -> [CGRect?] {
        let string = (self.textView.attributedText?.string ?? "") as NSString
        let whitespace = CharacterSet.whitespacesAndNewlines
        var result: [CGRect?] = []
        var start: Int?
        for index in 0 ... string.length {
            var isSpace = true
            if index < string.length, let scalar = UnicodeScalar(string.character(at: index)) {
                isSpace = whitespace.contains(scalar)
            } else if index < string.length {
                isSpace = false
            }
            if isSpace {
                if let wordStart = start {
                    result.append(self.wordRect(for: NSRange(location: wordStart, length: index - wordStart)))
                    start = nil
                }
            } else if start == nil {
                start = index
            }
        }
        return result
    }

    /// The text as it draws itself (its whole content, from the top), for copies of its words.
    func drawnImage() -> UIImage? {
        let textView = self.textView
        guard (textView.attributedText?.length ?? 0) > 0 else {
            return nil
        }
        let size = CGSize(width: ceil(textView.bounds.width), height: ceil(max(textView.bounds.height, textView.contentSize.height) + 2.0))
        guard size.width >= 1.0, size.height >= 1.0 else {
            return nil
        }
        let layoutManager = textView.layoutManager
        let textContainer = textView.textContainer
        layoutManager.ensureLayout(for: textContainer)
        let glyphRange = layoutManager.glyphRange(for: textContainer)
        let inset = textView.textContainerInset
        let format = UIGraphicsImageRendererFormat.preferred()
        format.opaque = false
        format.scale = textView.window?.screen.scale ?? UIScreen.main.scale
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            layoutManager.drawGlyphs(forGlyphRange: glyphRange, at: CGPoint(x: inset.left, y: inset.top))
        }
    }

    /// Grounds drawn under `ranges` as a selection's: one shape for each run of text, over every line it is on, the
    /// lines meeting halfway (no overlaps, no gaps), its corners rounded, the inner ones too.
    func setHighlights(_ ranges: [NSRange], color: UIColor) {
        let path = CGMutablePath()
        for range in ranges {
            var rects = self.visibleRects(for: range).map { $0.insetBy(dx: -1.0, dy: 0.0) }.filter { $0.width > 0.5 && $0.height > 0.5 }
            rects.sort(by: { $0.minY < $1.minY })
            for i in 0 ..< max(0, rects.count - 1) {
                let middle = (rects[i].maxY + rects[i + 1].minY) * 0.5
                rects[i].size.height = middle - rects[i].minY
                let bottom = rects[i + 1].maxY
                rects[i + 1].origin.y = middle
                rects[i + 1].size.height = bottom - middle
            }
            chatInputDictationAddSelectionShape(to: path, lines: rects, cornerRadius: 4.0)
        }
        if path.isEmpty {
            if let layer = self.selectionLayer {
                self.selectionLayer = nil
                layer.animateAlpha(from: CGFloat(layer.presentation()?.opacity ?? layer.opacity), to: 0.0, duration: 0.15, removeOnCompletion: false, completion: { [weak layer] _ in
                    layer?.removeFromSuperlayer()
                })
            }
            return
        }
        let layer: CAShapeLayer
        var appears = false
        if let current = self.selectionLayer {
            layer = current
        } else {
            layer = CAShapeLayer()
            self.textView.layer.insertSublayer(layer, at: 0)
            self.selectionLayer = layer
            appears = true
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.frame = CGRect(origin: CGPoint(), size: self.textView.contentSize)
        layer.fillColor = color.cgColor
        layer.path = path
        CATransaction.commit()
        if appears {
            layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.15)
        }
    }
}

/// `range` without the part of it in `cut`.
private func chatInputDictationSubtract(_ cut: NSRange, from range: NSRange) -> [NSRange] {
    let intersection = NSIntersectionRange(range, cut)
    if intersection.length == 0 {
        return [range]
    }
    var result: [NSRange] = []
    if intersection.location > range.location {
        result.append(NSRange(location: range.location, length: intersection.location - range.location))
    }
    if NSMaxRange(intersection) < NSMaxRange(range) {
        result.append(NSRange(location: NSMaxRange(intersection), length: NSMaxRange(range) - NSMaxRange(intersection)))
    }
    return result
}

/// The width `textView` lays its lines out in (nil without text): two text views with the same text and attributes
/// break it into the same lines when this is the same.
private func chatInputDictationLineWidth(_ textView: UITextView) -> CGFloat? {
    let layoutManager = textView.layoutManager
    guard (textView.attributedText?.length ?? 0) != 0 else {
        return nil
    }
    layoutManager.ensureLayout(for: textView.textContainer)
    guard layoutManager.numberOfGlyphs != 0 else {
        return nil
    }
    return layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil).width
}

/// Where the character at `index` of `textView` is drawn, in the text view's own coordinates (scrolled).
private func chatInputDictationCharacterRect(in textView: UITextView, at index: Int) -> CGRect? {
    guard index >= 0, index < (textView.attributedText?.length ?? 0) else {
        return nil
    }
    let layoutManager = textView.layoutManager
    let glyphRange = layoutManager.glyphRange(forCharacterRange: NSRange(location: index, length: 1), actualCharacterRange: nil)
    guard glyphRange.length != 0 else {
        return nil
    }
    let inset = textView.textContainerInset
    let rect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textView.textContainer)
    guard !rect.isNull, !rect.isInfinite else {
        return nil
    }
    return rect.offsetBy(dx: inset.left, dy: inset.top)
}

/// Adds the outline of a selection over `lines` (one rect per line, top to bottom, each line's top on the line above's
/// bottom) to `path`: lines that overlap sideways make one shape, rounded at every corner by `cornerRadius` (as far as
/// the edges allow), outward and inward alike.
private func chatInputDictationAddSelectionShape(to path: CGMutablePath, lines: [CGRect], cornerRadius: CGFloat) {
    var groups: [[CGRect]] = []
    for line in lines {
        if let last = groups.last?.last, line.minX < last.maxX - 0.5, line.maxX > last.minX + 0.5, abs(line.minY - last.maxY) < 0.5 {
            groups[groups.count - 1].append(line)
        } else {
            groups.append([line])
        }
    }
    for group in groups {
        guard let first = group.first, let last = group.last else {
            continue
        }
        // Clockwise: across the top, down the right side, back along the bottom, up the left side.
        var points: [CGPoint] = [CGPoint(x: first.minX, y: first.minY), CGPoint(x: first.maxX, y: first.minY)]
        for i in 0 ..< group.count {
            points.append(CGPoint(x: group[i].maxX, y: group[i].maxY))
            if i + 1 < group.count {
                points.append(CGPoint(x: group[i + 1].maxX, y: group[i].maxY))
            }
        }
        points.append(CGPoint(x: last.minX, y: last.maxY))
        for i in stride(from: group.count - 1, to: 0, by: -1) {
            points.append(CGPoint(x: group[i].minX, y: group[i].minY))
            points.append(CGPoint(x: group[i - 1].minX, y: group[i].minY))
        }
        // Without repeated points, and without ones in the middle of a straight edge.
        var outline: [CGPoint] = []
        for point in points {
            if let previous = outline.last, abs(previous.x - point.x) < 0.5 && abs(previous.y - point.y) < 0.5 {
                continue
            }
            outline.append(point)
        }
        if outline.count > 1, let firstPoint = outline.first, let lastPoint = outline.last, abs(firstPoint.x - lastPoint.x) < 0.5 && abs(firstPoint.y - lastPoint.y) < 0.5 {
            outline.removeLast()
        }
        var changed = true
        while changed && outline.count > 3 {
            changed = false
            for i in 0 ..< outline.count {
                let a = outline[(i + outline.count - 1) % outline.count]
                let b = outline[i]
                let c = outline[(i + 1) % outline.count]
                if (abs(a.x - b.x) < 0.5 && abs(b.x - c.x) < 0.5) || (abs(a.y - b.y) < 0.5 && abs(b.y - c.y) < 0.5) {
                    outline.remove(at: i)
                    changed = true
                    break
                }
            }
        }
        guard outline.count >= 3 else {
            continue
        }
        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
            return sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y))
        }
        let count = outline.count
        let start = CGPoint(x: (outline[count - 1].x + outline[0].x) * 0.5, y: (outline[count - 1].y + outline[0].y) * 0.5)
        path.move(to: start)
        for i in 0 ..< count {
            let previous = outline[(i + count - 1) % count]
            let corner = outline[i]
            let next = outline[(i + 1) % count]
            let radius = max(0.0, min(cornerRadius, distance(previous, corner) * 0.5, distance(corner, next) * 0.5))
            path.addArc(tangent1End: corner, tangent2End: next, radius: radius)
        }
        path.closeSubpath()
    }
}
