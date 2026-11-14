import Foundation
import SwiftSignalKit
import TelegramCore
import Display
import DeviceAccess
import AccountContext
import ShareController
import AlertUI
import AlertComponent
import PresentationDataUtils
import PeerInfoUI
import PhoneNumberFormat

func openAddContactImpl(context: AccountContext, peer: EnginePeer?, firstName: String = "", lastName: String = "", phoneNumber: String, label: String = "_$!<Mobile>!$_", present: @escaping (ViewController, Any?) -> Void, pushController: @escaping (ViewController) -> Void, completed: @escaping () -> Void = {}) {
    let _ = (DeviceAccess.authorizationStatus(subject: .contacts)
    |> take(1)
    |> deliverOnMainQueue).startStandalone(next: { value in
        switch value {
        case .allowed:
            let controller = context.sharedContext.makeNewContactScreen(
                context: context,
                peer: peer,
                firstName: firstName.isEmpty ? nil : firstName,
                lastName: lastName.isEmpty ? nil : lastName,
                phoneNumber: cleanPhoneNumber(phoneNumber, removePlus: true),
                shareViaException: false,
                completion: { peer, stableId, contactData in
                    if let peer = peer {
                        // `completed` follows the push, which follows the profile's local data.
                        Task { @MainActor in
                            context.sharedContext.pushPeerInfoController(context: context, peer: peer, push: { infoController in
                                pushController(infoController)
                                completed()
                            })
                        }
                        return
                    } else if let stableId, let contactData {
                        pushController(deviceContactInfoController(context: ShareControllerAppAccountContext(context: context), environment: ShareControllerAppEnvironment(sharedContext: context.sharedContext), subject: .vcard(nil, stableId, contactData), completed: nil, cancelled: nil))
                    }
                    completed()
                }
            )
            pushController(controller)
        case .notDetermined:
            DeviceAccess.authorizeAccess(to: .contacts)
        default:
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            present(AlertScreen(context: context, title: presentationData.strings.AccessDenied_Title, text: presentationData.strings.Contacts_AccessDeniedError, actions: [
                AlertScreen.Action(title: presentationData.strings.Common_NotNow),
                AlertScreen.Action(title: presentationData.strings.AccessDenied_Settings, type: .default, action: {
                    context.sharedContext.applicationBindings.openSettings()
                })
            ]), nil)
        }
    })
}
