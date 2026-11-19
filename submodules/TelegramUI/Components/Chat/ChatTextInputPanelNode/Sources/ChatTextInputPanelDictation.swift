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
import UndoUI
import ChatTextInputMediaRecordingButton
import ContextUI
import GlassBackgroundComponent
import EmojiTextAttachmentView
import AnimationCache
import TelegramUIPreferences

/// Dictation in the chat composer, out of a voice message being recorded. While the microphone is held, a target
/// shows up and to the left of it, between locking (up) and cancelling (left); a drag there turns the recording into
/// dictation. Everything said since the recording started is written into the field, which turns back into a text
/// field, and the words keep coming while the user speaks. The recording blob folds into the send button, which shows
/// wave lines while the user speaks and its glyph when they fall silent; a stop button takes the field's accessory
/// buttons' place next to it and the attachment button turns into a bin that throws the dictation away. The field
/// is lit while it listens: lights travel in its glass edge and the light swells with the voice.
///
/// Afterwards an "Enhance" control floats over the field: it fixes the text up with AI or applies one of the
/// account's AI styles from its menu (the app's context menu, growing out of the control's glass), and can undo that.
///
/// The same rewrite runs on send in a chat with the AI Editor's "Always use in this chat" on: magic sparkles sit on
/// the send button there, and a tap on it rewrites the text with the chat's saved parameters (the plane takes off in
/// the button with a light round its edge, the light goes through the glass and the letters, the new text is typed in
/// word by word) and then sends it.
///
/// Dictation (the target, the dictation and Enhance after it) is off unless Debug Settings ▸ "Chat: voice dictation" is
/// on (`isEnabled`; the user, 2026-11-18). The send-time rewrite is the AI Editor's and is not behind it.
final class ChatTextInputPanelDictation {
    /// Whether a voice recording can turn into dictation at all: Debug Settings ▸ "Chat: voice dictation".
    static func isEnabled(settings: ExperimentalUISettings) -> Bool {
        return settings.chatDictation
    }

    private enum Phase {
        case starting
        case listening
        case finishing
    }

    private final class Session {
        var phase: Phase = .starting
        let session: ChatInputDictationSession
        /// The voice recorder goes on as the dictation's microphone; it is stopped, its recording unused, at the end.
        let recorder: ManagedAudioRecorder
        let recorderStateDisposable = MetaDisposable()
        let composition: ChatInputDictationComposition
        var transcript = ChatInputDictationSession.Transcript(finalized: "", volatile: "")
        /// The field's plain text as the dictation last left it (before the first word, as it found it), to tell
        /// anyone else's change (the user typing, a draft applied) from ours.
        var writtenPlainText: String
        /// Send the text once the recognizer has finalized it.
        var sendsWhenFinished = false

        init(session: ChatInputDictationSession, recorder: ManagedAudioRecorder, composition: ChatInputDictationComposition) {
            self.session = session
            self.recorder = recorder
            self.composition = composition
            self.writtenPlainText = composition.initialState.content.plainText
        }

        deinit {
            self.recorderStateDisposable.dispose()
        }
    }

    final class Enhance {
        let view: ChatInputDictationEnhanceView
        var styles: [ChatInputDictationStyleItem] = []
        var stylesDisposable: Disposable?
        let processingDisposable = MetaDisposable()
        /// An AI change is on its way.
        var isProcessing = false
        /// The style menu is folding back into the control. Its morph keeps the control's glass until it has settled,
        /// about a second after the fold looks done, and a change of the control's shape meanwhile would show only as
        /// a jump when it lets go, so such changes wait for it (`afterMenuRelease`).
        private(set) var isHeldByMenu = false
        private var menuHoldId = 0
        private var menuReleaseActions: [() -> Void] = []
        /// The drop of the field's glass the control comes out of, until it has unfolded out of it.
        var drop: ChatInputDictationEnhanceDrop?
        /// The text before the first AI change; undo goes back to it.
        var originalState: ChatTextInputState?
        /// The text the last AI change produced, to notice the user editing it.
        var appliedPlainText: String?
        var isDismissing = false

        init(view: ChatInputDictationEnhanceView) {
            self.view = view
        }

        deinit {
            self.stylesDisposable?.dispose()
            self.processingDisposable.dispose()
        }

        /// Returns the hold's id, which releases it.
        func holdForMenu() -> Int {
            self.menuHoldId += 1
            self.isHeldByMenu = true
            return self.menuHoldId
        }

        func releaseFromMenu(_ id: Int) {
            guard self.isHeldByMenu, id == self.menuHoldId else {
                return
            }
            self.isHeldByMenu = false
            let actions = self.menuReleaseActions
            self.menuReleaseActions.removeAll()
            for action in actions {
                action()
            }
        }

        /// Runs `action` now, or once the style menu has let go of the control.
        func afterMenuRelease(_ action: @escaping () -> Void) {
            if self.isHeldByMenu {
                self.menuReleaseActions.append(action)
            } else {
                action()
            }
        }
    }

    /// A text being typed into the field word by word (an AI result, or the text it replaced on undo).
    final class Typing {
        /// The text it ends on, exactly (its blocks and selection too): each step is a prefix of it, cut out of it.
        let target: ChatTextInputState
        /// Where each word ends (UTF-16 offsets in `target`'s flat text).
        let wordEnds: [Int]
        let interval: Double
        let startTime: Double
        var typedCount = 0
        /// The field's text before the first step, to notice the user changing it before then.
        let basePlainText: String
        /// The field's text after the last step, to notice the user changing it.
        var writtenPlainText: String?
        var displayLink: SharedDisplayLinkDriver.Link?

        init(target: ChatTextInputState, basePlainText: String, wordEnds: [Int], interval: Double) {
            self.target = target
            self.basePlainText = basePlainText
            self.wordEnds = wordEnds
            self.interval = interval
            self.startTime = CACurrentMediaTime()
        }

        deinit {
            self.displayLink?.invalidate()
        }
    }

    /// A message being rewritten on send: the request, then the new text coming in, then it goes.
    final class AISend {
        /// What the user wrote, sent as it is when the rewrite fails and they tap send again.
        let originalPlainText: String
        let disposable = MetaDisposable()

        init(originalPlainText: String) {
            self.originalPlainText = originalPlainText
        }

        deinit {
            self.disposable.dispose()
        }
    }

    enum RewriteError {
        case limitExceeded
        case textTooLong
        case generic
    }

    private(set) weak var panel: ChatTextInputPanelNode?
    var typing: Typing?

    /// The chat's "Always use in this chat" parameters (the AI Editor's switch), when they rewrite something.
    var alwaysAISettings: TextProcessingAlwaysUseSettings?
    var hasReceivedAlwaysAISettings = false
    var sendSparkles: ChatInputDictationSendSparklesView?
    /// The plane in flight on the send button while a message is rewritten on send (and while it lands or departs).
    var sendFlight: ChatInputDictationSendFlightView?
    var aiSend: AISend?
    /// The rewrite failed: this text goes as it is on the next tap on send.
    var aiSendBypassPlainText: String?
    var isSendingRewritten = false
    /// From the send tap until the message has left the field.
    var isRewritingToSend = false
    /// Dictation is on, or the send button is still turning back from its wave lines.
    var isDictationOnSendButton: Bool {
        return self.current != nil || self.sendWave != nil
    }
    var lastCornerRadius: CGFloat = 0.0
    /// While a text is being typed in: the text field's height it had before, which it keeps until the text needs
    /// more.
    var textFieldHeightFloor: CGFloat?

    /// What the voice message being recorded has heard, kept in case the recording turns into dictation.
    private var recordingTap: (recorder: ManagedAudioRecorder, tap: ChatInputDictationRecordingTap)?
    private var current: Session? {
        didSet {
            if (self.current != nil) != (oldValue != nil) {
                self.allowHapticsWhileRecording(self.current != nil)
                self.observeBackground(self.current != nil)
            }
        }
    }
    /// The chat lets go of the recorder when it turns into dictation, so it no longer stops it when the app goes to
    /// the background: dictation does, as a recording stops then.
    private var backgroundObserver: NSObjectProtocol?
    /// What the audio session allowed before dictation let haptics through.
    private var savedAllowsHapticsWhileRecording: Bool?
    var enhance: Enhance?

    var glow: ChatInputDictationGlowView?
    private var stopButton: ChatInputDictationStopButton?
    /// The stop button fading out once the dictation is over.
    private var dismissingStopButton: ChatInputDictationStopButton?
    private var sendWave: ChatInputDictationSendWaveView?
    private var cancelIcon: UIImageView?
    let textEffect = ChatInputDictationTextEffect()
    let haptic = HapticFeedback()
    private var wordFeedback: UIImpactFeedbackGenerator?
    private var lastWordTickTime: Double = 0.0

    var lastFieldFrame: CGRect?
    /// The caret's color while it is hidden for the text being changed.
    var hiddenCaretColor: UIColor?
    var caretGeneration = 0
    /// While the stop button drops into the field the words wait, so it lands on a field of one line, the stop button
    /// in it, and the field then grows around it.
    private var isHoldingText = false
    private var chatLocation: ChatLocation?
    /// The language of the text dictation left in the field, until it is sent or cleared.
    private var dictatedLanguage: String?
    private weak var languageModelRecorder: ManagedAudioRecorder?
    #if DEBUG
    private weak var debugToast: UndoOverlayController?
    #endif
    private var heldTranscript: (transcript: ChatInputDictationSession.Transcript, session: Session)?

    init(panel: ChatTextInputPanelNode) {
        self.panel = panel
        self.textEffect.apply = { [weak self] runs in
            self?.panel?.richTextInputNode?.setTransientTextColors(runs.map { (range: $0.range, color: $0.color) })
        }
        self.textEffect.wordAppeared = { [weak self] in
            self?.tickForWord()
        }
    }

    deinit {
        if let current = self.current {
            current.session.cancel()
            current.recorder.stop()
        }
        if let saved = self.savedAllowsHapticsWhileRecording {
            try? AVAudioSession.sharedInstance().setAllowHapticsAndSystemSoundsDuringRecording(saved)
        }
        if let backgroundObserver = self.backgroundObserver {
            NotificationCenter.default.removeObserver(backgroundObserver)
        }
    }

    private func observeBackground(_ observe: Bool) {
        if observe {
            if self.backgroundObserver == nil {
                self.backgroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main, using: { [weak self] _ in
                    self?.stopListening()
                })
            }
        } else if let backgroundObserver = self.backgroundObserver {
            self.backgroundObserver = nil
            NotificationCenter.default.removeObserver(backgroundObserver)
        }
    }

    /// The app went to the background or the chat left the screen: listening stops, what was heard stays (as the
    /// stop button does).
    func stopListening() {
        self.stop()
        // Leaving the chat mid-rewrite: nothing is sent, the rewritten text (or the original) stays as the draft.
        self.cancelAISend()
    }

    /// A light tick for each word as it comes into the field, the way chat assistants tick as their answers stream in.
    private func tickForWord() {
        let now = CACurrentMediaTime()
        guard now - self.lastWordTickTime >= 0.05 else {
            return
        }
        self.lastWordTickTime = now
        let feedback: UIImpactFeedbackGenerator
        if let current = self.wordFeedback {
            feedback = current
        } else {
            feedback = UIImpactFeedbackGenerator(style: .light)
            self.wordFeedback = feedback
        }
        feedback.impactOccurred(intensity: 0.6)
        feedback.prepare()
    }

    /// The microphone records on while dictating, and haptics are muted while it records unless they are let
    /// through: dictation is felt by its words' ticks. Put back once it is over, so that a voice message does not
    /// pick taps up.
    private func allowHapticsWhileRecording(_ allow: Bool) {
        let audioSession = AVAudioSession.sharedInstance()
        if allow {
            if self.savedAllowsHapticsWhileRecording == nil {
                self.savedAllowsHapticsWhileRecording = audioSession.allowHapticsAndSystemSoundsDuringRecording
            }
            try? audioSession.setAllowHapticsAndSystemSoundsDuringRecording(true)
        } else if let saved = self.savedAllowsHapticsWhileRecording {
            self.savedAllowsHapticsWhileRecording = nil
            try? audioSession.setAllowHapticsAndSystemSoundsDuringRecording(saved)
        }
    }

    /// While dictating the field is a text field with the send button in it, whatever it holds yet.
    var isDictating: Bool {
        return self.current != nil
    }

    /// The Enhance control is up (it came out of the attachment button's island): the island keeps its AI button to
    /// itself meanwhile.
    var hidesAttachmentAIButton: Bool {
        return self.enhance != nil
    }

    /// The attachment button's icon while dictating (the bin over the hidden paperclip), for its press highlight.
    var attachmentIconOverride: UIView? {
        return self.cancelIcon
    }

    /// Where the Enhance control floats over the panel, in the panel: the chat's floating buttons line up with it.
    var floatingControlFrame: CGRect? {
        guard let enhance = self.enhance, !enhance.isDismissing, enhance.view.bounds.height > 0.0 else {
            return nil
        }
        return enhance.view.frame
    }

    /// The placeholder while listening and nothing has been heard yet.
    func placeholderOverride(strings: PresentationStrings) -> String? {
        guard self.current != nil else {
            return nil
        }
        return strings.Chat_Dictation_Listening
    }

    // MARK: - Entry points

    /// Whether a recording here may turn into dictation.
    func canDictate(interfaceState: ChatPresentationInterfaceState) -> Bool {
        guard let panel = self.panel, let richTextInputNode = panel.richTextInputNode, let context = panel.context else {
            return false
        }
        // Off unless the debug flag is on: no target, and the language model is not got ready either.
        guard ChatTextInputPanelDictation.isEnabled(settings: context.sharedContext.immediateExperimentalUISettings) else {
            return false
        }
        guard ChatInputDictationLanguages.isOffered(appLanguage: interfaceState.strings.baseLanguageCode, keyboards: UITextInputMode.activeInputModes.compactMap { $0.primaryLanguage }, transcribedLanguages: ChatInputDictationLanguages.systemTranscribedLanguages) else {
            return false
        }
        // Words are drawn into the field through the TextKit 1 text view.
        if richTextInputNode.usesNativeRichTextEngine {
            return false
        }
        if interfaceState.editMessageState != nil || interfaceState.interfaceState.mediaDraftState != nil {
            return false
        }
        return true
    }

    /// A voice message is being recorded by someone who could dictate: the language model is got ready, for this
    /// recording if it is on the device, and for the next ones if it has to be downloaded.
    func prepareLanguageModel(recorder: ManagedAudioRecorder) {
        guard self.languageModelRecorder !== recorder, let context = self.panel?.context else {
            return
        }
        self.languageModelRecorder = recorder
        ChatInputDictationLanguageIdentification.prepare(context: context)
    }

    /// The voice recording state as the panel lays it out: keeps what the recording hears while it is held, and once
    /// it is locked (its round button can still turn it into dictation).
    func recordingUpdated(recorder: ManagedAudioRecorder?, canDictate: Bool) {
        guard let recorder, canDictate, self.current == nil else {
            self.recordingTap = nil
            return
        }
        if self.recordingTap?.recorder === recorder {
            return
        }
        self.recordingTap = (recorder, ChatInputDictationRecordingTap(recorder: recorder))
        prewarmChatInputDictationGlow()
    }

    /// The recording was dragged to the dictation target, or the locked recording's round button was tapped.
    /// Returns whether the recording was taken over; if not, it goes on as a voice recording.
    @discardableResult
    func dictateRequested() -> Bool {
        guard let panel = self.panel, let interfaceInteraction = panel.interfaceInteraction, let interfaceState = panel.presentationInterfaceState, let recordingTap = self.recordingTap, self.current == nil else {
            return false
        }
        self.recordingTap = nil
        self.stopTyping()
        self.dismissEnhance()

        let composition = ChatInputDictationComposition(initialState: panel.inputTextState)

        var inputLanguage: String?
        if let richTextInputNode = panel.richTextInputNode, richTextInputNode.isInputFirstResponder {
            inputLanguage = richTextInputNode.primaryLanguage
        }
        if inputLanguage == nil {
            inputLanguage = interfaceState.interfaceState.inputLanguage
        }
        // The keyboard up says little about the language spoken: every keyboard's and the app's are heard at once.
        let frequentLanguage = panel.dictationLanguageUsage.flatMap(ChatInputDictationLanguageUsage.frequentLanguage)
        let languages = ChatInputDictationLanguages.candidates(
            remembered: panel.dictationLanguageUsage?.lastDictationLanguage,
            frequent: frequentLanguage,
            currentKeyboard: inputLanguage,
            appLanguage: interfaceState.strings.baseLanguageCode,
            keyboards: UITextInputMode.activeInputModes.compactMap { $0.primaryLanguage },
            transcribedLanguages: ChatInputDictationLanguages.systemTranscribedLanguages
        )
        dictationLog("languages: last \(panel.dictationLanguageUsage?.lastDictationLanguage ?? "-"), frequent \(frequentLanguage ?? "-") \(panel.dictationLanguageUsage.map { $0.entries.map { "\($0.language) \(String(format: "%.1f", $0.weight))" } } ?? []), keyboard \(inputLanguage ?? "-") -> \(languages.locales.map(\.identifier))")

        #if DEBUG
        ChatInputDictationLanguageIdentification.debugResult = { [weak self] text in
            self?.showDebugToast(text)
        }
        let languageIdentifiers = languages.locales.map(\.identifier)
        // The chat dismisses every toast as the recording turns into dictation, just after this returns.
        Queue.mainQueue().after(0.3) { [weak self] in
            self?.showDebugToast("First: \(languageIdentifiers.first ?? "-")\nCandidates: \(languageIdentifiers.dropFirst().joined(separator: ", "))")
        }
        #endif

        let session = ChatInputDictationSession(audio: recordingTap.tap, languages: languages)
        let current = Session(session: session, recorder: recordingTap.recorder, composition: composition)
        self.current = current

        session.started = { [weak self, weak current] in
            guard let self, let current, self.current === current else {
                return
            }
            if current.phase == .starting {
                current.phase = .listening
            }
        }
        session.levelUpdated = { [weak self, weak current] level in
            guard let self, let current, self.current === current else {
                return
            }
            self.glow?.setLevel(CGFloat(level))
            self.sendWave?.setLevel(CGFloat(level))
        }
        session.transcriptUpdated = { [weak self, weak current] transcript in
            guard let self, let current, self.current === current else {
                return
            }
            self.write(transcript, session: current)
        }
        session.finished = { [weak self, weak current] transcript in
            guard let self, let current, self.current === current else {
                return
            }
            self.write(transcript, session: current)
            self.finish(session: current)
        }
        session.failed = { [weak self, weak current] failure in
            guard let self, let current, self.current === current else {
                return
            }
            self.handleFailure(failure, session: current)
        }
        // The recording can be cut off (a call, the audio session taken away): what was heard stays.
        current.recorderStateDisposable.set((recordingTap.recorder.recordingState
        |> deliverOnMainQueue).startStrict(next: { [weak self, weak current] state in
            guard let self, let current, self.current === current, case .stopped = state else {
                return
            }
            self.stop()
        }))

        let textColor = interfaceState.theme.chat.inputPanel.primaryTextColor
        let accentColor = interfaceState.theme.chat.inputPanel.panelControlAccentColor
        self.textEffect.updateColors(baseColor: textColor, accentColor: accentColor)
        self.textEffect.textView = panel.richTextInputNode?.glyphHostTextView
        self.textEffect.resetText("", location: composition.transcriptLocation)

        // The blob folds into the send button that is about to take the microphone's place.
        let micButton = panel.mediaActionButtons.micButton
        let micFrame = micButton.convert(micButton.bounds, to: panel.view)
        let sendSide: CGFloat = 40.0
        let sendFrame = CGRect(x: micFrame.midX - sendSide * 0.5, y: micFrame.midY - sendSide * 0.5, width: sendSide, height: sendSide)
        let _ = micButton.animateDecorationCollapse(into: sendFrame, in: panel.view)

        // The recording's own controls give way at once to the text field.
        let recordingLayers = [panel.audioRecordingInfoContainerNode?.layer, panel.audioRecordingDotView?.layer, panel.audioRecordingCancelIndicator?.layer].compactMap { $0 }
        for layer in recordingLayers {
            layer.animateAlpha(from: CGFloat(layer.presentation()?.opacity ?? layer.opacity), to: 0.0, duration: 0.12, removeOnCompletion: false)
        }

        // The chat lets go of the recording; the field turns back into a text field.
        interfaceInteraction.finishMediaRecording(.dictate)

        self.haptic.impact(.medium)
        self.showCancelIcon(true)
        panel.requestLayout(transition: .animated(duration: 0.5, curve: .spring))

        if let glow = self.glow {
            glow.start(origin: panel.view.convert(CGPoint(x: micFrame.midX, y: micFrame.midY), to: glow))
        }
        // The target the drag reached has turned into the stop square: its circle drops onto the stop button, merging
        // with the field's glass on the way (they share a glass container), and the button takes the square over.
        let glassContainer = panel.glassBackgroundContainer.contentView
        if let stopButton = self.stopButton, let target = micButton.takeDictationTarget(in: glassContainer) {
            stopButton.isGlyphHidden = true
            self.isHoldingText = true
            Queue.mainQueue().after(1.2, { [weak self] in
                self?.releaseHeldText()
            })
            let island = ChatTextInputDictationDropIsland(theme: interfaceState.theme)
            glassContainer.addSubview(island)
            island.frame = glassContainer.bounds
            let fieldView = panel.textInputContainerBackgroundView
            island.drop(from: target.frame, velocity: target.velocity, fieldFrame: { [weak fieldView, weak glassContainer] in
                guard let fieldView, let glassContainer else {
                    return nil
                }
                return chatInputDictationOnScreenRect(CGRect(origin: CGPoint(), size: (fieldView.layer.presentation() ?? fieldView.layer).bounds.size), of: fieldView, in: glassContainer)
            }, glyphCenter: { [weak stopButton, weak glassContainer] in
                guard let stopButton, let glassContainer else {
                    return nil
                }
                let glyphFrame = chatInputDictationOnScreenRect(stopButton.glyphFrame, of: stopButton, in: glassContainer)
                return CGPoint(x: glyphFrame.midX, y: glyphFrame.midY)
            }, landed: { [weak self, weak stopButton] in
                stopButton?.isGlyphHidden = false
                self?.releaseHeldText()
            })
        } else {
            self.stopButton?.animateIn()
        }

        session.start()
        return true
    }

    /// The send button while dictating: the text goes once the recognizer has finished it. Returns true when handled.
    func sendTapped() -> Bool {
        guard let current = self.current else {
            return self.rewriteAndSendIfNeeded()
        }
        current.sendsWhenFinished = true
        self.stop()
        return true
    }

    /// A tap on the attachment button: while dictating it discards. Returns true when handled.
    func attachmentTapped() -> Bool {
        guard self.current != nil else {
            return false
        }
        self.discard()
        return true
    }

    #if DEBUG
    /// At the top of the chat, in place of the last one.
    private func showDebugToast(_ text: String) {
        guard let panel = self.panel, let context = panel.context else {
            return
        }
        self.debugToast?.dismiss()
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let toast = UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: text, timeout: 6.0, customUndoText: nil), position: .top, action: { _ in return false })
        self.debugToast = toast
        panel.interfaceInteraction?.presentControllerInCurrent(toast, nil)
    }
    #endif

    /// The language of the dictated text in the field, once: the send counts it.
    func takeDictatedLanguage() -> String? {
        let language = self.dictatedLanguage
        self.dictatedLanguage = nil
        return language
    }

    /// The user typed or edited the text themselves.
    func userEditedText() {
        // The user changed the message while it was being rewritten: it stays theirs and does not go.
        self.cancelAISend()
        self.stopTyping()
        if self.panel?.inputTextState.content.plainText.isEmpty ?? true {
            // What is typed next is the user's own.
            self.dictatedLanguage = nil
        }
        if let current = self.current, current.phase != .finishing {
            // Typing ends the dictation; what was heard stays.
            self.stop()
        }
        if let enhance = self.enhance, !enhance.isProcessing {
            self.dismissEnhance()
        }
    }

    /// The panel stays on screen for another chat (a forum's topics share it): nothing of the dictation or of an
    /// enhancement may touch that chat's text.
    func chatLocationUpdated(_ chatLocation: ChatLocation) {
        let previous = self.chatLocation
        self.chatLocation = chatLocation
        guard let previous, previous != chatLocation else {
            return
        }
        let wasDictating = self.current != nil
        self.cancelAll()
        self.dismissEnhance()
        if wasDictating {
            self.endVisuals(sweep: false)
        }
    }

    private func cancelAll() {
        if let current = self.current {
            self.current = nil
            current.session.cancel()
            current.recorder.stop()
        }
        self.recordingTap = nil
        self.isHoldingText = false
        self.heldTranscript = nil
        self.cancelAISend()
        self.stopTyping()
        self.textEffect.clear()
        self.enhance?.processingDisposable.set(nil)
        self.restoreCaret()
    }

    // MARK: - Dictation

    private func stop() {
        guard let current = self.current, current.phase != .finishing else {
            return
        }
        current.phase = .finishing
        self.glow?.setLevel(0.0)
        self.sendWave?.setListening(false)
        self.stopButton?.isUserInteractionEnabled = false
        current.session.stop()
        // The recognizer finishes from what it already has: the microphone goes off now, not once it is done.
        current.recorder.stop()
        // The control comes out at once, not when the recognizer is done, unless the text is to go as it is.
        if !current.sendsWhenFinished, self.fieldIsAsWritten(by: current), !current.transcript.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.showEnhance()
        }
    }

    private func discard() {
        guard let panel = self.panel, let current = self.current else {
            return
        }
        // Only the dictation's own words go: a text someone else has changed since stays as it is.
        let ownsField = self.fieldIsAsWritten(by: current)
        self.current = nil
        self.isHoldingText = false
        self.heldTranscript = nil
        current.session.cancel()
        current.recorder.stop()
        self.haptic.impact(.light)

        self.textEffect.clear()
        if ownsField {
            let initialState = current.composition.initialState
            panel.interfaceInteraction?.updateTextInputStateAndMode { _, inputMode in
                return (initialState, inputMode)
            }
        }
        // It may be out already, if the dictation was being finished.
        self.dismissEnhance()
        self.endVisuals(sweep: false)
    }

    private func write(_ transcript: ChatInputDictationSession.Transcript, session: Session) {
        guard let panel = self.panel, let interfaceInteraction = panel.interfaceInteraction else {
            return
        }
        // Someone else changed the text (the user typed, a draft was applied), before the first word too: stop
        // following it, and never write over it.
        if !self.fieldIsAsWritten(by: session) {
            if session.phase != .finishing {
                self.stop()
            }
            return
        }
        if self.isHoldingText {
            session.transcript = transcript
            self.heldTranscript = (transcript, session)
            return
        }

        session.transcript = transcript
        let written = session.composition.written(transcript)
        session.writtenPlainText = written.state.content.plainText
        interfaceInteraction.updateTextInputStateAndMode { _, inputMode in
            return (written.state, inputMode)
        }
        self.textEffect.setText(written.text, volatileLength: written.volatileLength, location: session.composition.transcriptLocation)
    }

    /// The stop button has landed: the words heard meanwhile come in.
    private func releaseHeldText() {
        guard self.isHoldingText else {
            return
        }
        self.isHoldingText = false
        if let (transcript, session) = self.heldTranscript {
            self.heldTranscript = nil
            if self.current === session {
                self.write(transcript, session: session)
            }
        }
    }

    /// The field still holds what `session` last left in it: no one else has changed it since.
    private func fieldIsAsWritten(by session: Session) -> Bool {
        guard let panel = self.panel else {
            return false
        }
        return panel.inputTextState.content.plainText == session.writtenPlainText
    }

    private func finish(session: Session) {
        self.releaseHeldText()
        guard self.current === session, let panel = self.panel else {
            return
        }
        self.current = nil
        session.recorder.stop()
        let ending = session.composition.ending(transcript: session.transcript, ownsField: self.fieldIsAsWritten(by: session), sendsWhenFinished: session.sendsWhenFinished, fieldText: panel.inputTextState.content.plainText)
        if ending.sends || ending.keepsDictatedText {
            self.dictatedLanguage = session.session.language
            if let language = self.dictatedLanguage {
                panel.recordDictationLanguage(language)
            }
        }
        if ending.sends {
            self.textEffect.clear()
            self.endVisuals(sweep: false)
            panel.sendButtonPressed()
            return
        }
        let keepsDictatedText = ending.keepsDictatedText
        if !keepsDictatedText {
            self.textEffect.clear()
        }
        if ending.restoresInitialState {
            let initialState = session.composition.initialState
            panel.interfaceInteraction?.updateTextInputStateAndMode { _, inputMode in
                return (initialState, inputMode)
            }
        }
        if keepsDictatedText {
            self.haptic.impact(.soft)
            // Before the panel lays out without the dictation, so the attachment button's island does not grow its AI
            // button for a moment (it is usually out already, since the stop).
            self.showEnhance()
        } else {
            self.dismissEnhance()
        }
        self.endVisuals(sweep: keepsDictatedText)
        if self.enhance != nil {
            // The chat lines its floating buttons up with the control.
            panel.updateHeight(true)
        }
    }

    private func handleFailure(_ failure: ChatInputDictationSession.Failure, session: Session) {
        guard let panel = self.panel, let strings = panel.presentationInterfaceState?.strings else {
            return
        }
        self.current = nil
        session.recorder.stop()
        var hadText = !session.transcript.text.isEmpty
        if case .unsupportedLanguage = failure {
            // What a recognizer of another language made of the speech is no use.
            if hadText && self.fieldIsAsWritten(by: session) {
                let initialState = session.composition.initialState
                panel.interfaceInteraction?.updateTextInputStateAndMode { _, inputMode in
                    return (initialState, inputMode)
                }
            }
            hadText = false
        }
        if !hadText {
            self.textEffect.clear()
        }
        self.endVisuals(sweep: hadText)

        let text: String
        switch failure {
        case .speechDenied:
            text = strings.Chat_Dictation_ErrorSpeechDenied
        case .unavailable:
            text = strings.Chat_Dictation_ErrorUnavailable
        case .generic:
            text = strings.Chat_Dictation_ErrorGeneric
        case let .unsupportedLanguage(language):
            let name = Locale(identifier: strings.baseLanguageCode).localizedString(forLanguageCode: language) ?? language
            text = strings.Chat_Dictation_ErrorUnsupportedLanguage(name).string
        }
        self.haptic.error()
        panel.interfaceInteraction?.displayUndo(.info(title: nil, text: text, timeout: nil, customUndoText: nil))
    }

    /// Puts the composer back: the light fades (sweeping over what was written), the stop button and the bin go,
    /// and the send button gets its own glyph back once the wave lines have turned into it.
    private func endVisuals(sweep: Bool) {
        guard let panel = self.panel else {
            return
        }
        self.glow?.setListening(false)
        if sweep {
            self.textEffect.playSweep(delay: 0.05)
        }
        self.showCancelIcon(false)
        if let stopButton = self.stopButton {
            self.stopButton = nil
            self.dismissingStopButton = stopButton
            stopButton.animateOut(completion: { [weak self, weak stopButton] in
                stopButton?.removeFromSuperview()
                if let self, self.dismissingStopButton === stopButton {
                    self.dismissingStopButton = nil
                }
            })
        }
        if let sendWave = self.sendWave {
            self.sendWave = nil
            sendWave.settle(completion: { [weak self, weak sendWave] in
                sendWave?.removeFromSuperview()
                guard let self, self.sendWave == nil else {
                    return
                }
                self.panel?.sendActionButtons.sendIconHidden = false
            })
        }
        panel.requestLayout(transition: .animated(duration: 0.4, curve: .spring))
    }

    private func showCancelIcon(_ show: Bool) {
        guard let panel = self.panel, let theme = panel.presentationInterfaceState?.theme else {
            return
        }
        let paperclip = panel.attachmentButtonIcon
        if show {
            let icon: UIImageView
            if let current = self.cancelIcon {
                icon = current
            } else {
                icon = UIImageView()
                icon.isUserInteractionEnabled = false
                self.cancelIcon = icon
                panel.attachmentButtonBackground.contentView.addSubview(icon)
            }
            // The bin a recorded voice message has there.
            icon.image = UIImage(bundleImageName: "Chat/Context Menu/Delete")?.withRenderingMode(.alwaysTemplate)
            icon.tintColor = theme.chat.inputPanel.panelControlColor
            icon.frame = paperclip.frame
            icon.contentMode = .center
            icon.alpha = 1.0
            // The paperclip goes out of focus as the bin comes into it with a small bounce.
            if paperclip.alpha > 0.0 {
                paperclip.alpha = 0.0
                paperclip.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2)
                paperclip.layer.animateScale(from: 1.0, to: 0.5, duration: 0.24)
                ComponentTransition(animation: .curve(duration: 0.22, curve: .easeInOut)).animateBlur(layer: paperclip.layer, fromRadius: 0.0, toRadius: 6.0)
            }
            chatInputPanelAnimateBlurReplacement(outgoing: nil, incoming: icon)
        } else {
            if let icon = self.cancelIcon {
                self.cancelIcon = nil
                chatInputPanelAnimateBlurReplacement(outgoing: icon, incoming: nil)
            }
            if paperclip.alpha < 1.0 {
                paperclip.layer.removeAllAnimations()
                paperclip.layer.filters = nil
                paperclip.layer.transform = CATransform3DIdentity
                paperclip.alpha = 1.0
                chatInputPanelAnimateBlurReplacement(outgoing: nil, incoming: paperclip)
            }
        }
    }

    // MARK: - Layout

    /// Called from the panel's layout with the field's and the microphone's frames in the panel's coordinates and
    /// where the field's first accessory button goes (in the field), which the stop button takes while dictating.
    func updateLayout(fieldFrame: CGRect, cornerRadius: CGFloat, accessoryFrame: CGRect, transition: ContainedViewLayoutTransition) {
        guard let panel = self.panel, let interfaceState = panel.presentationInterfaceState else {
            return
        }
        let previousFieldFrame = self.lastFieldFrame
        self.lastFieldFrame = fieldFrame
        self.lastCornerRadius = cornerRadius

        let theme = interfaceState.theme
        let accentColor = theme.chat.inputPanel.panelControlAccentColor
        self.textEffect.updateColors(baseColor: theme.chat.inputPanel.primaryTextColor, accentColor: accentColor)

        let isActive = self.current != nil
        let fieldView = panel.textInputContainerBackgroundView
        self.textEffect.fieldView = fieldView
        if isActive || self.glow != nil || self.aiSend != nil {
            // It starts where the field was, and moves on with it.
            let glow = self.makeGlowIfNeeded(fieldFrame: previousFieldFrame ?? fieldFrame, cornerRadius: cornerRadius, theme: theme)
            self.layoutGlow(glow, fieldFrame: fieldFrame, cornerRadius: cornerRadius, accentColor: accentColor, isDark: theme.overallDarkAppearance, transition: transition)
        }
        self.updateSendButtonFace(interfaceState: interfaceState)

        if isActive {
            let stopButton: ChatInputDictationStopButton
            var stopTransition = transition
            if let current = self.stopButton {
                stopButton = current
            } else {
                stopButton = ChatInputDictationStopButton()
                stopButton.action = { [weak self] in
                    self?.stopPressed()
                }
                stopButton.accessibilityLabel = interfaceState.strings.Chat_Dictation_Stop
                self.stopButton = stopButton
                stopTransition = .immediate
                fieldView.contentView.addSubview(stopButton)
            }
            stopTransition.updateFrame(view: stopButton, frame: accessoryFrame)
            stopButton.update(size: accessoryFrame.size, color: theme.chat.inputPanel.inputControlColor)

            // The send button's face: wave lines while the user speaks, its own glyph in the pauses.
            let sendButtons = panel.sendActionButtons
            let sendWave: ChatInputDictationSendWaveView
            if let current = self.sendWave {
                sendWave = current
            } else {
                sendWave = ChatInputDictationSendWaveView()
                self.sendWave = sendWave
                sendButtons.sendContainerNode.view.addSubview(sendWave)
                sendButtons.sendIconHidden = true
            }
            let sendBounds = sendButtons.sendContainerNode.bounds
            sendWave.frame = sendBounds
            sendWave.update(size: sendBounds.size, color: chatInputDictationSendGlyphColor(theme: theme), icon: sendButtons.sendButton.imageNode.image, iconCenter: CGPoint(x: sendBounds.midX, y: sendBounds.midY))
        } else {
            // On its way out the stop button keeps its place by the field's bottom edge while the field shrinks (the
            // text was discarded or sent); it lives in the field's content, which is laid out from the top.
            for stopButton in [self.stopButton, self.dismissingStopButton].compactMap({ $0 }) {
                transition.updateFrame(view: stopButton, frame: accessoryFrame)
            }
        }

        if let cancelIcon = self.cancelIcon {
            cancelIcon.frame = panel.attachmentButtonIcon.frame
        }

        if let enhance = self.enhance, !enhance.isDismissing {
            if panel.richTextInputNode?.inputContentIsEmptyWhitespaceTrimmed ?? true {
                self.dismissEnhance()
            } else {
                self.layoutEnhance(transition: transition)
            }
        }
    }

    private func layoutGlow(_ glow: ChatInputDictationGlowView, fieldFrame: CGRect, cornerRadius: CGFloat, accentColor: UIColor, isDark: Bool, transition: ContainedViewLayoutTransition) {
        let glowFrame = ChatInputDictationGlowView.frame(fieldFrame: fieldFrame)
        transition.updateFrame(view: glow, frame: glowFrame)
        transition.updateFrame(view: glow.interiorView, frame: CGRect(origin: CGPoint(), size: fieldFrame.size))
        glow.update(size: glowFrame.size, cornerRadius: cornerRadius, accentColor: accentColor, isDark: isDark, transition: transition)
    }

    func makeGlowIfNeeded(fieldFrame: CGRect, cornerRadius: CGFloat, theme: PresentationTheme) -> ChatInputDictationGlowView {
        if let current = self.glow {
            return current
        }
        let glow = ChatInputDictationGlowView()
        glow.becameIdle = { [weak self] in
            self?.releaseGlowIfUnused()
        }
        self.glow = glow
        if let panel = self.panel {
            panel.textInputContainerBackgroundView.contentView.insertSubview(glow.interiorView, at: 0)
            panel.view.insertSubview(glow, aboveSubview: panel.glassBackgroundContainer)
        }
        self.layoutGlow(glow, fieldFrame: fieldFrame, cornerRadius: cornerRadius, accentColor: theme.chat.inputPanel.panelControlAccentColor, isDark: theme.overallDarkAppearance, transition: .immediate)
        return glow
    }

    /// The light holds its Metal surfaces while it exists: once it has faded and nothing may light it again (no
    /// dictation, no Enhance control that could apply a style), it goes.
    func releaseGlowIfUnused() {
        guard let glow = self.glow, glow.isIdle, self.current == nil, self.enhance == nil, self.aiSend == nil else {
            return
        }
        self.glow = nil
        glow.removeFromSuperview()
        glow.interiorView.removeFromSuperview()
    }

    private func stopPressed() {
        self.haptic.impact(.light)
        self.stop()
    }
}

/// The style menu's source: the Enhance control's glass, which the menu grows out of (upwards). The menu stays in the
/// app's window with the control, under the keyboard if one is up, and leaves the keyboard alone.
private func chatInputDictationOnScreenRect(_ rect: CGRect, of view: UIView, in target: UIView) -> CGRect {
    func originInRoot(_ layer: CALayer) -> CGPoint {
        var origin = CGPoint()
        var current: CALayer? = layer
        while let value = current {
            let presentation = value.presentation() ?? value
            origin.x += presentation.frame.minX
            origin.y += presentation.frame.minY
            if let superlayer = value.superlayer {
                let superPresentation = superlayer.presentation() ?? superlayer
                origin.x -= superPresentation.bounds.minX
                origin.y -= superPresentation.bounds.minY
            }
            current = value.superlayer
        }
        return origin
    }
    let viewOrigin = originInRoot(view.layer)
    let targetOrigin = originInRoot(target.layer)
    return rect.offsetBy(dx: viewOrigin.x - targetOrigin.x, dy: viewOrigin.y - targetOrigin.y)
}

/// The color the send button draws its glyph in (`PresentationResourcesChat.chatInputPanelSendIconImage`).
func chatInputDictationSendGlyphColor(theme: PresentationTheme) -> UIColor {
    if [.day, .night].contains(theme.referenceTheme.baseTheme) && !theme.chat.message.outgoing.bubble.withWallpaper.hasSingleFillColor {
        return .white
    }
    return theme.chat.inputPanel.actionControlForegroundColor
}

/// One glyph replacing another in place: the outgoing one shrinks out of focus and is removed, the incoming one comes
/// into focus with a small bounce.
func chatInputPanelAnimateBlurReplacement(outgoing: UIView?, incoming: UIView?) {
    if let outgoing {
        outgoing.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak outgoing] _ in
            outgoing?.removeFromSuperview()
        })
        outgoing.layer.animateScale(from: 1.0, to: 0.5, duration: 0.24, removeOnCompletion: false)
        ComponentTransition(animation: .curve(duration: 0.22, curve: .easeInOut)).animateBlur(layer: outgoing.layer, fromRadius: 0.0, toRadius: 6.0)
    }
    if let incoming {
        incoming.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.22)
        incoming.layer.animateSpring(from: 0.5 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.6, initialVelocity: 0.0, stiffness: 420.0, damping: 16.0)
        ComponentTransition(animation: .curve(duration: 0.26, curve: .easeInOut)).animateBlur(layer: incoming.layer, fromRadius: 6.0, toRadius: 0.0)
    }
}
