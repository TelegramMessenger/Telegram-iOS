import Foundation
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import ItemListUI
import AccountContext
import PresentationDataUtils

private final class AyuGramArguments {
    let update: (AyuGramFeature, Bool) -> Void
    let action: (Int32) -> Void
    let openRecord: (AyuGramArchiveRecord) -> Void

    init(update: @escaping (AyuGramFeature, Bool) -> Void, action: @escaping (Int32) -> Void, openRecord: @escaping (AyuGramArchiveRecord) -> Void) {
        self.update = update
        self.action = action
        self.openRecord = openRecord
    }
}

private enum AyuGramEntry: ItemListNodeEntry {
    case header(Int32, String)
    case toggle(Int32, AyuGramFeature, String, Bool, Bool)
    case text(Int32, String)
    case action(Int32, String)
    case record(Int32, AyuGramArchiveRecord)

    var stableId: Int32 {
        switch self {
        case let .header(id, _), let .text(id, _), let .action(id, _), let .record(id, _):
            return id
        case let .toggle(id, _, _, _, _):
            return id
        }
    }

    var section: ItemListSectionId { return stableId >= 1000 ? 1 : stableId / 100 }

    static func < (lhs: AyuGramEntry, rhs: AyuGramEntry) -> Bool { return lhs.stableId < rhs.stableId }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! AyuGramArguments
        switch self {
        case let .header(_, title):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: title, sectionId: self.section)
        case let .toggle(_, feature, title, value, enabled):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, enableInteractiveChanges: enabled, enabled: enabled, sectionId: self.section, style: .blocks, updated: { value in
                arguments.update(feature, value)
            })
        case let .text(_, text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .action(id, title):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: "", sectionId: self.section, style: .blocks, action: { arguments.action(id) })
        case let .record(_, record):
            let title = String(record.text.replacingOccurrences(of: "\n", with: " ").prefix(70))
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: record.kind == .deleted ? "DEL" : "EDIT", sectionId: self.section, style: .blocks, action: { arguments.openRecord(record) })
        }
    }
}

private func ayuGramText(_ data: PresentationData, _ ru: String, _ en: String) -> String {
    return data.strings.baseLanguageCode.hasPrefix("ru") ? ru : en
}

public func ayuGramSettingsController(context: AccountContext) -> ViewController {
    var push: ((ViewController) -> Void)?
    let arguments = AyuGramArguments(update: { feature, value in
        AyuGramFeatures.setEnabled(value, for: feature)
    }, action: { id in
        switch id {
        case 103: push?(ayuGramArchiveController(context: context))
        case 200: push?(themeSettingsController(context: context))
        default: break
        }
    }, openRecord: { _ in })

    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, ayuGramSettingsChanges())
    |> map { data, _ -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let ghost = AyuGramFeatures.isEnabled(.ghostMode)
        var entries: [AyuGramEntry] = [.header(0, ayuGramText(data, "ПРИВАТНОСТЬ", "PRIVACY"))]
        let features: [(AyuGramFeature, String)] = [
            (.ghostMode, "Ghost Mode"), (.antiRead, "Anti-Read"), (.antiTyping, "Anti-Typing"),
            (.antiRecording, "Anti-Recording"), (.stealthStories, "Stealth Stories")
        ]
        for (index, item) in features.enumerated() {
            entries.append(.toggle(Int32(index + 1), item.0, item.1, AyuGramFeatures.isEffective(item.0), item.0 == .ghostMode || !ghost))
        }
        entries.append(.text(9, ayuGramText(data,
            "Ghost Mode скрывает онлайн, прочтение сообщений, набор текста, запись голоса и видео и просмотр историй. Чаты и истории остаются непрочитанными. Настройки действуют для всех аккаунтов в этом приложении. Включайте до открытия чата: уже отправленные запросы отменить нельзя. Другие устройства и отправка сообщений могут раскрывать активность.",
            "Ghost Mode hides online presence, message reads, typing, voice/video recording and story views. Chats and stories stay unread. These switches apply to all accounts in this app. Enable before opening a chat: requests already sent cannot be recalled. Other devices and sending messages can reveal activity.")))
        entries.append(.header(100, ayuGramText(data, "ЛОКАЛЬНЫЙ АРХИВ ТЕКСТОВ", "LOCAL TEXT ARCHIVE")))
        entries.append(.toggle(101, .antiDelete, "Anti-Delete", AyuGramFeatures.isEnabled(.antiDelete), true))
        entries.append(.toggle(102, .antiEdit, "Anti-Edit", AyuGramFeatures.isEnabled(.antiEdit), true))
        entries.append(.action(103, ayuGramText(data, "Удалённые и версии до редактирования", "Deleted texts and edit history")))
        entries.append(.text(104, ayuGramText(data,
            "Сохраняет до 500 текстов при получении обновления об удалении или редактировании. Только уже загруженные сообщения, пока функция включена. Медиафайлы, секретные и исчезающие сообщения не сохраняются. Архив отдельный для каждого аккаунта и удаляется кнопкой внутри него.",
            "Keeps up to 500 text snapshots when deletion or edit updates arrive. Only messages already stored while enabled. Media files, secret chats and disappearing messages are excluded. Each account has its own archive with a clear button.")))
        entries.append(.action(200, ayuGramText(data, "Темы и оформление", "Themes and appearance")))
        return (ItemListControllerState(presentationData: ItemListPresentationData(data), title: .text("AyuGram"), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: data.strings.Common_Back)),
            (ItemListNodeState(presentationData: ItemListPresentationData(data), entries: entries, style: .blocks, animateChanges: false), arguments))
    }
    let controller = ItemListController(context: context, state: signal)
    push = { [weak controller] next in controller?.push(next) }
    return controller
}

private func ayuGramArchiveController(context: AccountContext) -> ViewController {
    var push: ((ViewController) -> Void)?
    var confirmClear: (() -> Void)?
    let arguments = AyuGramArguments(update: { _, _ in }, action: { id in
        if id == 1 { confirmClear?() }
    }, openRecord: { record in
        push?(ayuGramArchiveRecordController(context: context, record: record))
    })
    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, context.engine.messages.ayuGramArchive())
    |> map { data, records -> (ItemListControllerState, (ItemListNodeState, Any)) in
        var entries: [AyuGramEntry] = [
            .text(0, ayuGramText(data, "Текстов: \(records.count) из 500. DEL — удалённое, EDIT — версия до изменения.", "Texts: \(records.count) of 500. DEL — deleted; EDIT — before an edit.")),
            .action(1, ayuGramText(data, "Очистить архив…", "Clear archive…"))
        ]
        for (index, record) in records.enumerated() { entries.append(.record(1000 + Int32(index), record)) }
        return (ItemListControllerState(presentationData: ItemListPresentationData(data), title: .text(ayuGramText(data, "Архив AyuGram", "AyuGram archive")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: data.strings.Common_Back)),
            (ItemListNodeState(presentationData: ItemListPresentationData(data), entries: entries, style: .blocks, animateChanges: false), arguments))
    }
    let controller = ItemListController(context: context, state: signal)
    push = { [weak controller] next in controller?.push(next) }
    confirmClear = { [weak controller] in
        let data = context.sharedContext.currentPresentationData.with { $0 }
        controller?.present(textAlertController(context: context, title: ayuGramText(data, "Очистить архив?", "Clear archive?"), text: ayuGramText(data, "Сохранённые тексты этого аккаунта будут удалены с устройства.", "Saved texts for this account will be removed from this device."), actions: [
            TextAlertAction(type: .genericAction, title: data.strings.Common_Cancel, action: {}),
            TextAlertAction(type: .destructiveAction, title: data.strings.Common_Delete, action: {
                let _ = context.engine.messages.clearAyuGramArchive().start()
            })
        ]), in: .window(.root))
    }
    return controller
}

private func ayuGramArchiveRecordController(context: AccountContext, record: AyuGramArchiveRecord) -> ViewController {
    let arguments = AyuGramArguments(update: { _, _ in }, action: { _ in }, openRecord: { _ in })
    let signal = context.sharedContext.presentationData
    |> map { data -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let date = DateFormatter.localizedString(from: Date(timeIntervalSince1970: Double(record.timestamp)), dateStyle: .medium, timeStyle: .short)
        let captured = DateFormatter.localizedString(from: Date(timeIntervalSince1970: Double(record.capturedAt)), dateStyle: .medium, timeStyle: .short)
        let entries: [AyuGramEntry] = [
            .header(0, record.kind == .deleted ? "DEL" : "EDIT"),
            .text(1, "\(record.chatTitle)\n\(record.author)\n\(date)\nID: \(record.messageId)"),
            .text(2, record.text),
            .text(3, ayuGramText(data, "Сохранено: \(captured)", "Saved: \(captured)"))
        ]
        return (ItemListControllerState(presentationData: ItemListPresentationData(data), title: .text("AyuGram"), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: data.strings.Common_Back)),
            (ItemListNodeState(presentationData: ItemListPresentationData(data), entries: entries, style: .blocks, animateChanges: false), arguments))
    }
    return ItemListController(context: context, state: signal)
}
