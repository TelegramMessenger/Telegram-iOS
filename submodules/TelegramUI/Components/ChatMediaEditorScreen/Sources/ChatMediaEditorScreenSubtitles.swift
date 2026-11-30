import Foundation
import UIKit
import Display
import MediaEditor
import MediaEditorScreen
import DrawingUI

// The video's spoken words as a captions object ("Captions" in the paint tool's sticker picker). Named subtitles here:
// in this editor "caption" is the message's text.
extension ChatMediaEditorScreen.Node {
    /// The captions object's transcription and phrase editor, shared with the story editor. It follows the current
    /// page: the editor and the canvas are read when used.
    var subtitles: MediaEditorCaptionsCoordinator {
        if let subtitlesCoordinator = self.subtitlesCoordinator {
            return subtitlesCoordinator
        }
        let coordinator = MediaEditorCaptionsCoordinator(
            context: self.context,
            mediaEditor: { [weak self] in
                return self?.mediaEditor
            },
            entitiesView: { [weak self] in
                return self?.entitiesView
            },
            insertEntity: { [weak self] entity in
                guard let self, let drawingScreen = self.drawingScreen else {
                    return
                }
                // The lower part of what the crop shows.
                let bounds = self.previewContainerView.bounds
                let position = self.previewContainerView.convert(CGPoint(x: bounds.midX, y: floor(bounds.height * 0.72)), to: self.entitiesView)
                drawingScreen.insertEntity(entity, position: position)
            },
            removeEntity: { [weak self] entity in
                guard let self else {
                    return
                }
                if let drawingScreen = self.drawingScreen {
                    drawingScreen.removeEntityIfAllowed(entity)
                } else {
                    self.entitiesView.remove(uuid: entity.uuid, animated: true)
                }
            },
            present: { [weak self] c in
                self?.controller?.present(c, in: .window(.root))
            },
            contentUpdated: { [weak self] in
                // Inside the paint tool its Done commits the canvas; a transcription that ends after it commits here.
                guard let self, self.drawingScreen == nil, !self.isInvalidated else {
                    return
                }
                let _ = self.captureCurrentValues()
                self.saveCurrentItemEdits()
            },
            editingUpdated: { [weak self] isEditing in
                guard let self else {
                    return
                }
                self.isEditingSubtitles = isEditing
                let transition: ContainedViewLayoutTransition = .animated(duration: 0.2, curve: .easeInOut)
                if let drawingScreen = self.drawingScreen {
                    transition.updateAlpha(layer: drawingScreen.view.layer, alpha: isEditing ? 0.0 : 1.0)
                }
                self.requestLayout(transition: transition)
            },
            doneButtonFrame: {
                return nil
            }
        )
        self.subtitlesCoordinator = coordinator
        return coordinator
    }

    var canAddSubtitles: Bool {
        return self.subject.isVideo && self.subtitles.canAdd
    }

    /// The captions object draws the phrase at the video's time: it reads the time and follows play, pause and seek.
    func setupSubtitlesPlayback() {
        let mediaEditor = self.mediaEditor
        let entitiesView = self.entitiesView
        entitiesView.currentPlaybackTime = { [weak mediaEditor] in
            guard let mediaEditor, mediaEditor.sourceIsVideo else {
                return nil
            }
            let seconds = mediaEditor.currentPosition.seconds
            return seconds.isFinite ? seconds : nil
        }
        entitiesView.videoTrimRange = { [weak mediaEditor] in
            return mediaEditor?.values.videoTrimRange
        }
        entitiesView.isPlaybackActive = { [weak mediaEditor] in
            return mediaEditor?.isPlaying ?? false
        }
        mediaEditor.onPlaybackAction = { [weak entitiesView] action in
            guard let entitiesView else {
                return
            }
            // Only the captions: the other animated objects of this editor run on their own clock.
            for entity in entitiesView.entities where entity is DrawingCaptionsEntity {
                guard let entityView = entitiesView.getView(for: entity.uuid) else {
                    continue
                }
                switch action {
                case .play:
                    entityView.play()
                case .pause:
                    entityView.pause()
                case let .seek(timestamp):
                    entityView.seek(to: timestamp)
                }
            }
        }
    }
}
