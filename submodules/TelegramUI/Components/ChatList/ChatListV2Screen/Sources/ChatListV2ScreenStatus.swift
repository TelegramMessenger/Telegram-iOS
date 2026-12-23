import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import TelegramStringFormatting
import EmojiStatusSelectionComponent
import EntityKeyboard
import ChatListHeaderComponent

// The title's emoji status (CLC:717-764, 3724-3728).
extension ChatListV2Screen {
    func openStatusSetup(sourceView: UIView) {
        let currentTimestamp = CACurrentMediaTime()
        if let previousTimestamp = self.previousEmojiSetupTimestamp, currentTimestamp < previousTimestamp + 1.0 {
            return
        }
        self.previousEmojiSetupTimestamp = currentTimestamp

        self.emojiStatusSelectionController?.dismiss()
        var selectedItems = Set<EngineMedia.Id>()
        var topStatusTitle = self.presentationData.strings.PeerStatusSetup_NoTimerTitle
        var currentSelection: Int64?
        if let emojiStatus = self.chatListHeaderView()?.emojiStatus() {
            selectedItems.insert(EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: emojiStatus.fileId))
            currentSelection = emojiStatus.fileId

            if let timestamp = emojiStatus.expirationDate {
                topStatusTitle = peerStatusExpirationString(statusTimestamp: timestamp, relativeTo: Int32(Date().timeIntervalSince1970), strings: self.presentationData.strings, dateTimeFormat: self.presentationData.dateTimeFormat)
            }
        }
        let controller = EmojiStatusSelectionController(
            context: self.context,
            mode: .statusSelection,
            sourceView: sourceView,
            emojiContent: EmojiPagerContentComponent.emojiInputData(
                context: self.context,
                animationCache: self.context.animationCache,
                animationRenderer: self.context.animationRenderer,
                isStandalone: false,
                subject: .status,
                hasTrending: false,
                topReactionItems: [],
                areUnicodeEmojiEnabled: false,
                areCustomEmojiEnabled: true,
                chatPeerId: self.context.account.peerId,
                selectedItems: selectedItems,
                topStatusTitle: topStatusTitle
            ),
            currentSelection: currentSelection,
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

    public func openEmojiStatusSetup() {
        self.componentView?.headerHost?.headerView?.openEmojiStatusSetup()
    }
}
