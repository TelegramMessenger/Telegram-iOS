import Foundation
import UIKit
import SwiftSignalKit
import Display
import TelegramCore
import TelegramPresentationData
import AccountContext
import ComponentFlow
import AlertComponent
import AlertTransferHeaderComponent
import AvatarComponent

/// Today's `photoUpdateConfirmationController` (PeerInfoScreen's `PhotoUpdateConfirmationController.swift`), copied for
/// the contact's avatar flow (slice 3b, Decision 1): the user's avatar passing to the picked image, the text, Cancel and
/// the action; `onCancel` when it is dismissed without the action.
func profilePhotoUpdateConfirmationController(
    context: AccountContext,
    peer: EnginePeer,
    image: UIImage,
    text: String,
    doneTitle: String,
    isDark: Bool = true,
    commit: @escaping () -> Void,
    onCancel: (() -> Void)? = nil
) -> ViewController {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = presentationData.strings
        
    var content: [AnyComponentWithIdentity<AlertComponentEnvironment>] = []
    content.append(AnyComponentWithIdentity(
        id: "header",
        component: AnyComponent(
            AlertTransferHeaderComponent(
                fromComponent: AnyComponentWithIdentity(id: "user", component: AnyComponent(
                    AvatarComponent(
                        context: context,
                        theme: presentationData.theme,
                        peer: peer
                    )
                )),
                toComponent: AnyComponentWithIdentity(id: "image", component: AnyComponent(
                    Image(
                        image: image,
                        size: CGSize(width: 60.0, height: 60.0),
                        cornerRadius: 30.0
                    )
                )),
                type: .transfer
            )
        )
    ))
    content.append(AnyComponentWithIdentity(
        id: "text",
        component: AnyComponent(
            AlertTextComponent(content: .plain(text))
        )
    ))
    
    var updatedPresentationData: (PresentationData, Signal<PresentationData, NoError>)
    if isDark {
        updatedPresentationData = (presentationData.withUpdated(theme: defaultDarkColorPresentationTheme), .single(presentationData.withUpdated(theme: defaultDarkColorPresentationTheme)))
    } else {
        updatedPresentationData = (presentationData, context.sharedContext.presentationData)
    }
    
    var didCommit = false
    let alertController = AlertScreen(
        content: content,
        actions: [
            .init(title: strings.Common_Cancel),
            .init(title: doneTitle, type: .default, action: {
                didCommit = true
                commit()
            })
        ],
        updatedPresentationData: updatedPresentationData
    )
    alertController.dismissed = { _ in
        if !didCommit {
            onCancel?()
        }
    }
    return alertController
}
