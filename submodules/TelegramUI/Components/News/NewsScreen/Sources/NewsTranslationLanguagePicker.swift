import Foundation
import UIKit
import Display
import SwiftSignalKit
import AccountContext
import TelegramPresentationData
import ItemListUI
import TranslateUI

/// What a News language picker picks (layer 237: For you's translation). It saves nothing: its caller does, when it
/// should (the "Don't translate posts in" chips a second after the last change, the settings sheet as it closes).
enum NewsTranslationLanguagePickerMode {
    /// "Do Not Translate": several languages (normalized), each toggled; every change is reported.
    case doNotTranslate(selected: [String], updated: ([String]) -> Void)
    /// "Translate To": one language; a tap picks it, reports it and closes.
    case translateTo(selected: String, picked: (String) -> Void)
}

private final class NewsTranslationLanguagePickerArguments {
    let updateQuery: (String) -> Void
    let select: (String) -> Void

    init(updateQuery: @escaping (String) -> Void, select: @escaping (String) -> Void) {
        self.updateQuery = updateQuery
        self.select = select
    }
}

private enum NewsTranslationLanguagePickerSection: Int32 {
    case search
    case languages
}

private enum NewsTranslationLanguagePickerEntryId: Hashable {
    case search
    case language(String)
}

private enum NewsTranslationLanguagePickerEntry: ItemListNodeEntry {
    case search(placeholder: String, query: String)
    case language(index: Int, code: String, title: String, subtitle: String, isSelected: Bool)

    var section: ItemListSectionId {
        switch self {
        case .search:
            return NewsTranslationLanguagePickerSection.search.rawValue
        case .language:
            return NewsTranslationLanguagePickerSection.languages.rawValue
        }
    }

    var stableId: NewsTranslationLanguagePickerEntryId {
        switch self {
        case .search:
            return .search
        case let .language(_, code, _, _, _):
            return .language(code)
        }
    }

    private var sortIndex: Int {
        switch self {
        case .search:
            return -1
        case let .language(index, _, _, _, _):
            return index
        }
    }

    static func <(lhs: NewsTranslationLanguagePickerEntry, rhs: NewsTranslationLanguagePickerEntry) -> Bool {
        return lhs.sortIndex < rhs.sortIndex
    }

    static func ==(lhs: NewsTranslationLanguagePickerEntry, rhs: NewsTranslationLanguagePickerEntry) -> Bool {
        switch lhs {
        case let .search(placeholder, query):
            if case .search(placeholder, query) = rhs {
                return true
            }
            return false
        case let .language(index, code, title, subtitle, isSelected):
            if case .language(index, code, title, subtitle, isSelected) = rhs {
                return true
            }
            return false
        }
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! NewsTranslationLanguagePickerArguments
        switch self {
        case let .search(placeholder, query):
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(), text: query, placeholder: placeholder, type: .regular(capitalization: false, autocorrection: false), returnKeyType: .search, clearType: .always, sectionId: self.section, textUpdated: { text in
                arguments.updateQuery(text)
            }, action: {
            })
        case let .language(_, code, title, subtitle, isSelected):
            return LocalizationListItem(presentationData: presentationData, systemStyle: .glass, id: code, title: title, subtitle: subtitle, checked: isSelected, activity: false, loading: false, editing: LocalizationListItemEditing(editable: false, editing: false, revealed: false, reorderable: false), sectionId: self.section, alwaysPlain: false, action: {
                arguments.select(code)
            }, setItemWithRevealedOptions: nil, removeItem: nil)
        }
    }
}

/// A language as the picker lists it: its name in the app's language, and in its own.
private struct NewsPickerLanguage {
    let code: String
    let title: String
    let subtitle: String
}

/// The languages a picker offers: for Do Not Translate as detection names them (one Portuguese), for Translate To every
/// target translation supports. Those selected when it opened first, then the rest by name.
private func newsPickerLanguages(mode: NewsTranslationLanguagePickerMode, strings: PresentationStrings) -> [NewsPickerLanguage] {
    var codes: [String] = []
    let initiallySelected: [String]
    switch mode {
    case let .doNotTranslate(selected, _):
        for code in supportedTranslationLanguages.map(normalizeTranslationLanguage) where !codes.contains(code) {
            codes.append(code)
        }
        initiallySelected = selected
    case let .translateTo(selected, _):
        codes = supportedTranslationLanguages
        initiallySelected = [selected]
    }
    let languages = codes.map { code -> NewsPickerLanguage in
        let locale = Locale(identifier: code)
        let ownName = (code.contains("-") ? locale.localizedString(forIdentifier: code) : locale.localizedString(forLanguageCode: code))?.capitalized(with: locale)
        let title = newsTranslationLanguageName(code, strings: strings)
        return NewsPickerLanguage(code: code, title: title, subtitle: ownName ?? title)
    }
    let first = initiallySelected.compactMap { code in languages.first(where: { $0.code == code }) }
    let rest = languages.filter { !initiallySelected.contains($0.code) }.sorted(by: { $0.title.localizedCompare($1.title) == .orderedAscending })
    return first + rest
}

/// "Do Not Translate" (checkmarks, several) or "Translate To" (one): a modal list of the languages translation supports,
/// searchable by name in either language or by code, with an X to close.
func newsTranslationLanguagePicker(context: AccountContext, mode: NewsTranslationLanguagePickerMode) -> ViewController {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let languages = newsPickerLanguages(mode: mode, strings: presentationData.strings)

    let initialSelection: [String]
    switch mode {
    case let .doNotTranslate(selected, _):
        initialSelection = selected
    case let .translateTo(selected, _):
        initialSelection = [selected]
    }
    let selection = ValuePromise<[String]>(initialSelection, ignoreRepeated: true)
    let selectionValue = Atomic<[String]>(value: initialSelection)
    let query = ValuePromise<String>("", ignoreRepeated: true)

    var dismissImpl: (() -> Void)?
    let arguments = NewsTranslationLanguagePickerArguments(updateQuery: { text in
        query.set(text)
    }, select: { code in
        switch mode {
        case let .doNotTranslate(_, updated):
            let updatedSelection = selectionValue.modify { current in
                return current.contains(code) ? current.filter { $0 != code } : current + [code]
            }
            selection.set(updatedSelection)
            updated(updatedSelection)
        case let .translateTo(_, picked):
            let _ = selectionValue.swap([code])
            selection.set([code])
            picked(code)
            dismissImpl?()
        }
    })

    let title: String
    switch mode {
    case .doNotTranslate:
        title = presentationData.strings.DoNotTranslate_Title
    case .translateTo:
        title = presentationData.strings.News_Translation_TranslateTo_Title
    }

    let signal = combineLatest(queue: Queue.mainQueue(), context.sharedContext.presentationData, selection.get(), query.get())
    |> map { presentationData, selection, query -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var entries: [NewsTranslationLanguagePickerEntry] = [.search(placeholder: presentationData.strings.Common_Search, query: query)]
        for (index, language) in languages.enumerated() {
            if !trimmed.isEmpty && ![language.title, language.subtitle, language.code].contains(where: { $0.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil }) {
                continue
            }
            entries.append(.language(index: index, code: language.code, title: language.title, subtitle: language.subtitle, isSelected: selection.contains(language.code)))
        }
        let leftNavigationButton = ItemListNavigationButton(content: .icon(.close), style: .regular, enabled: true, action: {
            dismissImpl?()
        })
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(title), leftNavigationButton: leftNavigationButton, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: false)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, animateChanges: false)
        return (controllerState, (listState, arguments))
    }

    // Pushed as a modal sheet, which takes the focus from News (its reads end until it closes).
    let controller = ItemListController(context: context, state: signal)
    controller.navigationPresentation = .modal
    controller.enableInteractiveDismiss = true
    dismissImpl = { [weak controller] in
        controller?.view.endEditing(true)
        controller?.dismiss()
    }
    return controller
}
