import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import PresentationDataUtils
import TelegramIntents
import UndoUI
import ProfileModel

/// Edit mode's rows (slice 3a, Task 6): Suggest Date of Birth and Delete Contact, as today's.
final class ProfileContactEditHandler: ProfileActionHandler {
    private let environment: ProfileActionEnvironment
    /// Leaves edit mode (the page's `endEditing`).
    var endEditing: (() -> Void)?

    init(environment: ProfileActionEnvironment) {
        self.environment = environment
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        switch action {
        case .suggestBirthday:
            self.suggestBirthday()
        case .deleteContact:
            self.requestDeleteContact()
        default:
            return false
        }
        return true
    }

    /// Today's `suggestBirthdate` (`PeerInfoScreen.swift:5520-5542`): the suggestion screen for the user (a secret
    /// chat's profile addresses its user); a chosen date is sent, edit mode closes and the cloud chat opens, where the
    /// suggestion is posted.
    private func suggestBirthday() {
        let environment = self.environment
        let context = environment.context
        guard let peerId = environment.userPeer?.id else {
            return
        }
        let controller = context.sharedContext.makeBirthdaySuggestionScreen(context: context, peerId: peerId, completion: { [weak self] value in
            guard let self else {
                return
            }
            let _ = context.engine.peers.suggestBirthday(peerId: peerId, birthday: value).startStandalone()
            self.endEditing?()
            self.openChat(peerId: peerId)
        })
        environment.push(controller)
    }

    /// Today's `openChat(peerId:)`: the chat over the profile, the stack kept.
    private func openChat(peerId: EnginePeer.Id) {
        let context = self.environment.context
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
            guard let self, let peer, let navigationController = self.environment.navigationController else {
                return
            }
            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), keepStack: .always))
        })
    }

    /// Today's `requestDeleteContact` (`PeerInfoScreen.swift:3529-3600`): the alert, then the contact deleted from the
    /// account and from the device's records, the overlay after 0.15 s, the toast (kept as the page goes), the page
    /// popped, the chat's Siri intents deleted.
    private func requestDeleteContact() {
        let environment = self.environment
        let strings = environment.presentationData.strings
        let alertController = textAlertController(context: environment.context, updatedPresentationData: environment.updatedPresentationData, title: strings.UserInfo_DeleteContact, text: "", actions: [
            TextAlertAction(type: .defaultDestructiveAction, title: strings.UserInfo_DeleteContact, action: { [weak self] in
                self?.deleteContact()
            }),
            TextAlertAction(type: .genericAction, title: strings.Common_Cancel, action: {})
        ], actionLayout: .vertical)
        environment.controller?.view.endEditing(true)
        environment.present(alertController)
    }

    private func deleteContact() {
        let environment = self.environment
        let context = environment.context
        let _ = (environment.fetchUserPeer()
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
            guard let self, let peer else {
                return
            }
            let environment = self.environment
            let deleteFromDevice: Signal<Never, NoError>
            if let contactDataManager = context.sharedContext.contactDataManager {
                deleteFromDevice = contactDataManager.deleteContactWithAppSpecificReference(peerId: peer.id)
            } else {
                deleteFromDevice = .complete()
            }
            var deleteSignal = context.engine.contacts.deleteContactPeerInteractively(peerId: peer.id)
            |> then(deleteFromDevice)

            let progressSignal = Signal<Never, NoError> { [weak environment] _ in
                guard let environment else {
                    return EmptyDisposable
                }
                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                let statusController = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
                environment.present(statusController)
                return ActionDisposable { [weak statusController] in
                    Queue.mainQueue().async() {
                        statusController?.dismiss()
                    }
                }
            }
            |> runOn(Queue.mainQueue())
            |> delay(0.15, queue: Queue.mainQueue())
            let progressDisposable = progressSignal.start()
            deleteSignal = deleteSignal
            |> afterDisposed {
                Queue.mainQueue().async {
                    progressDisposable.dispose()
                }
            }

            environment.activeActionDisposable.set((deleteSignal
            |> deliverOnMainQueue).startStrict(completed: { [weak environment] in
                guard let environment, let peer = environment.data?.peer else {
                    return
                }
                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                let controller = UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: presentationData.strings.Conversation_DeletedFromContacts(peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)).string, timeout: nil, customUndoText: nil), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false })
                controller.keepOnParentDismissal = true
                environment.present(controller)
                environment.controller?.dismiss()
            }))

            deleteSendMessageIntents(peerId: environment.chatPeerId)
        })
    }
}
