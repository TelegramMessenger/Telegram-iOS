import Foundation
import UIKit
import Display
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import AccountContext
import PhoneNumberFormat
import UndoUI
import EmojiStatusSelectionComponent
import EntityKeyboard

/// The header's Settings-only taps (today's `PeerInfoScreenNode` data branch for Settings, `PeerInfoScreen.swift:
/// 2246-2340`): the status line's copy menu, and the emoji status (or Premium star) opening the status picker.
extension SettingsScreen {
    /// Today's copy menu: Copy Phone Number and Copy Username, each with its toast.
    func openStatusCopyMenu(sourceView: UIView) {
        guard let data = self.currentData, case let .user(user) = data.peer else {
            return
        }
        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
        var actions: [ContextMenuAction] = []
        if let phone = user.phone, !phone.isEmpty {
            actions.append(ContextMenuAction(content: .text(title: presentationData.strings.Settings_CopyPhoneNumber, accessibilityLabel: presentationData.strings.Settings_CopyPhoneNumber), action: { [weak self] in
                guard let self else {
                    return
                }
                UIPasteboard.general.string = formatPhoneNumber(context: self.context, number: phone)
                let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
                self.present(UndoOverlayController(presentationData: presentationData, content: .copy(text: presentationData.strings.Conversation_PhoneCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
            }))
        }
        if let username = user.addressName, !username.isEmpty {
            actions.append(ContextMenuAction(content: .text(title: presentationData.strings.Settings_CopyUsername, accessibilityLabel: presentationData.strings.Settings_CopyUsername), action: { [weak self] in
                UIPasteboard.general.string = "@\(username)"
                guard let self else {
                    return
                }
                let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
                self.present(UndoOverlayController(presentationData: presentationData, content: .copy(text: presentationData.strings.Conversation_UsernameCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
            }))
        }
        guard !actions.isEmpty else {
            return
        }
        let contextMenuController = makeContextMenuController(actions: actions, isDark: presentationData.theme.overallDarkAppearance)
        self.present(contextMenuController, in: .window(.root), with: ContextMenuControllerPresentationArguments(sourceViewAndRect: { [weak self, weak sourceView] in
            guard let self, let sourceView else {
                return nil
            }
            return (sourceView, sourceView.bounds.insetBy(dx: 0.0, dy: -2.0), self.view, self.view.bounds)
        }))
    }

    /// Today's picker (`displayPremiumIntro` in Settings): anchored at the badge, the current status preselected, its
    /// expiry as the top title; at most once a second. A collectible status opens the picker too.
    func openEmojiStatusPicker(sourceView: UIView) {
        let currentTimestamp = CACurrentMediaTime()
        if let previous = self.lastEmojiStatusPickerTimestamp, currentTimestamp < previous + 1.0 {
            return
        }
        self.lastEmojiStatusPickerTimestamp = currentTimestamp

        let context = self.context
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        self.emojiStatusSelectionController?.dismiss()
        var selectedItems = Set<EngineMedia.Id>()
        var currentSelectedFileId: Int64?
        var topStatusTitle = presentationData.strings.PeerStatusSetup_NoTimerTitle
        if let peer = self.currentData?.peer, let emojiStatus = peer.emojiStatus {
            selectedItems.insert(EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: emojiStatus.fileId))
            currentSelectedFileId = emojiStatus.fileId
            if let timestamp = emojiStatus.expirationDate {
                topStatusTitle = peerStatusExpirationString(statusTimestamp: timestamp, relativeTo: Int32(Date().timeIntervalSince1970), strings: presentationData.strings, dateTimeFormat: presentationData.dateTimeFormat)
            }
        }
        let controller = EmojiStatusSelectionController(
            context: context,
            mode: .statusSelection,
            sourceView: sourceView,
            emojiContent: EmojiPagerContentComponent.emojiInputData(
                context: context,
                animationCache: context.animationCache,
                animationRenderer: context.animationRenderer,
                isStandalone: false,
                subject: .status,
                hasTrending: false,
                topReactionItems: [],
                areUnicodeEmojiEnabled: false,
                areCustomEmojiEnabled: true,
                chatPeerId: context.account.peerId,
                selectedItems: selectedItems,
                topStatusTitle: topStatusTitle
            ),
            currentSelection: currentSelectedFileId,
            destinationItemView: { [weak sourceView] in
                return sourceView
            }
        )
        controller.pushController = { [weak self] c in
            self?.push(c)
        }
        self.emojiStatusSelectionController = controller
        self.present(controller, in: .window(.root))
    }
}
