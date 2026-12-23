import Foundation
import UIKit
import Display
import SwiftSignalKit
import AccountContext
import TelegramPresentationData
import MediaEditor
import DrawingUI
import UndoUI
import ChatInputDictation
import StoryCaptionsModel

/// The captions object's life in an editor built on `MediaEditor` and `DrawingEntitiesView` (the story editor and the
/// chat media editor): whether "Captions" is offered, the pending object and the transcription that fills it, and the
/// phrase editor. The editor supplies its own canvas operations.
public final class MediaEditorCaptionsCoordinator {
    private let context: AccountContext
    private let mediaEditor: () -> MediaEditor?
    private let entitiesView: () -> DrawingEntitiesView?
    private let insertEntity: (DrawingCaptionsEntity) -> Void
    private let removeEntity: (DrawingCaptionsEntity) -> Void
    private let present: (ViewController) -> Void
    private let contentUpdated: () -> Void
    private let editingUpdated: (Bool) -> Void
    private let doneButtonFrame: () -> CGRect?

    private var disposable: Disposable?
    /// The pending captions object (`DrawingCaptionsEntity.isPending`) the running transcription fills.
    public private(set) var pendingEntityId: UUID?
    /// The phrase editor is up.
    public private(set) var isEditing = false

    /// - Parameters:
    ///   - insertEntity: puts a new captions object on the canvas, selected.
    ///   - removeEntity: takes a captions object off the canvas.
    ///   - present: shows the phrase editor and the messages, above the editor.
    ///   - contentUpdated: the captions' words were filled or edited.
    ///   - editingUpdated: the phrase editor opened or closed (`isEditing`).
    ///   - doneButtonFrame: where the editor's text-editing Done button is, in window coordinates; the phrase
    ///     editor puts its own there.
    public init(
        context: AccountContext,
        mediaEditor: @escaping () -> MediaEditor?,
        entitiesView: @escaping () -> DrawingEntitiesView?,
        insertEntity: @escaping (DrawingCaptionsEntity) -> Void,
        removeEntity: @escaping (DrawingCaptionsEntity) -> Void,
        present: @escaping (ViewController) -> Void,
        contentUpdated: @escaping () -> Void,
        editingUpdated: @escaping (Bool) -> Void,
        doneButtonFrame: @escaping () -> CGRect?
    ) {
        self.context = context
        self.mediaEditor = mediaEditor
        self.entitiesView = entitiesView
        self.insertEntity = insertEntity
        self.removeEntity = removeEntity
        self.present = present
        self.contentUpdated = contentUpdated
        self.editingUpdated = editingUpdated
        self.doneButtonFrame = doneButtonFrame
    }

    deinit {
        self.disposable?.dispose()
    }

    /// Whether captions can be added: a video with sound, on-device speech available, and no captions on the canvas
    /// yet.
    public var canAdd: Bool {
        guard let mediaEditor = self.mediaEditor(), let entitiesView = self.entitiesView() else {
            return false
        }
        guard mediaEditor.sourceIsVideo, let asset = mediaEditor.mainVideoAsset, !asset.tracks(withMediaType: .audio).isEmpty else {
            return false
        }
        var isOfferedOnDevice = ChatInputDictationModels.isOfferedOnDevice(context: self.context)
        #if DEBUG
        isOfferedOnDevice = isOfferedOnDevice || MediaEditorCaptionsCoordinator.fixtureEnabled
        #endif
        if !isOfferedOnDevice {
            return false
        }
        if entitiesView.entities.contains(where: { $0 is DrawingCaptionsEntity }) {
            return false
        }
        return true
    }

    /// Inserts a pending captions object at once (it shows "..."), selected, and starts the transcription that fills
    /// it; no speech, an unsupported language or a failure removes it with a message instead.
    public func add() {
        guard let mediaEditor = self.mediaEditor(), let asset = mediaEditor.mainVideoAsset else {
            return
        }
        self.cancel()

        let entity = DrawingCaptionsEntity(words: [], language: "")
        entity.isPending = true
        self.insertEntity(entity)
        let entityId = entity.uuid
        self.pendingEntityId = entityId

        var transcription = storyCaptionsTranscribe(context: self.context, asset: asset, trimStart: mediaEditor.values.videoTrimRange?.lowerBound)
        #if DEBUG
        if MediaEditorCaptionsCoordinator.fixtureEnabled {
            transcription = MediaEditorCaptionsCoordinator.fixtureTranscription()
        }
        #endif
        self.disposable = (transcription
        |> deliverOnMainQueue).start(next: { [weak self] status in
            guard let self else {
                return
            }
            switch status {
            case .transcribing, .downloading:
                // The placeholder is the indication.
                break
            case let .done(result):
                self.disposable = nil
                self.pendingEntityId = nil
                self.transcriptionFinished(result, entityId: entityId)
            }
        })
    }

    #if DEBUG
    // MARK: - DEBUG captions fixture
    // `TG_CAPTIONS_FIXTURE=1` in the environment (`SIMCTL_CHILD_TG_CAPTIONS_FIXTURE=1 xcrun simctl launch …`) offers
    // captions without on-device speech models and delivers fixed Russian words ~1 s after the tap, through the same
    // path as a real transcription. Debug builds only: lets the simulator, whose test account gets no speech models,
    // show the captions flow.
    private static var fixtureEnabled: Bool {
        return ProcessInfo.processInfo.environment["TG_CAPTIONS_FIXTURE"] == "1"
    }

    private static func fixtureTranscription() -> Signal<StoryCaptionsStatus, NoError> {
        // «Раз, два, три, четыре, пять, говорю текст по-русски, ты должен будешь его транскрибировать.»
        let items: [(String, Double, Double)] = [
            ("Раз,", 0.5, 0.8), ("два,", 0.9, 1.2), ("три,", 1.3, 1.6), ("четыре,", 1.7, 2.1), ("пять,", 2.2, 2.6),
            ("говорю", 2.8, 3.2), ("текст", 3.3, 3.6), ("по-русски,", 3.7, 4.2),
            ("ты", 5.1, 5.3), ("должен", 5.4, 5.8), ("будешь", 5.9, 6.3), ("его", 6.4, 6.6), ("транскрибировать.", 6.7, 7.5)
        ]
        let words = items.map { CaptionWord(text: $0.0, start: $0.1, end: $0.2) }
        return .single(.done(.captions(language: "ru", words: words)))
        |> delay(1.0, queue: Queue.mainQueue())
    }
    // MARK: DEBUG captions fixture -
    #endif

    /// Stops the running transcription; its pending object, if still on the canvas, stays as it is.
    public func cancel() {
        self.disposable?.dispose()
        self.disposable = nil
        self.pendingEntityId = nil
    }

    /// Stops the transcription when its pending object is no longer on the canvas (after the drawing tool closes,
    /// where a removal could still be undone).
    public func cancelIfEntityGone() {
        if let entityId = self.pendingEntityId, self.entitiesView()?.getView(for: entityId) == nil {
            self.cancel()
        }
    }

    /// Fills the pending object `entityId` with the words, keeping its place, size, style and selection, or removes
    /// it with a message. A result for an object no longer on the canvas is ignored.
    private func transcriptionFinished(_ result: StoryCaptionsResult, entityId: UUID) {
        guard let entityView = self.entitiesView()?.getView(for: entityId) as? DrawingCaptionsEntityView, let entity = entityView.entity as? DrawingCaptionsEntity, entity.isPending else {
            return
        }
        let strings = self.context.sharedContext.currentPresentationData.with { $0 }.strings
        let message: String
        switch result {
        case let .captions(language, words):
            // Words only outside the current trim would make an object with nothing to show.
            if let trimRange = self.mediaEditor()?.values.videoTrimRange, !words.contains(where: { $0.end > trimRange.lowerBound && $0.start < trimRange.upperBound }) {
                message = strings.Story_Editor_Captions_NoSpeech
            } else {
                entity.payload.words = words
                entity.payload.language = language
                entity.isPending = false
                entityView.updateContent()
                self.contentUpdated()
                return
            }
        case .noSpeech:
            message = strings.Story_Editor_Captions_NoSpeech
        case .unsupported:
            message = strings.Story_Editor_Captions_UnsupportedLanguage
        case .failed:
            message = strings.Login_UnknownError
        }
        self.removeEntity(entity)
        self.presentToast(message)
    }

    /// The phrase editor over the paused editor, starting on the phrase at the playback time; moving between phrases
    /// seeks the paused video. The edited words replace the captions' words, and no words left removes the captions.
    public func edit(_ entity: DrawingCaptionsEntity) {
        // No phrase editor while the transcription runs: there are no words yet.
        guard !entity.isPending, !self.isEditing else {
            return
        }
        let mediaEditor = self.mediaEditor()
        mediaEditor?.maybePauseVideo()
        self.isEditing = true
        self.editingUpdated(true)
        // The captions object is hidden while its phrases are edited, as a text object is while it is typed in.
        self.setEntityHidden(true, uuid: entity.uuid)
        let seconds = mediaEditor?.currentPosition.seconds
        let initialPosition: Double? = seconds.flatMap { $0.isFinite ? $0 : nil }
        let time = initialPosition ?? 0.0
        let screen = CaptionsEditScreen(context: self.context, words: entity.payload.words, style: entity.captionsStyle, width: entity.width, trimRange: mediaEditor?.values.videoTrimRange, time: time, seek: { [weak self] position in
            guard let mediaEditor = self?.mediaEditor() else {
                return
            }
            var position = position
            if let trimRange = mediaEditor.values.videoTrimRange {
                position = min(max(position, trimRange.lowerBound), trimRange.upperBound)
            }
            mediaEditor.seek(position, andPlay: false)
        }, doneButtonFrame: { [weak self] in
            return self?.doneButtonFrame()
        }, completion: { [weak self, weak entity] words in
            guard let self else {
                return
            }
            self.isEditing = false
            self.editingUpdated(false)
            if let entity {
                self.setEntityHidden(false, uuid: entity.uuid)
            }
            // Back to where the editor was before moving between phrases; playback resumes as it was.
            let mediaEditor = self.mediaEditor()
            if let initialPosition {
                mediaEditor?.seek(initialPosition, andPlay: false)
            }
            defer {
                mediaEditor?.maybeUnpauseVideo()
            }
            guard let entity else {
                return
            }
            if words != entity.payload.words {
                if words.isEmpty {
                    self.removeEntity(entity)
                } else {
                    entity.payload.words = words
                    if let captionsView = self.entitiesView()?.getView(for: entity.uuid) as? DrawingCaptionsEntityView {
                        captionsView.updateContent()
                    }
                }
                self.contentUpdated()
            }
        })
        self.present(screen)
    }

    private func setEntityHidden(_ hidden: Bool, uuid: UUID) {
        guard let entityView = self.entitiesView()?.getView(for: uuid) else {
            return
        }
        let alpha: CGFloat = hidden ? 0.0 : 1.0
        let transition: ContainedViewLayoutTransition = .animated(duration: 0.2, curve: .easeInOut)
        transition.updateAlpha(layer: entityView.layer, alpha: alpha)
        if let selectionView = entityView.selectionView {
            transition.updateAlpha(layer: selectionView.layer, alpha: alpha)
        }
    }

    private func presentToast(_ text: String) {
        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
        let toast = UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: text, timeout: nil, customUndoText: nil), elevatedLayout: true, position: .top, animateInAsReplacement: false, action: { _ in
            return true
        })
        self.present(toast)
    }
}
