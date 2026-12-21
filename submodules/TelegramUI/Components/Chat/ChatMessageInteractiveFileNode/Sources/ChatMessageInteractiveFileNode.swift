import Foundation
import UIKit
import AsyncDisplayKit
import SwiftSignalKit
import Display
import TelegramCore
import UniversalMediaPlayer
import TelegramPresentationData
import AccountContext
import PhotoResources
import TelegramStringFormatting
import SemanticStatusNode
import FileMediaResourceStatus
import CheckNode
import MusicAlbumArtResources
import AudioBlob
import ContextUI
import ChatPresentationInterfaceState
import ComponentFlow
import AudioTranscriptionButtonComponent
import AudioWaveformComponent
import ShimmerEffect
import ConvertOpusToAAC
import LocalAudioTranscription
import ChatMessageLocalTranscription
import ChatInputDictationEngine
import TextSelectionNode
import AudioTranscriptionPendingIndicatorComponent
import UndoUI
import TelegramNotices
import ChatControllerInteraction
import ChatMessageDateAndStatusNode
import ChatHistoryEntry
import ChatMessageItemCommon
import TelegramStringFormatting
import AnimatedCountLabelNode
import AudioWaveform
import DeviceProximity
import ShimmeringLinkNode
import StaticGlassBackground
import ChatInputDictation

private struct FetchControls {
    let fetch: (Bool) -> Void
    let cancel: () -> Void
}

/// The widest the size line may be while it shows a download's or upload's progress ("5,2 MB / 5,8 MB"; #381), given
/// where the date was laid out (`ChatMessageDateAndStatusNode.dateFrame`, in the file node's coordinates): up to
/// `spacing` before the date where the date trails the content (`dateTrailsContent`) and stands on the size line's rows
/// to its right, else nil. That happens to a file with a preview whose name takes two lines, or at a large text size:
/// the date trails the preview at the bubble's right, as low as the size line, and the progress text, wider than the size
/// it replaces, ran under it. A date on a line of its own is below the size line even where its frame's padding overlaps
/// the line's (the largest text sizes). Past the width the compact form ("5,2 MB") shows, as where the progress is wider
/// than the name (`chatMessageFileProgressTextWidths`). The layout is not changed for it.
func chatMessageFileProgressTextMaxWidth(descriptionFrame: CGRect, dateFrame: CGRect?, dateTrailsContent: Bool, spacing: CGFloat = 2.0) -> CGFloat? {
    guard let dateFrame, !dateFrame.isEmpty, dateTrailsContent else {
        return nil
    }
    if dateFrame.minY >= descriptionFrame.maxY || dateFrame.maxY <= descriptionFrame.minY {
        return nil
    }
    if dateFrame.minX <= descriptionFrame.minX {
        return nil
    }
    return max(0.0, dateFrame.minX - spacing - descriptionFrame.minX)
}

/// The widths the size line's texts are laid out within: the full progress text within `statusWidth` (the name's) and
/// the date's limit, so that past it the compact form shows; the compact form ("5,2 MB", a voice message's duration)
/// and the countdown within `statusWidth` alone, as before #381. Cut by the date's limit they would read "5,2…", worse
/// than running under the date as they did.
func chatMessageFileProgressTextWidths(statusWidth: CGFloat, dateLimit: CGFloat?) -> (full: CGFloat, compact: CGFloat) {
    if let dateLimit {
        return (min(statusWidth, dateLimit), statusWidth)
    } else {
        return (statusWidth, statusWidth)
    }
}

public final class ChatMessageInteractiveFileNode: ASDisplayNode {
    public final class Arguments {
        public let context: AccountContext
        public let presentationData: ChatPresentationData
        public let customTintColor: UIColor?
        public let message: EngineRawMessage
        public let topMessage: EngineRawMessage
        public let associatedData: ChatMessageItemAssociatedData
        public let chatLocation: ChatLocation
        public let attributes: ChatMessageEntryAttributes
        public let isPinned: Bool
        public let forcedIsEdited: Bool
        public let file: TelegramMediaFile
        public let automaticDownload: Bool
        public let incoming: Bool
        public let isRecentActions: Bool
        public let forcedResourceStatus: FileMediaResourceStatus?
        public let dateAndStatusType: ChatMessageDateAndStatusType?
        public let displayReactions: Bool
        public let messageSelection: Bool?
        public let isAttachedContentBlock: Bool
        public let layoutConstants: ChatMessageItemLayoutConstants
        public let constrainedSize: CGSize
        public let controllerInteraction: ChatControllerInteraction
        /// The style of the message the file belongs to: without a bubble a file sits on the text column.
        public let bubbleStyle: ChatMessageBubbleStyle
        
        public init(
            context: AccountContext,
            presentationData: ChatPresentationData,
            customTintColor: UIColor?,
            message: EngineRawMessage,
            topMessage: EngineRawMessage,
            associatedData: ChatMessageItemAssociatedData,
            chatLocation: ChatLocation,
            attributes: ChatMessageEntryAttributes,
            isPinned: Bool,
            forcedIsEdited: Bool,
            file: TelegramMediaFile,
            automaticDownload: Bool,
            incoming: Bool,
            isRecentActions: Bool,
            forcedResourceStatus: FileMediaResourceStatus?,
            dateAndStatusType: ChatMessageDateAndStatusType?,
            displayReactions: Bool,
            messageSelection: Bool?,
            isAttachedContentBlock: Bool,
            layoutConstants: ChatMessageItemLayoutConstants,
            constrainedSize: CGSize,
            controllerInteraction: ChatControllerInteraction,
            bubbleStyle: ChatMessageBubbleStyle = .bubble
        ) {
            self.context = context
            self.presentationData = presentationData
            self.customTintColor = customTintColor
            self.message = message
            self.topMessage = topMessage
            self.associatedData = associatedData
            self.chatLocation = chatLocation
            self.attributes = attributes
            self.isPinned = isPinned
            self.forcedIsEdited = forcedIsEdited
            self.file = file
            self.automaticDownload = automaticDownload
            self.incoming = incoming
            self.isRecentActions = isRecentActions
            self.forcedResourceStatus = forcedResourceStatus
            self.dateAndStatusType = dateAndStatusType
            self.displayReactions = displayReactions
            self.messageSelection = messageSelection
            self.isAttachedContentBlock = isAttachedContentBlock
            self.layoutConstants = layoutConstants
            self.constrainedSize = constrainedSize
            self.controllerInteraction = controllerInteraction
            self.bubbleStyle = bubbleStyle
        }
    }
    
    private var selectionNode: FileMessageSelectionNode?
    
    private let titleNode: TextNode
    private let descriptionNode: TextNode
    private let descriptionMeasuringNode: TextNode
    public let fetchingTextNode: ImmediateTextNode
    public let fetchingCompactTextNode: ImmediateTextNode
    private let countNode: ImmediateAnimatedCountLabelNode
    private var shimmeringNodes: [ShimmeringLinkNode] = []
    
    public var waveformView: ComponentHostView<Empty>?
    
    public var audioTranscriptionButton: ComponentHostView<Empty>?
    private var transcriptionPendingIndicator: ComponentHostView<Empty>?
    /// The on-device transcription's model download for this message (`LocalMessageTranscription`), shown as
    /// "Downloading… N%" in place of the text until there is some.
    private var transcriptionDownloadProgress: Double?
    private var transcriptionDownloadMessageId: EngineMessage.Id?
    private var transcriptionDownloadDisposable: Disposable?
    public let textNode: TextNode
    public let textClippingNode: ASDisplayNode
    /// The transcription text and what is drawn with it (highlights, the spoken word's tint, the selection), in
    /// `textClippingNode`, whose height animates; the preview's fade masks this node.
    private let textContentNode: ASDisplayNode
    private var textSelectionNode: TextSelectionNode?
    /// Where the selection's knobs are drawn: over `textClippingNode`, not in it. The clipping node clips to the
    /// caption, and a knob's ball stands above its first line and below its last.
    private var textSelectionKnobSurface: UIView?
    
    public var updateIsTextSelectionActive: ((Bool) -> Void)?
    
    public let dateAndStatusNode: ChatMessageDateAndStatusNode
    private let consumableContentNode: ASImageNode
    
    private var iconNode: TransformImageNode?
    public let statusContainerNode: ContextExtractedContentContainingNode
    public var statusNode: SemanticStatusNode?
    private var playbackAudioLevelNode: VoiceBlobNode?
    private var streamingStatusNode: SemanticStatusNode?
    private var tapRecognizer: UITapGestureRecognizer?
    
    private let statusDisposable = MetaDisposable()
    private let playbackStatusDisposable = MetaDisposable()
    private let playbackStatus = Promise<MediaPlayerStatus>()
    
    private let audioLevelEventsDisposable = MetaDisposable()
    
    private var playerUpdateTimer: SwiftSignalKit.Timer?
    private var playerStatus: MediaPlayerStatus? {
        didSet {
            if self.playerStatus != oldValue {
                if let playerStatus = playerStatus, case .playing = playerStatus.status {
                    self.ensureHasTimer()
                } else {
                    self.stopTimer()
                }
                self.updateStatus(animated: true)
                self.updateWordHighlight()
            }
        }
    }

    /// When each word of a transcription is said and where it is in the text. Worked out as the message first plays, not
    /// in every layout: a long server transcription takes milliseconds.
    private final class TimedWords {
        private let message: EngineRawMessage
        private let string: String
        private(set) lazy var value: (timings: TranscriptionWordTimings, ranges: [NSRange])? = {
            guard let timings = LocalMessageTranscription.wordTimings(EngineMessage(self.message)), let ranges = timings.ranges(in: self.string) else {
                return nil
            }
            return (timings, ranges)
        }()

        init(message: EngineRawMessage, string: String) {
            self.message = message
            self.string = string
        }
    }

    /// A transcription's words, highlighted while the message plays: the text as last laid out, with what
    /// recoloring it needs (same font and width, so the size never changes).
    private struct WordHighlight {
        let words: TimedWords
        let string: String
        let font: UIFont
        let color: UIColor
        /// What is still to be said.
        let dimmedColor: UIColor
        let accentColor: UIColor
        /// Behind the word being said; nil: none.
        let tintColor: UIColor?
        let width: CGFloat
        /// As laid out (`transcriptionTextLayoutArguments`): playing a preview keeps it one.
        let isPreview: Bool
    }
    private var wordHighlight: WordHighlight?
    /// What the text node shows now; nil: the plain text.
    private var wordHighlightPosition: (current: Int?, spoken: Int)?
    private var wordHighlightTimer: SwiftSignalKit.Timer?
    
    private var inputAudioLevel: CGFloat = 0.0
    private var currentAudioLevel: CGFloat = 0.0
    
    public var visibility: Bool = false {
        didSet {
            guard self.visibility != oldValue else { return }
            
            if !self.visibility {
                self.playbackAudioLevelNode?.stopAnimating()
            }
        }
    }
    
    private let fetchControls = Atomic<FetchControls?>(value: nil)
    private var resourceStatus: FileMediaResourceStatus?
    private var actualFetchStatus: EngineMediaResourceStatus?
    private let fetchDisposable = MetaDisposable()
    // The width the date leaves the size line's progress text (`chatMessageFileProgressTextMaxWidth`), nil without a
    // limit.
    private var fetchingTextMaxWidth: CGFloat?
    
    public var toggleSelection: (Bool) -> Void = { _ in }
    public var activateLocalContent: () -> Void = { }
    public var requestUpdateLayout: (Bool) -> Void = { _ in }
    public var displayImportedTooltip: (ASDisplayNode) -> Void = { _ in }
    
    public var updateTranscriptionExpanded: ((AudioTranscriptionButtonComponent.TranscriptionState) -> Void)?
    
    private var context: AccountContext?
    private var message: EngineRawMessage?
    private var arguments: Arguments?
    private var presentationData: ChatPresentationData?
    private var file: TelegramMediaFile?
    private var progressFrame: CGRect?
    // Bubble mode off: an incoming file's control is a glass circle (an image of it) tinted with the control's colour,
    // under its glyph.
    private var statusGlassView: StaticGlassBackgroundView?
    private var streamingCacheStatusFrame: CGRect?
    private var fileIconImage: UIImage?
    private var viewOnceIconImage: UIImage?
    
    public var audioTranscriptionState: AudioTranscriptionButtonComponent.TranscriptionState = .collapsed
    /// A transcription shown at once (`TranscriptionAtOnce`) is its preview until this is set: by a tap on the preview, or
    /// by a Transcribe tap (the text was asked for). The bubble's own, like `audioTranscriptionState`: a rebuilt bubble
    /// shows the preview again (the user, 2026-12-14).
    private var showsWholeTranscription = false
    /// The chevron folded the transcription away: it doesn't show at once until →A opens it. The bubble's own too.
    private var isTranscriptionFolded = false
    /// As last laid out: the button folds the text a step at a time (`TranscriptionAtOnce.Decision`), and the text is
    /// longer than its preview.
    private var foldsTranscriptionInSteps = false
    private var transcriptionHasPreview = false
    /// The preview shown, and where it is in this node (a tap there opens the whole text); nil when the text is whole.
    private var transcriptionPreview: (preview: TranscriptionPreview, frame: CGRect)?
    /// "Show transcript" over the preview.
    private var transcriptionPreviewPill: TranscriptionPreviewPill?
    /// The preview's fade, on `textContentNode`; nil once the whole text is open.
    private var transcriptionPreviewMask: TranscriptionPreviewMaskView?
    /// The width the bubble gave the last layout: a text that comes or goes with the bubble's width keeps inside it.
    private var appliedBoundingWidth: CGFloat?
    /// The whole text's lines below the preview, fading out as it folds.
    private var transcriptionFoldingSnapshot: UIView?
    /// While the text fades out as it closes; a text opened meanwhile stops it (`cancelHidingTranscription`).
    private var isHidingTranscription = false
    /// The text as it was, fading out while it closes: the text node is laid out empty by then.
    private weak var transcriptionClosingSnapshot: UIView?
    /// The soft bottom edge of `textClippingNode` while its height animates (`animateTextClippingMask`).
    private var textClippingMaskView: UIImageView?
    private var textClippingMaskAnimation = 0
    /// The tint behind the word being said.
    private var wordTintView: TranscriptionWordTintView?
    /// The text shown is a transcription (or its translation), which an in-chat search reads: not an error or the download
    /// line.
    private var showsSearchableTranscription = false
    /// When the search opens the text (once a query; not again after it was folded during it).
    private var searchOpening = TranscriptionSearchOpening()
    /// The in-chat search's query, while there is one.
    private var currentSearchQuery: String?
    private var searchHighlightNodes: [LinkHighlightingNode] = []
    public var forcedAudioTranscriptionText: TranscribedText?
    /// The transcription stored before a remake Debug Settings ▸ "Speech: Re-transcribe Every Time" asked for: not shown,
    /// so the remake's own text is what appears, when it comes (`LocalTranscriptionWay.shownText`). Let go once the
    /// remake's text is laid out or the remake ends.
    private var hiddenTranscription: TranscribedText?
    /// LATENCY PROBE (temporary): when the device's transcription was tapped, for the log's "laid out" times.
    private var transcriptionTapTime: CFAbsoluteTime?
    private var loggedFirstLayout = false
    private var transcribeDisposable: Disposable?
    /// The size the preview was drawn for without bubbles (a 44pt row icon), so that it is drawn as master draws it again
    /// once bubbles come back.
    private var drawnCompactThumbnailSize: CGSize?
    /// Redraws the preview for a new size off the main queue; made on the first redraw (never with bubbles).
    private var compactThumbnailRedrawDisposable: MetaDisposable?
    
    public var hasExpandedAudioTranscription: Bool {
        if case .expanded = audioTranscriptionState {
            return true
        } else {
            return false
        }
    }
    private var isWaitingForCollapse: Bool = false

    /// The edge of the bubble that keeps its place on screen when an update of the chat's history brings `message` (this
    /// one, changed): its top while the transcription is open and its text changes, as for the tap that opened it
    /// (`TranscriptionResize`); nil otherwise. The text shown is the round video's while it hands one over (its bubble
    /// asks for that relayout itself).
    public func transcriptionResizeAnchor(updatingTo message: EngineRawMessage) -> ListViewItemResizeAnchor? {
        guard let current = self.message, current.id == message.id else {
            return nil
        }
        let shown = self.forcedAudioTranscriptionText ?? transcribedText(message: EngineMessage(current))
        let next = self.forcedAudioTranscriptionText ?? transcribedText(message: EngineMessage(message))
        return TranscriptionResize.keepsTop(state: self.audioTranscriptionState.tapExpansionState, shown: shown, next: next) ? .top : nil
    }

    private var hapticFeedback: HapticFeedback?
    
    override public init() {
        self.titleNode = TextNode()
        self.titleNode.displaysAsynchronously = false
        self.titleNode.isUserInteractionEnabled = false
        
        self.descriptionNode = TextNode()
        self.descriptionNode.displaysAsynchronously = false
        self.descriptionNode.isUserInteractionEnabled = false
        
        self.countNode = ImmediateAnimatedCountLabelNode()
        self.countNode.alwaysOneDirection = true
        
        self.descriptionMeasuringNode = TextNode()
        
        self.fetchingTextNode = ImmediateTextNode()
        self.fetchingTextNode.displaysAsynchronously = false
        self.fetchingTextNode.isUserInteractionEnabled = false
        self.fetchingTextNode.maximumNumberOfLines = 1
        self.fetchingTextNode.contentMode = .left
        self.fetchingTextNode.contentsScale = UIScreenScale
        self.fetchingTextNode.isHidden = true
        
        self.fetchingCompactTextNode = ImmediateTextNode()
        self.fetchingCompactTextNode.displaysAsynchronously = false
        self.fetchingCompactTextNode.isUserInteractionEnabled = false
        self.fetchingCompactTextNode.maximumNumberOfLines = 1
        self.fetchingCompactTextNode.contentMode = .left
        self.fetchingCompactTextNode.contentsScale = UIScreenScale
        self.fetchingCompactTextNode.isHidden = true
        
        /*self.waveformNode = AudioWaveformNode()
        self.waveformNode.isLayerBacked = true
        self.waveformForegroundNode = AudioWaveformNode()
        self.waveformForegroundNode.isLayerBacked = true*/
        
        self.textNode = TextNode()
        self.textNode.displaysAsynchronously = false
        self.textNode.isUserInteractionEnabled = false
        
        self.textClippingNode = ASDisplayNode()
        self.textClippingNode.clipsToBounds = true
        self.textContentNode = ASDisplayNode()
        self.textClippingNode.addSubnode(self.textContentNode)
        self.textContentNode.addSubnode(self.textNode)
        
        self.dateAndStatusNode = ChatMessageDateAndStatusNode()
        
        self.consumableContentNode = ASImageNode()

        self.statusContainerNode = ContextExtractedContentContainingNode()
        
        super.init()
        
        self.addSubnode(self.titleNode)
        self.addSubnode(self.descriptionNode)
        self.addSubnode(self.fetchingTextNode)
        self.addSubnode(self.fetchingCompactTextNode)
        self.addSubnode(self.statusContainerNode)
    }
    
    private func observeTranscriptionDownload(messageId: EngineMessage.Id) {
        guard self.transcriptionDownloadMessageId != messageId else {
            return
        }
        self.transcriptionDownloadMessageId = messageId
        self.transcriptionDownloadProgress = nil
        self.transcriptionDownloadDisposable?.dispose()
        self.transcriptionDownloadDisposable = (LocalMessageTranscription.shared.downloadProgress(messageId: messageId)
        |> deliverOnMainQueue).startStrict(next: { [weak self] progress in
            guard let self, self.transcriptionDownloadProgress != progress else {
                return
            }
            self.transcriptionDownloadProgress = progress
            self.requestUpdateLayout(true)
        })
    }

    deinit {
        self.statusDisposable.dispose()
        self.playbackStatusDisposable.dispose()
        self.wordHighlightTimer?.invalidate()
        self.fetchDisposable.dispose()
        self.audioLevelEventsDisposable.dispose()
        self.transcribeDisposable?.dispose()
        self.transcriptionDownloadDisposable?.dispose()
        self.compactThumbnailRedrawDisposable?.dispose()
    }
    
    override public func didLoad() {
        let tapRecognizer = UITapGestureRecognizer(target: self, action: #selector(self.fileTap(_:)))
        self.view.addGestureRecognizer(tapRecognizer)
        self.tapRecognizer = tapRecognizer
    }
    
    @objc private func cacheProgressPressed() {
        guard let resourceStatus = self.resourceStatus else {
            return
        }
        switch resourceStatus.fetchStatus {
            case .Fetching:
                if let cancel = self.fetchControls.with({ return $0?.cancel }) {
                    cancel()
                }
            case .Remote, .Paused:
                if let fetch = self.fetchControls.with({ return $0?.fetch }) {
                    fetch(true)
                }
            case .Local:
                break
        }
    }
    
    @objc private func progressPressed() {
        if let _ = self.arguments?.attributes.updatingMedia {
            if let message = self.message {
                self.context?.account.pendingUpdateMessageManager.cancel(messageId: message.id)
            }
        }
        else if let resourceStatus = self.resourceStatus {
            switch resourceStatus.mediaStatus {
            case let .fetchStatus(fetchStatus):
                if let context = self.context, let message = self.message, message.flags.isSending {
                    let _ = context.engine.messages.deleteMessagesInteractively(messageIds: [message.id], type: .forEveryone).startStandalone()
                } else {
                    switch fetchStatus {
                    case .Fetching:
                        if let cancel = self.fetchControls.with({ return $0?.cancel }) {
                            cancel()
                        }
                    case .Remote, .Paused:
                        if let fetch = self.fetchControls.with({ return $0?.fetch }) {
                            fetch(true)
                        }
                    case .Local:
                        self.activateLocalContent()
                    }
                }
            case .playbackStatus:
                if let context = self.context, let message = self.message, let type = peerMessageMediaPlayerType(EngineMessage(message)) {
                    context.sharedContext.mediaManager.playlistControl(.playback(.togglePlayPause), type: type)
                }
            }
        }
    }
    
    @objc private func fileTap(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state {
            if let transcriptionPreview = self.transcriptionPreview, transcriptionPreview.frame.contains(recognizer.location(in: self.view)) {
                // The preview, its pill included: the whole text, the bubble growing down from its top (the file bubble's
                // relayout keeps it). Not a play.
                self.showsWholeTranscription = true
                self.requestUpdateLayout(true)
            } else if let streamingCacheStatusFrame = self.streamingCacheStatusFrame, streamingCacheStatusFrame.contains(recognizer.location(in: self.view)) {
                self.cacheProgressPressed()
            } else {
                self.progressPressed()
            }
        }
    }
    
    /// The transcription button: opens a transcription, and folds a finished one a step at a time
    /// (`TranscriptionAtOnce.fold`): the whole text to its preview, the preview away.
    private func transcriptionButtonPressed() {
        if self.foldsTranscriptionInSteps, case .expanded = self.audioTranscriptionState {
            self.searchOpening.folded(during: self.currentSearchQuery)
            // By what is on the screen: an opening asked for and not laid out yet leaves the preview there.
            if case .preview = TranscriptionAtOnce.fold(isPreview: self.transcriptionPreview != nil, hasPreview: self.transcriptionHasPreview) {
                self.showsWholeTranscription = false
                self.requestUpdateLayout(true)
                return
            }
        }
        self.transcribe()
    }

    /// An in-chat search's query in the shown transcription, highlighted as text bubbles highlight it, while this message
    /// is one of the results; a match the preview hides, or one in a transcription folded away, opens the text once a query,
    /// in the result being looked at (`isCurrentResult`).
    public func updateSearchTextHighlightState(text: String?, isResult: Bool, isCurrentResult: Bool) {
        if let text, !text.isEmpty {
            self.currentSearchQuery = text
        } else {
            self.currentSearchQuery = nil
            self.searchOpening.reset()
        }
        var rectsSet: [[CGRect]] = []
        if let text, !text.isEmpty, isResult {
            var matchHidden = false
            var isWhole = false
            if self.isTranscriptionFolded {
                if self.foldsTranscriptionInSteps, let message = self.message, case let .success(transcription, _)? = transcribedText(message: EngineMessage(message)) {
                    matchHidden = transcriptionMatches(text: transcription, query: text)
                }
            } else if self.showsSearchableTranscription, let layout = self.textNode.cachedLayout, self.textClippingNode.supernode != nil {
                let matches = transcriptionSearchMatches(layout: layout, preview: self.transcriptionPreview?.preview, query: text)
                matchHidden = matches.hidden
                isWhole = self.transcriptionPreview == nil
                rectsSet = matches.rects
            }
            if self.searchOpening.opens(query: text, isCurrentResult: isCurrentResult, matchHidden: matchHidden, isWhole: isWhole) {
                self.showsWholeTranscription = true
                self.isTranscriptionFolded = false
                // The relayout's apply highlights the opened text: these rects are the preview's, and applied after a
                // relayout that ran at once they would replace its highlights. On the next turn: in a bubble made as the
                // search jumps to it this runs in its first apply, before the list has the bubble, and drops its request.
                Queue.mainQueue().justDispatch { [weak self] in
                    self?.requestUpdateLayout(true)
                }
                return
            }
        }
        for i in 0 ..< rectsSet.count {
            var rects = rectsSet[i]
            if rects.count > 1 {
                for j in 0 ..< rects.count - 1 {
                    let deltaY = rects[j + 1].minY - rects[j].maxY
                    if deltaY > 0.0 && deltaY <= 2.0 {
                        rects[j].size.height += deltaY * 0.5
                        rects[j + 1].size.height += deltaY * 0.5
                        rects[j + 1].origin.y -= deltaY * 0.5
                    }
                }
            }
            let highlightNode: LinkHighlightingNode
            if i < self.searchHighlightNodes.count {
                highlightNode = self.searchHighlightNodes[i]
            } else {
                let color: UIColor
                if let arguments = self.arguments {
                    color = arguments.incoming ? arguments.presentationData.theme.theme.chat.message.incoming.textHighlightColor : arguments.presentationData.theme.theme.chat.message.outgoing.textHighlightColor
                } else {
                    color = UIColor(white: 0.5, alpha: 0.3)
                }
                highlightNode = LinkHighlightingNode(color: color)
                self.searchHighlightNodes.append(highlightNode)
                self.textContentNode.insertSubnode(highlightNode, belowSubnode: self.textNode)
            }
            highlightNode.frame = self.textNode.frame
            highlightNode.updateRects(rects)
        }
        for i in (rectsSet.count ..< self.searchHighlightNodes.count).reversed() {
            let highlightNode = self.searchHighlightNodes[i]
            self.searchHighlightNodes.remove(at: i)
            highlightNode.removeFromSupernode()
        }
    }

    /// "Show transcript" over the preview; `frame` in this node. nil: the text is whole or not shown.
    private func updateTranscriptionPreviewPill(_ pill: (title: NSAttributedString, frame: CGRect, backgroundColor: UIColor, foregroundColor: UIColor)?, animated: Bool) {
        if let pill {
            let pillView: TranscriptionPreviewPill
            if let current = self.transcriptionPreviewPill {
                pillView = current
            } else {
                pillView = TranscriptionPreviewPill()
                self.transcriptionPreviewPill = pillView
                if animated {
                    pillView.layer.animateAlpha(from: 0.0, to: 1.0, duration: transcriptionPreviewAnimationDuration)
                }
            }
            self.view.insertSubview(pillView, aboveSubview: self.textClippingNode.view)
            pillView.frame = pill.frame
            pillView.update(title: pill.title, size: pill.frame.size, backgroundColor: pill.backgroundColor, foregroundColor: pill.foregroundColor)
        } else if let pillView = self.transcriptionPreviewPill {
            self.transcriptionPreviewPill = nil
            if animated {
                pillView.layer.animateAlpha(from: CGFloat((pillView.layer.presentation() ?? pillView.layer).opacity), to: 0.0, duration: transcriptionPreviewAnimationDuration, removeOnCompletion: false, completion: { [weak pillView] _ in
                    pillView?.removeFromSuperview()
                })
            } else {
                pillView.removeFromSuperview()
            }
        }
    }

    /// The preview's fade on the text just laid out; nil for a whole text. The preview's three lines are drawn the same in
    /// both, so opening and folding only bring in and take away what the fade hides. `isNewText`: nothing of it was shown
    /// before. `previousText`: the whole text as it was drawn, when it has just become its preview: its lines below the
    /// preview go as the bubble shrinks over them.
    private func updateTranscriptionPreviewMask(preview: TranscriptionPreview?, pillFrame: CGRect, inset: CGFloat, isNewText: Bool, previousText: UIView?, animated: Bool) {
        let duration: Double? = animated && !isNewText ? transcriptionPreviewAnimationDuration : nil
        let size = CGSize(width: self.textContentNode.bounds.width + inset * 2.0, height: self.textContentNode.bounds.height)

        guard let preview else {
            guard let mask = self.transcriptionPreviewMask else {
                return
            }
            if isNewText {
                self.removeTranscriptionPreviewMask()
                return
            }
            mask.frame = CGRect(origin: CGPoint(x: -inset, y: 0.0), size: size)
            mask.updateWhole(size: size)
            if !mask.showsWhole {
                mask.setShowsWhole(true, duration: duration, completion: { [weak self, weak mask] in
                    guard let self, let mask, self.transcriptionPreviewMask === mask, mask.showsWhole else {
                        return
                    }
                    self.removeTranscriptionPreviewMask()
                })
            }
            return
        }

        let previousAlpha = self.transcriptionPreviewMask?.presentedWholeAlpha ?? 1.0
        let mask: TranscriptionPreviewMaskView
        if let current = self.transcriptionPreviewMask {
            mask = current
        } else {
            mask = TranscriptionPreviewMaskView()
            self.transcriptionPreviewMask = mask
            self.textContentNode.view.mask = mask
            if previousText != nil {
                mask.setShowsWhole(true, duration: nil)
            }
        }
        mask.frame = CGRect(origin: CGPoint(x: -inset, y: 0.0), size: size)
        mask.update(preview: preview, width: size.width, inset: inset, pillFrame: pillFrame)
        mask.updateWhole(size: size)
        if mask.showsWhole {
            mask.setShowsWhole(false, duration: duration)
        }

        if let previousText, let duration {
            let container = UIView(frame: CGRect(origin: CGPoint(x: 0.0, y: preview.textHeight), size: CGSize(width: max(self.textClippingNode.bounds.width, previousText.bounds.width + inset * 2.0), height: max(0.0, previousText.bounds.height - preview.textHeight))))
            container.clipsToBounds = true
            container.isUserInteractionEnabled = false
            previousText.frame = CGRect(origin: CGPoint(x: inset, y: -preview.textHeight), size: previousText.bounds.size)
            container.addSubview(previousText)
            self.textClippingNode.view.insertSubview(container, belowSubview: self.textContentNode.view)
            self.transcriptionFoldingSnapshot?.removeFromSuperview()
            self.transcriptionFoldingSnapshot = container
            container.layer.allowsGroupOpacity = true
            container.layer.animateAlpha(from: previousAlpha, to: 0.0, duration: duration, removeOnCompletion: false, completion: { [weak container] _ in
                container?.removeFromSuperview()
            })
        }
    }

    private func removeTranscriptionPreviewMask() {
        self.transcriptionPreviewMask = nil
        self.textContentNode.view.mask = nil
    }

    /// The text that was closing is shown again, or the node shows another message: its fade-out ends here, and its
    /// completion, which takes the text out of the bubble, doesn't run.
    private func cancelHidingTranscription() {
        guard self.isHidingTranscription else {
            return
        }
        self.isHidingTranscription = false
        self.transcriptionClosingSnapshot?.removeFromSuperview()
        self.transcriptionClosingSnapshot = nil
        self.textNode.layer.removeAnimation(forKey: "opacity")
    }

    /// The text's soft bottom edge while it comes, goes or changes its height: a mask as big as `textClippingNode`,
    /// animated with it and gone after. An interrupted one goes on from what is on screen, as the node's own (additive)
    /// animations do, and only the last one's end takes it away.
    private func animateTextClippingMask(from fromSize: CGSize, to toSize: CGSize, animator: ControlledTransitionAnimator) {
        let maskView: UIImageView
        if let current = self.textClippingMaskView {
            maskView = current
        } else {
            guard let maskImage = generateGradientImage(size: CGSize(width: 8.0, height: 10.0), colors: [UIColor.black, UIColor.black, UIColor.clear], locations: [0.0, 0.1, 1.0], direction: .vertical) else {
                return
            }
            maskView = UIImageView(image: maskImage.stretchableImage(withLeftCapWidth: 0, topCapHeight: 1))
            maskView.frame = CGRect(origin: CGPoint(), size: CGSize(width: fromSize.width, height: max(maskImage.size.height, fromSize.height)))
            self.textClippingMaskView = maskView
            self.textClippingNode.view.mask = maskView
        }
        self.textClippingMaskAnimation += 1
        let index = self.textClippingMaskAnimation
        animator.updateFrame(layer: maskView.layer, frame: CGRect(origin: CGPoint(), size: CGSize(width: toSize.width, height: max(10.0, toSize.height))), completion: { [weak self] _ in
            guard let self, self.textClippingMaskAnimation == index else {
                return
            }
            self.removeTextClippingMask()
        })
    }

    /// Takes the soft edge away, at its animation's end, or when a layout without animation changes the text's height
    /// meanwhile: a mask still going to the old height would cut the new text.
    private func removeTextClippingMask() {
        guard self.textClippingMaskView != nil else {
            return
        }
        self.textClippingMaskAnimation += 1
        self.textClippingMaskView = nil
        self.textClippingNode.view.mask = nil
    }

    /// Whether the server's transcription may be used now: Premium and group boosts always; without them the free
    /// trial, else nothing. When it may not, this shows why (the cooldown note, or the Premium offer) and answers false.
    private func serverTranscriptionAllowed() -> Bool {
        guard let arguments = self.arguments, let context = self.context else {
            return false
        }
        if arguments.associatedData.alwaysDisplayTranscribeButton.providedByGroupBoost {
            return true
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let premiumConfiguration = PremiumConfiguration.with(appConfiguration: arguments.context.currentAppConfiguration.with { $0 })
        if premiumConfiguration.audioTransciptionTrialCount > 0 {
            if !arguments.associatedData.isPremium {
                if self.presentAudioTranscriptionTooltip(finished: false) {
                    return false
                }
            }
        } else {
            guard arguments.associatedData.isPremium else {
                if self.hapticFeedback == nil {
                    self.hapticFeedback = HapticFeedback()
                }
                self.hapticFeedback?.impact(.medium)
                
                let tipController = UndoOverlayController(presentationData: presentationData, content: .universal(animation: "anim_voiceToText", scale: 0.065, colors: [:], title: nil, text: presentationData.strings.Message_AudioTranscription_SubscribeToPremium, customUndoText: presentationData.strings.Message_AudioTranscription_SubscribeToPremiumAction, timeout: nil), elevatedLayout: false, position: .top, animateInAsReplacement: false, action: { action in
                    if case .undo = action {
                        var replaceImpl: ((ViewController) -> Void)?
                        let controller = context.sharedContext.makePremiumDemoController(context: context, subject: .voiceToText, forceDark: false, action: {
                            let controller = context.sharedContext.makePremiumIntroController(context: context, source: .settings, forceDark: false, dismissed: nil)
                            replaceImpl?(controller)
                        }, dismissed: nil)
                        replaceImpl = { [weak controller] c in
                            controller?.replace(with: c)
                        }
                        arguments.controllerInteraction.navigationController()?.pushViewController(controller, animated: true)
                        
                        let _ = ApplicationSpecificNotice.incrementAudioTranscriptionSuggestion(accountManager: context.sharedContext.accountManager).startStandalone()
                    }
                    return false })
                arguments.controllerInteraction.presentControllerInCurrent(tipController, nil)
                return false
            }
        }
        return true
    }

    private func transcribe() {
        guard self.arguments != nil, let context = self.context, let message = self.message else {
            return
        }
        
        if !context.isPremium, case .inProgress = self.audioTranscriptionState {
            return
        }
        
        let transcriptionText = self.forcedAudioTranscriptionText ?? transcribedText(message: EngineMessage(message))
        // On the device (the speech settings, on by default without Premium) no trial is needed; the server's
        // transcription passes the trial check first (here, or before the device hands a message to the server).
        if transcriptionText == nil && !LocalMessageTranscription.isEnabled(context: context, peerId: message.id.peerId) && !self.serverTranscriptionAllowed() {
            return
        }
        
        var shouldBeginTranscription = false
        var shouldExpandNow = false
        
        if case .expanded = self.audioTranscriptionState {
            shouldExpandNow = true
        } else {
            if let result = transcribedText(message: EngineMessage(message)) {
                shouldExpandNow = true
                
                if case let .success(_, isPending) = result {
                    shouldBeginTranscription = isPending
                } else {
                    shouldBeginTranscription = true
                }
                // Made the other way than the switch says now: made anew the new way (the guide of 2026-11-24, §8.3). Asked
                // only when nothing starts anyway (the server's question shows Premium's tooltip). Not a text the chevron
                // folded away in this bubble: it comes back as it was.
                if !shouldBeginTranscription, !(self.isTranscriptionFolded && self.foldsTranscriptionInSteps), LocalMessageTranscription.makesAnew(EngineMessage(message), context: context, serverAllowed: self.serverTranscriptionAllowed()) {
                    shouldBeginTranscription = true
                }
            } else {
                shouldBeginTranscription = true
            }
        }
        
        let stateAtTap = self.audioTranscriptionState
        if shouldBeginTranscription {
            if self.transcribeDisposable == nil {
                if LocalMessageTranscription.isEnabled(context: context, peerId: message.id.peerId) && ChatInputDictationModels.retranscribesEveryTime {
                    self.hiddenTranscription = transcribedText(message: EngineMessage(message))
                    self.transcriptionTapTime = CFAbsoluteTimeGetCurrent()
                    self.loggedFirstLayout = false
                }
                self.audioTranscriptionState = .inProgress
                self.showsWholeTranscription = true
                self.isTranscriptionFolded = false
                self.requestUpdateLayout(true)

                if LocalMessageTranscription.isEnabled(context: context, peerId: message.id.peerId) {
                    // On the device with tinyasr, never the server (the user, 2026-11-24; a secret chat always): a message the device doesn't
                    // write keeps why, which the bubble says. The job outlives this node.
                    self.transcribeDisposable = (LocalMessageTranscription.shared.transcribe(context: context, message: EngineMessage(message))
                    |> deliverOnMainQueue).startStrict(next: { [weak self] outcome in
                        guard let strongSelf = self else {
                            return
                        }
                        strongSelf.transcribeDisposable?.dispose()
                        strongSelf.transcribeDisposable = nil
                        let hadHiddenTranscription = strongSelf.hiddenTranscription != nil
                        strongSelf.hiddenTranscription = nil
                        switch outcome {
                        case .local, .failed:
                            if hadHiddenTranscription {
                                strongSelf.requestUpdateLayout(true)
                            }
                        case .cancelled:
                            strongSelf.audioTranscriptionState = .collapsed
                            strongSelf.requestUpdateLayout(true)
                        }
                    })
                } else if context.sharedContext.immediateExperimentalUISettings.localTranscription {
                    let appLocale = context.sharedContext.currentPresentationData.with { $0 }.strings.baseLanguageCode
                    
                    let signal: Signal<LocallyTranscribedAudio?, NoError> = context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: message.id))
                    |> mapToSignal { message -> Signal<String?, NoError> in
                        guard let message = message else {
                            return .single(nil)
                        }
                        guard let file = message.media.first(where: { $0 is TelegramMediaFile }) as? TelegramMediaFile else {
                            return .single(nil)
                        }
                        return context.engine.resources.data(id: EngineMediaResource.Id(file.resource.id))
                        |> take(1)
                        |> mapToSignal { data -> Signal<String?, NoError> in
                            if !data.isComplete {
                                return .single(nil)
                            }
                            return .single(data.path)
                        }
                    }
                    |> mapToSignal { result -> Signal<String?, NoError> in
                        guard let result = result else {
                            return .single(nil)
                        }
                        return convertOpusToAAC(sourcePath: result, allocateTempFile: {
                            return EngineTempBox.shared.tempFile(fileName: "audio.m4a").path
                        })
                    }
                    |> mapToSignal { result -> Signal<LocallyTranscribedAudio?, NoError> in
                        guard let result = result else {
                            return .single(nil)
                        }
                        return transcribeAudio(path: result, appLocale: appLocale)
                    }
                    
                    self.transcribeDisposable = (signal
                    |> deliverOnMainQueue).startStrict(next: { [weak self] result in
                        guard let strongSelf = self, let arguments = strongSelf.arguments else {
                            return
                        }
                        
                        if let result = result {
                            let _ = arguments.context.engine.messages.storeLocallyTranscribedAudio(messageId: arguments.message.id, text: result.text, isFinal: result.isFinal, error: nil).startStandalone()
                        } else {
                            strongSelf.audioTranscriptionState = .collapsed
                            strongSelf.requestUpdateLayout(true)
                        }
                    }, completed: { [weak self] in
                        guard let strongSelf = self else {
                            return
                        }
                        strongSelf.transcribeDisposable?.dispose()
                        strongSelf.transcribeDisposable = nil
                    })
                } else {
                    LocalMessageTranscription.forgetOnDevice(context: context, messageId: message.id)
                    self.transcribeDisposable = (context.engine.messages.transcribeAudio(messageId: message.id)
                    |> deliverOnMainQueue).startStrict(next: { [weak self] result in
                        guard let strongSelf = self else {
                            return
                        }
                        strongSelf.transcribeDisposable?.dispose()
                        strongSelf.transcribeDisposable = nil
                        
                        if let arguments = strongSelf.arguments, !arguments.associatedData.isPremium && !arguments.associatedData.alwaysDisplayTranscribeButton.providedByGroupBoost {
                            Queue.mainQueue().after(0.1, {
                                let _ = strongSelf.presentAudioTranscriptionTooltip(finished: true)
                            })
                        }
                    })
                }
            }
        }
        
        if shouldExpandNow {
            // By the state at the tap: a transcription started above may have opened the bubble on its stored text already.
            switch TranscriptionTapExpansion.step(atTap: stateAtTap.tapExpansionState, now: self.audioTranscriptionState.tapExpansionState) {
            case .collapse:
                self.audioTranscriptionState = .collapsed
                self.isTranscriptionFolded = true
                self.isWaitingForCollapse = true
                self.requestUpdateLayout(true)
                self.updateTranscriptionExpanded?(self.audioTranscriptionState)
            case .open:
                self.audioTranscriptionState = .inProgress
                self.showsWholeTranscription = true
                self.isTranscriptionFolded = false
                self.requestUpdateLayout(true)
            case .none:
                break
            }
        }
    }
    
    private func presentAudioTranscriptionTooltip(finished: Bool) -> Bool {
        guard let arguments = self.arguments, !arguments.associatedData.isPremium else {
            return false
        }
        
        let presentationData = arguments.context.sharedContext.currentPresentationData.with { $0 }
        var text: String?
        var timeout: Double = 5.0
        
        let currentTime = Int32(Date().timeIntervalSince1970)
        if let cooldownUntilTime = arguments.associatedData.audioTranscriptionTrial.cooldownUntilTime, cooldownUntilTime > currentTime {
            let premiumConfiguration = PremiumConfiguration.with(appConfiguration: arguments.context.currentAppConfiguration.with { $0 })
            
            let time = stringForMediumDate(timestamp: cooldownUntilTime, strings: arguments.presentationData.strings, dateTimeFormat: arguments.presentationData.dateTimeFormat)
            let usedString = arguments.presentationData.strings.Conversation_FreeTranscriptionCooldownTooltip(premiumConfiguration.audioTransciptionTrialCount)
            let waitString = arguments.presentationData.strings.Conversation_FreeTranscriptionWaitOrSubscribe(time).string
            let fullString = "\(usedString) \(waitString)"
            text = fullString
            
            if self.hapticFeedback == nil {
                self.hapticFeedback = HapticFeedback()
            }
            self.hapticFeedback?.impact(.medium)
            timeout = 7.0
        } else if finished {
            let remainingCount = arguments.associatedData.audioTranscriptionTrial.remainingCount
            text = arguments.presentationData.strings.Conversation_FreeTranscriptionLimitTooltip(remainingCount)
        }
        
        guard let text else {
            return false
        }
        let context = arguments.context
        let tipController = UndoOverlayController(presentationData: presentationData, content: .universal(animation: "Transcribe", scale: 0.06, colors: [:], title: nil, text: text, customUndoText: nil, timeout: timeout), elevatedLayout: false, position: .top, animateInAsReplacement: false, action: { action in
            if case .info = action {
                var replaceImpl: ((ViewController) -> Void)?
                let controller = context.sharedContext.makePremiumDemoController(context: context, subject: .voiceToText, forceDark: false, action: {
                    let controller = context.sharedContext.makePremiumIntroController(context: context, source: .settings, forceDark: false, dismissed: nil)
                    replaceImpl?(controller)
                }, dismissed: nil)
                replaceImpl = { [weak controller] c in
                    controller?.replace(with: c)
                }
                arguments.controllerInteraction.navigationController()?.pushViewController(controller, animated: true)
                return true
            }
            return false
        })
        arguments.controllerInteraction.presentControllerInCurrent(tipController, nil)
        return true
    }
    
    public func asyncLayout() -> (Arguments) -> (CGFloat, (CGSize) -> (CGFloat, (CGFloat) -> (CGSize, (Bool, ListViewItemUpdateAnimation, ListViewItemApply?) -> Void))) {
        let currentFile = self.file
        
        let titleAsyncLayout = TextNode.asyncLayout(self.titleNode)
        let descriptionAsyncLayout = TextNode.asyncLayout(self.descriptionNode)
        let descriptionMeasuringAsyncLayout = TextNode.asyncLayout(self.descriptionMeasuringNode)
        let textAsyncLayout = TextNode.asyncLayout(self.textNode)
        let statusLayout = self.dateAndStatusNode.asyncLayout()
        
        let currentMessage = self.message
        let audioTranscriptionState = self.audioTranscriptionState
        let forcedAudioTranscriptionText = self.forcedAudioTranscriptionText
        let hiddenTranscription = self.hiddenTranscription
        let transcriptionDownloadProgress = self.transcriptionDownloadProgress
        let currentShowsWholeTranscription = self.showsWholeTranscription
        let currentIsTranscriptionFolded = self.isTranscriptionFolded

        return { [weak self] arguments in
            return (CGFloat.greatestFiniteMagnitude, { [weak self] constrainedSize in
                let titleFont = Font.regular(floor(arguments.presentationData.fontSize.baseDisplaySize * 16.0 / 17.0))
                let descriptionFont = Font.with(size: floor(arguments.presentationData.fontSize.baseDisplaySize * 13.0 / 17.0), design: .regular, weight: .regular, traits: [.monospacedNumbers])
                let durationFont = Font.regular(floor(arguments.presentationData.fontSize.baseDisplaySize * 11.0 / 17.0))
                
                var updateImageSignal: Signal<(TransformImageArguments) -> DrawingContext?, NoError>?
                var updatedStatusSignal: Signal<(FileMediaResourceStatus, EngineMediaResourceStatus?), NoError>?
                var updatedAudioLevelEventsSignal: Signal<Float, NoError>?
                var updatedPlaybackStatusSignal: Signal<MediaPlayerStatus, NoError>?
                var updatedFetchControls: FetchControls?
                
                var mediaUpdated = false
                if let currentFile = currentFile {
                    mediaUpdated = arguments.file != currentFile
                } else {
                    mediaUpdated = true
                }
                
                var statusUpdated = mediaUpdated
                if currentMessage?.id != arguments.message.id || currentMessage?.flags != arguments.message.flags {
                    statusUpdated = true
                }
                
                var hasThumbnail = (!arguments.file.previewRepresentations.isEmpty || arguments.file.immediateThumbnailData != nil) && !arguments.file.isMusic && !arguments.file.isVoice && !arguments.file.isInstantVideo
                var hasThumbnailImage = !arguments.file.previewRepresentations.isEmpty || arguments.file.immediateThumbnailData != nil
                if case let .update(media) = arguments.attributes.updatingMedia?.media, let file = media.media as? TelegramMediaFile {
                    hasThumbnail = largestImageRepresentation(file.previewRepresentations) != nil || file.immediateThumbnailData != nil || file.mimeType.hasPrefix("image/")
                    hasThumbnailImage = hasThumbnail
                }
                // Without bubbles a file with a preview is a row like any other file, its preview the size of the round
                // icon, so the names of a run of files line up and every row is as tall.
                let isCompactThumbnail = hasThumbnail && arguments.bubbleStyle == .bubbleless && !arguments.isAttachedContentBlock
                
                if mediaUpdated {
                    if hasThumbnailImage {
                        updateImageSignal = chatMessageImageFile(account: arguments.context.account, userLocation: .peer(arguments.message.id.peerId), fileReference: .message(message: MessageReference(arguments.message), media: arguments.file), thumbnail: true)
                    }
                    
                    updatedFetchControls = FetchControls(fetch: { [weak self] userInitiated in
                        if let strongSelf = self {
                            strongSelf.fetchDisposable.set(messageMediaFileInteractiveFetched(context: arguments.context, message: arguments.message, file: arguments.file, userInitiated: userInitiated).startStrict())
                        }
                    }, cancel: {
                        messageMediaFileCancelInteractiveFetch(context: arguments.context, messageId: arguments.message.id, file: arguments.file)
                    })
                }
                
                if statusUpdated {
                    if arguments.message.flags.isSending {
                        updatedStatusSignal = combineLatest(messageFileMediaResourceStatus(context: arguments.context, file: arguments.file, message: EngineMessage(arguments.message), isRecentActions: arguments.isRecentActions), messageMediaFileStatus(context: arguments.context, messageId: arguments.message.id, file: arguments.file))
                        |> map { resourceStatus, actualFetchStatus -> (FileMediaResourceStatus, EngineMediaResourceStatus?) in
                            return (resourceStatus, actualFetchStatus)
                        }
                        updatedAudioLevelEventsSignal = messageFileMediaPlaybackAudioLevelEvents(context: arguments.context, file: arguments.file, message: EngineMessage(arguments.message), isRecentActions: arguments.isRecentActions, isGlobalSearch: false, isDownloadList: false, isSavedMusic: false)
                    } else {
                        updatedStatusSignal = messageFileMediaResourceStatus(context: arguments.context, file: arguments.file, message: EngineMessage(arguments.message), isRecentActions: arguments.isRecentActions)
                        |> map { resourceStatus -> (FileMediaResourceStatus, EngineMediaResourceStatus?) in
                            return (resourceStatus, nil)
                        }
                        updatedAudioLevelEventsSignal = messageFileMediaPlaybackAudioLevelEvents(context: arguments.context, file: arguments.file, message: EngineMessage(arguments.message), isRecentActions: arguments.isRecentActions, isGlobalSearch: false, isDownloadList: false, isSavedMusic: false)
                    }
                    updatedPlaybackStatusSignal = messageFileMediaPlaybackStatus(context: arguments.context, file: arguments.file, message: EngineMessage(arguments.message), isRecentActions: arguments.isRecentActions, isGlobalSearch: false, isDownloadList: false, isSavedMusic: false)
                }
                                
                var isAudio = false
                var audioWaveform: AudioWaveform?
                var isVoice = false
                var audioDuration: Int32 = 0
                var isConsumed: Bool?
                
                var consumableContentIcon: UIImage?
                for attribute in arguments.message.attributes {
                    if let attribute = attribute as? ConsumableContentMessageAttribute {
                        if !attribute.consumed {
                            if arguments.incoming {
                                consumableContentIcon = PresentationResourcesChat.chatBubbleConsumableContentIncomingIcon(arguments.presentationData.theme.theme)
                            } else {
                                consumableContentIcon = PresentationResourcesChat.chatBubbleConsumableContentOutgoingIcon(arguments.presentationData.theme.theme)
                            }
                        }
                        isConsumed = attribute.consumed
                        break
                    }
                }
                                
                var candidateTitleString: NSAttributedString?
                var candidateDescriptionString: NSAttributedString?
                
                let messageTheme = arguments.incoming ? arguments.presentationData.theme.theme.chat.message.incoming : arguments.presentationData.theme.theme.chat.message.outgoing
                let isInstantVideo = arguments.file.isInstantVideo
                for attribute in arguments.file.attributes {
                    if case let .Video(videoDuration, _, flags, _, _, _, _) = attribute, flags.contains(.instantRoundVideo) {
                        isAudio = true
                        isVoice = true
                        
                        let durationString = stringForDuration(Int32(videoDuration))
                        candidateDescriptionString = NSAttributedString(string: durationString, font: durationFont, textColor: messageTheme.fileDurationColor)
                    }
                    if case let .Audio(voice, duration, title, performer, waveform) = attribute {
                        isAudio = true
                        
                        let voice = voice || isInstantVideo
                        
                        if let forcedResourceStatus = arguments.forcedResourceStatus, statusUpdated {
                            updatedStatusSignal = .single((forcedResourceStatus, nil))
                        } else if let currentUpdatedStatusSignal = updatedStatusSignal {
                            updatedStatusSignal = currentUpdatedStatusSignal
                            |> map { status, _ in
                                switch status.mediaStatus {
                                    case let .fetchStatus(fetchStatus):
                                        if !voice && !arguments.message.flags.isSending {
                                            return (FileMediaResourceStatus(mediaStatus: .fetchStatus(.Local), fetchStatus: status.fetchStatus), nil)
                                        } else {
                                            return (FileMediaResourceStatus(mediaStatus: .fetchStatus(fetchStatus), fetchStatus: status.fetchStatus), nil)
                                        }
                                    case .playbackStatus:
                                        return (status, nil)
                                }
                            }
                        }
                        
                        audioDuration = Int32(duration)
                        if voice {
                            isVoice = true
                            let durationString = stringForDuration(audioDuration)
                            candidateDescriptionString = NSAttributedString(string: durationString, font: durationFont, textColor: messageTheme.fileDurationColor)
                            if let waveform = waveform {
                                audioWaveform = AudioWaveform(bitstream: waveform, bitsPerSample: 5)
                            }
                        } else {
                            candidateTitleString = NSAttributedString(string: title ?? (arguments.file.fileName ?? "Unknown Track"), font: titleFont, textColor: arguments.customTintColor ?? messageTheme.fileTitleColor)
                            let descriptionText: String
                            if let performer = performer {
                                descriptionText = performer.trimmingTrailingSpaces()
                            } else if let size = arguments.file.size, size > 0 && size != .max {
                                descriptionText = dataSizeString(size, formatting: DataSizeStringFormatting(chatPresentationData: arguments.presentationData))
                            } else {
                                descriptionText = ""
                            }
                            candidateDescriptionString = NSAttributedString(string: descriptionText, font: descriptionFont, textColor: messageTheme.fileDescriptionColor)
                        }
                    }
                }
                
                if isInstantVideo && audioWaveform == nil {
                    let waveformBase64 = "DAAOAAkACQAGAAwADwAMABAADQAPABsAGAALAA0AGAAfABoAHgATABgAGQAYABQADAAVABEAHwANAA0ACQAWABkACQAOAAwACQAfAAAAGQAVAAAAEwATAAAACAAfAAAAHAAAABwAHwAAABcAGQAAABQADgAAABQAHwAAAB8AHwAAAAwADwAAAB8AEwAAABoAFwAAAB8AFAAAAAAAHwAAAAAAHgAAAAAAHwAAAAAAHwAAAAAAHwAAAAAAHwAAAAAAHwAAAAAAAAA="
                    audioWaveform = AudioWaveform(bitstream: Data(base64Encoded: waveformBase64)!, bitsPerSample: 5)
                }
                                
                var titleString: NSAttributedString?
                var descriptionString: NSAttributedString?
                
                if let candidateTitleString = candidateTitleString {
                    titleString = candidateTitleString
                } else if !isVoice {
                    titleString = NSAttributedString(string: arguments.file.fileName ?? "File", font: titleFont, textColor: arguments.customTintColor ?? messageTheme.fileTitleColor)
                }
                
                if let candidateDescriptionString = candidateDescriptionString {
                    descriptionString = candidateDescriptionString
                } else if !isVoice {
                    let descriptionText: String
                    if let size = arguments.file.size, size > 0 && size != .max {
                        descriptionText = dataSizeString(size, formatting: DataSizeStringFormatting(chatPresentationData: arguments.presentationData))
                    } else {
                        descriptionText = ""
                    }
                    descriptionString = NSAttributedString(string: descriptionText, font: descriptionFont, textColor: messageTheme.fileDescriptionColor)
                }
                
                var textConstrainedSize = CGSize(width: constrainedSize.width - 44.0 - 8.0, height: constrainedSize.height)
                if hasThumbnail && !isCompactThumbnail {
                    textConstrainedSize.width -= 80.0
                }
                
                let streamingProgressDiameter: CGFloat = 20.0
                
                let (titleLayout, titleApply) = titleAsyncLayout(TextNodeLayoutArguments(attributedString: titleString, backgroundColor: nil, maximumNumberOfLines: hasThumbnail && !isCompactThumbnail ? 2 : 1, truncationType: .middle, constrainedSize: textConstrainedSize, alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
                let (descriptionLayout, descriptionApply) = descriptionAsyncLayout(TextNodeLayoutArguments(attributedString: descriptionString, backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .middle, constrainedSize: textConstrainedSize, alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
                
                let isViewOnceMessage = isVoice && arguments.message.minAutoremoveOrClearTimeout == viewOnceTimeout
                
                let fileSizeString: String
                if let _ = arguments.file.size {
                    fileSizeString = "000.0 MB"
                } else {
                    fileSizeString = ""
                }
                let (descriptionMeasuringLayout, descriptionMeasuringApply) = descriptionMeasuringAsyncLayout(TextNodeLayoutArguments(attributedString: NSAttributedString(string: "\(fileSizeString) / \(fileSizeString)", font: descriptionFont, textColor: .black), backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .middle, constrainedSize: textConstrainedSize, alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
                
                let descriptionMaxWidth = max(descriptionLayout.size.width, descriptionMeasuringLayout.size.width)
                let textFont = arguments.presentationData.messageFont
                var textString: NSAttributedString?
                var updatedAudioTranscriptionState: AudioTranscriptionButtonComponent.TranscriptionState?
                
                var displayTranscribe = false
                if Namespaces.Message.allNonRegular.contains(arguments.message.id.namespace) {
                    displayTranscribe = false
                } else if !isViewOnceMessage && !arguments.presentationData.isPreview {
                    let premiumConfiguration = PremiumConfiguration.with(appConfiguration: arguments.context.currentAppConfiguration.with { $0 })
                    if arguments.message.id.peerId.namespace == Namespaces.Peer.SecretChat {
                        // A secret chat's are transcribed on the device only, and offered only where it can (the guide of
                        // 2026-11-24, §8.3; before, never offered).
                        displayTranscribe = LocalMessageTranscription.isEnabled(context: arguments.context, peerId: arguments.message.id.peerId) && LocalMessageTranscription.fitsOnDevice(EngineMessage(arguments.message))
                    } else if arguments.associatedData.isPremium || arguments.associatedData.alwaysDisplayTranscribeButton.providedByGroupBoost {
                        displayTranscribe = true
                    } else if LocalMessageTranscription.isEnabled(context: arguments.context, peerId: arguments.message.id.peerId) {
                        // Transcribed on the device: offered without Premium.
                        displayTranscribe = true
                    } else if premiumConfiguration.audioTransciptionTrialCount > 0 {
                        if arguments.incoming {
                            if audioDuration < premiumConfiguration.audioTransciptionTrialMaxDuration {
                                displayTranscribe = true
                            }
                        }
                    } else if arguments.associatedData.alwaysDisplayTranscribeButton.canBeDisplayed {
                        if audioDuration >= 60 {
                            displayTranscribe = true
                        } else if arguments.incoming && isConsumed == false && arguments.associatedData.alwaysDisplayTranscribeButton.displayForNotConsumed {
                            displayTranscribe = true
                        }
                    }
                }
                
                let transcribedText = LocalTranscriptionWay.shownText(stored: forcedAudioTranscriptionText ?? transcribedText(message: EngineMessage(arguments.message)), hidden: hiddenTranscription)
                // The timed remake's own text is here: the old one is let go (a final text equal to it must show).
                let revealsRemake = hiddenTranscription != nil && transcribedText != nil
                
                switch audioTranscriptionState {
                case .inProgress:
                    if transcribedText != nil {
                        updatedAudioTranscriptionState = .expanded
                    }
                default:
                    break
                }
                
                let currentTime = Int32(Date().timeIntervalSince1970)
                if LocalMessageTranscription.isLockedByTrialCooldown(context: arguments.context, message: EngineMessage(arguments.message), hasText: transcribedText != nil, cooldownUntil: arguments.associatedData.audioTranscriptionTrial.cooldownUntilTime, now: currentTime) {
                    updatedAudioTranscriptionState = .locked
                }

                // A finished stored transcription shows at once, as its preview (specs
                // 2026-12-14-voice-transcription-shown-at-once, 2026-12-15-voice-transcript-preview-and-word-tint). The
                // flags are this message's only.
                let showsWholeTranscription = currentShowsWholeTranscription && currentMessage?.id == arguments.message.id
                let isTranscriptionFolded = currentIsTranscriptionFolded && currentMessage?.id == arguments.message.id
                let storedTranscription: TranscriptionAtOnce.Stored
                switch transcribedText {
                case .none:
                    storedTranscription = .none
                case let .success(_, isPending):
                    storedTranscription = isPending ? .pending : .finished
                case .error:
                    storedTranscription = .error
                }
                let transcriptionAtOnce = TranscriptionAtOnce.decide(
                    stored: storedTranscription,
                    state: audioTranscriptionState.tapExpansionState,
                    offersTranscribe: displayTranscribe,
                    isRoundVideo: arguments.file.isInstantVideo,
                    retranscribesEveryTime: LocalMessageTranscription.isEnabled(context: arguments.context, peerId: arguments.message.id.peerId) && ChatInputDictationModels.retranscribesEveryTime,
                    showsWholeText: showsWholeTranscription,
                    isFolded: isTranscriptionFolded
                )

                // Shown at once: `.expanded` without a tap, so none of a tap's relayout (`setInvertOffsetDirection`).
                let effectiveAudioTranscriptionState = updatedAudioTranscriptionState ?? (transcriptionAtOnce.showsTextAtOnce ? .expanded : audioTranscriptionState)

                var displayTrailingAnimatedDots = false
                
                var isTranslating = false
                if let transcribedText = transcribedText, case .expanded = effectiveAudioTranscriptionState {
                    switch transcribedText {
                    case let .success(text, isPending):
                        textString = NSAttributedString(string: text, font: textFont, textColor: messageTheme.primaryTextColor)
                        
                        if isPending {
                            let modifiedString = NSMutableAttributedString(attributedString: textString!)
                            modifiedString.append(NSAttributedString(string: "...", font: textFont, textColor: .clear))
                            displayTrailingAnimatedDots = true
                            textString = modifiedString
                        } else {
                            if let translateToLanguage = arguments.associatedData.translateToLanguage, !text.isEmpty && arguments.incoming {
                                isTranslating = true
                                for attribute in arguments.message.attributes {
                                    if let attribute = attribute as? TranslationMessageAttribute, !attribute.text.isEmpty, attribute.toLang == translateToLanguage {
                                        textString = NSAttributedString(string: attribute.text, font: textFont, textColor: messageTheme.primaryTextColor)
                                        isTranslating = false
                                        break
                                    }
                                }
                            }
                        }
                    case let .error(error):
                        let errorTextFont = Font.regular(floor(arguments.presentationData.fontSize.baseDisplaySize * 15.0 / 17.0))
                        let errorText: String
                        if let failure = LocalMessageTranscription.failure(EngineMessage(arguments.message)) {
                            // Not transcribed on the device, and not sent to the server: why.
                            let strings = arguments.presentationData.strings
                            switch failure {
                            case .noSpeech:
                                errorText = strings.Message_AudioTranscription_ErrorEmpty
                            case let .language(language):
                                if language != "other", let name = Locale(identifier: strings.baseLanguageCode).localizedString(forLanguageCode: language) {
                                    errorText = strings.Message_AudioTranscription_ErrorLanguage(name.prefix(1).uppercased() + name.dropFirst()).string
                                } else {
                                    errorText = strings.Message_AudioTranscription_ErrorLanguageUnknown
                                }
                            case .tooLong:
                                errorText = strings.Message_AudioTranscription_ErrorTooLong
                            case .failed:
                                errorText = strings.Message_AudioTranscription_ErrorOnDevice
                            }
                        } else {
                            switch error {
                            case .generic:
                                errorText = arguments.presentationData.strings.Message_AudioTranscription_ErrorEmpty
                            case .tooLong:
                                errorText = arguments.presentationData.strings.Message_AudioTranscription_ErrorTooLong
                            }
                        }
                        textString = NSAttributedString(string: errorText, font: errorTextFont, textColor: messageTheme.secondaryTextColor)
                    }
                } else if transcribedText == nil, case .inProgress = effectiveAudioTranscriptionState, let progress = transcriptionDownloadProgress {
                    // The speech models download first (spec 2026-11-16): said where the text will be.
                    textString = NSAttributedString(string: LocalMessageTranscription.downloadText(progress: progress, format: { arguments.presentationData.strings.Chat_Dictation_Downloading($0).string }), font: textFont, textColor: messageTheme.secondaryTextColor)
                } else {
                    textString = nil
                }
                
                let horizontalInset: CGFloat = (arguments.layoutConstants.bubble.edgeInset + arguments.layoutConstants.bubble.borderInset) * 2.0
                let inlineTextConstrainedSize = CGSize(width: constrainedSize.width, height: constrainedSize.height)
                let textWidth = inlineTextConstrainedSize.width - horizontalInset
                let (textLayout, textApply) = textAsyncLayout(transcriptionTextLayoutArguments(string: textString, width: textWidth, isPreview: transcriptionAtOnce.isPreview))
                // A finished transcription longer than three lines: shown as its preview until it is opened.
                let transcriptionLongerThanPreview = transcriptionAtOnce.foldsInSteps && textString != nil ? TranscriptionPreview(layout: textLayout) : nil
                let transcriptionPreview = transcriptionAtOnce.isPreview ? transcriptionLongerThanPreview : nil
                let textHeight = transcriptionPreview?.height ?? textLayout.size.height
                // One longer than its preview takes the whole width in both, as the widest line of one isn't the other's:
                // opening and folding move no line and leave the bubble's width.
                let textAreaWidth = transcriptionLongerThanPreview != nil ? textWidth : textLayout.size.width
                let textOffset = transcriptionLongerThanPreview != nil ? transcriptionTextOffset(layout: textLayout, width: textWidth) : 0.0

                let isDark = arguments.presentationData.theme.theme.overallDarkAppearance
                let transcriptionForeground = arguments.customTintColor ?? transcriptionForegroundColor(theme: messageTheme, incoming: arguments.incoming, isDark: isDark)
                let transcriptionBackground = arguments.customTintColor?.withMultipliedAlpha(0.1) ?? messageTheme.bubble.withWallpaper.reactionInactiveBackground
                let pillTitle = TranscriptionPreviewPill.title(arguments.presentationData.strings.Message_AudioTranscription_ShowTranscript, baseFontSize: arguments.presentationData.fontSize.baseDisplaySize, color: transcriptionForeground)
                let pillWidth = transcriptionPreview != nil ? min(textWidth, TranscriptionPreviewPill.width(title: pillTitle)) : 0.0
                
                let minVoiceWidth: CGFloat = 120.0
                let maxVoiceWidth = constrainedSize.width - 36.0
                let maxVoiceLength: CGFloat = 30.0
                let minVoiceLength: CGFloat = 2.0
                
                let progressDiameter: CGFloat = 44.0
                
                var iconFrame: CGRect?
                let progressFrame: CGRect
                let controlAreaWidth: CGFloat
                
                if hasThumbnail {
                    let currentIconFrame: CGRect
                    if isCompactThumbnail {
                        currentIconFrame = CGRect(origin: CGPoint(), size: CGSize(width: chatMessageBubblelessFileThumbnailSize, height: chatMessageBubblelessFileThumbnailSize))
                        controlAreaWidth = currentIconFrame.maxX + 8.0
                    } else if arguments.isAttachedContentBlock {
                        currentIconFrame = CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: 59.0, height: 59.0))
                        controlAreaWidth = 71.0
                    } else {
                        currentIconFrame = CGRect(origin: CGPoint(x: -1.0, y: -7.0), size: CGSize(width: 74.0, height: 74.0))
                        controlAreaWidth = 86.0
                    }
                    iconFrame = currentIconFrame
                    progressFrame = CGRect(
                        origin: CGPoint(
                            x: currentIconFrame.minX + floor((currentIconFrame.size.width - progressDiameter) / 2.0),
                            y: currentIconFrame.minY + floor((currentIconFrame.size.height - progressDiameter) / 2.0)
                        ),
                        size: CGSize(width: progressDiameter, height: progressDiameter)
                    )
                } else {
                    if arguments.isAttachedContentBlock {
                        progressFrame = CGRect(
                            origin: CGPoint(x: 3.0, y: 0.0),
                            size: CGSize(width: progressDiameter, height: progressDiameter)
                        )
                        controlAreaWidth = progressFrame.maxX + 8.0
                    } else {
                        // Without bubbles there is no bubble padding around a file: its control starts on the text
                        // column.
                        progressFrame = CGRect(
                            origin: CGPoint(x: arguments.bubbleStyle.isBubbleless ? 0.0 : 3.0, y: isVoice ? -3.0 : 0.0),
                            size: CGSize(width: progressDiameter, height: progressDiameter)
                        )
                        controlAreaWidth = progressFrame.maxX + 8.0
                    }
                }
                
                var statusSuggestedWidthAndContinue: (CGFloat, (CGFloat) -> (CGSize, (ListViewItemUpdateAnimation) -> Void))?
                if let statusType = arguments.dateAndStatusType {
                    var edited = false
                    if arguments.attributes.updatingMedia != nil {
                        edited = true
                    }
                    var viewCount: Int?
                    var dateReplies = 0
                    var starsCount: Int64?
                    var dateReactionsAndPeers = mergedMessageReactionsAndPeers(accountPeerId: arguments.context.account.peerId, accountPeer: arguments.associatedData.accountPeer, message: arguments.topMessage)
                    if arguments.topMessage.isRestricted(platform: "ios", contentSettings: arguments.context.currentContentSettings.with { $0 }) || arguments.presentationData.isPreview {
                        dateReactionsAndPeers = ([], [])
                    }
                    for attribute in arguments.message.attributes {
                        if let attribute = attribute as? EditedMessageAttribute {
                            edited = !attribute.isHidden
                        } else if let attribute = attribute as? ViewCountMessageAttribute {
                            viewCount = attribute.count
                        } else if let attribute = attribute as? ReplyThreadMessageAttribute, case .peer = arguments.chatLocation {
                            dateReplies = chatMessageDateReplyCount(message: arguments.message, attribute: attribute)
                        } else if let attribute = attribute as? PaidStarsMessageAttribute, arguments.message.id.peerId.namespace == Namespaces.Peer.CloudChannel {
                            starsCount = attribute.stars.value
                        }
                    }
                    if arguments.forcedIsEdited {
                        edited = true
                    }
                    
                    let dateFormat: MessageTimestampStatusFormat
                    if arguments.presentationData.isPreview {
                        dateFormat = .full
                    } else {
                        dateFormat = .regular
                    }
                    let dateText = stringForMessageTimestampStatus(context: arguments.context, message: EngineMessage(arguments.message), dateTimeFormat: arguments.presentationData.dateTimeFormat, nameDisplayOrder: arguments.presentationData.nameDisplayOrder, strings: arguments.presentationData.strings, format: dateFormat, associatedData: arguments.associatedData)
                    
                    let displayReactionsInline = shouldDisplayInlineDateReactions(message: EngineMessage(arguments.message), isPremium: arguments.associatedData.isPremium, forceInline: arguments.associatedData.forceInlineReactions)
                    var reactionSettings: ChatMessageDateAndStatusNode.TrailingReactionSettings?
                    
                    if displayReactionsInline || arguments.displayReactions {
                        reactionSettings = ChatMessageDateAndStatusNode.TrailingReactionSettings(displayInline: displayReactionsInline, preferAdditionalInset: !displayReactionsInline)
                    }
                    
                    let statusLayoutInput: ChatMessageDateAndStatusNode.LayoutInput
                    if transcriptionPreview != nil {
                        // Beside the pill, where both fit the text's width; else on a line of its own below it.
                        statusLayoutInput = .trailingContent(contentWidth: pillWidth + TranscriptionPreview.dateSpacing + max(0.0, constrainedSize.width - textWidth), reactionSettings: reactionSettings)
                    } else if textString != nil {
                        statusLayoutInput = .trailingContent(contentWidth: textLayout.hasRTL ? 1000.0 : textLayout.trailingLineWidth, reactionSettings: reactionSettings)
                    } else {
                        statusLayoutInput = .trailingContent(contentWidth: iconFrame == nil ? 1000.0 : controlAreaWidth, reactionSettings: reactionSettings)
                    }
                    
                    statusSuggestedWidthAndContinue = statusLayout(ChatMessageDateAndStatusNode.Arguments(
                        context: arguments.context,
                        presentationData: arguments.presentationData,
                        edited: edited && !arguments.presentationData.isPreview,
                        impressionCount: !arguments.presentationData.isPreview ? viewCount : nil,
                        dateText: dateText,
                        type: statusType,
                        layoutInput: statusLayoutInput,
                        constrainedSize: constrainedSize,
                        availableReactions: arguments.associatedData.availableReactions,
                        savedMessageTags: arguments.associatedData.savedMessageTags,
                        reactions: dateReactionsAndPeers.reactions,
                        reactionPeers: dateReactionsAndPeers.peers,
                        displayAllReactionPeers: arguments.message.id.peerId.namespace == Namespaces.Peer.CloudUser,
                        areReactionsTags: arguments.message.areReactionsTags(accountPeerId: arguments.context.account.peerId),
                        areStarReactionsEnabled: arguments.associatedData.areStarReactionsEnabled,
                        messageEffect: arguments.message.messageEffect(availableMessageEffects: arguments.associatedData.availableMessageEffects),
                        replyCount: dateReplies,
                        starsCount: starsCount,
                        isPinned: arguments.isPinned && !arguments.associatedData.isInPinnedListMode,
                        hasAutoremove: arguments.message.isSelfExpiring,
                        canViewReactionList: canViewMessageReactionList(message: EngineMessage(arguments.topMessage)),
                        animationCache: arguments.controllerInteraction.presentationContext.animationCache,
                        animationRenderer: arguments.controllerInteraction.presentationContext.animationRenderer
                    ))
                }

                // Only a final transcription has word times, on-device or the server's, and only when the text shown is it
                // (not a translation).
                var wordHighlight: WordHighlight?
                if let transcribedText, case .expanded = effectiveAudioTranscriptionState, case let .success(text, isPending) = transcribedText, !isPending, let shownString = textString?.string, shownString == text {
                    let words = TimedWords(message: arguments.message, string: shownString)
                    if arguments.file.isInstantVideo {
                        // A round video's is as it was: the word in colour, with no tint.
                        wordHighlight = WordHighlight(words: words, string: shownString, font: textFont, color: messageTheme.primaryTextColor, dimmedColor: messageTheme.primaryTextColor.withMultipliedAlpha(0.5), accentColor: messageTheme.mediaActiveControlColor, tintColor: nil, width: textWidth, isPreview: false)
                    } else {
                        let dimmedAlpha: CGFloat = isDark ? (arguments.incoming ? 0.45 : 0.5) : 0.4
                        let tintAlpha: CGFloat = isDark ? (arguments.incoming ? 0.2 : 0.25) : (arguments.incoming ? 0.15 : 0.22)
                        wordHighlight = WordHighlight(words: words, string: shownString, font: textFont, color: messageTheme.primaryTextColor, dimmedColor: messageTheme.primaryTextColor.withMultipliedAlpha(dimmedAlpha), accentColor: transcriptionForeground, tintColor: (arguments.customTintColor ?? messageTheme.mediaActiveControlColor).withMultipliedAlpha(tintAlpha), width: textWidth, isPreview: transcriptionAtOnce.isPreview)
                    }
                }

                var minLayoutWidth: CGFloat
                if hasThumbnail {
                    minLayoutWidth = max(titleLayout.size.width, descriptionMaxWidth) + (isCompactThumbnail ? chatMessageBubblelessFileThumbnailSize + 8.0 : 86.0)
                } else if isVoice {
                    let descriptionAndStatusWidth = descriptionLayout.size.width
                    
                    let calcDuration = max(minVoiceLength, min(maxVoiceLength, CGFloat(audioDuration)))
                    minLayoutWidth = minVoiceWidth + (maxVoiceWidth - minVoiceWidth) * (calcDuration - minVoiceLength) / (maxVoiceLength - minVoiceLength)
                    if displayTranscribe {
                        minLayoutWidth += 30.0 + 8.0
                    }
                    minLayoutWidth = max(descriptionAndStatusWidth + 56, minLayoutWidth)
                } else {
                    minLayoutWidth = max(titleLayout.size.width, descriptionMaxWidth) + 44.0 + 8.0
                }
                
                var statusHeightAddition: CGFloat = 0.0
                if let statusSuggestedWidthAndContinue = statusSuggestedWidthAndContinue {
                    if statusSuggestedWidthAndContinue.0 > minLayoutWidth {
                        statusHeightAddition = 6.0
                    }
                    minLayoutWidth = max(minLayoutWidth, statusSuggestedWidthAndContinue.0)
                }
                
                minLayoutWidth = max(minLayoutWidth, max(textAreaWidth, pillWidth) + horizontalInset)
                                
                let fileIconImage: UIImage?
                var viewOnceIconImage: UIImage?
                if hasThumbnail {
                    fileIconImage = nil
                } else {
                    let principalGraphics = PresentationResourcesChat.principalGraphics(theme: arguments.presentationData.theme.theme, wallpaper: arguments.presentationData.theme.wallpaper, bubbleCorners: arguments.presentationData.chatBubbleCorners)
                    
                    fileIconImage = arguments.incoming ? principalGraphics.radialIndicatorFileIconIncoming : principalGraphics.radialIndicatorFileIconOutgoing
                    viewOnceIconImage = principalGraphics.radialIndicatorViewOnceIcon
                }
                
                return (minLayoutWidth, { [weak self] boundingWidth in
                    let titleAndDescriptionHeight = titleLayout.size.height - 1.0 + descriptionLayout.size.height
                    
                    let normHeight: CGFloat
                    // A compact preview is a row like any other file's: its text centres on the 44pt icon.
                    if hasThumbnail && !isCompactThumbnail {
                        if arguments.isAttachedContentBlock {
                            normHeight = 58.0
                        } else {
                            normHeight = 64.0
                        }
                    } else {
                        normHeight = 44.0
                    }
                    let titleFrame = CGRect(origin: CGPoint(x: controlAreaWidth, y: floor((normHeight - titleAndDescriptionHeight) / 2.0)), size: titleLayout.size)
                    
                    let descriptionFrame: CGRect
                    if isVoice {
                        descriptionFrame = CGRect(origin: CGPoint(x: 56.0, y: 22.0), size: descriptionLayout.size)
                    } else {
                        descriptionFrame = CGRect(origin: CGPoint(x: titleFrame.minX, y: titleFrame.maxY - 1.0), size: descriptionLayout.size)
                    }
                    
                    var fittedLayoutSize: CGSize
                    if hasThumbnail && !isCompactThumbnail {
                        let textSizes = titleFrame.union(descriptionFrame).size
                        fittedLayoutSize = CGSize(width: textSizes.width + controlAreaWidth, height: 59.0)
                    } else if isVoice {
                        fittedLayoutSize = CGSize(width: minLayoutWidth, height: 38.0)
                    } else {
                        let unionSize = titleFrame.union(descriptionFrame).union(progressFrame).size
                        fittedLayoutSize = CGSize(width: unionSize.width, height: unionSize.height)
                    }
                    
                    if textString != nil {
                        fittedLayoutSize.width = max(fittedLayoutSize.width + horizontalInset, textAreaWidth)
                        fittedLayoutSize.height += textHeight + 5.0
                    }
                    
                    var statusSizeAndApply: (CGSize, (ListViewItemUpdateAnimation) -> Void)?
                    if let statusSuggestedWidthAndContinue = statusSuggestedWidthAndContinue {
                        statusSizeAndApply = statusSuggestedWidthAndContinue.1(boundingWidth)
                    }
                    var statusOffset: CGFloat = 0.0
                    if let statusSizeAndApply = statusSizeAndApply {
                        fittedLayoutSize.width = max(fittedLayoutSize.width, statusSizeAndApply.0.width)
                        fittedLayoutSize.height += statusSizeAndApply.0.height
                        if textString == nil {
                            if !statusSizeAndApply.0.height.isZero && iconFrame == nil {
                                statusOffset = -10.0
                                fittedLayoutSize.height += statusOffset
                            }
                            fittedLayoutSize.height += statusHeightAddition
                        }
                    }
                    
                    let streamingCacheStatusFrame: CGRect
                    if (isAudio && !isVoice) || arguments.file.previewRepresentations.isEmpty {
                        streamingCacheStatusFrame = CGRect(origin: CGPoint(x: progressFrame.maxX - streamingProgressDiameter + 2.0, y: progressFrame.maxY - streamingProgressDiameter + 2.0), size: CGSize(width: streamingProgressDiameter, height: streamingProgressDiameter))
                    } else {
                        streamingCacheStatusFrame = CGRect()
                    }
                    
                    return (fittedLayoutSize, { [weak self] synchronousLoads, animation, info in
                        if let strongSelf = self {
                            strongSelf.context = arguments.context
                            strongSelf.presentationData = arguments.presentationData
                            let isSameMessage = strongSelf.message?.id == arguments.message.id
                            if !isSameMessage {
                                strongSelf.showsWholeTranscription = false
                                strongSelf.isTranscriptionFolded = false
                                strongSelf.searchOpening.reset()
                                strongSelf.transcriptionFoldingSnapshot?.removeFromSuperview()
                                strongSelf.transcriptionFoldingSnapshot = nil
                                strongSelf.wordTintView?.update(rects: [], color: .clear, animated: false)
                            }
                            strongSelf.message = arguments.message
                            strongSelf.arguments = arguments
                            strongSelf.observeTranscriptionDownload(messageId: arguments.message.id)
                            strongSelf.file = arguments.file
                            
                            let _ = titleApply()
                            let _ = descriptionApply()
                            let _ = descriptionMeasuringApply()
                            
                            strongSelf.titleNode.frame = titleFrame
                            strongSelf.descriptionNode.frame = descriptionFrame
                            strongSelf.descriptionMeasuringNode.frame = CGRect(origin: CGPoint(), size: descriptionMeasuringLayout.size)
                                    
                            if let updatedAudioTranscriptionState = updatedAudioTranscriptionState {
                                strongSelf.audioTranscriptionState = updatedAudioTranscriptionState
                            } else if transcriptionAtOnce.showsTextAtOnce {
                                strongSelf.audioTranscriptionState = .expanded
                            }
                            if revealsRemake {
                                strongSelf.hiddenTranscription = nil
                            }
                            if let tapTime = strongSelf.transcriptionTapTime, textString != nil, case let .success(_, isPending)? = transcribedText, case .expanded = effectiveAudioTranscriptionState {
                                let milliseconds = Int(((CFAbsoluteTimeGetCurrent() - tapTime) * 1000.0).rounded())
                                if !strongSelf.loggedFirstLayout {
                                    strongSelf.loggedFirstLayout = true
                                    LocalMessageTranscription.log("\(arguments.message.id.id): first words laid out \(milliseconds) ms after the tap")
                                }
                                if !isPending && hiddenTranscription == nil {
                                    strongSelf.transcriptionTapTime = nil
                                    LocalMessageTranscription.log("\(arguments.message.id.id): whole text laid out \(milliseconds) ms after the tap")
                                }
                            }
                                
                            switch updatedAudioTranscriptionState {
                                case .expanded:
                                    info?.setInvertOffsetDirection()
                                default:
                                    if strongSelf.isWaitingForCollapse {
                                        strongSelf.isWaitingForCollapse = false
                                        info?.setInvertOffsetDirection()
                                    }
                            }
                            
                            if let consumableContentIcon = consumableContentIcon {
                                if strongSelf.consumableContentNode.supernode == nil {
                                    strongSelf.addSubnode(strongSelf.consumableContentNode)
                                }
                                if strongSelf.consumableContentNode.image !== consumableContentIcon {
                                    strongSelf.consumableContentNode.image = consumableContentIcon
                                }
                                strongSelf.consumableContentNode.frame = CGRect(origin: CGPoint(x: descriptionFrame.maxX + 5.0, y: descriptionFrame.minY + 5.0), size: consumableContentIcon.size)
                            } else if strongSelf.consumableContentNode.supernode != nil {
                                strongSelf.consumableContentNode.removeFromSupernode()
                            }
                            
                            let statusReferenceFrame: CGRect
                            if let iconFrame = iconFrame {
                                statusReferenceFrame = iconFrame
                            } else {
                                statusReferenceFrame = progressFrame.offsetBy(dx: 0.0, dy: 8.0)
                            }
                            
                            // A closing text fades from what is on screen: it may still be fading in.
                            let closingTextOpacity = CGFloat((strongSelf.textNode.layer.presentation() ?? strongSelf.textNode.layer).opacity)
                            if textString == nil, strongSelf.textNode.supernode != nil, animation.isAnimated, !strongSelf.isHidingTranscription {
                                if let snapshotView = strongSelf.textNode.view.snapshotContentTree() {
                                    snapshotView.frame = strongSelf.textNode.frame
                                    strongSelf.textContentNode.view.insertSubview(snapshotView, aboveSubview: strongSelf.textNode.view)
                                    strongSelf.transcriptionClosingSnapshot = snapshotView
                                    
                                    snapshotView.layer.animateAlpha(from: closingTextOpacity, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak snapshotView] _ in
                                        snapshotView?.removeFromSuperview()
                                    })
                                }
                            }
                            
                            let isNewText = !isSameMessage || strongSelf.textClippingNode.supernode == nil || strongSelf.isHidingTranscription
                            // A text opened again while it was fading out comes back from what is on screen.
                            let isReopening = isSameMessage && textString != nil && strongSelf.textClippingNode.supernode != nil && strongSelf.isHidingTranscription
                            if textString != nil || !isSameMessage {
                                let presentedOpacity = isReopening ? strongSelf.textNode.layer.presentation()?.opacity : nil
                                strongSelf.cancelHidingTranscription()
                                if animation.isAnimated, let presentedOpacity {
                                    strongSelf.textNode.layer.animateAlpha(from: CGFloat(presentedOpacity), to: 1.0, duration: 0.2)
                                }
                            }
                            // The whole text folding to its preview, as it is drawn now.
                            var previousText: UIView?
                            if animation.isAnimated, !isNewText, transcriptionPreview != nil, strongSelf.transcriptionPreview == nil, let snapshot = strongSelf.textContentNode.view.snapshotContentTree() {
                                snapshot.layer.mask = nil
                                previousText = snapshot
                            }

                            let _ = textApply()
                            let textFrame = CGRect(origin: CGPoint(x: arguments.layoutConstants.text.bubbleInsets.left - arguments.layoutConstants.file.bubbleInsets.left, y: statusReferenceFrame.maxY + 1.0), size: CGSize(width: textAreaWidth, height: textHeight))
                            // Room for the spoken word's tint beside the text.
                            let textClippingInset: CGFloat = 4.0
                            let textClippingFrame = CGRect(origin: CGPoint(x: textFrame.minX - textClippingInset, y: textFrame.minY), size: CGSize(width: textFrame.width + textClippingInset * 2.0, height: textFrame.height + 8.0))
                            // How much of the text's area a bubble of this width shows.
                            let textClippingWidth: (CGFloat, CGFloat) -> CGFloat = { width, boundingWidth in
                                return min(width, max(0.0, boundingWidth + 3.0 - textClippingFrame.minX))
                            }
                            let textNodeFrame = CGRect(origin: CGPoint(x: textOffset, y: 0.0), size: CGSize(width: textLayout.size.width, height: transcriptionPreview?.textHeight ?? textLayout.size.height))
                            strongSelf.foldsTranscriptionInSteps = transcriptionAtOnce.foldsInSteps
                            strongSelf.transcriptionHasPreview = transcriptionLongerThanPreview != nil
                            strongSelf.transcriptionPreview = transcriptionPreview.map { ($0, textClippingFrame) }
                            if case .success? = transcribedText, case .expanded = effectiveAudioTranscriptionState {
                                strongSelf.showsSearchableTranscription = true
                            } else {
                                strongSelf.showsSearchableTranscription = false
                            }
                            if textString != nil {
                                strongSelf.textContentNode.frame = CGRect(origin: CGPoint(x: textClippingInset, y: 0.0), size: CGSize(width: textFrame.width, height: textClippingFrame.height))
                                strongSelf.textNode.frame = textNodeFrame
                            }
                            if textString != nil {
                                if strongSelf.textClippingNode.supernode == nil {
                                    strongSelf.textClippingNode.frame = textClippingFrame
                                    
                                    strongSelf.addSubnode(strongSelf.textClippingNode)
                                    if animation.isAnimated {
                                        strongSelf.textNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                                        
                                        strongSelf.textClippingNode.frame = CGRect(origin: textClippingFrame.origin, size: CGSize(width: textClippingWidth(textClippingFrame.width, strongSelf.appliedBoundingWidth ?? boundingWidth), height: 0.0))
                                        animation.animator.updateFrame(layer: strongSelf.textClippingNode.layer, frame: textClippingFrame, completion: nil)
                                        
                                        strongSelf.animateTextClippingMask(from: CGSize(width: textClippingFrame.width, height: 0.0), to: textClippingFrame.size, animator: animation.animator)
                                    } else {
                                        strongSelf.removeTextClippingMask()
                                    }
                                } else if animation.isAnimated && strongSelf.textClippingNode.bounds.size.height != textClippingFrame.size.height {
                                    strongSelf.animateTextClippingMask(from: strongSelf.textClippingNode.bounds.size, to: textClippingFrame.size, animator: animation.animator)
                                    animation.animator.updateFrame(layer: strongSelf.textClippingNode.layer, frame: textClippingFrame, completion: nil)
                                } else {
                                    if strongSelf.textClippingNode.bounds.size.height != textClippingFrame.size.height {
                                        strongSelf.removeTextClippingMask()
                                    }
                                    strongSelf.textClippingNode.frame = textClippingFrame
                                }
                            } else {
                                if strongSelf.textClippingNode.supernode != nil {
                                    if animation.isAnimated, strongSelf.isHidingTranscription {
                                        // Another layout while the text closes: it goes on closing.
                                    } else if animation.isAnimated {
                                        strongSelf.animateTextClippingMask(from: strongSelf.textClippingNode.bounds.size, to: CGSize(width: strongSelf.textClippingNode.bounds.width, height: 0.0), animator: animation.animator)
                                        
                                        animation.animator.updateFrame(layer: strongSelf.textClippingNode.layer, frame: CGRect(origin: strongSelf.textClippingNode.frame.origin, size: CGSize(width: textClippingWidth(strongSelf.textClippingNode.bounds.width, boundingWidth), height: 0.0)), completion: nil)
                                        
                                        strongSelf.isHidingTranscription = true
                                        strongSelf.textNode.layer.animateAlpha(from: closingTextOpacity, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { completed in
                                            // Not once a tap has opened the text again (`cancelHidingTranscription`).
                                            guard let strongSelf = self, completed, strongSelf.isHidingTranscription else {
                                                return
                                            }
                                            
                                            strongSelf.isHidingTranscription = false
                                            strongSelf.textClippingNode.removeFromSupernode()
                                            strongSelf.textNode.layer.removeAllAnimations()
                                        })
                                    } else {
                                        strongSelf.cancelHidingTranscription()
                                        strongSelf.removeTextClippingMask()
                                        strongSelf.textClippingNode.removeFromSupernode()
                                    }
                                }
                            }
                            strongSelf.appliedBoundingWidth = boundingWidth
                            
                            if displayTrailingAnimatedDots {
                                let transcriptionPendingIndicator: ComponentHostView<Empty>
                                if let current = strongSelf.transcriptionPendingIndicator {
                                    transcriptionPendingIndicator = current
                                } else {
                                    transcriptionPendingIndicator = ComponentHostView<Empty>()
                                    strongSelf.transcriptionPendingIndicator = transcriptionPendingIndicator
                                    strongSelf.textContentNode.view.addSubview(transcriptionPendingIndicator)
                                }
                                
                                let indicatorComponent: AnyComponent<Empty>
                                indicatorComponent = AnyComponent(AudioTranscriptionPendingLottieIndicatorComponent(color: messageTheme.primaryTextColor, font: textFont))
                                //indicatorComponent = AnyComponent(AudioTranscriptionPendingIndicatorComponent(color: messageTheme.primaryTextColor, font: textFont))
                                
                                let indicatorSize = transcriptionPendingIndicator.update(
                                    transition: .immediate,
                                    component: indicatorComponent,
                                    environment: {},
                                    containerSize: CGSize(width: 100.0, height: 100.0)
                                )
                                
                                transcriptionPendingIndicator.frame = CGRect(origin: CGPoint(x: strongSelf.textNode.frame.minX + textLayout.trailingLineWidth - indicatorSize.width + 1.0, y: strongSelf.textNode.frame.maxY - indicatorSize.height - 6.0), size: indicatorSize)
                            } else {
                                if let transcriptionPendingIndicator = strongSelf.transcriptionPendingIndicator {
                                    strongSelf.transcriptionPendingIndicator = nil
                                    transcriptionPendingIndicator.removeFromSuperview()
                                }
                            }
                            
                            if let textSelectionNode = strongSelf.textSelectionNode {
                                let shouldUpdateLayout = textSelectionNode.frame.size != textNodeFrame.size
                                textSelectionNode.frame = textNodeFrame
                                textSelectionNode.highlightAreaNode.frame = textNodeFrame
                                strongSelf.updateTextSelectionKnobSurfaceFrame()
                                if shouldUpdateLayout {
                                    textSelectionNode.updateLayout()
                                }
                            }
                            
                            if let statusSizeAndApply = statusSizeAndApply {
                                let statusFrame: CGRect
                                if textString != nil {
                                    statusFrame = CGRect(origin: CGPoint(x: fittedLayoutSize.width - 6.0 - statusSizeAndApply.0.width, y: textFrame.maxY + 4.0), size: statusSizeAndApply.0)
                                } else {
                                    statusFrame = CGRect(origin: CGPoint(x: statusReferenceFrame.minX, y: statusReferenceFrame.maxY + statusOffset + statusHeightAddition), size: statusSizeAndApply.0)
                                }
                                if strongSelf.dateAndStatusNode.supernode == nil {
                                    strongSelf.dateAndStatusNode.frame = statusFrame
                                    strongSelf.addSubnode(strongSelf.dateAndStatusNode)
                                } else {
                                    animation.animator.updateFrame(layer: strongSelf.dateAndStatusNode.layer, frame: statusFrame, completion: nil)
                                }
                                statusSizeAndApply.1(animation)
                                strongSelf.fetchingTextMaxWidth = chatMessageFileProgressTextMaxWidth(descriptionFrame: descriptionFrame, dateFrame: strongSelf.dateAndStatusNode.dateFrame?.offsetBy(dx: statusFrame.minX, dy: statusFrame.minY), dateTrailsContent: strongSelf.dateAndStatusNode.dateTrailsContent)
                            } else {
                                strongSelf.fetchingTextMaxWidth = nil
                                if strongSelf.dateAndStatusNode.supernode != nil {
                                    strongSelf.dateAndStatusNode.removeFromSupernode()
                                }
                            }
                            
                            // The pill keeps clear of the date as it is laid out now; the fade keeps clear of the pill.
                            if let transcriptionPreview {
                                var dateFrame: CGRect?
                                if statusSizeAndApply != nil, let frame = strongSelf.dateAndStatusNode.dateFrame {
                                    dateFrame = frame.offsetBy(dx: strongSelf.dateAndStatusNode.frame.minX - textFrame.minX, dy: strongSelf.dateAndStatusNode.frame.minY - textFrame.minY)
                                }
                                let pillFrame = transcriptionPreview.pillFrame(width: pillWidth, centerX: boundingWidth / 2.0 - textFrame.minX, minX: 0.0, dateFrame: dateFrame)
                                strongSelf.updateTranscriptionPreviewPill((pillTitle, pillFrame.offsetBy(dx: textFrame.minX, dy: textFrame.minY), transcriptionBackground, transcriptionForeground), animated: animation.isAnimated)
                                strongSelf.updateTranscriptionPreviewMask(preview: transcriptionPreview, pillFrame: pillFrame, inset: textClippingInset, isNewText: isNewText, previousText: previousText, animated: animation.isAnimated)
                            } else {
                                strongSelf.updateTranscriptionPreviewPill(nil, animated: animation.isAnimated)
                                // A text that is closing keeps its fade until it is gone.
                                if textString != nil {
                                    strongSelf.updateTranscriptionPreviewMask(preview: nil, pillFrame: CGRect(), inset: textClippingInset, isNewText: isNewText && !isReopening, previousText: nil, animated: animation.isAnimated)
                                }
                            }

                            if isVoice {
                                var scrubbingFrame = CGRect(origin: CGPoint(x: 57.0, y: 1.0), size: CGSize(width: boundingWidth - 60.0, height: 18.0))
                                if displayTranscribe {
                                    scrubbingFrame.size.width -= 30.0 + 4.0
                                }
                                
                                let waveformView: ComponentHostView<Empty>
                                let waveformTransition: ComponentTransition
                                if let current = strongSelf.waveformView {
                                    waveformView = current
                                    switch animation.transition {
                                    case .immediate:
                                        waveformTransition = .immediate
                                    case let .animated(duration, _):
                                        waveformTransition = .easeInOut(duration: duration)
                                    }
                                } else {
                                    waveformView = ComponentHostView<Empty>()
                                    strongSelf.waveformView = waveformView
                                    strongSelf.view.addSubview(waveformView)
                                    waveformTransition = .immediate
                                }
                                
                                let waveformColor: UIColor
                                if arguments.incoming {
                                    if consumableContentIcon != nil {
                                        waveformColor = messageTheme.mediaActiveControlColor
                                    } else {
                                        waveformColor = messageTheme.mediaInactiveControlColor
                                    }
                                } else {
                                    waveformColor = messageTheme.mediaInactiveControlColor
                                }
                                
                                var isTranscriptionInProgress = false
                                if case .inProgress = effectiveAudioTranscriptionState {
                                    isTranscriptionInProgress = true
                                }
                                
                                let _ = waveformView.update(
                                    transition: waveformTransition.withUserData(ComponentHostViewSkipSettingFrame()),
                                    component: AnyComponent(AudioWaveformComponent(
                                        backgroundColor: isTranscriptionInProgress ? messageTheme.mediaInactiveControlColor : waveformColor,
                                        foregroundColor: messageTheme.mediaActiveControlColor,
                                        shimmerColor: isTranscriptionInProgress ? messageTheme.mediaActiveControlColor : nil,
                                        style: .bottom,
                                        samples: audioWaveform?.samples ?? Data(),
                                        peak: audioWaveform?.peak ?? 0,
                                        status: strongSelf.playbackStatus.get(),
                                        isViewOnceMessage: isViewOnceMessage,
                                        seek: { timestamp in
                                            if let strongSelf = self, let context = strongSelf.context, let message = strongSelf.message, let type = peerMessageMediaPlayerType(EngineMessage(message)) {
                                                context.sharedContext.mediaManager.playlistControl(.seek(timestamp), type: type)
                                            }
                                        },
                                        updateIsSeeking: nil
                                    )),
                                    environment: {},
                                    containerSize: scrubbingFrame.size
                                )
                                
                                animation.animator.updateFrame(layer: waveformView.layer, frame: scrubbingFrame, completion: nil)
                                animation.animator.updateFrame(layer: waveformView.componentView!.layer, frame: CGRect(origin: CGPoint(), size: scrubbingFrame.size), completion: nil)
                                
                                if displayTranscribe {
                                    var added = false
                                    let audioTranscriptionButton: ComponentHostView<Empty>
                                    if let current = strongSelf.audioTranscriptionButton {
                                        audioTranscriptionButton = current
                                    } else {
                                        audioTranscriptionButton = ComponentHostView<Empty>()
                                        strongSelf.audioTranscriptionButton = audioTranscriptionButton
                                        strongSelf.view.addSubview(audioTranscriptionButton)
                                        added = true
                                    }
                                    let buttonTheme: AudioTranscriptionButtonComponent.Theme
                                    if let customTintColor = arguments.customTintColor {
                                        buttonTheme = .custom(customTintColor.withMultipliedAlpha(0.1), customTintColor)
                                    } else if !arguments.file.isInstantVideo {
                                        buttonTheme = .custom(transcriptionBackground, transcriptionForeground)
                                    } else {
                                        buttonTheme = .bubble(arguments.incoming ? arguments.presentationData.theme.theme.chat.message.incoming : arguments.presentationData.theme.theme.chat.message.outgoing)
                                    }
                                    let audioTranscriptionButtonSize = audioTranscriptionButton.update(
                                        transition: animation.isAnimated ? .easeInOut(duration: 0.3) : .immediate,
                                        component: AnyComponent(AudioTranscriptionButtonComponent(
                                            theme: buttonTheme,
                                            transcriptionState: effectiveAudioTranscriptionState,
                                            pressed: {
                                                guard let strongSelf = self else {
                                                    return
                                                }
                                                strongSelf.transcriptionButtonPressed()
                                            }
                                        )),
                                        environment: {},
                                        containerSize: CGSize(width: 30.0, height: 30.0)
                                    )
                                    
                                    let audioTranscriptionButtonFrame = CGRect(origin: CGPoint(x: boundingWidth - 30.0 + 3.0, y: -6.0), size: audioTranscriptionButtonSize)
                                    if added {
                                        audioTranscriptionButton.layer.frame = audioTranscriptionButtonFrame
                                        audioTranscriptionButton.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                                    } else {
                                        animation.animator.updateFrame(layer: audioTranscriptionButton.layer, frame: audioTranscriptionButtonFrame, completion: nil)
                                    }
                                } else {
                                    if let audioTranscriptionButton = strongSelf.audioTranscriptionButton {
                                        strongSelf.audioTranscriptionButton = nil
                                        if animation.isAnimated {
                                            audioTranscriptionButton.isUserInteractionEnabled = false
                                            audioTranscriptionButton.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak audioTranscriptionButton] _ in
                                                audioTranscriptionButton?.removeFromSuperview()
                                            })
                                        } else {
                                            audioTranscriptionButton.removeFromSuperview()
                                        }
                                    }
                                }
                            } else {
                                if let waveformView = strongSelf.waveformView {
                                    strongSelf.waveformView = nil
                                    waveformView.removeFromSuperview()
                                }
                                if let audioTranscriptionButton = strongSelf.audioTranscriptionButton {
                                    strongSelf.audioTranscriptionButton = nil
                                    audioTranscriptionButton.removeFromSuperview()
                                }
                            }
                            
                            if let iconFrame = iconFrame {
                                let iconNode: TransformImageNode
                                var isNewIconNode = false
                                if let current = strongSelf.iconNode {
                                    iconNode = current
                                } else {
                                    isNewIconNode = true
                                    iconNode = TransformImageNode()
                                    strongSelf.iconNode = iconNode
                                    strongSelf.insertSubnode(iconNode, at: 0)
                                    let arguments = TransformImageArguments(corners: ImageCorners(radius: 8.0), imageSize: CGSize(width: 74.0, height: 74.0), boundingSize: CGSize(width: 74.0, height: 74.0), intrinsicInsets: UIEdgeInsets(), emptyColor: messageTheme.mediaPlaceholderColor)
                                    let apply = iconNode.asyncLayout()(arguments)
                                    apply()
                                }
                                // Without bubbles the preview is drawn for its row icon's size; back in bubbles, as above.
                                let compactThumbnailSize: CGSize? = isCompactThumbnail ? iconFrame.size : nil
                                if strongSelf.drawnCompactThumbnailSize != compactThumbnailSize {
                                    strongSelf.drawnCompactThumbnailSize = compactThumbnailSize
                                    let imageSize = compactThumbnailSize ?? CGSize(width: 74.0, height: 74.0)
                                    let imageArguments = TransformImageArguments(corners: ImageCorners(radius: compactThumbnailSize != nil ? chatMessageBubblelessFileThumbnailCornerRadius : 8.0), imageSize: imageSize, boundingSize: imageSize, intrinsicInsets: UIEdgeInsets(), emptyColor: messageTheme.mediaPlaceholderColor)
                                    let iconLayout = iconNode.asyncLayout()
                                    if isNewIconNode {
                                        // Nothing is drawn yet, so this only sets the size the signal below draws for.
                                        iconLayout(imageArguments)()
                                    } else {
                                        // A drawn preview is drawn again for its new size, which runs its transform:
                                        // off the main queue, as a layout pass would.
                                        let redrawDisposable: MetaDisposable
                                        if let current = strongSelf.compactThumbnailRedrawDisposable {
                                            redrawDisposable = current
                                        } else {
                                            redrawDisposable = MetaDisposable()
                                            strongSelf.compactThumbnailRedrawDisposable = redrawDisposable
                                        }
                                        redrawDisposable.set((Signal<() -> Void, NoError> { subscriber in
                                            subscriber.putNext(iconLayout(imageArguments))
                                            subscriber.putCompletion()
                                            return EmptyDisposable
                                        }
                                        |> runOn(Queue.concurrentDefaultQueue())
                                        |> deliverOnMainQueue).startStrict(next: { apply in
                                            apply()
                                        }))
                                    }
                                }
                                if let updateImageSignal = updateImageSignal {
                                    iconNode.setSignal(updateImageSignal)
                                }
                                iconNode.frame = iconFrame
                            } else if let iconNode = strongSelf.iconNode {
                                iconNode.removeFromSupernode()
                                strongSelf.iconNode = nil
                            }
                            
                            if let streamingStatusNode = strongSelf.streamingStatusNode {
                                streamingStatusNode.frame = streamingCacheStatusFrame
                            }
                            
                            if var updatedStatusSignal = updatedStatusSignal {
                                if strongSelf.file?.isInstantVideo == true {
                                    updatedStatusSignal = updatedStatusSignal
                                    |> mapToThrottled { next -> Signal<(FileMediaResourceStatus, EngineMediaResourceStatus?), NoError> in
                                        return .single(next) |> then(.complete() |> delay(0.1, queue: Queue.concurrentDefaultQueue()))
                                    }
                                }
                                strongSelf.statusDisposable.set((updatedStatusSignal |> deliverOnMainQueue).startStrict(next: { [weak strongSelf] status, actualFetchStatus in
                                    displayLinkDispatcher.dispatch {
                                        if let strongSelf = strongSelf {
                                            let firstTime = strongSelf.resourceStatus == nil
                                            strongSelf.resourceStatus = status
                                            strongSelf.actualFetchStatus = actualFetchStatus
                                            strongSelf.updateStatus(animated: !synchronousLoads || !firstTime)
                                        }
                                    }
                                }))
                            }
                            
                            if let updatedAudioLevelEventsSignal = updatedAudioLevelEventsSignal {
                                strongSelf.audioLevelEventsDisposable.set((updatedAudioLevelEventsSignal
                                |> deliverOnMainQueue).startStrict(next: { value in
                                    guard let strongSelf = self else {
                                        return
                                    }
                                    strongSelf.inputAudioLevel = CGFloat(value)
                                    strongSelf.playbackAudioLevelNode?.updateLevel(CGFloat(value))
                                }))
                            }
                            
                            if let updatedPlaybackStatusSignal = updatedPlaybackStatusSignal {
                                strongSelf.playbackStatus.set(updatedPlaybackStatusSignal)
                                strongSelf.playbackStatusDisposable.set((updatedPlaybackStatusSignal |> deliverOnMainQueue).startStrict(next: { [weak strongSelf] status in
                                    displayLinkDispatcher.dispatch {
                                        if let strongSelf = strongSelf {
                                            strongSelf.playerStatus = status
                                        }
                                    }
                                }))
                            }
                                                        
                            strongSelf.statusNode?.displaysAsynchronously = !arguments.presentationData.isPreview
                            strongSelf.statusNode?.frame = CGRect(origin: CGPoint(), size: progressFrame.size)

                            strongSelf.statusContainerNode.frame = progressFrame
                            strongSelf.statusContainerNode.contentRect = CGRect(origin: CGPoint(), size: progressFrame.size)
                            strongSelf.statusContainerNode.contentNode.frame = CGRect(origin: CGPoint(), size: progressFrame.size)

                            strongSelf.playbackAudioLevelNode?.frame = progressFrame.insetBy(dx: -12.0, dy: -12.0)
                            strongSelf.progressFrame = progressFrame
                            strongSelf.streamingCacheStatusFrame = streamingCacheStatusFrame
                            strongSelf.fileIconImage = fileIconImage
                            strongSelf.viewOnceIconImage = viewOnceIconImage
                            
                            if let updatedFetchControls = updatedFetchControls {
                                let _ = strongSelf.fetchControls.swap(updatedFetchControls)
                                if arguments.automaticDownload {
                                    updatedFetchControls.fetch(false)
                                }
                            }
                            
                            let isAnimated = !synchronousLoads
                            let transition: ContainedViewLayoutTransition = isAnimated ? .animated(duration: 0.2, curve: .spring) : .immediate
                            if let selection = arguments.messageSelection {
                                if let streamingStatusNode = strongSelf.streamingStatusNode {
                                    transition.updateAlpha(node: streamingStatusNode, alpha: 0.0)
                                    transition.updateTransformScale(node: streamingStatusNode, scale: 0.2)
                                }
                                let selectionFrame = CGRect(origin: CGPoint(), size: fittedLayoutSize)
                                if let selectionNode = strongSelf.selectionNode {
                                    selectionNode.frame = selectionFrame
                                    selectionNode.updateSelected(selection, animated: isAnimated)
                                } else {
                                    let type: FileMessageSelectionNode.NodeType
                                    if arguments.file.isVoice {
                                        type = .voice
                                    } else if arguments.file.isMusic || arguments.file.previewRepresentations.isEmpty {
                                        type = .file
                                    } else {
                                        type = .media
                                    }
                                    let selectionNode = FileMessageSelectionNode(theme: arguments.presentationData.theme.theme, incoming: arguments.incoming, type: type, toggle: { [weak self] value in
                                        self?.toggleSelection(value)
                                    })
                                    strongSelf.selectionNode = selectionNode
                                    strongSelf.addSubnode(selectionNode)
                                    selectionNode.frame = selectionFrame
                                    selectionNode.updateSelected(selection, animated: false)
                                    if isAnimated {
                                        selectionNode.animateIn()
                                    }
                                }
                            } else {
                                if let streamingStatusNode = strongSelf.streamingStatusNode {
                                    transition.updateAlpha(node: streamingStatusNode, alpha: 1.0)
                                    transition.updateTransformScale(node: streamingStatusNode, scale: 1.0)
                                }
                                if let selectionNode = strongSelf.selectionNode {
                                    strongSelf.selectionNode = nil
                                    if isAnimated {
                                        selectionNode.animateOut(completion: { [weak selectionNode] in
                                            selectionNode?.removeFromSupernode()
                                        })
                                    } else {
                                        selectionNode.removeFromSupernode()
                                    }
                                }
                            }
                            
                            strongSelf.updateStatus(animated: isAnimated)
                            
                            if let forwardInfo = arguments.message.forwardInfo, forwardInfo.flags.contains(.isImported) {
                                strongSelf.dateAndStatusNode.pressed = {
                                    guard let strongSelf = self else {
                                        return
                                    }
                                    strongSelf.displayImportedTooltip(strongSelf.dateAndStatusNode)
                                }
                            } else {
                                strongSelf.dateAndStatusNode.pressed = nil
                            }
                            
                            strongSelf.updateIsTranslating(isTranslating)

                            strongSelf.wordHighlight = wordHighlight
                            strongSelf.wordHighlightPosition = nil
                            strongSelf.updateWordHighlight()
                        }
                    })
                })
            })
        }
    }
    
    private func updateIsTranslating(_ isTranslating: Bool) {
        guard let arguments = self.arguments else {
            return
        }
        var rects: [[CGRect]] = []
        let titleRects = (self.textNode.rangeRects(in: NSRange(location: 0, length: self.textNode.cachedLayout?.attributedString?.length ?? 0))?.rects ?? []).map { self.textNode.view.convert($0, to: self.textContentNode.view) }
        rects.append(titleRects)
        
        if isTranslating, !rects.isEmpty {
            if self.shimmeringNodes.isEmpty {
                let color: UIColor
                let isIncoming = arguments.message.effectivelyIncoming(arguments.context.account.peerId)
                if arguments.presentationData.theme.theme.overallDarkAppearance {
                    color = isIncoming ? arguments.presentationData.theme.theme.chat.message.incoming.primaryTextColor.withAlphaComponent(0.1) : arguments.presentationData.theme.theme.chat.message.outgoing.primaryTextColor.withAlphaComponent(0.1)
                } else {
                    color = isIncoming ? arguments.presentationData.theme.theme.chat.message.incoming.accentTextColor.withAlphaComponent(0.1) : arguments.presentationData.theme.theme.chat.message.outgoing.secondaryTextColor.withAlphaComponent(0.1)
                }
                for rects in rects {
                    let shimmeringNode = ShimmeringLinkNode(color: color)
                    shimmeringNode.updateRects(rects)
                    shimmeringNode.frame = self.bounds
                    shimmeringNode.updateLayout(self.bounds.size)
                    shimmeringNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                    self.shimmeringNodes.append(shimmeringNode)
                    self.textContentNode.insertSubnode(shimmeringNode, belowSubnode: self.textNode)
                }
            }
        } else if !self.shimmeringNodes.isEmpty {
            let shimmeringNodes = self.shimmeringNodes
            self.shimmeringNodes = []
            
            for shimmeringNode in shimmeringNodes {
                shimmeringNode.alpha = 0.0
                shimmeringNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, completion: { [weak shimmeringNode] _ in
                    shimmeringNode?.removeFromSupernode()
                })
            }
        }
    }
    
    private func updateStatus(animated: Bool) {
        guard let resourceStatus = self.resourceStatus else {
            return
        }
        guard let message = self.message else {
            return
        }
        guard let context = self.context else {
            return
        }
        guard let presentationData = self.presentationData else {
            return
        }
        guard let progressFrame = self.progressFrame, let streamingCacheStatusFrame = self.streamingCacheStatusFrame else {
            return
        }
        guard let file = self.file else {
            return
        }
        guard let arguments = self.arguments else {
            return
        }
        
        var animated = animated
        if DeviceProximityManager.shared().currentValue() {
            animated = false
        }
        
        let incoming = message.effectivelyIncoming(context.account.peerId)
        let messageTheme = incoming ? presentationData.theme.theme.chat.message.incoming : presentationData.theme.theme.chat.message.outgoing
        
        var isAudio = false
        var isVoice = false
        var audioDuration: Int32?
        for attribute in file.attributes {
            if case let .Video(duration, _, flags, _, _, _, _) = attribute, flags.contains(.instantRoundVideo) {
                isAudio = true
                isVoice = true
                audioDuration = Int32(duration)
            } else if case let .Audio(voice, duration, _, _, _) = attribute {
                isAudio = true
                if voice {
                    isVoice = true
                    audioDuration = Int32(duration)
                }
            }
        }
        let isViewOnceMessage = isVoice && message.minAutoremoveOrClearTimeout == viewOnceTimeout
        
        var state: SemanticStatusNodeState
        var streamingState: SemanticStatusNodeState = .none
        
        let isSending = message.flags.isSending
        
        var downloadingStrings: (String, String, UIFont)?
        
        var playbackState: (position: Double, duration: Double, generationTimestamp: Double) = (0.0, 0.0, 0.0)
        if !isAudio {
            var fetchStatus: EngineMediaResourceStatus?
            if let actualFetchStatus = self.actualFetchStatus, message.forwardInfo != nil {
                fetchStatus = actualFetchStatus
            } else if case let .fetchStatus(status) = resourceStatus.mediaStatus {
                fetchStatus = status._asStatus()
            }

            if let fetchStatus = fetchStatus {
                switch fetchStatus {
                    case let .Fetching(_, progress):
                        if let size = file.size, size > 0 && size != .max {
                            let progress = max(0.0, min(1.0, progress))
                            let compactString = dataSizeString(Int(Float(size) * progress), forceDecimal: true, formatting: DataSizeStringFormatting(chatPresentationData: presentationData))
                            let descriptionFont = Font.with(size: floor(presentationData.fontSize.baseDisplaySize * 13.0 / 17.0), design: .regular, weight: .regular, traits: [.monospacedNumbers])
                            downloadingStrings = ("\(compactString) / \(dataSizeString(size, forceDecimal: true, formatting: DataSizeStringFormatting(chatPresentationData: presentationData)))", compactString, descriptionFont)
                        }
                    default:
                        break
                }
            }
        } else if isVoice {
            if let playerStatus = self.playerStatus {
                var playerPosition: Double?
                var playerDuration: Double = 0.0
                if !playerStatus.generationTimestamp.isZero, case .playing = playerStatus.status {
                    playerPosition = playerStatus.timestamp + (CACurrentMediaTime() - playerStatus.generationTimestamp)
                } else {
                    playerPosition = playerStatus.timestamp
                }
                playerDuration = playerStatus.duration
                
                let effectiveDuration = playerDuration > 0 ? playerDuration : Double(audioDuration ?? 0)
                
                let durationString = stringForDuration(Int32(effectiveDuration), position: playerPosition.flatMap { Int32($0) })
                let durationFont = Font.regular(floor(presentationData.fontSize.baseDisplaySize * 11.0 / 17.0))
                downloadingStrings = (durationString, durationString, durationFont)
                
                playbackState = (playerStatus.timestamp, playerDuration, playerStatus.generationTimestamp)
            }
        }
        
        if let updatingMedia = arguments.attributes.updatingMedia, case .update = updatingMedia.media {
            let adjustedProgress = max(CGFloat(updatingMedia.progress), 0.027)
            state = .progress(value: CGFloat(adjustedProgress), cancelEnabled: true, appearance: nil, animateRotation: true)
        } else {
            switch resourceStatus.mediaStatus {
            case var .fetchStatus(fetchStatus):
                if self.message?.forwardInfo != nil {
                    fetchStatus = resourceStatus.fetchStatus
                }
                (self.waveformView?.componentView as? AudioWaveformComponent.View)?.enableScrubbing = false
                
                switch fetchStatus {
                case let .Fetching(_, progress):
                    let adjustedProgress = max(progress, 0.027)
                    var wasCheck = false
                    if let statusNode = self.statusNode, case .check = statusNode.state {
                        wasCheck = true
                    }
                    
                    if isAudio && !isVoice && !isSending {
                        state = .play
                    } else {
                        if message.groupingKey != nil, adjustedProgress.isEqual(to: 1.0), (message.flags.contains(.Unsent) || wasCheck) {
                            state = .check(appearance: nil)
                        } else {
                            state = .progress(value: CGFloat(adjustedProgress), cancelEnabled: true, appearance: nil, animateRotation: true)
                        }
                    }
                case .Local:
                    if isAudio  {
                        state = .play
                    } else if let fileIconImage = self.fileIconImage {
                        state = .customIcon(fileIconImage)
                    } else {
                        state = .none
                    }
                case .Remote, .Paused:
                    if isAudio && !isVoice {
                        state = .play
                    } else {
                        state = .download
                    }
                }
            case let .playbackStatus(playbackStatus):
                (self.waveformView?.componentView as? AudioWaveformComponent.View)?.enableScrubbing = !isViewOnceMessage
                
                if isViewOnceMessage && playbackStatus == .playing {
                    state = .secretTimeout(position: playbackState.position, duration: playbackState.duration, generationTimestamp: playbackState.generationTimestamp, appearance: .init(inset: 1.0 + UIScreenPixel, lineWidth: 2.0 - UIScreenPixel))
                    if incoming {
                        self.consumableContentNode.isHidden = true
                    }
                } else {
                    switch playbackStatus {
                    case .playing:
                        state = .pause
                    case .paused:
                        state = .play
                    }
                }
            }
        }
        
        if isViewOnceMessage, let viewOnceIconImage = self.viewOnceIconImage, state == .play {
            streamingState = .customIcon(viewOnceIconImage)
        } else {
            if isAudio && !isVoice && !isSending && state != .pause {
                switch resourceStatus.fetchStatus {
                case let .Fetching(_, progress):
                    let adjustedProgress = max(progress, 0.027)
                    streamingState = .progress(value: CGFloat(adjustedProgress), cancelEnabled: true, appearance: .init(inset: 1.0, lineWidth: 2.0), animateRotation: true)
                case .Local:
                    streamingState = .none
                case .Remote, .Paused:
                    streamingState = .download
                }
            } else {
                streamingState = .none
            }
        }
        
        if isSending {
            streamingState = .none
            
            if case .progress = state {
            } else if case .check = state {
            } else {
                let adjustedProgress: CGFloat = 0.027
                state = .progress(value: CGFloat(adjustedProgress), cancelEnabled: true, appearance: .init(inset: 1.0, lineWidth: 2.0), animateRotation: true)
            }
        }
        
        var backgroundNodeColor: UIColor
        let foregroundNodeColor: UIColor
        var statusGlassTint: UIColor?
        if self.iconNode != nil {
            backgroundNodeColor = presentationData.theme.theme.chat.message.mediaOverlayControlColors.fillColor
            foregroundNodeColor = .white
        } else {
            backgroundNodeColor = arguments.customTintColor ?? messageTheme.mediaActiveControlColor
            if incoming && messageTheme.mediaActiveControlColor.rgb != 0xffffff {
                foregroundNodeColor = .white
            } else if arguments.bubbleStyle.isBubbleless {
                // Without bubbles a cut-out glyph would show no bubble through it: it takes the page's colour.
                foregroundNodeColor = bubblelessPageColor(presentationData.theme.theme)
            } else {
                foregroundNodeColor = .clear
            }
            if incoming && arguments.bubbleStyle.isBubbleless && arguments.customTintColor == nil {
                statusGlassTint = backgroundNodeColor
                backgroundNodeColor = .clear
            }
        }

        if state != .none && self.statusNode == nil {
            var image: Signal<(TransformImageArguments) -> DrawingContext?, NoError>? = nil
                        
            if file.isMusic || file.isInstantVideo {
                if file.fileName?.lowercased().hasSuffix(".ogg") == true {
                } else {
                    var title: String?
                    var performer: String?
                    
                    for attribute in file.attributes {
                        if case let .Audio(_, _, titleValue, performerValue, _) = attribute {
                            title = titleValue
                            performer = performerValue
                            break
                        }
                    }
                    
                    image = playerAlbumArt(engine: context.engine, fileReference: .message(message: MessageReference(message), media: file), albumArt: .init(thumbnailResource: ExternalMusicAlbumArtResource(file: .message(message: MessageReference(message), media: file), title: title ?? "", performer: performer ?? "", isThumbnail: true), fullSizeResource: ExternalMusicAlbumArtResource(file: .message(message: MessageReference(message), media: file), title: title ?? "", performer: performer ?? "", isThumbnail: false)), thumbnail: true, overlayColor: UIColor(white: 0.0, alpha: 0.3), drawPlaceholderWhenEmpty: false, attemptSynchronously: !animated)
                }
            }
            let statusNode = SemanticStatusNode(backgroundNodeColor: backgroundNodeColor, foregroundNodeColor: foregroundNodeColor, image: image, overlayForegroundNodeColor: presentationData.theme.theme.chat.message.mediaOverlayControlColors.foregroundColor)
            if presentationData.isPreview {
                statusNode.displaysAsynchronously = false
            }
            self.statusNode = statusNode

            self.statusContainerNode.contentNode.insertSubnode(statusNode, at: 0)
            self.statusContainerNode.frame = progressFrame
            self.statusContainerNode.contentRect = CGRect(origin: CGPoint(), size: progressFrame.size)
            self.statusContainerNode.contentNode.frame = CGRect(origin: CGPoint(), size: progressFrame.size)
            statusNode.frame = CGRect(origin: CGPoint(), size: progressFrame.size)
        } else if let statusNode = self.statusNode {
            statusNode.backgroundNodeColor = backgroundNodeColor
            // The glyph's colour follows the bubble mode (above); written only when it changes.
            if statusNode.foregroundNodeColor != foregroundNodeColor {
                statusNode.foregroundNodeColor = foregroundNodeColor
            }
        }
        
        if let statusGlassTint, let statusNode = self.statusNode {
            let glassView: StaticGlassBackgroundView
            if let current = self.statusGlassView {
                glassView = current
            } else {
                glassView = StaticGlassBackgroundView()
                glassView.isUserInteractionEnabled = false
                self.statusGlassView = glassView
                if animated {
                    glassView.layer.animateScale(from: 0.1, to: 1.0, duration: 0.2)
                }
            }
            // Under the glyph, also when the control is made anew.
            self.statusContainerNode.contentNode.view.insertSubview(glassView, belowSubview: statusNode.view)
            let glassFrame = CGRect(origin: CGPoint(), size: progressFrame.size)
            glassView.frame = glassFrame
            glassView.update(size: glassFrame.size, cornerRadius: glassFrame.height * 0.5, isDark: presentationData.theme.theme.overallDarkAppearance, tint: .color(statusGlassTint))
        } else if let glassView = self.statusGlassView {
            self.statusGlassView = nil
            if animated {
                glassView.layer.animateScale(from: 1.0, to: 0.1, duration: 0.2, removeOnCompletion: false)
                glassView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak glassView] _ in
                    glassView?.removeFromSuperview()
                })
            } else {
                glassView.removeFromSuperview()
            }
        }
        
        let effectsEnabled = self.context?.sharedContext.energyUsageSettings.fullTranslucency ?? true
        var showBlobs = false
        if case .pause = state {
            showBlobs = true
        } else if case .secretTimeout = state {
            showBlobs = true
        }
        if showBlobs, isVoice, self.playbackAudioLevelNode == nil, effectsEnabled {
            let blobFrame = progressFrame.insetBy(dx: -12.0, dy: -12.0)
            let playbackAudioLevelNode = VoiceBlobNode(
                maxLevel: 0.3,
                smallBlobRange: (0, 0),
                mediumBlobRange: (0.7, 0.8),
                bigBlobRange: (0.8, 0.9)
            )
            playbackAudioLevelNode.isUserInteractionEnabled = false
            playbackAudioLevelNode.frame = blobFrame
            self.playbackAudioLevelNode = playbackAudioLevelNode
            self.insertSubnode(playbackAudioLevelNode, belowSubnode: self.statusContainerNode)
            
            let maskRect = CGRect(origin: .zero, size: blobFrame.size)
            let playbackMaskLayer = CAShapeLayer()
            playbackMaskLayer.frame = maskRect
            playbackMaskLayer.fillRule = .evenOdd
            let maskPath = UIBezierPath()
            maskPath.append(UIBezierPath(roundedRect: maskRect.insetBy(dx: 12, dy: 12), cornerRadius: 22))
            maskPath.append(UIBezierPath(rect: maskRect))
            playbackMaskLayer.path = maskPath.cgPath
            playbackAudioLevelNode.layer.mask = playbackMaskLayer
        }
        self.playbackAudioLevelNode?.setColor(arguments.customTintColor ?? messageTheme.mediaActiveControlColor)
        
        if streamingState != .none && self.streamingStatusNode == nil {
            let streamingStatusNode = SemanticStatusNode(backgroundNodeColor: backgroundNodeColor, foregroundNodeColor: foregroundNodeColor)
            self.streamingStatusNode = streamingStatusNode
            streamingStatusNode.frame = streamingCacheStatusFrame
            self.addSubnode(streamingStatusNode)
            
            if isViewOnceMessage {
                streamingStatusNode.layer.animateScale(from: 0.1, to: 1.0, duration: 0.2, timingFunction: CAMediaTimingFunctionName.linear.rawValue)
                streamingStatusNode.layer.animateAlpha(from: 0.1, to: 1.0, duration: 0.2, timingFunction: CAMediaTimingFunctionName.linear.rawValue)
            }
        } else if let streamingStatusNode = self.streamingStatusNode {
            streamingStatusNode.backgroundNodeColor = backgroundNodeColor
            if streamingStatusNode.foregroundNodeColor != foregroundNodeColor {
                streamingStatusNode.foregroundNodeColor = foregroundNodeColor
            }
        }
        
        if let statusNode = self.statusNode {
            if state == .none {
                self.statusNode = nil
                if animated {
                    statusNode.layer.animateScale(from: 1.0, to: 0.1, duration: 0.2, removeOnCompletion: false)
                    statusNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false)
                }
            }
            statusNode.transitionToState(state, animated: animated, synchronous: presentationData.theme.theme.preview, completion: { [weak statusNode] in
                if state == .none {
                    statusNode?.removeFromSupernode()
                }
            })
            
            if showBlobs {
                self.playbackAudioLevelNode?.startAnimating()
            } else {
                self.playbackAudioLevelNode?.stopAnimating()
            }
        }
        
        if let streamingStatusNode = self.streamingStatusNode {
            if streamingState == .none {
                self.streamingStatusNode = nil
                if isViewOnceMessage {
                    streamingStatusNode.layer.animateScale(from: 1.0, to: 0.1, duration: 0.2, timingFunction: CAMediaTimingFunctionName.linear.rawValue, removeOnCompletion: false)
                }
                streamingStatusNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, timingFunction: CAMediaTimingFunctionName.linear.rawValue, removeOnCompletion: false, completion: { [weak streamingStatusNode] _ in
                    if streamingState == .none {
                        streamingStatusNode?.removeFromSupernode()
                    }
                })
            } else {
                streamingStatusNode.transitionToState(streamingState)
            }
        }
        
        var cutoutFrame = streamingCacheStatusFrame.insetBy(dx: -(1.0 + UIScreenPixel), dy: -(1.0 + UIScreenPixel)).offsetBy(dx: progressFrame.minX - 6.0, dy: progressFrame.minY)
        if file.isVoice {
            cutoutFrame.origin.y += 6.0
        }
        if arguments.bubbleStyle.isBubbleless {
            // In the status node's own coordinates, wherever the control sits (without bubbles, on the text column).
            cutoutFrame = streamingCacheStatusFrame.insetBy(dx: -(1.0 + UIScreenPixel), dy: -(1.0 + UIScreenPixel)).offsetBy(dx: -progressFrame.minX, dy: -progressFrame.minY)
        }
        
        if (streamingState == .none && self.selectionNode == nil) || presentationData.isPreview {
            self.statusNode?.setCutout(nil, animated: animated)
        } else if let statusNode = self.statusNode, (self.iconNode?.isHidden ?? true) {
            statusNode.setCutout(cutoutFrame, animated: true)
        }
        
        var displayingCountdown = false
        if let (expandedString, compactString, font) = downloadingStrings {
            self.fetchingTextNode.attributedText = NSAttributedString(string: expandedString, font: font, textColor: messageTheme.fileDurationColor)
            self.fetchingCompactTextNode.attributedText = NSAttributedString(string: compactString, font: font, textColor: messageTheme.fileDurationColor)
            
            if isViewOnceMessage {
                var segments: [AnimatedCountLabelNode.Segment] = []
                var textCount = 0
                for char in expandedString {
                    if let intValue = Int(String(char)) {
                        segments.append(.number(intValue, NSAttributedString(string: String(char), font: font, textColor: messageTheme.fileDurationColor)))
                    } else {
                        segments.append(.text(textCount, NSAttributedString(string: String(char), font: font, textColor: messageTheme.fileDurationColor)))
                        textCount += 1
                    }
                }
                if self.countNode.supernode == nil {
                    self.addSubnode(self.countNode)
                }
                self.countNode.segments = segments
                displayingCountdown = true
            } else if self.countNode.supernode != nil {
                self.countNode.removeFromSupernode()
            }
        } else {
            self.fetchingTextNode.attributedText = nil
            self.fetchingCompactTextNode.attributedText = nil
        }
        
        // Past the date's limit the full text would run under the date: the compact form ("5,2 MB") shows instead.
        let maxFetchingStatusWidths = chatMessageFileProgressTextWidths(statusWidth: max(self.titleNode.frame.width, self.descriptionMeasuringNode.frame.width) + 2.0, dateLimit: self.fetchingTextMaxWidth)
        let fetchingInfo = self.fetchingTextNode.updateLayoutInfo(CGSize(width: maxFetchingStatusWidths.full, height: CGFloat.greatestFiniteMagnitude))
        let fetchingCompactSize = self.fetchingCompactTextNode.updateLayout(CGSize(width: maxFetchingStatusWidths.compact, height: CGFloat.greatestFiniteMagnitude))
        let countSize = self.countNode.updateLayout(size: CGSize(width: maxFetchingStatusWidths.compact, height: CGFloat.greatestFiniteMagnitude), animated: true)
        
        if displayingCountdown {
            self.fetchingTextNode.isHidden = true
            self.fetchingCompactTextNode.isHidden = true
            self.descriptionNode.isHidden = true
        } else {
            if downloadingStrings != nil {
                self.descriptionNode.isHidden = true
                if fetchingInfo.truncated {
                    self.fetchingTextNode.isHidden = true
                    self.fetchingCompactTextNode.isHidden = false
                } else {
                    self.fetchingTextNode.isHidden = false
                    self.fetchingCompactTextNode.isHidden = true
                }
            } else {
                self.descriptionNode.isHidden = false
                self.fetchingTextNode.isHidden = true
                self.fetchingCompactTextNode.isHidden = true
            }
        }
        
        self.fetchingTextNode.frame = CGRect(origin: self.descriptionNode.frame.origin, size: fetchingInfo.size)
        self.fetchingCompactTextNode.frame = CGRect(origin: self.descriptionNode.frame.origin, size: fetchingCompactSize)
        self.countNode.frame = CGRect(origin: self.descriptionNode.frame.origin, size: countSize)
    }
    
    public typealias Apply = (Bool, ListViewItemUpdateAnimation, ListViewItemApply?) -> ChatMessageInteractiveFileNode
    public typealias FinalizeLayout = (CGFloat) -> (CGSize, Apply)
    public typealias ContinueLayout = (CGSize) -> (CGFloat, FinalizeLayout)
    public typealias AsyncLayout = (Arguments) -> (CGFloat, ContinueLayout)
    public static func asyncLayout(_ node: ChatMessageInteractiveFileNode?) -> AsyncLayout {
        let currentAsyncLayout = node?.asyncLayout()
        
        return { arguments in
            var fileNode: ChatMessageInteractiveFileNode
            var fileLayout: (Arguments) -> (CGFloat, (CGSize) -> (CGFloat, (CGFloat) -> (CGSize, (Bool, ListViewItemUpdateAnimation, ListViewItemApply?) -> Void)))
            
            if let node = node, let currentAsyncLayout = currentAsyncLayout {
                fileNode = node
                fileLayout = currentAsyncLayout
            } else {
                fileNode = ChatMessageInteractiveFileNode()
                fileLayout = fileNode.asyncLayout()
            }
            
            let (initialWidth, continueLayout) = fileLayout(arguments)
            
            return (initialWidth, { constrainedSize in
                let (finalWidth, finalLayout) = continueLayout(constrainedSize)
                
                return (finalWidth, { boundingWidth in
                    let (finalSize, apply) = finalLayout(boundingWidth)
                    
                    return (finalSize, { synchronousLoads, animation, applyInfo in
                        apply(synchronousLoads, animation, applyInfo)
                        return fileNode
                    })
                })
            })
        }
    }
    
    public func willUpdateIsExtractedToContextPreview(_ value: Bool) {
        if !value {
            if let textSelectionNode = self.textSelectionNode {
                self.textSelectionNode = nil
                textSelectionNode.highlightAreaNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false)
                textSelectionNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak textSelectionNode] _ in
                    textSelectionNode?.highlightAreaNode.removeFromSupernode()
                    textSelectionNode?.removeFromSupernode()
                })
    self.removeTextSelectionKnobSurface()
            }
        }
    }
    
    public func updateIsExtractedToContextPreview(_ value: Bool) {
        if value {
            // Not on a preview: its last line is faded, and past it there is text no one sees. The message's Copy has it all.
            if self.textSelectionNode == nil, self.transcriptionPreview == nil, self.textClippingNode.supernode != nil, let item = self.arguments, !item.associatedData.isCopyProtectionEnabled && !item.message.isCopyProtected(), let rootNode = item.controllerInteraction.chatControllerNode() {
                let selectionColor: UIColor
                let knobColor: UIColor
                if item.message.effectivelyIncoming(item.context.account.peerId) {
                    selectionColor = item.presentationData.theme.theme.chat.message.incoming.textSelectionColor
                    knobColor = item.presentationData.theme.theme.chat.message.incoming.textSelectionKnobColor
                } else {
                    selectionColor = item.presentationData.theme.theme.chat.message.outgoing.textSelectionColor
                    knobColor = item.presentationData.theme.theme.chat.message.outgoing.textSelectionKnobColor
                }
                
                let textSelectionKnobSurface = UIView()
                textSelectionKnobSurface.isUserInteractionEnabled = false
                self.textSelectionKnobSurface = textSelectionKnobSurface
                let textSelectionNode = TextSelectionNode(theme: TextSelectionTheme(selection: selectionColor, knob: knobColor, isDark: item.presentationData.theme.theme.overallDarkAppearance), strings: item.presentationData.strings, textNodeOrView: .node(self.textNode), updateIsActive: { [weak self] value in
                    self?.updateIsTextSelectionActive?(value)
                }, present: { [weak self] c, a in
                    self?.arguments?.controllerInteraction.presentGlobalOverlayController(c, a)
                }, rootView: { [weak rootNode] in
                    return rootNode?.view
                }, externalKnobSurface: textSelectionKnobSurface, performAction: { [weak self] text, action in
                    guard let strongSelf = self, let item = strongSelf.arguments else {
                        return
                    }
                    item.controllerInteraction.performTextSelectionAction(item.message, true, text, nil, action)
                })
                textSelectionNode.enableQuote = false
                self.textSelectionNode = textSelectionNode
                self.textContentNode.addSubnode(textSelectionNode)
                self.textContentNode.insertSubnode(textSelectionNode.highlightAreaNode, belowSubnode: self.textNode)
                textSelectionNode.frame = self.textNode.frame
                textSelectionNode.highlightAreaNode.frame = self.textNode.frame
                // Above everything in this node, the clipping node included.
                self.view.addSubview(textSelectionKnobSurface)
                self.updateTextSelectionKnobSurfaceFrame()
            }
        } else {
            if let textSelectionNode = self.textSelectionNode {
                self.textSelectionNode = nil
                self.updateIsTextSelectionActive?(false)
                textSelectionNode.highlightAreaNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false)
                textSelectionNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak textSelectionNode] _ in
                    textSelectionNode?.highlightAreaNode.removeFromSupernode()
                    textSelectionNode?.removeFromSupernode()
                })
    self.removeTextSelectionKnobSurface()
            }
        }
    }
    
    /// Over the selection node, in this node's coordinates: the knobs are laid out in the selection node's.
    private func updateTextSelectionKnobSurfaceFrame() {
        guard let textSelectionKnobSurface = self.textSelectionKnobSurface, let textSelectionNode = self.textSelectionNode else {
            return
        }
        textSelectionKnobSurface.frame = self.textContentNode.view.convert(textSelectionNode.frame, to: self.view)
    }

    private func removeTextSelectionKnobSurface() {
        guard let textSelectionKnobSurface = self.textSelectionKnobSurface else {
            return
        }
        self.textSelectionKnobSurface = nil
        textSelectionKnobSurface.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak textSelectionKnobSurface] _ in
            textSelectionKnobSurface?.removeFromSuperview()
        })
    }

    public func transitionNode(media: EngineRawMedia) -> (ASDisplayNode, CGRect, () -> (UIView?, UIView?))? {
        if let iconNode = self.iconNode, let file = self.file, file.isEqual(to: media) {
            return (iconNode, iconNode.bounds, { [weak iconNode] in
                return (iconNode?.view.snapshotContentTree(unhide: true), nil)
            })
        } else {
            return nil
        }
    }
    
    public func updateHiddenMedia(_ media: [EngineRawMedia]?) -> Bool {
        var isHidden = false
        if let file = self.file, let media = media {
            for m in media {
                if file.isEqual(to: m) {
                    isHidden = true
                    break
                }
            }
        }
        self.iconNode?.isHidden = isHidden
        return isHidden
    }
    
    private func ensureHasTimer() {
        if self.playerUpdateTimer == nil {
            let timer = SwiftSignalKit.Timer(timeout: 0.5, repeat: true, completion: { [weak self] in
                self?.updateStatus(animated: true)
            }, queue: Queue.mainQueue())
            self.playerUpdateTimer = timer
            timer.start()
        }
    }
    
    private func stopTimer() {
        self.playerUpdateTimer?.invalidate()
        self.playerUpdateTimer = nil
    }

    /// While the message plays with its transcription shown: the word being said in the accent color with a tint behind
    /// it, earlier words as usual, later ones dimmed. Otherwise the plain text. Recolors only the text node, and only
    /// when the word changes.
    private func updateWordHighlight() {
        guard let highlight = self.wordHighlight, case .expanded = self.audioTranscriptionState, let status = self.playerStatus, case .playing = status.status, let words = highlight.words.value else {
            self.wordHighlightTimer?.invalidate()
            self.wordHighlightTimer = nil
            self.wordTintView?.update(rects: [], color: .clear, animated: true)
            if self.wordHighlightPosition != nil {
                self.wordHighlightPosition = nil
                if let highlight = self.wordHighlight {
                    self.applyWordHighlight(highlight, ranges: [], position: nil)
                }
            }
            return
        }
        if self.wordHighlightTimer == nil {
            let timer = SwiftSignalKit.Timer(timeout: 1.0 / 30.0, repeat: true, completion: { [weak self] in
                self?.updateWordHighlight()
            }, queue: Queue.mainQueue())
            self.wordHighlightTimer = timer
            timer.start()
        }
        let time = status.timestamp + (CACurrentMediaTime() - status.generationTimestamp) * status.baseRate
        let position = words.timings.position(at: time)
        if let current = self.wordHighlightPosition, current == position {
            return
        }
        self.wordHighlightPosition = position
        self.applyWordHighlight(highlight, ranges: words.ranges, position: position)
    }

    private func applyWordHighlight(_ highlight: WordHighlight, ranges: [NSRange], position: (current: Int?, spoken: Int)?) {
        let string = NSMutableAttributedString(string: highlight.string, font: highlight.font, textColor: highlight.color)
        if let position {
            let length = (highlight.string as NSString).length
            // Everything after the last word said is still to come.
            let reached = position.current.map { $0 + 1 } ?? position.spoken
            let dimFrom = reached > 0 && reached <= ranges.count ? ranges[reached - 1].upperBound : (reached == 0 ? 0 : length)
            if dimFrom < length {
                string.addAttribute(.foregroundColor, value: highlight.dimmedColor, range: NSRange(location: dimFrom, length: length - dimFrom))
            }
            if let current = position.current, current < ranges.count {
                string.addAttribute(.foregroundColor, value: highlight.accentColor, range: ranges[current])
            }
        }
        let (layout, apply) = TextNode.asyncLayout(self.textNode)(transcriptionTextLayoutArguments(string: string, width: highlight.width, isPreview: highlight.isPreview))
        let _ = apply()

        if let tintColor = highlight.tintColor, let current = position?.current, current < ranges.count {
            let wordTintView: TranscriptionWordTintView
            if let current = self.wordTintView {
                wordTintView = current
            } else {
                wordTintView = TranscriptionWordTintView()
                self.wordTintView = wordTintView
                self.textContentNode.view.insertSubview(wordTintView, at: 0)
            }
            wordTintView.frame = self.textNode.frame
            wordTintView.update(rects: transcriptionWordTintRects(layout: layout, range: ranges[current]), color: tintColor, animated: true)
        } else {
            self.wordTintView?.update(rects: [], color: .clear, animated: true)
        }
    }
    
    override public func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if self.dateAndStatusNode.supernode != nil {
            if let result = self.dateAndStatusNode.hitTest(self.view.convert(point, to: self.dateAndStatusNode.view), with: event) {
                return result
            }
            if !self.dateAndStatusNode.frame.height.isZero {
                if self.dateAndStatusNode.frame.contains(point) {
                    return nil
                }
            }
        }
        if let audioTranscriptionButton = self.audioTranscriptionButton {
            if let result = audioTranscriptionButton.hitTest(self.view.convert(point, to: self.audioTranscriptionButton), with: event) {
                return result
            }
        }
        return super.hitTest(point, with: event)
    }
    
    public func hasTapAction(at point: CGPoint) -> Bool {
        if let _ = self.dateAndStatusNode.hitTest(self.view.convert(point, to: self.dateAndStatusNode.view), with: nil) {
            return true
        }
        return false
    }
    
    public func animateSent() {
        if let view = self.waveformView?.componentView as? AudioWaveformComponent.View {
            view.animateIn()
        }
    }
}


public final class FileMessageSelectionNode: ASDisplayNode {
    public enum NodeType {
        case media
        case file
        case voice
    }
    private let toggle: (Bool) -> Void
    
    private var selected = false
    private let checkNode: CheckNode
    private let type: NodeType
    
    public init(theme: PresentationTheme, incoming: Bool, type: NodeType, toggle: @escaping (Bool) -> Void) {
        self.type = type
        self.toggle = toggle
        self.checkNode = CheckNode(theme: type != .media ? CheckNodeTheme(backgroundColor: theme.list.itemCheckColors.fillColor, strokeColor: theme.list.itemCheckColors.foregroundColor, borderColor: incoming ? theme.chat.message.incoming.mediaPlaceholderColor : theme.chat.message.outgoing.mediaPlaceholderColor, overlayBorder: false, hasInset: false, hasShadow: false) : CheckNodeTheme(theme: theme, style: .overlay))
        self.checkNode.isUserInteractionEnabled = false
        
        super.init()
        
        self.addSubnode(self.checkNode)
    }
    
    override public func didLoad() {
        super.didLoad()
        
        self.view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapGesture(_:))))
    }
    
    public func animateIn() {
        self.checkNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.5, timingFunction: kCAMediaTimingFunctionSpring)
        self.checkNode.layer.animateScale(from: 0.2, to: 1.0, duration: 0.5, timingFunction: kCAMediaTimingFunctionSpring)
    }
    
    public func animateOut(completion: @escaping () -> Void) {
        self.checkNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, timingFunction: kCAMediaTimingFunctionSpring, removeOnCompletion: false)
        self.checkNode.layer.animateScale(from: 1.0, to: 0.2, duration: 0.3, timingFunction: kCAMediaTimingFunctionSpring, removeOnCompletion: false, completion: { _ in
            completion()
        })
    }
    
    public func updateSelected(_ selected: Bool, animated: Bool) {
        if self.selected != selected {
            self.selected = selected
            self.checkNode.setSelected(selected, animated: animated)
        }
    }
    
    @objc private func tapGesture(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state {
            self.toggle(!self.selected)
        }
    }
    
    override public func layout() {
        super.layout()
        
        let checkSize: CGSize
        let checkOrigin: CGPoint
        switch self.type {
            case .media:
                checkSize = CGSize(width: 28.0, height: 28.0)
                checkOrigin = CGPoint(x: 41.0, y: -3.0)
            case .file:
                checkSize = CGSize(width: 20.0, height: 20.0)
                checkOrigin = CGPoint(x: 29.0, y: 26.0)
            case .voice:
                checkSize = CGSize(width: 20.0, height: 20.0)
                checkOrigin = CGPoint(x: 29.0, y: 23.0)
        }
        self.checkNode.frame = CGRect(origin: checkOrigin, size: checkSize)
    }
}

private extension AudioTranscriptionButtonComponent.TranscriptionState {
    var tapExpansionState: TranscriptionTapExpansion.State {
        switch self {
        case .collapsed:
            return .collapsed
        case .inProgress:
            return .inProgress
        case .expanded:
            return .expanded
        case .locked:
            return .locked
        }
    }
}
