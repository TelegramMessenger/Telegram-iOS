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
import ChatInterfaceState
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
/// A locked voice recording is written out live over the chat, in a second field over the composer
/// (`ChatTextInputPanelDictationLive.swift`): its Edit and Enhance take the text into the field as a finished dictation.
///
/// Dictation (the live card, the dictation and Enhance after it) is on by default (the user, 2026-11-20; off by default
/// from 2026-11-18); Transcription ▸ "Transcribe While Recording" turns it off (`isEnabled`), and so does the server's
/// `ios_killswitch_disable_dictation`. The send-time rewrite is the AI Editor's and is not behind either.
final class ChatTextInputPanelDictation {
    /// Whether a voice recording can turn into dictation at all: Settings ▸ Data and Storage ▸ Speech to Text ▸ "Live
    /// Text While Recording" (on unless turned off there).
    static func isEnabled(speechSettings: SpeechRecognitionSettings) -> Bool {
        return speechSettings.liveText
    }

    enum Phase {
        case starting
        case listening
        case finishing
    }

    final class Session {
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
        /// Enhance the text once the recognizer has finalized it (it came from the live card's Enhance).
        var enhancesWhenFinished = false
        /// The stop button, the bin and the send button's wave lines: not for a dictation taken over from the live card,
        /// which has already stopped listening and only finishes its text in the field.
        var showsListeningControls = true
        /// Taken over from the live card and in the field: the caret is the user's from here on (put where the text was
        /// tapped), and stays where it is as the recognizer finishes the text (`write`).
        var keepsUserSelection = false
        /// Taken over from the live card while it held its text over a resumed recording (`Live.heldText`): the
        /// recognizer, hearing it again from its start, writes into the field only once its text has as many words, or it
        /// is done (`chatInputDictationLiveHoldsText`). 0: the card's hold timed out with nothing written since
        /// (`Live.heldTextTimedOut`): nothing is held, but the first update is let go by the release rule.
        var heldWordCount: Int?
        /// A replacement (Apple's stand-in's text giving way to the pack's) came while `heldWordCount` held: the text let
        /// go comes in as a whole (`chatInputDictationLiveReleaseReplacesText`).
        var heldReplacesText = false
        /// 0...1 while the dictation's models download (the placeholder says so), nil otherwise.
        var downloadProgress: Double?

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
        /// Enhance (or Edit) came from the live card over a voice draft: Undo brings the voice back.
        var liveStash: LiveStash?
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

    /// A voice draft traded for its text by Edit or Enhance on the live card: Undo trades it back, the second field
    /// coming out of the field again with what it said.
    struct LiveStash {
        let draft: ChatInterfaceMediaDraftState
        let fieldState: ChatTextInputState
        let recorder: ManagedAudioRecorder
        let source: ChatInputDictationRecordingTap
        let languages: ChatInputDictationLanguages
        let pickedLocale: Locale?
        let heardLanguage: String?
        let confirmedLanguage: String?
        let transcript: ChatInputDictationSession.Transcript
        let trimRange: Range<Double>?
        let hasTrimFromHandles: Bool
    }

    /// A locked voice recording written out live over the chat (`ChatInputDictationLiveCard`). The recording stays
    /// the chat's: the recognizer listens to a fork of what it hears, and the voice is sent as usual unless the text is
    /// taken instead.
    final class Live {
        /// Its sessions' slot in Debug Settings ▸ "Record Dictation Audio" (`ChatInputDictationSession.archiveTake`).
        let archiveTake = UUID().uuidString
        /// A chat that doesn't accept voice, stopped before the recognizer wrote a word: the recording is gone and the
        /// card waits for its last word, to go into the field with it or to go (`chatInputDictationLiveFinalAction`).
        var awaitsTextForField = false
        /// The recorder, and what it has heard from its first moment (each recognizer, one per language tried, gets a
        /// fork): another pair when the recording goes on in a recorder made from its voice draft.
        var recorder: ManagedAudioRecorder
        var source: ChatInputDictationRecordingTap
        let card: ChatInputDictationLiveCard
        /// The live field's text and how its words come in: as in the field while dictating.
        let text = ChatTextInputPanelLiveText()
        let textEffect = ChatInputDictationTextEffect()
        /// The dictation's candidates (the language menu lists them), and a language picked from the menu: the card is
        /// heard in that one alone then, with no language identification.
        let languages: ChatInputDictationLanguages
        var pickedLocale: Locale?
        /// The language the speech was last heard in (the menu's check), and the one tinylid was sure of (it leads the
        /// next dictation once the text is sent or taken): kept past the session that found them.
        var heardLanguage: String?
        var confirmedLanguage: String?
        var session: ChatInputDictationSession?
        /// The card's transcript from what `session` reports: on a recording longer than the recording tap keeps, a
        /// session started over (a resume, a language picked) hears only its last part, and the words already written
        /// for the rest stay (`chatInputDictationLiveJoinedTranscript`).
        var sessionTranscript: ((ChatInputDictationSession.Transcript) -> ChatInputDictationSession.Transcript)?
        /// 0...1 while the session's models download (the card's placeholder says so), nil otherwise.
        var downloadProgress: Double?
        var transcript = ChatInputDictationSession.Transcript(finalized: "", volatile: "")
        /// The recording was stopped and waits as a voice draft (or is about to): the card stays with what it heard.
        var isRecordingOver = false
        /// The draft of the stopped recording has shown up; the card goes with it.
        var hasSeenDraft = false
        /// The drop of glass the card comes up out of the field in, until it has its own.
        var rise: ChatInputDictationLiveDrop?
        /// The part of the stopped recording that is kept (its trim handles), whether they are being dragged, and
        /// whether they have been moved here (from then on they, not the draft, say what is kept).
        var trimRange: Range<Double>?
        var isTrimming = false
        var hasTrimFromHandles = false
        /// Whether the trim reached the chat's recorder of this recording, the one a resumed recording goes on in: from
        /// its start for a recording written out as it was made; for one Undo brought back (its recorder was dropped
        /// with the draft), only once the handles have moved since (the chat then makes a recorder from the draft).
        var trimReachedRecorder = true
        /// What the text effect paints; the words the handles are cutting off (highlighted while they are dragged) and
        /// the ones on their way out once they are let go.
        var effectRuns: [ChatInputDictationTextColorRun] = []
        var highlightedRanges: [NSRange] = []
        var vanishingRanges: [NSRange] = []
        /// The words shown (segment indices; nil: all of them), and where each one is in the text shown.
        var displayedSegments: Set<Int>?
        var displayedWordRanges: [Int: NSRange] = [:]
        /// Each word shown with what follows it up to the next word (its comma, its space).
        var displayedPieceRanges: [Int: NSRange] = [:]
        /// The field's own send button is there, and its Enhance (out of a drop from the attachment button's island).
        var didShowTextSend = false
        var didShowEnhance = false
        var enhanceDrop: ChatInputDictationEnhanceDrop?
        /// A tap on it while it was still coming out of the field (Undo): done once it is out.
        var pendingAction: (() -> Void)?
        /// It is coming out of the field again (Undo): its send button waits until it is out.
        var isSplitting = false
        /// Copies of the words shown (by segment) on their way to where new lines put them, the text itself hidden
        /// meanwhile (see `reflowLiveText`); the latest reflow's number, which lands them.
        var wordFlight: [Int: CALayer] = [:]
        var wordFlightGeneration = 0
        /// Words the trim handles took back in are about to come back (see `scheduleLiveRestore`).
        var isRestoreScheduled = false
        /// The recording went on after a pause: the text shown then stays until the recognizer, hearing it all again
        /// from the start, has caught up with it (it would go and come back); what it has heard meanwhile.
        var heldText: String?
        var heldTranscript: ChatInputDictationSession.Transcript?
        /// A replacement (Apple's stand-in's text giving way to the pack's) came while the text was held: the text let go
        /// comes in as a whole (`chatInputDictationLiveReleaseReplacesText`).
        var heldReplacesText = false
        var heldTextGeneration = 0
        /// The hold's timer let the held text go before the recognizer had written anything: its first update is let go
        /// over the text shown, by the same rule as a release from the hold (`chatInputDictationLiveUpdateReplacesText`).
        var heldTextTimedOut = false
        /// The voice draft's length: the recorder trims the draft to its trim handles when it goes on only if they cut
        /// its end (`ManagedAudioRecorder.resume`).
        var draftDuration: Double?
        /// The recording circle's face while it is heard: the paper plane, the voice's lines while it is speaking (as
        /// the field's send button has them).
        var micFace: ChatInputDictationSendWaveView?
        /// Where the field starts and ends while the voice is heard (short of the recording's blob), in the card; and
        /// while record more comes up out of the pause button past the field's corner, the field stays there, both
        /// edges.
        var recordingFieldMinX: CGFloat?
        var recordingFieldMaxX: CGFloat?
        var keepsRecordingWidth = false

        init(recorder: ManagedAudioRecorder, source: ChatInputDictationRecordingTap, card: ChatInputDictationLiveCard, languages: ChatInputDictationLanguages) {
            self.recorder = recorder
            self.source = source
            self.card = card
            self.languages = languages
        }

        deinit {
            self.session?.cancel()
        }
    }

    /// A text sent from the live card in place of its voice draft (`sendLiveText`): the draft is kept aside until the chat
    /// shows whether the message went (`checkLiveSend`).
    final class LiveSend {
        let stash: LiveStash
        /// The chat has taken the message to be sent (`liveTextEnqueued`).
        var isEnqueued = false
        /// The chat refused the message when asked to send it (`liveTextRefused`).
        var isRefused = false
        /// Seconds since the send was asked for, the chat not rewriting it meanwhile.
        var waited: Double = 0.0

        init(stash: LiveStash) {
            self.stash = stash
        }
    }

    /// What the second field comes up out of on Undo (`splitBackToVoice`): the field as it was (in its glass
    /// container) and its text as it was drawn (in the overlay) with where the text's first and last characters were,
    /// the field's Enhance control as it was, and the transition the chat changes back on.
    struct LiveSplit {
        var fieldRect: CGRect
        var textSnapshot: UIView?
        /// The text that goes up out of the field (a rewritten one dissolves into the voice's on the way).
        var fieldText: String?
        var fieldTextFrames: (first: CGRect, last: CGRect)?
        var isFieldScrolled: Bool
        var control: ChatInputDictationEnhanceView?
        var transition: ContainedViewLayoutTransition
    }

    private(set) weak var panel: ChatTextInputPanelNode?
    var typing: Typing?

    /// The chat's "Always use in this chat" parameters (the AI Editor's switch), when they rewrite something.
    var alwaysAISettings: TextProcessingAlwaysUseSettings?
    var hasReceivedAlwaysAISettings = false
    var sendSparkles: ChatInputDictationSendSparklesView?
    /// The plane in flight on the send button while a message is rewritten on send (and while it lands or departs).
    var sendFlight: ChatInputDictationSendFlightView?
    /// The glass note over the send button: the hint that the chat rewrites what is sent, or that the send menu turned
    /// that off.
    var alwaysAINotice: ChatTextInputAlwaysAINoticeView?
    /// Whether this opening of the chat has decided on the hint (it comes once per opening, a couple of times in all).
    var hasCheckedAlwaysAIHint = false
    /// The chat was just turned on: the hint comes then, whatever the chat's count.
    var isAlwaysAIHintRequested = false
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
    /// The height of the field's one row (its text line with the buttons beside it): the field is taller by its
    /// accessory panel (a reply, an edit, a link preview) above that row.
    var lastRowHeight: CGFloat?
    /// While a text is being typed in: the text field's height it had before, which it keeps until the text needs
    /// more.
    var textFieldHeightFloor: CGFloat?

    /// What the voice message being recorded has heard, kept in case the recording turns into dictation or is written
    /// out live. `resumesUnheardDraft`: the recording goes on from a voice draft this tap never heard (no live card was
    /// there to seed it), so its times would start at the draft's end and it would miss what the draft says: it is not
    /// written out live.
    var recordingTap: (recorder: ManagedAudioRecorder, tap: ChatInputDictationRecordingTap, resumesUnheardDraft: Bool)?
    /// The chat held a voice draft at its last layout: a recording seen next goes on from it.
    var hadVoiceDraft = false

    // MARK: - The live card's state (`ChatTextInputPanelDictationLive.swift`)

    /// A locked voice recording written out live over the chat.
    var live: Live?
    /// The recorder whose card went last (it failed, its text was taken, it was sent or thrown away): while that
    /// recording goes on, no card comes up for it again.
    weak var liveEndedRecorder: ManagedAudioRecorder?
    /// The card's text was sent in place of its voice draft and the field does not show yet whether it went.
    var liveSend: LiveSend?
    /// The voice draft is going because Edit or Enhance took its text (the panel breaks its waveform up into dust, or
    /// pushes it out of the field), or coming back because Undo returned it (the waveform gathers back). Read once.
    var voiceDraftPushOut = false
    var voiceDraftReturn = false
    /// The voice draft's waveform as it was when it broke up into dust (its text took its place): Undo gathers it back
    /// out of the same dust.
    var voiceDraftPicture: UIImage?
    /// The dust it is breaking up into or gathering back out of, while it does.
    weak var voiceDraftDust: ChatInputDictationDustView?
    /// Where the second field's Enhance was as the second field went into the input field (in the overlay), and the
    /// transition it went on: the field's Enhance control sets off from there with it instead of coming out of the
    /// attachment button.
    var enhanceEntrance: (frame: CGRect, transition: ContainedViewLayoutTransition)?
    /// When the field's text is still on its way in: how long its light waits before it crosses it.
    var sweepDelay: Double?
    /// The microphone's frame at the last layout, in the panel: the live field stops short of the recording's blob.
    var lastMicFrame: CGRect?
    /// A tap's text waiting for the chat to lay the panel out with the keyboard (`updateLayout` sees the panel's layout
    /// change).
    var keyboardAwait: (generation: Int, layoutKey: [CGFloat], run: () -> Void)?
    var keyboardAwaitGeneration = 0
    /// The second field is coming up out of the field (Undo), or going down into it.
    var isSplittingBack = false
    var isMergingIntoField = false
    /// The second field is on its way down into the field; Undo pressed meanwhile waits for it to land.
    var isLiveMergeLanding = false
    var undoAfterMerge = false

    var current: Session? {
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
    var stopButton: ChatInputDictationStopButton?
    /// The stop button fading out once the dictation is over.
    private var dismissingStopButton: ChatInputDictationStopButton?
    var sendWave: ChatInputDictationSendWaveView?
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
        self.live?.session?.cancel()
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

    /// While dictating the field is a text field with the send button in it, whatever it holds yet, and the stop button
    /// in its accessory buttons' place. Not while a text taken from the live card finishes in the field: that one is
    /// no longer listened to, and the field is the user's (its buttons, its paperclip).
    var isDictating: Bool {
        return self.current?.showsListeningControls ?? false
    }

    /// The Enhance control is up (it came out of the attachment button's island): the island keeps its AI button to
    /// itself meanwhile. Also while the second field goes into the field or comes up out of it: the long text there must
    /// not grow it for a moment, before the Enhance control is there.
    var hidesAttachmentAIButton: Bool {
        return self.enhance != nil || self.isMergingIntoField || self.isSplittingBack || self.isLiveMergeLanding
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

    /// While a locked recording is written out over the field: how high (in the panel) the chat's bottom fade reaches,
    /// so the messages give way under the text. Nil while nothing is written out over the field, which leaves the fade
    /// where the input field puts it.
    var raisedEdgeEffectTop: CGFloat? {
        guard let live = self.live, let fieldFrame = self.lastFieldFrame else {
            return nil
        }
        return fieldFrame.minY - live.card.occupiedHeight
    }

    /// The placeholder while listening and nothing has been heard yet: "Downloading models… N%" while the models download
    /// (tinylid and the VAD, or a language's pack: the user, 2026-11-26), where the words will appear (spec 2026-11-16).
    /// With text written (a switch to another pack) the text stays and the placeholder isn't seen.
    func placeholderOverride(strings: PresentationStrings) -> String? {
        guard let current = self.current, current.showsListeningControls else {
            return nil
        }
        if let progress = current.downloadProgress {
            return ChatInputDictationDownloadText.text(progress: progress, format: { strings.Chat_Dictation_DownloadingModels($0).string })
        }
        return strings.Chat_Dictation_Listening
    }

    // MARK: - Entry points

    /// Whether a recording here may turn into dictation.
    func canDictate(interfaceState: ChatPresentationInterfaceState) -> Bool {
        guard let panel = self.panel, panel.context != nil else {
            return false
        }
        // Off when Transcribe While Recording is: no target, and the language model is not got ready either.
        guard ChatTextInputPanelDictation.isEnabled(speechSettings: ChatInputDictationModels.speechSettings) else {
            return false
        }
        // The remote killswitch: dictation off entirely (Apple's recognizers are no fallback: they only stand in while
        // a pack downloads, inside a dictation).
        if panel.context?.getAppConfigValue(ChatInputDictationModels.killswitchKey) != nil {
            return false
        }
        // The `speech_to_text` gate (the guide of 2026-11-24, §2.1): enabled, Premium only, or disabled.
        if let context = panel.context, !ChatInputDictationModels.speechToTextAllows(context: context) {
            return false
        }
        // Hidden when it can't write any of the person's languages (the user, 2026-11-26): no card, no failure; the mic
        // records voice.
        let speechSettings = ChatInputDictationModels.speechSettings
        guard ChatInputDictationLanguages.isOffered(systemLanguage: Locale.preferredLanguages.first, keyboards: ChatInputDictationLanguages.dictationKeyboards(inputModes: UITextInputMode.activeInputModes.compactMap { $0.primaryLanguage }, appLanguage: interfaceState.strings.baseLanguageCode), checkedLanguages: speechSettings.autoDetect ? [] : speechSettings.enabledLanguages, transcribedLanguages: ChatInputDictationLanguages.transcribedLanguages, hasDownloadedModel: ChatInputDictationModels.hasDownloadedPack) else {
            return false
        }
        // Words are drawn into the field through the TextKit 1 text view: never the native editor's. Before the field's
        // node is made (a chat being pushed makes it as it appears), the editor it will be: the mic is right from the
        // first frame (the user, 2026-11-26: it was greyed until then in a chat that doesn't accept voice).
        if panel.usesNativeTextInput {
            return false
        }
        if interfaceState.editMessageState != nil || interfaceState.interfaceState.mediaDraftState != nil {
            return false
        }
        return true
    }

    /// A voice message is being recorded by someone who could dictate: tinylid, Silero VAD, and the recognizer of the
    /// last dictation's language, are loaded ahead.
    func prepareLanguageModel(recorder: ManagedAudioRecorder) {
        guard self.languageModelRecorder !== recorder, let panel = self.panel else {
            return
        }
        self.languageModelRecorder = recorder
        // The dictation's likely start: the keyboard's language with it up, else the one tinylid was last sure of.
        var leadingLanguage = panel.dictationLanguageUsage?.lastDictationLanguage
        if let richTextInputNode = panel.richTextInputNode, richTextInputNode.isInputFirstResponder, let keyboardLanguage = richTextInputNode.primaryLanguage {
            leadingLanguage = keyboardLanguage
        }
        ChatInputDictationModels.prepare(leadingLanguage: leadingLanguage)
    }

    /// The voice recording state as the panel lays it out: keeps what the recording hears while it is held, and once
    /// it is locked writes it out live over the chat. A paused recording that goes on (`isLocked` from the start)
    /// carries its live card on; a recording that stops leaves the card with what it heard, over its voice draft.
    func recordingUpdated(recorder: ManagedAudioRecorder?, isLocked: Bool, canDictate: Bool) {
        guard let recorder, canDictate, self.current == nil else {
            self.recordingTap = nil
            if recorder == nil, let live = self.live, !live.isRecordingOver, !live.awaitsTextForField {
                if self.panel?.presentationInterfaceState?.voiceMessagesAvailable == false {
                    // A chat that doesn't accept voice: the chat ended the recording without a voice draft (the app went
                    // to the background, a call took the audio, VoiceOver's send): its text goes into the field.
                    self.forbiddenVoiceRecordingEnded(.stop)
                } else {
                    self.liveRecordingStopped(live)
                }
            }
            return
        }
        if self.recordingTap?.recorder !== recorder {
            var seed: ChatInputDictationRecordingTap.Seed?
            var resumesUnheardDraft = false
            if let live = self.live, live.isRecordingOver, live.hasSeenDraft, live.recorder !== recorder {
                // The voice draft goes on in a recorder made from it (after Undo, say): the new tap has heard what the
                // draft holds, trimmed as that recorder trims it.
                seed = live.source.seed(keeping: chatInputDictationLiveSeedRange(trimRange: live.trimRange, draftDuration: live.draftDuration, trimReachedRecorder: live.trimReachedRecorder))
            } else if self.live == nil, self.hadVoiceDraft {
                // A voice draft no card heard goes on (the chat was opened with it).
                resumesUnheardDraft = true
            }
            self.recordingTap = (recorder, ChatInputDictationRecordingTap(recorder: recorder, seed: seed), resumesUnheardDraft)
            prewarmChatInputDictationGlow()
            prewarmChatInputDictationDust()
        }
        if let live = self.live, live.isRecordingOver {
            if live.recorder === recorder || (live.hasSeenDraft && isLocked) {
                // A paused recording goes on (its voice draft went on in the same recorder, or in one made from it).
                // `cut`: how the recording was trimmed as it went on (its time starts at the cut's start from here on);
                // `trimAfter`: the part of it the card's words stay kept to.
                let cut: Range<Double>?
                let trimAfter: Range<Double>?
                if live.recorder !== recorder, let recordingTap = self.recordingTap {
                    // The new tap was seeded as the recorder made from the draft holds it.
                    cut = chatInputDictationLiveSeedRange(trimRange: live.trimRange, draftDuration: live.draftDuration, trimReachedRecorder: live.trimReachedRecorder)
                    trimAfter = chatInputDictationLiveTrimAfterResume(trimRange: live.trimRange, draftDuration: live.draftDuration, trimReachedRecorder: live.trimReachedRecorder)
                    live.recorder = recorder
                    live.source = recordingTap.tap
                    // The handles' changes go to this recorder from here on.
                    live.trimReachedRecorder = true
                } else {
                    cut = chatInputDictationLiveResumeTrim(trimRange: live.trimRange, draftDuration: live.draftDuration)
                    trimAfter = chatInputDictationLiveTrimAfterResume(trimRange: live.trimRange, draftDuration: live.draftDuration, trimReachedRecorder: true)
                    if let cut {
                        live.source.cut(keeping: cut)
                    }
                }
                live.source.setPaused(false)
                self.resumeLive(live, cut: cut, trimAfter: trimAfter)
            } else {
                self.endLive(live)
            }
        }
        if chatInputDictationLiveStarts(isLocked: isLocked, hasCard: self.live != nil, resumesUnheardDraft: self.recordingTap?.resumesUnheardDraft ?? false, cardEndedForRecorder: self.liveEndedRecorder === recorder) {
            self.startLive()
        }
    }

    /// The languages a dictation listens for: the guide's candidates (§6.1), or the enabled languages with Auto-Detect
    /// off.
    func dictationLanguages() -> ChatInputDictationLanguages {
        guard let panel = self.panel, let interfaceState = panel.presentationInterfaceState else {
            return ChatInputDictationLanguages(locales: [])
        }
        var inputLanguage: String?
        var keyboardIsUp = false
        if let richTextInputNode = panel.richTextInputNode, richTextInputNode.isInputFirstResponder {
            inputLanguage = richTextInputNode.primaryLanguage
            keyboardIsUp = true
        }
        if inputLanguage == nil {
            inputLanguage = interfaceState.interfaceState.inputLanguage
        }
        // The keyboard down: the language tinylid was last sure of starts the dictation; up: its language leads (the
        // user, 2026-11-25).
        let languages = ChatInputDictationLanguages.dictationCandidates(
            remembered: panel.dictationLanguageUsage?.lastDictationLanguage,
            currentKeyboard: inputLanguage,
            keyboardIsUp: keyboardIsUp,
            // Telegram's own language as if it were a keyboard (the user, 2026-11-26).
            keyboards: ChatInputDictationLanguages.dictationKeyboards(inputModes: UITextInputMode.activeInputModes.compactMap { $0.primaryLanguage }, appLanguage: interfaceState.strings.baseLanguageCode)
        )
        dictationLog("languages: last \(panel.dictationLanguageUsage?.lastDictationLanguage ?? "-"), keyboard \(inputLanguage ?? "-"), auto-detect \(ChatInputDictationModels.speechSettings.autoDetect) -> \(languages.locales.map(\.identifier)), remembered \(languages.remembered ?? "-")")
        return languages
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
        let languages = self.dictationLanguages()

        #if DEBUG
        let languageIdentifiers = languages.locales.map(\.identifier)
        // The chat dismisses every toast as the recording turns into dictation, just after this returns.
        Queue.mainQueue().after(0.3) { [weak self] in
            self?.showDebugToast("First: \(languageIdentifiers.first ?? "-")\nCandidates: \(languageIdentifiers.dropFirst().joined(separator: ", "))")
        }
        #endif

        // Debug builds: a launch-environment clip and candidate list can stand in for the microphone and the languages.
        let session = ChatInputDictationSession(audio: ChatInputDictationDebugOverrides.audio(recordingTap.tap), languages: ChatInputDictationDebugOverrides.languages(languages))
        session.fileEncoder = panel.context.map { ChatInputDictationModels.fileEncoder(context: $0) } ?? .own(reason: "no account")
        session.languageConfirmed = { [weak panel] language in
            panel?.recordDictationLanguage(language)
        }
        let current = Session(session: session, recorder: recordingTap.recorder, composition: composition)
        self.current = current
        self.bind(session, to: current)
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

    /// Hands the session's callbacks to `current`, the field's dictation (also one taken over from the live card, whose
    /// transcripts `transform` makes the card's: `Live.sessionTranscript`).
    func bind(_ session: ChatInputDictationSession, to current: Session, transform: ((ChatInputDictationSession.Transcript) -> ChatInputDictationSession.Transcript)? = nil) {
        session.started = { [weak self, weak current] in
            guard let self, let current, self.current === current else {
                return
            }
            if current.phase == .starting {
                current.phase = .listening
            }
        }
        session.downloadProgressUpdated = { [weak self, weak current] progress in
            guard let self, let current, self.current === current else {
                return
            }
            // Relaid out only when the whole percent shown changes.
            let percent = progress.map { Int((min(max($0, 0.0), 1.0) * 100.0).rounded(.down)) }
            let previous = current.downloadProgress.map { Int((min(max($0, 0.0), 1.0) * 100.0).rounded(.down)) }
            current.downloadProgress = progress
            if percent != previous {
                self.panel?.requestLayout(transition: .immediate)
            }
        }
        session.levelUpdated = { [weak self, weak current] level in
            guard let self, let current, self.current === current else {
                return
            }
            self.glow?.setLevel(CGFloat(level))
            self.sendWave?.setLevel(CGFloat(level))
        }
        session.transcriptUpdated = { [weak self, weak current] transcript, replacesText in
            guard let self, let current, self.current === current else {
                return
            }
            self.write(transform?(transcript) ?? transcript, session: current, replacesText: replacesText)
        }
        session.finished = { [weak self, weak current] transcript in
            guard let self, let current, self.current === current else {
                return
            }
            self.write(transform?(transcript) ?? transcript, session: current, isFinal: true)
            self.finish(session: current)
        }
        session.failed = { [weak self, weak current] failure in
            guard let self, let current, self.current === current else {
                return
            }
            self.handleFailure(failure, session: current)
        }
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

    /// A tap on the attachment button: while dictating it discards (it is the bin then). Returns true when handled.
    func attachmentTapped() -> Bool {
        guard let current = self.current, current.showsListeningControls else {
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

    /// The user typed or edited the text themselves.
    func userEditedText() {
        // The user changed the message while it was being rewritten: it stays theirs and does not go.
        self.cancelAISend()
        // A text sent from the live card that is still there and now changed is theirs, as an edited one is: the voice it
        // was sent in place of is not offered back (an Undo already up goes with the control, below).
        self.liveSend = nil
        self.stopTyping()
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
        if let live = self.live {
            self.endLive(live)
        }
        self.keyboardAwait = nil
        self.liveSend = nil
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

    func stop() {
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

    /// `isFinal`: the recognizer's last text (`finished`). `replacesText`: Apple's stand-in's text gives way to the pack's
    /// in one piece (the session's hand-over): it blends in as a whole and no word of it comes in again.
    func write(_ transcript: ChatInputDictationSession.Transcript, session: Session, isFinal: Bool = false, replacesText: Bool = false) {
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
            // Before anything is written (the stop button is on its way): nothing shown that a replacement would retype,
            // so what is held comes in as the first burst.
            session.transcript = transcript
            self.heldTranscript = (transcript, session)
            return
        }

        if chatInputDictationLiveHoldsText(heldWordCount: session.heldWordCount, text: transcript.text, isFinal: isFinal) {
            // Taken in from the live card while it held its text: the recognizer hearing the recording again from its
            // start has not caught up with it yet. A replacement held is kept for the release.
            session.heldReplacesText = session.heldReplacesText || replacesText
            return
        }
        var replacesText = replacesText
        if session.heldWordCount != nil {
            // Let go over the text taken in (still `session.transcript`): as a whole when a replacement was held, or when
            // it parts from that text before its last word; typed in, those words would go and come back.
            replacesText = chatInputDictationLiveReleaseReplacesText(shownText: session.transcript.text, text: transcript.text, replacesText: replacesText || session.heldReplacesText)
            session.heldReplacesText = false
        }
        session.heldWordCount = nil
        session.transcript = transcript
        let written = session.composition.written(transcript)
        if session.keepsUserSelection {
            // The caret (or a selection) stays where the user has it, with the words around it; a final text that reads
            // as the field does changes nothing in it (the unsure word only stops being dimmed).
            let fieldState = panel.inputTextState
            let writtenPlainText = written.state.content.plainText
            session.writtenPlainText = writtenPlainText
            if writtenPlainText != fieldState.content.plainText {
                if replacesText {
                    self.crossfadeFieldText()
                }
                let state = ChatTextInputState(content: written.state.content, selectionRange: chatInputDictationMapSelection(fieldState.selectionRange, from: fieldState.content.plainText, to: writtenPlainText))
                interfaceInteraction.updateTextInputStateAndMode { _, inputMode in
                    return (state, inputMode)
                }
            }
            self.showWritten(written, location: session.composition.transcriptLocation, replacesText: replacesText)
            return
        }
        if replacesText, written.state.content.plainText != panel.inputTextState.content.plainText {
            self.crossfadeFieldText()
        }
        session.writtenPlainText = written.state.content.plainText
        interfaceInteraction.updateTextInputStateAndMode { _, inputMode in
            return (written.state, inputMode)
        }
        self.showWritten(written, location: session.composition.transcriptLocation, replacesText: replacesText)
    }

    /// The text effect takes the written text: its new words come in, or, for a replacement, it is adopted as shown.
    private func showWritten(_ written: ChatInputDictationComposition.Written, location: Int, replacesText: Bool) {
        if replacesText {
            self.textEffect.resetText(written.text, location: location)
        } else {
            self.textEffect.setText(written.text, volatileLength: written.volatileLength, location: location)
        }
    }

    /// The field's text as it is now fades out over what replaces it, which is there at once at full strength (the
    /// stand-in's hand-over, a held text let go): the user's own text around the dictation and the words both share
    /// don't dim. Before the text changes.
    private func crossfadeFieldText() {
        guard let richTextInputNode = self.panel?.richTextInputNode else {
            return
        }
        let textView: UIView = richTextInputNode.glyphHostTextView ?? richTextInputNode.asNode.view
        chatInputDictationFadeOutText(of: textView)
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
    func fieldIsAsWritten(by session: Session) -> Bool {
        guard let panel = self.panel else {
            return false
        }
        return panel.inputTextState.content.plainText == session.writtenPlainText
    }

    func finish(session: Session) {
        self.releaseHeldText()
        guard self.current === session, let panel = self.panel else {
            return
        }
        self.current = nil
        session.recorder.stop()
        let ending = session.composition.ending(transcript: session.transcript, ownsField: self.fieldIsAsWritten(by: session), sendsWhenFinished: session.sendsWhenFinished, fieldText: panel.inputTextState.content.plainText)
        // The language tinylid was sure of leads the next dictation (the guide's "remembering").
        if ending.sends || ending.keepsDictatedText, let language = session.session.confirmedLanguage {
            panel.recordDictationLanguage(language)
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
            if session.enhancesWhenFinished {
                // Taken from the live card by its Enhance: the text is fixed up at once.
                self.applyAI(style: nil)
            }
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
        let hadText = !session.transcript.text.isEmpty
        if !hadText {
            self.textEffect.clear()
        }
        self.endVisuals(sweep: hadText)

        let text = chatInputDictationFailureText(failure, speechDenied: strings.Chat_Dictation_ErrorSpeechDenied, unavailable: strings.Chat_Dictation_ErrorUnavailable, generic: strings.Chat_Dictation_ErrorGeneric)
        self.haptic.error()
        panel.interfaceInteraction?.displayUndo(.info(title: nil, text: text, timeout: nil, customUndoText: nil))
    }

    /// Puts the composer back: the light fades (sweeping over what was written), the stop button and the bin go,
    /// and the send button gets its own glyph back once the wave lines have turned into it.
    func endVisuals(sweep: Bool) {
        guard let panel = self.panel else {
            return
        }
        self.glow?.setListening(false)
        if sweep {
            // A text still on its way down from the live card is crossed once it is in.
            self.textEffect.playSweep(delay: self.sweepDelay ?? 0.05)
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
    func updateLayout(fieldFrame: CGRect, cornerRadius: CGFloat, micFrame: CGRect, accessoryFrame: CGRect, transition: ContainedViewLayoutTransition) {
        guard let panel = self.panel, let interfaceState = panel.presentationInterfaceState else {
            return
        }
        let previousFieldFrame = self.lastFieldFrame
        self.lastFieldFrame = fieldFrame
        self.lastCornerRadius = cornerRadius
        self.lastRowHeight = accessoryFrame.height
        self.lastMicFrame = micFrame

        let theme = interfaceState.theme
        let accentColor = theme.chat.inputPanel.panelControlAccentColor
        self.textEffect.updateColors(baseColor: theme.chat.inputPanel.primaryTextColor, accentColor: accentColor)

        // The stop button and the wave lines while the voice is heard in the field; the light then, and for a text taken
        // from the live card to be enhanced (not for one taken to be edited), and while Enhance rewrites the text.
        let isListening = self.current?.showsListeningControls ?? false
        let isLit = isListening || self.current?.enhancesWhenFinished == true || self.enhance?.isProcessing == true
        let fieldView = panel.textInputContainerBackgroundView
        self.textEffect.fieldView = fieldView
        if isLit || self.glow != nil || self.aiSend != nil {
            // It starts where the field was, and moves on with it.
            let glow = self.makeGlowIfNeeded(fieldFrame: previousFieldFrame ?? fieldFrame, cornerRadius: cornerRadius, theme: theme)
            self.layoutGlow(glow, fieldFrame: fieldFrame, cornerRadius: cornerRadius, accentColor: accentColor, isDark: theme.overallDarkAppearance, transition: transition)
        }
        self.updateSendButtonFace(interfaceState: interfaceState)

        if isListening {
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
        self.layoutLive(transition: transition)
        self.runMergeIfKeyboardLaidOut()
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
func chatInputDictationOnScreenRect(_ rect: CGRect, of view: UIView, in target: UIView) -> CGRect {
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

/// The tag of `chatInputDictationFadeOutText`'s snapshot inside the text view.
private let chatInputDictationFadeSnapshotTag = 0x7D1C_FADE

/// A text replaced as a whole (Apple's stand-in's text giving way to the pack's, a held text let go, a trim from the voice
/// draft): its view as it is now fades out over the new text, which is laid out at once at full strength. Words the two
/// share stay as they are (no dip); the ones that differ show both for `duration`, the old fading. The snapshot rides
/// inside `textView` at its bounds (it scrolls), so it moves with it when the new text moves it (the card's text going up
/// a line) or scrolls it (the field), and is clipped where the text view or its container clips. Call before the text
/// changes. A fade still running when another starts (two swaps within `duration`) loses its snapshot first, so the two
/// don't stack into a doubled ghost (the review of stand-in fix pass 2, M4).
func chatInputDictationFadeOutText(of textView: UIView, duration: Double = 0.22) {
    // Before the new snapshot is taken, so that it isn't stacked under it. (Whether a snapshot taken without a screen
    // update still shows the removed one, half faded, is a device check.)
    for subview in textView.subviews where subview.tag == chatInputDictationFadeSnapshotTag {
        subview.removeFromSuperview()
    }
    guard textView.window != nil, let snapshot = textView.snapshotView(afterScreenUpdates: false) else {
        return
    }
    snapshot.tag = chatInputDictationFadeSnapshotTag
    snapshot.isUserInteractionEnabled = false
    snapshot.frame = textView.bounds
    textView.addSubview(snapshot)
    snapshot.layer.animateAlpha(from: 1.0, to: 0.0, duration: duration, removeOnCompletion: false, completion: { [weak snapshot] _ in
        snapshot?.removeFromSuperview()
    })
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
