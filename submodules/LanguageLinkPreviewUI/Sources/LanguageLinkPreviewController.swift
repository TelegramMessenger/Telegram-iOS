import Foundation
import UIKit
import Display
import TelegramCore
import SwiftSignalKit
import TelegramPresentationData
import AccountContext
import ComponentFlow
import AlertComponent
import PresentationDataUtils

/// Resolves a `t.me/setlanguage/<identifier>` link and asks, in an alert, whether to apply the language pack.
public func presentLanguageLinkPreview(context: AccountContext, identifier: String, present: @escaping (ViewController) -> Void) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = presentationData.strings
    
    let presentTextAlert: (String) -> Void = { text in
        present(AlertScreen(context: context, text: text, actions: [
            .init(title: strings.Common_OK, type: .default)
        ]))
    }
    
    // The progress overlay appears only when resolving takes noticeably long.
    var progressController: ViewController?
    let progressDisposable = (Signal<Never, NoError>.complete()
    |> delay(0.3, queue: Queue.mainQueue())).start(completed: {
        let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
        progressController = controller
        present(controller)
    })
    let dismissProgress = {
        progressDisposable.dispose()
        progressController?.dismiss()
        progressController = nil
    }
    
    let _ = (context.engine.localization.requestLocalizationPreview(identifier: identifier)
    |> deliverOnMainQueue).start(next: { localizationInfo in
        dismissProgress()
        if localizationInfo.languageCode == strings.primaryComponent.languageCode {
            presentTextAlert(strings.ApplyLanguage_ChangeLanguageAlreadyActive(localizationInfo.localizedTitle).string)
        } else {
            present(languageLinkPreviewAlertController(context: context, localizationInfo: localizationInfo, presentTextAlert: presentTextAlert))
        }
    }, error: { _ in
        dismissProgress()
        presentTextAlert(strings.ApplyLanguage_LanguageNotSupportedError)
    })
}

private func languageLinkPreviewAlertController(context: AccountContext, localizationInfo: LocalizationInfo, presentTextAlert: @escaping (String) -> Void) -> ViewController {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = presentationData.strings
    
    let isUnsupported = localizationInfo.totalStringCount == 0
    let title: String
    let text: String
    if isUnsupported {
        title = strings.ApplyLanguage_UnsufficientDataTitle
        text = strings.ApplyLanguage_UnsufficientDataText(localizationInfo.title).string
    } else {
        title = strings.ApplyLanguage_ChangeLanguageTitle
        if localizationInfo.isOfficial {
            text = strings.ApplyLanguage_ChangeLanguageOfficialText(localizationInfo.title).string
        } else {
            let completionScore = min(100, localizationInfo.translatedStringCount * 100 / max(1, localizationInfo.totalStringCount))
            text = strings.ApplyLanguage_ChangeLanguageUnofficialText(localizationInfo.title, "\(completionScore)").string
        }
    }
    
    let translationUrl: String
    if !localizationInfo.platformUrl.isEmpty {
        translationUrl = localizationInfo.platformUrl
    } else {
        translationUrl = "https://translations.telegram.org/\(localizationInfo.languageCode)/"
    }
    
    var content: [AnyComponentWithIdentity<AlertComponentEnvironment>] = []
    content.append(AnyComponentWithIdentity(
        id: "title",
        component: AnyComponent(
            AlertTitleComponent(title: title)
        )
    ))
    content.append(AnyComponentWithIdentity(
        id: "text",
        component: AnyComponent(
            AlertTextComponent(content: .plain(text), action: { _ in
                context.sharedContext.openExternalUrl(context: context, urlContext: .generic, url: translationUrl, forceExternal: false, presentationData: presentationData, navigationController: nil, dismissInput: {})
            })
        )
    ))
    
    if isUnsupported {
        return AlertScreen(context: context, content: content, actions: [
            .init(title: strings.Common_OK, type: .default)
        ])
    }
    
    let inProgress = ValuePromise<Bool>(false)
    let applyDisposable = MetaDisposable()
    var dismissImpl: (() -> Void)?
    let alertController = AlertScreen(context: context, content: content, actions: [
        .init(title: strings.Common_Cancel),
        .init(title: strings.ApplyLanguage_ChangeLanguageAction, type: .default, action: {
            inProgress.set(true)
            applyDisposable.set((context.engine.localization.downloadAndApplyLocalization(accountManager: context.sharedContext.accountManager, languageCode: localizationInfo.languageCode)
            |> deliverOnMainQueue).start(error: { _ in
                inProgress.set(false)
                dismissImpl?()
                presentTextAlert(strings.Login_UnknownError)
            }, completed: {
                inProgress.set(false)
                dismissImpl?()
            }))
        }, autoDismiss: false, isEnabled: inProgress.get() |> map { !$0 }, progress: inProgress.get())
    ])
    alertController.dismissed = { _ in
        applyDisposable.dispose()
    }
    dismissImpl = { [weak alertController] in
        alertController?.dismiss()
    }
    return alertController
}
