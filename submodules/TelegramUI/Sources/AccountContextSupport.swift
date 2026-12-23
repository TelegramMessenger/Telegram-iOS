import Foundation
import UIKit
import AccountContext
import AlertUI
import Display
import PresentationDataUtils
import SupportTemplates
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData

private func supportTemplatesUpdateNotificationText(strings: PresentationStrings, fileName: String, delta: SupportTemplatesDelta) -> String {
    let questionText: (SupportTemplatesQuestion) -> String = { question in
        return strings.Support_Templates_NoticeQuestion.replacingOccurrences(of: "{question}", with: question.question)
    }
    let answerText: (SupportTemplatesQuestion) -> String = { question in
        return strings.Support_Templates_NoticeAnswer.replacingOccurrences(of: "{answer}", with: trimmedString(question.value))
    }
    var result = strings.Support_Templates_NoticeTitle.replacingOccurrences(of: "{name}", with: fileName) + "\n\n"
    if !delta.added.isEmpty {
        result += strings.Support_Templates_NoticeAdded + "\n\n"
        for question in delta.added {
            let keys = strings.Support_Templates_NoticeKeys.replacingOccurrences(of: "{keys}", with: question.originalKeys.joined(separator: ", "))
            result += questionText(question) + "\n" + keys + "\n" + answerText(question) + "\n\n"
        }
    }
    if !delta.changed.isEmpty {
        result += strings.Support_Templates_NoticeModified + "\n\n"
        for question in delta.changed {
            result += questionText(question) + "\n" + answerText(question) + "\n\n"
        }
    }
    if !delta.removed.isEmpty {
        result += strings.Support_Templates_NoticeRemoved + "\n\n"
        for question in delta.removed {
            result += questionText(question) + "\n\n"
        }
    }
    result += strings.Support_Templates_NoticeOldFile.replacingOccurrences(of: "{name}", with: fileName)
    return result
}

func makeSupportTemplatesManager(account: Account, engine: TelegramEngine, sharedContext: SharedAccountContextImpl) -> SupportTemplatesManager {
    let currentPresentationData = sharedContext.currentPresentationData
    let supportTemplates = SupportTemplatesManager(folderPath: account.basePath + "/TEMPLATES", fetch: supportTemplatesUrlSessionFetch(), notify: { fileName, delta in
        let texts = supportTemplatesNotificationParts(supportTemplatesUpdateNotificationText(strings: currentPresentationData.with { $0 }.strings, fileName: fileName, delta: delta))
        let _ = engine.messages.addSupportLocalNotification(texts: texts).startStandalone()
    }, log: { text in
        Logger.shared.log("SupportTemplates", text)
    })
    supportTemplates.reload()
    return supportTemplates
}

extension AccountContextImpl {
    private static var didOfferSupportModeRestart = false

    func watchForLostSupportMode() -> Disposable {
        let accountId = self.account.id
        let isSupportUser = self.account.isSupportUser
        let activeAccountContexts = self.sharedContext.activeAccountContexts
        return (self.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: self.account.peerId))
        |> map { peer -> String? in
            if case let .user(user) = peer {
                return user.phone
            }
            return nil
        }
        |> filter { phone in
            return phone != nil
        }
        |> take(1)
        |> filter { phone in
            return supportModeWasLost(phone: phone, isSupportUser: isSupportUser)
        }
        |> mapToSignal { _ -> Signal<Void, NoError> in
            return activeAccountContexts
            |> filter { primary, _, _ in
                return primary?.account.id == accountId
            }
            |> take(1)
            |> map { _ -> Void in
                return Void()
            }
        }
        |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.presentSupportModeLost()
        })
    }

    private func presentSupportModeLost() {
        if AccountContextImpl.didOfferSupportModeRestart {
            return
        }
        AccountContextImpl.didOfferSupportModeRestart = true

        let presentationData = self.sharedContext.currentPresentationData.with { $0 }
        self.sharedContext.mainWindow?.present(textAlertController(context: self, title: presentationData.strings.Support_Mode_LostTitle, text: presentationData.strings.Support_Mode_LostText, actions: [TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}), TextAlertAction(type: .defaultAction, title: presentationData.strings.Support_Mode_LostRestart, action: {
            exit(0)
        })]), on: .root)
    }
}
