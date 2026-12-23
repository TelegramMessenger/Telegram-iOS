import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import TelegramUIPreferences
import TelegramNotices
import TranslateUI
import UndoUI
import TextProcessingScreen
import ChatRichTextEditorComposer

extension ChatControllerImpl {
    /// Opens the translation sheet for a message's text or, for a rich message, its page (`.rich`), which the sheet
    /// translates and shows with its formatting. The system translation sheet (`TranslationConfiguration.manual ==
    /// .system`) only takes a string, so a rich message reaches it as its page's text. Given the rich message's id
    /// (`richMessageId`), the sheet translates a cloud message by id, and a partial page (a long message arrives as its
    /// opening part until Show more) is completed first, as Show more does, so the sheet shows the whole message.
    func openTranslateScreen(inputText: ComposedRichMessage, canCopy: Bool, richMessageId: EngineMessage.Id? = nil) {
        self.chatDisplayNode.dismissInput()
        
        let f: () -> Void = { [weak self] in
            Task { @MainActor in
                guard let self else {
                    return
                }
                let context = self.context
                
                var inputText = inputText
                if case let .rich(instantPage) = inputText, !instantPage.isComplete, let richMessageId {
                    // Nothing shows while this runs, so it is bounded: past it the sheet opens with the partial page,
                    // which translating by id still translates whole.
                    let fullRichText = context.engine.messages.requestFullRichText(id: richMessageId)
                    |> timeout(2.0, queue: .mainQueue(), alternate: .single(nil))
                    if let fullInstantPage = await fullRichText.get()?.fullInstantPage {
                        inputText = .rich(instantPage: fullInstantPage)
                    }
                }
                
                let text: String
                switch inputText {
                case .empty:
                    text = ""
                case let .plain(plainText, _):
                    text = plainText
                case let .rich(instantPage):
                    text = instantPageTranslationText(instantPage)
                }
                
                let sharedDataEntries = await context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.translationSettings]).get()
                let translationSettings: TranslationSettings
                if let value = sharedDataEntries.entries[ApplicationSpecificSharedDataKeys.translationSettings], let parsedValue = value.get(TranslationSettings.self) {
                    translationSettings = parsedValue
                } else {
                    translationSettings = .defaultSettings
                }

                var showTranslateIfTopical = false
                if let peer = self.presentationInterfaceState.renderedPeer?.chatMainPeer as? TelegramChannel, !(peer.addressName ?? "").isEmpty {
                    showTranslateIfTopical = true
                }

                let (_, language) = canTranslateText(context: context, text: text, showTranslate: translationSettings.showTranslate, showTranslateIfTopical: showTranslateIfTopical, ignoredLanguages: translationSettings.ignoredLanguages)

                let _ = ApplicationSpecificNotice.incrementTranslationSuggestion(accountManager: context.sharedContext.accountManager, timestamp: Int32(Date().timeIntervalSince1970)).startStandalone()

                let translationConfiguration = TranslationConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 })
                var useSystemTranslation = false
                switch translationConfiguration.manual {
                case .system:
                    if #available(iOS 18.0, *) {
                        useSystemTranslation = true
                    }
                default:
                    break
                }

                if useSystemTranslation {
                    var entities: [MessageTextEntity] = []
                    if case let .plain(_, plainEntities) = inputText {
                        entities = plainEntities
                    }
                    presentTranslateScreen(
                        context: context,
                        text: text,
                        entities: entities,
                        canCopy: canCopy,
                        fromLanguage: language,
                        ignoredLanguages: translationSettings.ignoredLanguages,
                        translateChat: { [weak self] _, toLang in
                            self?.interfaceInteraction?.changeTranslationLanguage(toLang)
                            self?.interfaceInteraction?.toggleTranslation(.translated)
                        },
                        pushController: { [weak self] c in
                            self?.effectiveNavigationController?._keepModalDismissProgress = true
                            self?.push(c)
                        },
                        presentController: { [weak self] c in
                            self?.present(c, in: .window(.root))
                        },
                        display: { [weak self] c in
                            self?.push(c)
                        }
                    )
                } else {
                    self.push(await TextProcessingScreen(
                        context: context,
                        mode: .translate(fromLanguage: language, applyResult: nil),
                        inputText: inputText,
                        translateRichMessageId: richMessageId.flatMap { $0.namespace == Namespaces.Message.Cloud ? $0 : nil },
                        copyResult: canCopy ? { [weak self] text in
                            guard let self else {
                                return
                            }
                            storeComposedRichMessageInPasteboard(text)

                            let infoText = self.presentationData.strings.Conversation_TextCopied
                            self.present(UndoOverlayController(presentationData: self.presentationData, content: .copy(text: infoText), elevatedLayout: false, animateInAsReplacement: false, action: { _ in
                                    return true
                            }), in: .current)
                        } : nil,
                        translateChat: { [weak self] toLang in
                            guard let self else {
                                return
                            }
                            self.interfaceInteraction?.changeTranslationLanguage(toLang)
                            self.interfaceInteraction?.toggleTranslation(.translated)
                        }
                    ))
                }
            }
        }
        if let currentContextController = self.currentContextController {
            currentContextController.dismiss(completion: {
                f()
            })
        } else {
            f()
        }
    }
}
