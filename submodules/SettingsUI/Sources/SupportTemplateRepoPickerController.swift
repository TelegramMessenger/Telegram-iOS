import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import ItemListUI
import PresentationDataUtils
import AccountContext
import SupportTemplates
import ChatListUI

private final class SupportTemplateRepoPickerControllerArguments {
    let toggle: (String) -> Void

    init(toggle: @escaping (String) -> Void) {
        self.toggle = toggle
    }
}

private struct SupportTemplateRepoPickerState: Equatable {
    var selected: Set<String>
    var isImporting: Bool = false
}

private enum SupportTemplateRepoPickerSection: Int32 {
    case languages
    case extras
    case info
}

private enum SupportTemplateRepoPickerEntry: ItemListNodeEntry {
    enum StableId: Hashable {
        case header(Int32)
        case file(String)
        case info
    }

    case header(SupportTemplateRepoPickerSection, index: Int32, text: String)
    case file(SupportTemplateRepoPickerSection, index: Int32, entry: SupportTemplateRepoEntry, status: SupportTemplateRepoEntryStatus, isSelected: Bool, isEnabled: Bool)
    case info(index: Int32)

    var section: ItemListSectionId {
        switch self {
        case let .header(section, _, _), let .file(section, _, _, _, _, _):
            return section.rawValue
        case .info:
            return SupportTemplateRepoPickerSection.info.rawValue
        }
    }

    var stableId: StableId {
        switch self {
        case let .header(section, _, _):
            return .header(section.rawValue)
        case let .file(_, _, entry, _, _, _):
            return .file(entry.url)
        case .info:
            return .info
        }
    }

    private var sortIndex: Int32 {
        switch self {
        case let .header(_, index, _), let .file(_, index, _, _, _, _), let .info(index):
            return index
        }
    }

    static func <(lhs: SupportTemplateRepoPickerEntry, rhs: SupportTemplateRepoPickerEntry) -> Bool {
        return lhs.sortIndex < rhs.sortIndex
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! SupportTemplateRepoPickerControllerArguments
        switch self {
        case let .header(_, _, text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
        case let .file(_, _, entry, status, isSelected, isEnabled):
            let subtitle: String?
            switch status {
            case .imported:
                subtitle = presentationData.strings.Support_Templates_RepoImported
            case .nameInUse:
                subtitle = presentationData.strings.Support_Templates_RepoNameInUse
            case .available:
                subtitle = entry.name == entry.nativeName ? nil : entry.name
            }
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, title: entry.nativeName, subtitle: subtitle, style: .left, checked: isSelected, enabled: isEnabled, zeroSeparatorInsets: false, sectionId: self.section, action: {
                arguments.toggle(entry.url)
            })
        case .info:
            return ItemListTextItem(presentationData: presentationData, text: .plain(presentationData.strings.Support_Templates_RepoPickInfo), sectionId: self.section)
        }
    }
}

private func supportTemplateRepoPickerEntries(strings: PresentationStrings, repo: SupportTemplateRepo, state: SupportTemplateRepoPickerState, files: [SupportTemplatesFileInfo]) -> [SupportTemplateRepoPickerEntry] {
    var entries: [SupportTemplateRepoPickerEntry] = []
    let append: (SupportTemplateRepoPickerSection, String, [SupportTemplateRepoEntry]) -> Void = { section, title, items in
        if items.isEmpty {
            return
        }
        entries.append(.header(section, index: Int32(entries.count), text: title))
        for entry in items {
            let status = supportTemplateRepoEntryStatus(entry, files: files)
            let isSelected = status == .imported || (status == .available && state.selected.contains(entry.url))
            entries.append(.file(section, index: Int32(entries.count), entry: entry, status: status, isSelected: isSelected, isEnabled: status == .available && !state.isImporting))
        }
    }
    append(.languages, strings.Support_Templates_RepoLanguages, repo.languages)
    append(.extras, strings.Support_Templates_RepoExtras, repo.extras)
    entries.append(.info(index: Int32(entries.count)))
    return entries
}

private func supportTemplateRepoAppLanguage(strings: PresentationStrings) -> String {
    let code = strings.baseLanguageCode
    let rawSuffix = "-raw"
    return code.hasSuffix(rawSuffix) ? String(code.dropLast(rawSuffix.count)) : code
}

func supportTemplateRepoPickerController(context: AccountContext, manager: SupportTemplatesManager, repo: SupportTemplateRepo, preselect: Bool) -> ViewController {
    var presentControllerImpl: ((ViewController) -> Void)?

    var initialState = SupportTemplateRepoPickerState(selected: [])
    let initialStrings = context.sharedContext.currentPresentationData.with { $0 }.strings
    if preselect, let url = supportTemplateRepoPreselectedUrl(repo, appLanguage: supportTemplateRepoAppLanguage(strings: initialStrings), files: manager.state.files) {
        initialState.selected.insert(url)
    }
    let statePromise = ValuePromise(initialState, ignoreRepeated: true)
    let stateValue = Atomic(value: initialState)
    let updateState: ((inout SupportTemplateRepoPickerState) -> Void) -> Void = { f in
        statePromise.set(stateValue.modify { state in
            var state = state
            f(&state)
            return state
        })
    }

    let chosenEntries: (SupportTemplateRepoPickerState, [SupportTemplatesFileInfo]) -> [SupportTemplateRepoEntry] = { state, files in
        return repo.entries.filter { state.selected.contains($0.url) && supportTemplateRepoEntryStatus($0, files: files) == .available }
    }

    let arguments = SupportTemplateRepoPickerControllerArguments(toggle: { url in
        updateState { state in
            if state.isImporting {
                return
            }
            if state.selected.remove(url) == nil {
                state.selected.insert(url)
            }
        }
    })

    let importSelected: () -> Void = {
        let state = stateValue.with { $0 }
        let entries = chosenEntries(state, manager.state.files)
        if state.isImporting || entries.isEmpty {
            return
        }
        updateState { $0.isImporting = true }
        manager.importFromRepo(entries, completion: { failures, result in
            updateState { state in
                state.selected = []
                state.isImporting = false
            }
            let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
            supportPresentTemplatesReloadResult(context: context, result: result, repoFailures: failures, successText: strings.Support_Templates_Imported, elevatedLayout: false, present: { controller in
                presentControllerImpl?(controller)
            })
        })
    }

    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, statePromise.get(), supportTemplatesStateSignal(manager: manager))
    |> map { presentationData, state, templates -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let files = templates?.files ?? []
        let rightButton: ItemListNavigationButton
        if state.isImporting {
            rightButton = ItemListNavigationButton(content: .none, style: .activity, enabled: true, action: {
            })
        } else {
            rightButton = ItemListNavigationButton(content: .text(presentationData.strings.Support_Templates_RepoImport), style: .bold, enabled: !chosenEntries(state, files).isEmpty, action: {
                importSelected()
            })
        }
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(presentationData.strings.Support_Templates_RepoPickTitle), leftNavigationButton: nil, rightNavigationButton: rightButton, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: false)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: supportTemplateRepoPickerEntries(strings: presentationData.strings, repo: repo, state: state, files: files), style: .blocks, animateChanges: false)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    presentControllerImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    return controller
}
