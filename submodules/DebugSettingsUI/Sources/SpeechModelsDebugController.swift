import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import FormScreen
import PresentationDataUtils
import AccountContext
import ChatInputDictation
import ChatInputDictationEngine

/// Debug Settings ▸ Speech Models: the server's speech model records (`messages.getTranscriptionModels`) as this
/// account has them, which of them are on the device, and the two actions the spec asks for
/// (`docs/superpowers/specs/2026-11-16-tinyasr-server-models-design.md`).
private final class SpeechModelsDebugControllerArguments {
    let deleteDownloaded: () -> Void
    let refreshList: () -> Void

    init(deleteDownloaded: @escaping () -> Void, refreshList: @escaping () -> Void) {
        self.deleteDownloaded = deleteDownloaded
        self.refreshList = refreshList
    }
}

private enum SpeechModelsDebugSection: Int32 {
    case records
    case actions
}

private enum SpeechModelsDebugEntry: Comparable {
    case header(String)
    case record(index: Int, title: String, label: String)
    case empty
    case deleteDownloaded
    case refreshList

    var section: Int32 {
        switch self {
        case .header, .record, .empty:
            return SpeechModelsDebugSection.records.rawValue
        case .deleteDownloaded, .refreshList:
            return SpeechModelsDebugSection.actions.rawValue
        }
    }

    var stableId: Int64 {
        switch self {
        case .header:
            return 0
        case let .record(index, _, _):
            return 1 + Int64(index)
        case .empty:
            return 1000
        case .deleteDownloaded:
            return 2000
        case .refreshList:
            return 2001
        }
    }

    static func <(lhs: SpeechModelsDebugEntry, rhs: SpeechModelsDebugEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func formElement(arguments: SpeechModelsDebugControllerArguments) -> FormElement {
        switch self {
        case let .header(text):
            return .header(text)
        case let .record(_, title, label):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .disclosure(FormDisclosure(title: title, value: label, icon: nil, titleIcon: nil, action: nil))))
        case .empty:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .disclosure(FormDisclosure(title: "No records", value: "", icon: nil, titleIcon: nil, action: nil))))
        case .deleteDownloaded:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Delete Downloaded", style: .destructive, action: {
                arguments.deleteDownloaded()
            }))))
        case .refreshList:
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .action(FormAction(title: "Refresh List", style: .generic, action: {
                arguments.refreshList()
            }))))
        }
    }
}

private func speechModelsDebugEntries(catalog: SpeechModelCatalog, library: SpeechModelLibrary) -> [SpeechModelsDebugEntry] {
    var entries: [SpeechModelsDebugEntry] = []
    entries.append(.header("SERVER RECORDS (CLIENT VERSION \(transcriptionModelsClientVersion()))"))
    if catalog.records.isEmpty {
        entries.append(.empty)
    }
    for (index, record) in catalog.records.enumerated() {
        let state: String
        if library.isDownloaded(record) {
            state = "downloaded"
        } else if library.localURL(for: record) != nil {
            state = "older file"
        } else {
            state = "not downloaded"
        }
        let megabytes = String(format: "%.1f MB", Double(record.size) / 1_000_000.0)
        entries.append(.record(index: index, title: "\(record.languages.joined(separator: ", ")) v\(record.version)", label: "\(megabytes), \(state)"))
    }
    entries.append(.deleteDownloaded)
    entries.append(.refreshList)
    return entries
}

public func speechModelsDebugController(context: AccountContext) -> ViewController {
    let library = ChatInputDictationModels.library
    let arguments = SpeechModelsDebugControllerArguments(deleteDownloaded: {
        ChatInputDictationModels.deleteDownloaded()
    }, refreshList: {
        let _ = context.engine.messages.refreshTranscriptionModels().startStandalone()
    })
    // The list as stored, and the files' state, which downloads change: looked at again every second.
    let ticks: Signal<Void, NoError> = (.single(Void()) |> then(.complete() |> delay(1.0, queue: Queue.mainQueue()))) |> restart
    let signal = combineLatest(context.sharedContext.presentationData, context.engine.messages.cachedTranscriptionModels(), ticks)
    |> deliverOnMainQueue
    |> map { presentationData, _, _ -> FormScreenContent in
        let entries = speechModelsDebugEntries(catalog: ChatInputDictationModels.catalog, library: library)
        return FormScreenContent(
            presentationData: presentationData,
            title: "Speech Models",
            backTitle: presentationData.strings.Common_Back,
            rightButton: nil,
            // ItemList's default for this screen.
            animateChanges: true,
            sections: formSections(entries, section: { AnyHashable($0.section) }, element: { $0.formElement(arguments: arguments) })
        )
    }
    return FormScreen(context: context, content: signal)
}
