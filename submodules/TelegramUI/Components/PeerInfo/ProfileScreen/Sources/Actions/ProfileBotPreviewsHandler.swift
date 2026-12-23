import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import AttachmentUI
import PeerInfoVisualMediaPaneNode
import ProfileModel

/// An own bot's previews tab (slice 4b): the bar's More items (today's `displayMediaGalleryContextMenu`) and the Add
/// Preview flow, today's `openPostStory` for a bot and `openBotPreviewEditor` (`PeerInfoScreen.swift:4906-4985`): the
/// story media picker, the preview editor into the open language, and the upload from the root controller. Select is
/// `ProfileSelection`'s.
final class ProfileBotPreviewsHandler: ProfileActionHandler {
    private let environment: ProfileActionEnvironment

    init(environment: ProfileActionEnvironment) {
        self.environment = environment
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        switch action {
        case .addBotPreview:
            self.openAddPreview()
        case .reorderBotPreviews:
            self.previewsPane?.beginReordering()
        case .deleteBotPreviewLanguage:
            self.previewsPane?.presentDeleteBotPreviewLanguage()
        default:
            return false
        }
        return true
    }

    /// The open tab, when it is the previews tab.
    private var previewsPane: PeerInfoStoryPaneNode? {
        guard let pane = self.environment.paneContainer?.currentPane?.node as? PeerInfoStoryPaneNode, case .botPreview = pane.scope else {
            return nil
        }
        return pane
    }

    /// Today's: only for a bot the account owns; the picked media opens the editor for the tab's open language.
    private func openAddPreview() {
        let environment = self.environment
        let context = environment.context
        guard !environment.presentAccountFrozenInfoIfNeeded(), case let .user(user) = environment.data?.peer, user.botInfo?.flags.contains(.canEdit) == true else {
            return
        }
        let botId = user.id
        let pickerController = context.sharedContext.makeStoryMediaPickerScreen(
            context: context,
            isDark: false,
            forCollage: false,
            selectionLimit: nil,
            getSourceRect: { return .zero },
            completion: { [weak self] result, transitionView, transitionRect, transitionImage, _, _ in
                guard let self, let pane = self.previewsPane else {
                    return
                }
                self.openEditor(target: .botPreview(id: botId, language: pane.currentBotPreviewLanguage?.id), source: result, transitionIn: (transitionView, transitionRect, transitionImage))
            },
            multipleCompletion: { _, _ in },
            dismissed: {},
            groupsPresented: {}
        )
        environment.push(pickerController)
    }

    /// Today's `openBotPreviewEditor`: the editor flies back into the tab's pending item, and its result uploads from the
    /// root controller, with any attachment screen taken off the stack first.
    private func openEditor(target: Stories.PendingTarget, source: Any, transitionIn: (UIView, CGRect, UIImage?)?) {
        let context = self.environment.context
        let externalState = MediaEditorTransitionOutExternalState(
            storyTarget: target,
            isForcedTarget: false,
            isPeerArchived: false,
            transitionOut: nil
        )
        let editorController = context.sharedContext.makeBotPreviewEditorScreen(
            context: context,
            source: source,
            target: target,
            transitionArguments: transitionIn,
            transitionOut: { [weak self] in
                guard let self, let pane = self.previewsPane, let transitionView = pane.extractPendingStoryTransitionView() else {
                    return nil
                }
                return BotPreviewEditorTransitionOut(
                    destinationView: transitionView,
                    destinationRect: transitionView.bounds,
                    destinationCornerRadius: 0.0,
                    completion: { [weak transitionView] in
                        transitionView?.removeFromSuperview()
                    }
                )
            },
            externalState: externalState,
            completion: { result, commit in
                guard let rootController = context.sharedContext.mainWindow?.viewController as? TelegramRootControllerInterface else {
                    return
                }
                let viewControllers = rootController.viewControllers.filter { !($0 is AttachmentController) }
                rootController.setViewControllers(viewControllers, animated: false)
                rootController.proceedWithStoryUpload(target: target, results: [result], existingMedia: nil, forwardInfo: nil, externalState: externalState, commit: commit)
            },
            cancelled: {}
        )
        self.environment.push(editorController)
    }
}
