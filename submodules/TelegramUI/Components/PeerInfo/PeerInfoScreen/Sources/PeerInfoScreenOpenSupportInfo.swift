import Foundation
import UIKit
import Display
import AccountContext
import SwiftSignalKit
import TelegramCore
import AsyncDisplayKit
import ContextUI
import Pasteboard
import UndoUI
import PresentationDataUtils
import SupportUserInfoScreen

extension PeerInfoScreenNode {
    func openSupportInfoContextMenu(node: ASDisplayNode, gesture: ContextGesture?) {
        guard let sourceNode = node as? ContextExtractedContentContainingNode, let info = self.data?.supportUserInfo else {
            return
        }

        var items: [ContextMenuItem] = []
        items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.Common_Edit, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Edit"), color: theme.contextMenu.primaryColor) }, action: { [weak self] c, _ in
            c?.dismiss {
                self?.openSupportInfoEditor()
            }
        })))
        items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.Conversation_ContextMenuCopy, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Copy"), color: theme.contextMenu.primaryColor) }, action: { [weak self] c, _ in
            c?.dismiss {
                guard let self else {
                    return
                }
                storeMessageTextInPasteboard(info.text, entities: info.entities)
                self.controller?.present(UndoOverlayController(presentationData: self.presentationData, content: .copy(text: self.presentationData.strings.Support_Info_Copied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
            }
        })))

        let contextController = makeContextController(presentationData: self.presentationData, source: .extracted(PeerInfoContextExtractedContentSource(sourceNode: sourceNode)), items: .single(ContextController.Items(content: .list(items))), gesture: gesture)
        self.controller?.present(contextController, in: .window(.root))
    }

    func openSupportInfoEditor() {
        guard case let .user(user) = self.data?.peer else {
            return
        }
        openSupportUserInfoEditor(context: self.context, peerId: user.id, presentationData: self.presentationData, controller: self.controller, disposable: self.supportInfoEditDisposable)
    }
}
