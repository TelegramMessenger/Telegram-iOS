import Foundation
import UIKit
import Display
import TelegramCore
import TelegramPresentationData
import AccountContext
import AppBundle
import ComponentFlow
import AlertComponent
import AvatarComponent
import AlertTransferHeaderComponent

func replaceBoostConfirmationController(context: AccountContext, fromPeers: [EnginePeer], toPeer: EnginePeer, commit: @escaping () -> Void) -> ViewController {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = presentationData.strings

    let fromPeer = fromPeers.first!
    let text = strings.ChannelBoost_ReplaceBoost(fromPeer.compactDisplayTitle, toPeer.compactDisplayTitle).string

    var content: [AnyComponentWithIdentity<AlertComponentEnvironment>] = []
    content.append(AnyComponentWithIdentity(
        id: "header",
        component: AnyComponent(
            AlertTransferHeaderComponent(
                fromComponent: AnyComponentWithIdentity(id: "from", component: AnyComponent(
                    AvatarComponent(
                        context: context,
                        theme: presentationData.theme,
                        peer: fromPeer,
                        icon: AnyComponent(Image(image: UIImage(bundleImageName: "Premium/AvatarBoost"), contentMode: .center))
                    )
                )),
                toComponent: AnyComponentWithIdentity(id: "to", component: AnyComponent(
                    AvatarComponent(
                        context: context,
                        theme: presentationData.theme,
                        peer: toPeer
                    )
                )),
                type: .transfer
            )
        )
    ))
    content.append(AnyComponentWithIdentity(
        id: "text",
        component: AnyComponent(
            AlertTextComponent(content: .plain(text), alignment: .center)
        )
    ))

    let alertController = AlertScreen(
        context: context,
        content: content,
        actions: [
            .init(title: strings.Common_Cancel),
            .init(title: strings.ChannelBoost_Replace, type: .default, action: {
                commit()
            })
        ]
    )
    return alertController
}
