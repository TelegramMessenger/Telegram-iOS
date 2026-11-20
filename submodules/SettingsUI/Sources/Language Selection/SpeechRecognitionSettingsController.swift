import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import ItemListUI
import PresentationDataUtils
import TelegramStringFormatting
import AccountContext
import TranslateUI
import ChatInputDictation
import ChatInputDictationEngine

/// Settings ▸ Language ▸ Speech Recognition (the integration guide's §8,
/// `docs/superpowers/specs/2026-11-17-speech-guide-alignment-design.md`): Auto-Detect or a fixed set of languages with
/// each pack's download state and size, local transcription of voice messages, and deleting the downloaded models.
/// Opening it asks for the model list again. Dictation is on-device only (2026-11-17), so there is no row for Apple's
/// recognizer in other languages; its stored `systemFallback` stays, unread by dictation.
private final class SpeechRecognitionSettingsArguments {
    let toggleAutoDetect: (Bool) -> Void
    let toggleLanguage: (String) -> Void
    let toggleLocalTranscription: (Bool) -> Void
    let deleteModels: () -> Void

    init(toggleAutoDetect: @escaping (Bool) -> Void, toggleLanguage: @escaping (String) -> Void, toggleLocalTranscription: @escaping (Bool) -> Void, deleteModels: @escaping () -> Void) {
        self.toggleAutoDetect = toggleAutoDetect
        self.toggleLanguage = toggleLanguage
        self.toggleLocalTranscription = toggleLocalTranscription
        self.deleteModels = deleteModels
    }
}

private enum SpeechRecognitionSettingsSection: Int32 {
    case languages
    case messages
    case storage
}

private enum SpeechRecognitionSettingsEntry: ItemListNodeEntry {
    case languagesHeader(String)
    case autoDetect(String, Bool)
    case language(Int32, code: String, title: String, subtitle: String, enabled: Bool)
    case languagesInfo(String)
    case localTranscription(String, Bool)
    case localTranscriptionInfo(String)
    case deleteModels(String)
    case deleteModelsInfo(String)

    var section: ItemListSectionId {
        switch self {
        case .languagesHeader, .autoDetect, .language, .languagesInfo:
            return SpeechRecognitionSettingsSection.languages.rawValue
        case .localTranscription, .localTranscriptionInfo:
            return SpeechRecognitionSettingsSection.messages.rawValue
        case .deleteModels, .deleteModelsInfo:
            return SpeechRecognitionSettingsSection.storage.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .languagesHeader:
            return 0
        case .autoDetect:
            return 1
        case let .language(index, _, _, _, _):
            return 100 + index
        case .languagesInfo:
            return 1000
        case .localTranscription:
            return 1001
        case .localTranscriptionInfo:
            return 1002
        case .deleteModels:
            return 1005
        case .deleteModelsInfo:
            return 1006
        }
    }

    static func ==(lhs: SpeechRecognitionSettingsEntry, rhs: SpeechRecognitionSettingsEntry) -> Bool {
        switch (lhs, rhs) {
        case let (.languagesHeader(a), .languagesHeader(b)), let (.languagesInfo(a), .languagesInfo(b)), let (.localTranscriptionInfo(a), .localTranscriptionInfo(b)), let (.deleteModels(a), .deleteModels(b)), let (.deleteModelsInfo(a), .deleteModelsInfo(b)):
            return a == b
        case let (.autoDetect(a, x), .autoDetect(b, y)), let (.localTranscription(a, x), .localTranscription(b, y)):
            return a == b && x == y
        case let (.language(i, c, t, s, e), .language(j, d, u, r, f)):
            return i == j && c == d && t == u && s == r && e == f
        default:
            return false
        }
    }

    static func <(lhs: SpeechRecognitionSettingsEntry, rhs: SpeechRecognitionSettingsEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! SpeechRecognitionSettingsArguments
        switch self {
        case let .languagesHeader(text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
        case let .autoDetect(title, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.toggleAutoDetect(value)
            })
        case let .language(_, code, title, subtitle, enabled):
            return LocalizationListItem(presentationData: presentationData, systemStyle: .glass, id: code, title: title, subtitle: subtitle, checked: enabled, activity: false, loading: false, editing: LocalizationListItemEditing(editable: false, editing: false, revealed: false, reorderable: false), sectionId: self.section, alwaysPlain: false, action: {
                arguments.toggleLanguage(code)
            }, setItemWithRevealedOptions: { _, _ in }, removeItem: { _ in })
        case let .languagesInfo(text), let .localTranscriptionInfo(text), let .deleteModelsInfo(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .localTranscription(title, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.toggleLocalTranscription(value)
            })
        case let .deleteModels(title):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: title, kind: .destructive, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.deleteModels()
            })
        }
    }
}

/// The pack languages in the screen's order: packs as the server lists them, languages within each.
private func speechPackLanguages(_ catalog: SpeechModelCatalog) -> [String] {
    var result: [String] = []
    for record in catalog.packs {
        for language in record.languages where !result.contains(language) {
            result.append(language)
        }
    }
    return result
}

private func speechRecognitionSettingsEntries(presentationData: PresentationData, settings: SpeechRecognitionSettings, isPremium: Bool, catalog: SpeechModelCatalog, library: SpeechModelLibrary, progress: [Int64: Double], downloadedSize: Int64) -> [SpeechRecognitionSettingsEntry] {
    let strings = presentationData.strings
    let formatting = DataSizeStringFormatting(strings: strings, decimalSeparator: presentationData.dateTimeFormat.decimalSeparator)
    var entries: [SpeechRecognitionSettingsEntry] = []
    entries.append(.languagesHeader(strings.SpeechRecognition_LanguagesHeader.uppercased()))
    entries.append(.autoDetect(strings.SpeechRecognition_AutoDetect, settings.autoDetect))
    if !settings.autoDetect {
        let locale = Locale(identifier: strings.baseLanguageCode)
        var index: Int32 = 0
        for language in speechPackLanguages(catalog) {
            guard let record = catalog.pack(for: language) else {
                continue
            }
            let title = (locale.localizedString(forLanguageCode: language) ?? language).capitalized
            let subtitle: String
            if let value = progress[record.documentId] {
                subtitle = strings.SpeechRecognition_Downloading("\(Int((value * 100.0).rounded(.down)))%").string
            } else if library.isDownloaded(record) {
                subtitle = strings.SpeechRecognition_Downloaded
            } else {
                subtitle = dataSizeString(record.size, formatting: formatting)
            }
            entries.append(.language(index, code: language, title: title, subtitle: subtitle, enabled: settings.enabledLanguages.contains(language)))
            index += 1
        }
    }
    entries.append(.languagesInfo(strings.SpeechRecognition_AutoDetectInfo))
    entries.append(.localTranscription(strings.SpeechRecognition_TranscribeVoiceMessages, settings.transcribesLocally(isPremium: isPremium)))
    entries.append(.localTranscriptionInfo(strings.SpeechRecognition_TranscribeVoiceMessagesInfo))
    if downloadedSize > 0 {
        entries.append(.deleteModels(strings.SpeechRecognition_DeleteModels))
        entries.append(.deleteModelsInfo(strings.SpeechRecognition_DeleteModelsInfo(dataSizeString(downloadedSize, formatting: formatting)).string))
    }
    return entries
}

public func speechRecognitionSettingsController(context: AccountContext) -> ViewController {
    // The guide: opening the speech settings asks for the list again.
    context.engine.messages.requestTranscriptionModelsRefresh()

    let library = ChatInputDictationModels.library
    /// Pack downloads started here, by document: their progress, and the requests (released when the screen goes, so
    /// they finish for next time).
    let progressPromise = ValuePromise<[Int64: Double]>([:], ignoreRepeated: true)
    let progressValue = Atomic<[Int64: Double]>(value: [:])
    let revision = ValuePromise<Int>(0, ignoreRepeated: true)
    let revisionValue = Atomic<Int>(value: 0)
    let requests = Atomic<[SpeechModelRequest]>(value: [])
    let bump: () -> Void = {
        revision.set(revisionValue.modify { $0 + 1 })
    }
    var presentControllerImpl: ((ViewController) -> Void)?

    let updateSettings: (@escaping (SpeechRecognitionSettings) -> SpeechRecognitionSettings) -> Void = { f in
        let _ = updateSpeechRecognitionSettingsInteractively(accountManager: context.sharedContext.accountManager, f).startStandalone()
    }
    /// Enabling a language downloads its pack (an explicit action: on any network).
    let download: (String) -> Void = { language in
        guard let record = ChatInputDictationModels.catalog.pack(for: language), !library.isDownloaded(record) else {
            return
        }
        let documentId = record.documentId
        let request = library.ensure([record], progress: { value in
            progressPromise.set(progressValue.modify { current in
                var updated = current
                updated[documentId] = value
                return updated
            })
        }, completion: { _ in
            progressPromise.set(progressValue.modify { current in
                var updated = current
                updated.removeValue(forKey: documentId)
                return updated
            })
            bump()
        })
        let _ = requests.modify { $0 + [request] }
    }

    let arguments = SpeechRecognitionSettingsArguments(toggleAutoDetect: { value in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let packLanguages = speechPackLanguages(ChatInputDictationModels.catalog)
        let candidates = ChatInputDictationLanguages.candidates(remembered: nil, currentKeyboard: nil, appLanguage: presentationData.strings.baseLanguageCode, keyboards: UITextInputMode.activeInputModes.compactMap { $0.primaryLanguage }, transcribedLanguages: ChatInputDictationLanguages.transcribedLanguages).locales.map { DictationLanguageLabel.label(forIdentifier: $0.identifier) }
        updateSettings { current in
            if value {
                var updated = current
                updated.autoDetect = true
                return updated
            }
            let updated = current.disablingAutoDetect(candidates: candidates, packLanguages: packLanguages)
            Queue.mainQueue().async {
                for language in updated.enabledLanguages {
                    download(language)
                }
            }
            return updated
        }
    }, toggleLanguage: { language in
        let packLanguages = speechPackLanguages(ChatInputDictationModels.catalog)
        updateSettings { current in
            let updated = current.togglingLanguage(language, packLanguages: packLanguages)
            if updated.enabledLanguages.contains(language) && !current.enabledLanguages.contains(language) {
                Queue.mainQueue().async {
                    download(language)
                }
            }
            return updated
        }
    }, toggleLocalTranscription: { value in
        updateSettings { current in
            var updated = current
            updated.localTranscription = value
            return updated
        }
    }, deleteModels: {
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        presentControllerImpl?(textAlertController(context: context, title: nil, text: presentationData.strings.SpeechRecognition_DeleteModelsText, actions: [
            TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
            TextAlertAction(type: .destructiveAction, title: presentationData.strings.Common_Delete, action: {
                ChatInputDictationModels.deleteDownloaded()
                bump()
            })
        ]))
    })

    let sharedData = context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.speechRecognitionSettings])
    let isPremium = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
    |> map { peer -> Bool in
        return peer?.isPremium ?? false
    }
    |> distinctUntilChanged
    let signal = combineLatest(queue: Queue.mainQueue(), context.sharedContext.presentationData, sharedData, isPremium, progressPromise.get(), revision.get())
    |> map { presentationData, sharedData, isPremium, progress, _ -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.speechRecognitionSettings]?.get(SpeechRecognitionSettings.self) ?? SpeechRecognitionSettings.defaultSettings
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(presentationData.strings.SpeechRecognition_Title), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back))
        let entries = speechRecognitionSettingsEntries(presentationData: presentationData, settings: settings, isPremium: isPremium, catalog: ChatInputDictationModels.catalog, library: library, progress: progress, downloadedSize: library.downloadedSize)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, animateChanges: true)
        return (controllerState, (listState, arguments))
    }
    |> afterDisposed {
        for request in requests.swap([]) {
            request.release()
        }
    }

    let controller = ItemListController(context: context, state: signal)
    presentControllerImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    return controller
}
