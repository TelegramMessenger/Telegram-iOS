import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import AccountContext
import OverlayStatusController
import PresentationDataUtils
import UndoUI

public func supportUserInfoLabel(_ info: SupportUserInfo, strings: PresentationStrings, dateTimeFormat: PresentationDateTimeFormat) -> String {
    let dateText = humanReadableStringForTimestamp(strings: strings, dateTimeFormat: dateTimeFormat, timestamp: info.date, alwaysShowTime: true).string
    if info.author.isEmpty {
        return dateText
    }
    return strings.Support_Info_Label.replacingOccurrences(of: "{date}", with: dateText).replacingOccurrences(of: "{author}", with: info.author)
}

public func openSupportUserInfoEditor(context: AccountContext, peerId: EnginePeer.Id, presentationData: PresentationData, controller: ViewController?, disposable: MetaDisposable) {
    guard let supportContext = context.supportContext else {
        return
    }

    let progressSignal = Signal<Never, NoError> { [weak controller, weak disposable] _ in
        let statusController = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: {
            disposable?.set(nil)
        }))
        controller?.present(statusController, in: .window(.root))
        return ActionDisposable { [weak statusController] in
            Queue.mainQueue().async {
                statusController?.dismiss()
            }
        }
    }
    |> runOn(Queue.mainQueue())
    |> delay(0.15, queue: Queue.mainQueue())
    let progressDisposable = progressSignal.start()

    disposable.set((context.engine.peers.refreshSupportUserInfo(peerId: peerId)
    |> deliverOnMainQueue
    |> afterDisposed {
        Queue.mainQueue().async {
            progressDisposable.dispose()
        }
    }).start(error: { [weak controller] _ in
        controller?.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: presentationData.strings.Support_Info_LoadError, timeout: nil, customUndoText: nil), action: { _ in return false }), in: .current)
    }, completed: { [weak controller] in
        let screen = SupportUserInfoScreen(context: context, peerId: peerId, info: supportContext.currentUserInfo(peerId: peerId))
        controller?.present(screen, in: .window(.root))
    }))
}

// A support agent reading the profile of the chat beneath it still holds that chat.
public func supportProfileOccupation(context: AccountContext, controller: ViewController, peerId: EnginePeer.Id) -> Disposable? {
    guard let supportContext = context.supportContext, let viewControllers = controller.navigationController?.viewControllers, let index = viewControllers.firstIndex(where: { $0 === controller }), index > 0, let chatController = viewControllers[index - 1] as? ChatController, case let .peer(chatPeerId) = chatController.chatLocation, chatPeerId == peerId else {
        return nil
    }
    return (context.sharedContext.applicationBindings.applicationInForeground
    |> distinctUntilChanged
    |> mapToSignal { inForeground -> Signal<Never, NoError> in
        if !inForeground {
            return .complete()
        }
        return Signal { _ in
            return supportContext.openChat(peerId: peerId)
        }
    }).start()
}
