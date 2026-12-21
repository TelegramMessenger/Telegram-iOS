import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import PresentationDataUtils
import AccountContext
import TelegramStringFormatting
import FormScreen

private struct PhoneLabelArguments {
    let selectLabel: (String) -> Void
    let complete: () -> Void
    let cancel: () -> Void
}

private struct PhoneLabelState: Equatable {
    var currentLabel: String
}

private enum PhoneLabelSection: Int32 {
    case labels
}

private enum PhoneLabelEntryId: Hashable {
    case label(String)
}

private enum PhoneLabelEntry: Comparable {
    case label(Int, PresentationTheme, String, String, Bool)
    
    var section: Int32 {
        switch self {
        case .label:
            return PhoneLabelSection.labels.rawValue
        }
    }
    
    var stableId: PhoneLabelEntryId {
        switch self {
        case let .label(_, _, label, _, _):
            return .label(label)
        }
    }
    
    var index: Int {
        switch self {
        case let .label(index, _, _, _, _):
            return index
        }
    }
    
    static func <(lhs: PhoneLabelEntry, rhs: PhoneLabelEntry) -> Bool {
        return lhs.index < rhs.index
    }
    
    func formElement(arguments: PhoneLabelArguments) -> FormElement {
        switch self {
        case let .label(_, _, value, text, selected):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .checkbox(FormCheckbox(title: text, isChecked: selected, action: {
                arguments.selectLabel(value)
            }))))
        }
    }
}

private func phoneLabelEntries(presentationData: PresentationData, state: PhoneLabelState) -> [PhoneLabelEntry] {
    var entries: [PhoneLabelEntry] = []
    
    let labels: [String] = [
        "_$!<Work>!$_",
        "X-iPhone",
        "_$!<Mobile>!$_",
        "_$!<Main>!$_",
        "_$!<Pager>!$_",
        "_$!<Other>!$_",
    ]
    
    for label in labels {
        entries.append(.label(entries.count, presentationData.theme, label, localizedPhoneNumberLabel(label: label, strings: presentationData.strings), state.currentLabel == label))
    }
    
    return entries
}

public func phoneLabelController(context: AccountContext, currentLabel: String, completion: @escaping (String) -> Void) -> ViewController {
    let statePromise = ValuePromise(PhoneLabelState(currentLabel: currentLabel))
    let stateValue = Atomic(value: PhoneLabelState(currentLabel: currentLabel))
    let updateState: ((PhoneLabelState) -> PhoneLabelState) -> Void = { f in
        statePromise.set(stateValue.modify { f($0) })
    }
    
    var completeImpl: (() -> Void)?
    var cancelImpl: (() -> Void)?
    
    let arguments = PhoneLabelArguments(selectLabel: { label in
        updateState { state in
            var state = state
            state.currentLabel = label
            return state
        }
    }, complete: {
        completeImpl?()
    }, cancel: {
        cancelImpl?()
    })
    
    let signal = combineLatest(context.sharedContext.presentationData, statePromise.get())
        |> map { presentationData, state -> FormScreenContent in
            let leftNavigationButton = FormBarButton(content: .close, style: .regular, action: {
                arguments.cancel()
            })
            
            let rightNavigationButton = FormBarButton(content: .done, style: .bold, action: {
                arguments.complete()
            })
            
            let entries = phoneLabelEntries(presentationData: presentationData, state: state)
            return FormScreenContent(
                presentationData: presentationData,
                title: presentationData.strings.PhoneLabel_Title,
                backTitle: presentationData.strings.Common_Back,
                leftButton: leftNavigationButton,
                rightButton: rightNavigationButton,
                animateChanges: true,
                sections: formSections(entries, section: { AnyHashable($0.section) }, element: { $0.formElement(arguments: arguments) })
            )
    }
    
    let controller = FormScreen(context: context, content: signal)
    controller.navigationPresentation = .modal
    
    completeImpl = { [weak controller] in
        let currentLabel = stateValue.with({ $0 }).currentLabel
        completion(currentLabel)
        controller?.dismiss()
    }
    
    cancelImpl = { [weak controller] in
        controller?.dismiss()
    }
    
    return controller
}
