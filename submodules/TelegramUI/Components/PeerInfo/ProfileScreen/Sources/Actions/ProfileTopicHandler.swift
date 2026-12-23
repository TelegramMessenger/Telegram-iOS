import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import UndoUI
import StickerPackPreviewUI
import ForumCreateTopicScreen
import ProfileModel

/// A forum topic's own flows (slice 5d, M §7, §4d): the bar's Edit (today's topic editor), the subtitle pill (the
/// group's chat) and the custom-emoji icon's pack. Each ports today's code, cited where it is.
final class ProfileTopicHandler: ProfileActionHandler {
    private let environment: ProfileActionEnvironment

    init(environment: ProfileActionEnvironment) {
        self.environment = environment
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        switch action {
        case .editTopic:
            self.openTopicEditor()
        case .openTopicGroupChat:
            // Today's `navigateToForum` (`PeerInfoScreen.swift:2493-2498`).
            let environment = self.environment
            guard let navigationController = environment.navigationController, let peer = environment.data?.peer else {
                return true
            }
            environment.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: environment.context, chatLocation: .peer(peer)))
        case .openTopicIconPack:
            self.openIconPack()
        default:
            return false
        }
        return true
    }

    /// Today's `.edit` for a topic (`PeerInfoScreen.swift:1735-1756`): `ForumCreateTopicScreen(.edit)`, modal; Done edits
    /// the title and the icon, and General's hidden state; each completion dismisses; errors are ignored. Nothing without
    /// the thread's data.
    private func openTopicEditor() {
        let environment = self.environment
        let context = environment.context
        guard let thread = environment.thread, let threadData = environment.data?.threadData else {
            return
        }
        let peerId = thread.peerId
        let threadId = thread.threadId
        let controller = ForumCreateTopicScreen(context: context, peerId: peerId, mode: .edit(threadId: threadId, threadInfo: threadData.info, isHidden: threadData.isHidden))
        controller.navigationPresentation = .modal
        controller.completion = { [weak controller] title, fileId, _, isHidden in
            let _ = (context.engine.peers.editForumChannelTopic(id: peerId, threadId: threadId, title: title, iconFileId: fileId)
            |> deliverOnMainQueue).startStandalone(completed: {
                controller?.dismiss()
            })
            if let isHidden {
                let _ = (context.engine.peers.setForumChannelTopicHidden(id: peerId, threadId: threadId, isHidden: isHidden)
                |> deliverOnMainQueue).startStandalone(completed: {
                    controller?.dismiss()
                })
            }
        }
        environment.push(controller)
    }

    /// Today's `displayEmojiPackTooltip` (`PeerInfoScreen.swift:2453-2492`): with Premium enabled, the icon's pack in a
    /// toast whose action opens it (`presentEmojiList`, `:5486-5520`).
    private func openIconPack() {
        let environment = self.environment
        let context = environment.context
        guard let threadData = environment.data?.threadData, let icon = threadData.info.icon, icon != 0 else {
            return
        }
        let premiumConfiguration = PremiumConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 })
        guard !premiumConfiguration.isPremiumDisabled else {
            return
        }
        let _ = (context.engine.stickers.resolveInlineStickers(fileIds: [icon])
        |> deliverOnMainQueue).startStandalone(next: { [weak self] files in
            guard let self, let file = files.first?.value else {
                return
            }
            var packReference: StickerPackReference?
            for attribute in file.attributes {
                if case let .CustomEmoji(_, _, _, reference) = attribute {
                    packReference = reference
                    break
                }
            }
            guard let packReference else {
                return
            }
            let _ = (context.engine.stickers.loadedStickerPack(reference: packReference, forceActualized: false)
            |> deliverOnMainQueue).startStandalone(next: { [weak self] stickerPack in
                guard let self, case let .result(info, _, _) = stickerPack else {
                    return
                }
                let presentationData = self.environment.presentationData
                self.environment.present(UndoOverlayController(presentationData: presentationData, content: .sticker(context: context, file: file, loop: true, title: nil, text: presentationData.strings.PeerInfo_TopicIconInfoText(info.title).string, undoText: presentationData.strings.Stickers_PremiumPackView, customAction: nil), elevatedLayout: false, action: { [weak self] action in
                    if action == .undo {
                        self?.presentPack(packReference)
                    }
                    return false
                }), in: .current)
            })
        })
    }

    /// Today's `presentEmojiList`: the pack's screen; adding or removing it shows today's toast.
    private func presentPack(_ packReference: StickerPackReference) {
        let environment = self.environment
        let context = environment.context
        guard let controller = environment.controller else {
            return
        }
        let presentationData = environment.presentationData
        let packController = StickerPackScreen(context: context, updatedPresentationData: environment.updatedPresentationData, mainStickerPack: packReference, stickerPacks: [packReference], parentNavigationController: controller.navigationController as? NavigationController, sendEmoji: nil, actionPerformed: { [weak controller] actions in
            guard let controller, let (info, items, action) = actions.first else {
                return
            }
            let isEmoji = info.id.namespace == Namespaces.ItemCollection.CloudEmojiPacks
            switch action {
            case .add:
                controller.presentInGlobalOverlay(UndoOverlayController(presentationData: presentationData, content: .stickersModified(title: isEmoji ? presentationData.strings.EmojiPackActionInfo_AddedTitle : presentationData.strings.StickerPackActionInfo_AddedTitle, text: isEmoji ? presentationData.strings.EmojiPackActionInfo_AddedText(info.title).string : presentationData.strings.StickerPackActionInfo_AddedText(info.title).string, undo: false, info: info, topItem: items.first, context: context), elevatedLayout: false, animateInAsReplacement: false, action: { _ in
                    return true
                }))
            case let .remove(positionInList):
                controller.presentInGlobalOverlay(UndoOverlayController(presentationData: presentationData, content: .stickersModified(title: isEmoji ? presentationData.strings.EmojiPackActionInfo_RemovedTitle : presentationData.strings.StickerPackActionInfo_RemovedTitle, text: isEmoji ? presentationData.strings.EmojiPackActionInfo_RemovedText(info.title).string : presentationData.strings.StickerPackActionInfo_RemovedText(info.title).string, undo: true, info: info, topItem: items.first, context: context), elevatedLayout: false, animateInAsReplacement: false, action: { action in
                    if case .undo = action {
                        let _ = context.engine.stickers.addStickerPackInteractively(info: info, items: items, positionInList: positionInList).startStandalone()
                    }
                    return true
                }))
            }
        })
        environment.present(packController, in: .window(.root))
    }
}
