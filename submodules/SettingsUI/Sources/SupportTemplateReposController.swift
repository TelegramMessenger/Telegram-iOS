import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import ItemListUI
import PresentationDataUtils
import AccountContext
import AlertUI
import SupportTemplates
import TranslateUI
import ChatListUI

private final class SupportTemplateReposControllerArguments {
    let updateUrl: (String) -> Void
    let openUrl: () -> Void
    let openRepo: (String) -> Void
    let setRevealedRepo: (String?, String?) -> Void
    let removeRepo: (String) -> Void

    init(updateUrl: @escaping (String) -> Void, openUrl: @escaping () -> Void, openRepo: @escaping (String) -> Void, setRevealedRepo: @escaping (String?, String?) -> Void, removeRepo: @escaping (String) -> Void) {
        self.updateUrl = updateUrl
        self.openUrl = openUrl
        self.openRepo = openRepo
        self.setRevealedRepo = setRevealedRepo
        self.removeRepo = removeRepo
    }
}

private struct SupportTemplateReposState: Equatable {
    var url: String = ""
    var isOpening: Bool = false
    var revealedRepo: String?

    var canOpenUrl: Bool {
        return !self.isOpening && !trimmedString(self.url).isEmpty
    }
}

private enum SupportTemplateReposSection: Int32 {
    case add
    case saved
}

private enum SupportTemplateReposEntry: ItemListNodeEntry {
    enum StableId: Hashable {
        case addHeader
        case url
        case open
        case addInfo
        case savedHeader
        case repo(String)
        case savedInfo
    }

    case addHeader
    case url(String, isEnabled: Bool)
    case open(isEnabled: Bool)
    case addInfo
    case savedHeader
    case repo(index: Int32, url: String, info: String, isRevealed: Bool)
    case savedInfo

    var section: ItemListSectionId {
        switch self {
        case .addHeader, .url, .open, .addInfo:
            return SupportTemplateReposSection.add.rawValue
        case .savedHeader, .repo, .savedInfo:
            return SupportTemplateReposSection.saved.rawValue
        }
    }

    var stableId: StableId {
        switch self {
        case .addHeader:
            return .addHeader
        case .url:
            return .url
        case .open:
            return .open
        case .addInfo:
            return .addInfo
        case .savedHeader:
            return .savedHeader
        case let .repo(_, url, _, _):
            return .repo(url)
        case .savedInfo:
            return .savedInfo
        }
    }

    private var sortIndex: Int32 {
        switch self {
        case .addHeader:
            return 0
        case .url:
            return 1
        case .open:
            return 2
        case .addInfo:
            return 3
        case .savedHeader:
            return 4
        case let .repo(index, _, _, _):
            return 5 + index
        case .savedInfo:
            return Int32.max
        }
    }

    static func <(lhs: SupportTemplateReposEntry, rhs: SupportTemplateReposEntry) -> Bool {
        return lhs.sortIndex < rhs.sortIndex
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! SupportTemplateReposControllerArguments
        switch self {
        case .addHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: presentationData.strings.Support_Templates_RepoAddHeader, sectionId: self.section)
        case let .url(text, isEnabled):
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(), text: text, placeholder: "https://", type: .regular(capitalization: false, autocorrection: false), returnKeyType: .go, clearType: .onFocus, enabled: isEnabled, sectionId: self.section, textUpdated: { value in
                arguments.updateUrl(value)
            }, action: {
                arguments.openUrl()
            })
        case let .open(isEnabled):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: presentationData.strings.Support_Templates_RepoOpen, kind: isEnabled ? .generic : .disabled, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.openUrl()
            })
        case .addInfo:
            return ItemListTextItem(presentationData: presentationData, text: .plain(presentationData.strings.Support_Templates_RepoAddInfo), sectionId: self.section)
        case .savedHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: presentationData.strings.Support_Templates_RepoSavedHeader, sectionId: self.section)
        case let .repo(_, url, info, isRevealed):
            return LocalizationListItem(presentationData: presentationData, systemStyle: .glass, id: url, title: supportTemplateRepoTitle(url), subtitle: info, checked: false, activity: false, loading: false, editing: LocalizationListItemEditing(editable: true, editing: false, revealed: isRevealed, reorderable: false), sectionId: self.section, alwaysPlain: false, action: {
                arguments.openRepo(url)
            }, setItemWithRevealedOptions: { id, fromId in
                arguments.setRevealedRepo(id, fromId)
            }, removeItem: { id in
                arguments.removeRepo(id)
            })
        case .savedInfo:
            return ItemListTextItem(presentationData: presentationData, text: .plain(presentationData.strings.Support_Templates_RepoSavedInfo), sectionId: self.section)
        }
    }
}

private func supportTemplateRepoInfo(strings: PresentationStrings, repo: SupportTemplateRepoSaved, files: [SupportTemplatesFileInfo]) -> String {
    let format = repo.version.isEmpty ? strings.Support_Templates_RepoInfo : strings.Support_Templates_RepoInfoVersion
    return format
        .replacingOccurrences(of: "{imported}", with: "\(supportTemplateRepoImportedCount(repo.fileUrls, files: files))")
        .replacingOccurrences(of: "{total}", with: "\(repo.fileUrls.count)")
        .replacingOccurrences(of: "{version}", with: repo.version)
}

private func supportTemplateRepoOpenErrorText(_ error: SupportTemplateRepoOpenError, presentationData: PresentationData) -> String {
    switch error {
    case .invalidUrl:
        return supportTemplatesFileChangeErrorText(.invalidUrl, presentationData: presentationData)
    case let .fetch(error):
        return supportTemplatesFileChangeErrorText(.fetch(error), presentationData: presentationData)
    case .notList:
        return presentationData.strings.Support_Templates_RepoErrorNotList
    }
}

private func supportTemplateReposEntries(strings: PresentationStrings, state: SupportTemplateReposState, templates: SupportTemplatesState?) -> [SupportTemplateReposEntry] {
    var entries: [SupportTemplateReposEntry] = [
        .addHeader,
        .url(state.url, isEnabled: !state.isOpening),
        .open(isEnabled: state.canOpenUrl),
        .addInfo
    ]
    if let templates, !templates.repos.isEmpty {
        entries.append(.savedHeader)
        for (index, repo) in templates.repos.enumerated() {
            entries.append(.repo(index: Int32(index), url: repo.url, info: supportTemplateRepoInfo(strings: strings, repo: repo, files: templates.files), isRevealed: repo.url == state.revealedRepo))
        }
        entries.append(.savedInfo)
    }
    return entries
}

func supportTemplateReposController(context: AccountContext, manager: SupportTemplatesManager) -> ViewController {
    var presentControllerImpl: ((ViewController) -> Void)?
    var pushControllerImpl: ((ViewController) -> Void)?
    var endEditingImpl: (() -> Void)?

    let statePromise = ValuePromise(SupportTemplateReposState(), ignoreRepeated: true)
    let stateValue = Atomic(value: SupportTemplateReposState())
    let updateState: ((inout SupportTemplateReposState) -> Void) -> Void = { f in
        statePromise.set(stateValue.modify { state in
            var state = state
            f(&state)
            return state
        })
    }

    let open: (String, Bool) -> Void = { url, fromField in
        if stateValue.with({ $0.isOpening }) {
            return
        }
        endEditingImpl?()
        updateState { $0.isOpening = true }
        manager.openRepo(url, completion: { opened in
            updateState { state in
                state.isOpening = false
                if fromField, case .repo = opened {
                    state.url = ""
                }
            }
            switch opened {
            case let .repo(repo, isNew):
                pushControllerImpl?(supportTemplateRepoPickerController(context: context, manager: manager, repo: repo, preselect: isNew))
            case let .failed(error):
                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                presentControllerImpl?(textAlertController(context: context, title: presentationData.strings.Support_Templates_RepoErrorTitle, text: supportTemplateRepoOpenErrorText(error, presentationData: presentationData), actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {
                })]))
            }
        })
    }

    let arguments = SupportTemplateReposControllerArguments(updateUrl: { url in
        updateState { $0.url = url }
    }, openUrl: {
        let state = stateValue.with { $0 }
        if state.canOpenUrl {
            open(state.url, true)
        }
    }, openRepo: { url in
        open(url, false)
    }, setRevealedRepo: { id, fromId in
        updateState { state in
            if (id == nil && fromId == state.revealedRepo) || (id != nil && fromId == nil) {
                state.revealedRepo = id
            }
        }
    }, removeRepo: { url in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        presentControllerImpl?(textAlertController(context: context, title: nil, text: presentationData.strings.Support_Templates_RepoRemoveText.replacingOccurrences(of: "{name}", with: supportTemplateRepoTitle(url)), actions: [TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {
        }), TextAlertAction(type: .destructiveAction, title: presentationData.strings.Support_Templates_RemoveFileAction, action: {
            manager.removeRepo(url)
        })]))
    })

    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, statePromise.get(), supportTemplatesStateSignal(manager: manager))
    |> map { presentationData, state, templates -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let rightButton = state.isOpening ? ItemListNavigationButton(content: .none, style: .activity, enabled: true, action: {
        }) : nil
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(presentationData.strings.Support_Templates_Repos), leftNavigationButton: nil, rightNavigationButton: rightButton, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: false)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: supportTemplateReposEntries(strings: presentationData.strings, state: state, templates: templates), style: .blocks, animateChanges: true)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    presentControllerImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    pushControllerImpl = { [weak controller] c in
        controller?.push(c)
    }
    endEditingImpl = { [weak controller] in
        controller?.view.endEditing(true)
    }
    return controller
}
