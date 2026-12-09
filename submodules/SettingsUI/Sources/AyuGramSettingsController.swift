import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import ItemListUI
import AccountContext
import PresentationDataUtils

private final class AyuGramArguments {
    let update: (AyuGramFeature, Bool) -> Void
    let lock: (AyuGramFeature) -> Void
    let action: (Int32) -> Void
    let openRecord: (AyuGramArchiveRecord) -> Void

    init(update: @escaping (AyuGramFeature, Bool) -> Void = { _, _ in }, lock: @escaping (AyuGramFeature) -> Void = { _ in }, action: @escaping (Int32) -> Void = { _ in }, openRecord: @escaping (AyuGramArchiveRecord) -> Void = { _ in }) {
        self.update = update
        self.lock = lock
        self.action = action
        self.openRecord = openRecord
    }
}

private enum AyuGramEntry: ItemListNodeEntry {
    case header(Int32, String)
    case toggle(Int32, AyuGramFeature, String, Bool, Bool)
    case text(Int32, String)
    case action(Int32, String, String)
    case record(Int32, AyuGramArchiveRecord)

    var stableId: Int32 {
        switch self {
        case let .header(id, _), let .text(id, _), let .action(id, _, _), let .record(id, _): return id
        case let .toggle(id, _, _, _, _): return id
        }
    }
    var section: ItemListSectionId { return stableId >= 1000 ? 1 : stableId / 100 }
    static func < (lhs: AyuGramEntry, rhs: AyuGramEntry) -> Bool { return lhs.stableId < rhs.stableId }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! AyuGramArguments
        switch self {
        case let .header(_, title):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: title, sectionId: self.section)
        case let .toggle(_, feature, title, value, isMember):
            let longPressed: (() -> Void)? = isMember ? { arguments.lock(feature) } : nil
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, maximumNumberOfLines: 2, sectionId: self.section, style: .blocks, updated: { arguments.update(feature, $0) }, longPressed: longPressed)
        case let .text(_, text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .action(id, title, label):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: label, sectionId: self.section, style: .blocks, action: { arguments.action(id) })
        case let .record(_, record):
            let title = record.text.isEmpty ? "📎" : String(record.text.replacingOccurrences(of: "\n", with: " ").prefix(70))
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: record.kind == .deleted ? "DEL" : "EDIT", sectionId: self.section, style: .blocks, action: { arguments.openRecord(record) })
        }
    }
}

private func ayuGramText(_ data: PresentationData, _ ru: String, _ en: String) -> String {
    return data.strings.baseLanguageCode.hasPrefix("ru") ? ru : en
}
private func ayuGramBytes(_ bytes: Int64) -> String {
    return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .memory)
}
private func ayuGramDate(_ timestamp: Int32) -> String {
    return DateFormatter.localizedString(from: Date(timeIntervalSince1970: Double(timestamp)), dateStyle: .medium, timeStyle: .short)
}
private enum AyuGramScreen: Equatable {
    case root, ghost, spy, archive, observations, attachments
    case exceptions(Bool)
}
private typealias AyuGramControllerState = (ItemListControllerState, (ItemListNodeState, AyuGramArguments))

public func ayuGramSettingsController(context: AccountContext) -> ViewController {
    return ayuGramController(context: context, screen: .root)
}

private func ayuGramController(context: AccountContext, screen: AyuGramScreen) -> ViewController {
    var push: ((ViewController) -> Void)?
    var present: ((ViewController) -> Void)?
    var native: ((UIViewController) -> Void)?
    var exceptionKeys: [Int64] = []
    var savedFiles: [AyuGramSavedAttachment] = []
    let arguments = AyuGramArguments(update: { feature, value in
        if AyuGramFeatures.ghostMembers.contains(feature) {
            AyuGramFeatures.setGhostOption(feature, enabled: value)
        } else {
            AyuGramFeatures.setEnabled(value, for: feature)
        }
    }, lock: { feature in
        AyuGramFeatures.setLocked(feature, locked: !AyuGramFeatures.isLocked(feature))
    }, action: { id in
        let data = context.sharedContext.currentPresentationData.with { $0 }
        func exportFiles(_ urls: [URL]) { native?(UIDocumentPickerViewController(forExporting: urls, asCopy: true)) }
        func presentExportError() {
            present?(textAlertController(context: context, title: ayuGramText(data, "Ошибка", "Error"), text: ayuGramText(data, "Не удалось подготовить файл для экспорта.", "The export file could not be prepared."), actions: [TextAlertAction(type: .genericAction, title: data.strings.Common_OK, action: {})]))
        }
        switch screen {
        case .root:
            if id == 1 { push?(ayuGramController(context: context, screen: .ghost)) }
            if id == 2 { push?(ayuGramController(context: context, screen: .spy)) }
            if id == 100 { push?(themeSettingsController(context: context)) }
        case .ghost:
            if id == 300 {
                let picker = UIAlertController(title: ayuGramText(data, "Отправлять без звука", "Send silently"), message: nil, preferredStyle: .alert)
                let titles = [ayuGramText(data, "Никогда", "Never"), ayuGramText(data, "Всегда", "Always"), ayuGramText(data, "В режиме призрака", "In Ghost Mode")]
                for (index, title) in titles.enumerated() {
                    picker.addAction(UIAlertAction(title: title, style: .default, handler: { _ in AyuGramFeatures.silentPosting = index }))
                }
                picker.addAction(UIAlertAction(title: data.strings.Common_Cancel, style: .cancel))
                native?(picker)
            }
        case .spy:
            switch id {
            case 3: push?(ayuGramController(context: context, screen: .exceptions(false)))
            case 4: push?(ayuGramController(context: context, screen: .archive))
            case 102: push?(ayuGramController(context: context, screen: .exceptions(true)))
            case 103: push?(ayuGramController(context: context, screen: .attachments))
            case 105:
                let picker = UIAlertController(title: ayuGramText(data, "Лимит вложений", "Attachment quota"), message: nil, preferredStyle: .alert)
                for limit in AyuGramFeatures.attachmentLimits {
                    picker.addAction(UIAlertAction(title: limit == 0 ? "∞" : ayuGramBytes(limit), style: .default, handler: { _ in AyuGramFeatures.attachmentLimit = limit }))
                }
                picker.addAction(UIAlertAction(title: data.strings.Common_Cancel, style: .cancel))
                native?(picker)
            case 400: push?(ayuGramController(context: context, screen: .observations))
            case 500:
                let _ = (context.engine.messages.exportAyuGramData() |> deliverOnMainQueue).start(next: { url in
                    if let url { exportFiles([url]) } else { presentExportError() }
                })
            default: break
            }
        case let .exceptions(attachments):
            if id == 1 {
                let chooser = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.excludeSecretChats, .excludeRecent, .doNotSearchMessages, .removeSearchHeader], hasContactSelector: false, title: ayuGramText(data, "Добавить исключение", "Add exception")))
                chooser.peerSelected = { [weak chooser] peer, _ in
                    AyuGramFeatures.setExcludedChat(peer.id.toInt64(), title: peer.debugDisplayTitle, excluded: true, attachments: attachments)
                    chooser?.dismiss()
                }
                push?(chooser)
            } else if id >= 1000, Int(id - 1000) < exceptionKeys.count {
                AyuGramFeatures.setExcludedChat(exceptionKeys[Int(id - 1000)], title: "", excluded: false, attachments: attachments)
            }
        case .archive, .observations:
            if id == 1 {
                present?(textAlertController(context: context, title: ayuGramText(data, "Удалить сохранённые записи?", "Delete saved records?"), text: ayuGramText(data, "Будут удалены только записи этого раздела для текущего аккаунта. Вложения сохранятся.", "Only this section’s records for the current account will be deleted. Attachments are kept."), actions: [
                    TextAlertAction(type: .genericAction, title: data.strings.Common_Cancel, action: {}),
                    TextAlertAction(type: .destructiveAction, title: data.strings.Common_Delete, action: {
                        let _ = (screen == .archive ? context.engine.messages.clearAyuGramArchive() : context.engine.messages.clearAyuGramObservations()).start()
                    })
                ]))
            }
        case .attachments:
            if id == 1 {
                let folder = context.engine.messages.ayuGramAttachmentsFolder()
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    exportFiles([folder])
                } catch { presentExportError() }
            } else if id >= 1000, Int(id - 1000) < savedFiles.count, let url = context.engine.messages.ayuGramAttachmentURL(fileName: savedFiles[Int(id - 1000)].fileName) {
                exportFiles([url])
            }
        }
    }, openRecord: { record in
        push?(ayuGramArchiveRecordController(context: context, record: record))
    })

    let archive: Signal<[AyuGramArchiveRecord], NoError> = screen == .archive ? context.engine.messages.ayuGramArchive() : .single([])
    let observations: Signal<[AyuGramObservationRecord], NoError> = screen == .observations ? context.engine.messages.ayuGramObservations() : .single([])
    let files: Signal<([AyuGramSavedAttachment], Int64), NoError> = screen == .spy || screen == .attachments ? context.engine.messages.ayuGramSavedAttachments() : .single(([], 0))
    let signal: Signal<AyuGramControllerState, NoError> = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, ayuGramSettingsChanges(), archive, observations, files)
    |> map { data, _, records, observed, attachmentData -> AyuGramControllerState in
        let text: (String, String) -> String = { ayuGramText(data, $0, $1) }
        var entries: [AyuGramEntry] = []
        var title = "AyuGram"
        switch screen {
        case .root:
            entries = [.action(1, text("Режим призрака", "Ghost Mode"), ""), .action(2, text("Шпион", "Spy"), ""), .action(100, text("Темы и оформление", "Themes and appearance"), ""), .text(200, text("Переключатели действуют для всех аккаунтов в этом приложении. Архив и вложения хранятся отдельно для каждого аккаунта.", "Switches apply to all accounts in this app. Each account has its own archive and saved files."))]
        case .ghost:
            title = text("Режим призрака", "Ghost Mode")
            let options: [(AyuGramFeature, String)] = [(.antiRead, text("Не читать сообщения", "Do not read messages")), (.stealthStories, text("Не читать истории", "Do not view stories")), (.hideOnline, text("Не отправлять «онлайн»", "Do not send online status")), (.antiTyping, text("Не отправлять «печатает»", "Do not send typing status")), (.autoOffline, text("Автоматический «офлайн»", "Automatic offline"))]
            let count = options.filter { AyuGramFeatures.isEffective($0.0) }.count
            entries.append(.toggle(0, .ghostMode, title + "  \(count)/5", AyuGramFeatures.isEnabled(.ghostMode), false))
            for (index, option) in options.enumerated() {
                let name = (AyuGramFeatures.isLocked(option.0) ? "🔒 " : "") + option.1
                entries.append(.toggle(Int32(index + 1), option.0, name, AyuGramFeatures.isEffective(option.0), true))
            }
            entries.append(.text(9, text("Зажмите опцию, чтобы зафиксировать её значение независимо от главного переключателя. «Печатает» также скрывает запись голоса, видео и загрузку файлов. Автоофлайн отправляет статус каждые 5 секунд, пока приложение активно. Уже отправленные запросы отменить нельзя; другие устройства могут раскрывать активность.", "Hold an option to keep its value independent of the master switch. Typing also covers recording and uploads. Automatic offline sends status every 5 seconds while active. Requests already sent cannot be recalled; other devices can reveal activity.")))
            entries.append(.toggle(100, .readOnAction, text("Читать при действиях", "Read on actions"), AyuGramFeatures.isEnabled(.readOnAction), false))
            entries.append(.text(101, text("При отправке сообщения или добавлении реакции отмечает этот чат прочитанным до последнего загруженного сообщения, даже с Anti-Read.", "Sending a message or adding a reaction reads that chat up to the latest stored message, even with Anti-Read.")))
            entries.append(.toggle(200, .scheduledSending, text("Использовать отложку", "Use scheduled sending"), AyuGramFeatures.isEnabled(.scheduledSending), false))
            entries.append(.text(201, text("Создаёт отложенные сообщения: примерно 12 секунд для текста и 30 для вложений. Явно выбранное время сохраняется. Для секретных чатов, ботов и «Избранного» не применяется. Долгая загрузка может задержать отправку; полного скрытия активности не гарантирует.", "Schedules messages about 12 seconds ahead for text and 30 for attachments. Explicit schedules are preserved. Excludes secret chats, bots and Saved Messages. Uploads can delay delivery; this does not guarantee hidden activity.")))
            let silent = [text("Никогда", "Never"), text("Всегда", "Always"), text("В режиме призрака", "In Ghost Mode")]
            entries.append(.action(300, text("Отправлять без звука", "Send silently"), silent[min(2, max(0, AyuGramFeatures.silentPosting))]))
        case .spy:
            title = text("Шпион", "Spy")
            entries = [
                .toggle(0, .antiDelete, text("Сохранять удалённые сообщения", "Save deleted messages"), AyuGramFeatures.isEnabled(.antiDelete), false),
                .toggle(1, .antiEdit, text("Сохранять историю правок", "Save edit history"), AyuGramFeatures.isEnabled(.antiEdit), false),
                .action(3, text("Управление исключениями", "Manage exceptions"), String(AyuGramFeatures.excludedChats().count)),
                .action(4, text("Архив сообщений", "Message archive"), ""),
                .text(5, text("До 500 снимков уже загруженных сообщений при получении удаления или правки. Не восстанавливает сообщения, удалённые до включения. Секретные и исчезающие сообщения исключены.", "Keeps up to 500 stored message snapshots when edits or deletions arrive. Cannot recover messages deleted before enabling. Excludes secret and disappearing messages.")),
                .toggle(100, .saveAttachments, text("Сохранять вложения", "Save attachments"), AyuGramFeatures.isEnabled(.saveAttachments), false),
                .action(102, text("Исключения для вложений", "Attachment exceptions"), String(AyuGramFeatures.excludedChats(attachments: true).count)),
                .action(103, text("Папка вложений", "Attachment folder"), "Saved Attachments"),
                .text(104, text("Занято \(ayuGramBytes(attachmentData.1)). Сохраняет загруженные фото и файлы в отдельную папку. Не включает автозагрузку. Вложения не удаляются автоматически; при заполнении лимита новые копии не создаются.", "Used \(ayuGramBytes(attachmentData.1)). Copies downloaded photos and files to a separate folder. Does not enable auto-download. Files are never evicted automatically; new copies stop when the quota is full.")),
                .action(105, text("Лимит вложений", "Attachment quota"), AyuGramFeatures.attachmentLimit == 0 ? "∞" : ayuGramBytes(AyuGramFeatures.attachmentLimit)),
                .toggle(200, .saveReadDates, text("Сохранять дату чтения", "Save read dates"), AyuGramFeatures.isEnabled(.saveReadDates), false),
                .text(201, text("Сохраняет полученные отметки чтения ваших сообщений. Если сервер не передал дату, указывается приблизительное время наблюдения, а не точное время чтения.", "Keeps received read checkpoints for your messages. Without a server timestamp, shows the approximate observation time, not an exact read date.")),
                .toggle(300, .saveLastOnline, text("Сохранять последний онлайн", "Save last seen online"), AyuGramFeatures.isEnabled(.saveLastOnline), false),
                .text(301, text("Запоминает последний замеченный онлайн из доступных клиенту обновлений. Не раскрывает скрытый статус и не определяет посещения, которые клиент не видел.", "Remembers the latest online time seen in updates available to this client. Does not reveal hidden status or unseen visits.")),
                .action(400, text("Сохранённые даты и онлайн", "Saved read dates and online"), ""),
                .action(500, text("Экспорт базы AyuGram", "Export AyuGram data"), "JSON"),
                .text(501, text("Экспорт включает локальный архив, наблюдения и список вложений этого аккаунта. Сами файлы экспортируются из папки вложений. Данные входа Telegram в экспорт не входят.", "Exports this account’s archive, observations and attachment index. Export the files from the attachment folder. Telegram login credentials are not included."))
            ]
        case let .exceptions(attachments):
            title = attachments ? text("Исключения вложений", "Attachment exceptions") : text("Исключения архива", "Archive exceptions")
            let chats = AyuGramFeatures.excludedChats(attachments: attachments).sorted { $0.value.localizedCaseInsensitiveCompare($1.value) == .orderedAscending }
            exceptionKeys = chats.compactMap { Int64($0.key) }
            entries = [.text(0, text("В этих чатах новые данные не сохраняются. Нажмите на чат, чтобы убрать исключение. Уже сохранённое останется. Исключения архива также действуют на вложения и наблюдения.", "No new data is saved for these chats. Tap a chat to remove the exception. Previously saved data remains. Archive exceptions also apply to attachments and observations.")), .action(1, text("Добавить исключение", "Add exception"), "")]
            for (index, peerId) in exceptionKeys.enumerated() { entries.append(.action(1000 + Int32(index), AyuGramFeatures.excludedChats(attachments: attachments)[String(peerId)] ?? String(peerId), "−")) }
        case .archive:
            title = text("Архив AyuGram", "AyuGram archive")
            entries = [.text(0, text("Записей: \(records.count) из 500. DEL — удалённое, EDIT — версия до изменения.", "Records: \(records.count) of 500. DEL — deleted; EDIT — before an edit.")), .action(1, text("Очистить архив…", "Clear archive…"), "")]
            for (index, record) in records.enumerated() { entries.append(.record(1000 + Int32(index), record)) }
        case .observations:
            title = text("Даты и онлайн", "Read dates and online")
            entries = [.text(0, text("До 2000 записей. Для онлайна хранится последнее наблюдение каждого человека. Отметка чтения относится к сообщениям до указанного ID включительно.", "Up to 2000 records. Online keeps each person’s latest observation. A read checkpoint covers messages up to the displayed ID.")), .action(1, text("Очистить наблюдения…", "Clear observations…"), "")]
            for (index, record) in observed.enumerated() {
                let detail = record.kind == "read" ? text("Прочитано до ID \(record.messageId)", "Read through ID \(record.messageId)") : text("Последний замеченный онлайн", "Last observed online")
                entries.append(.text(1000 + Int32(index), "\(record.title)\n\(detail)\n\(record.approximate ? "≈ " : "")\(ayuGramDate(record.timestamp))"))
            }
        case .attachments:
            title = "Saved Attachments"
            savedFiles = attachmentData.0
            entries = [.text(0, text("Файлов: \(savedFiles.count), занято \(ayuGramBytes(attachmentData.1)). Нажмите файл, чтобы сохранить копию в «Файлы».", "\(savedFiles.count) files, \(ayuGramBytes(attachmentData.1)) used. Tap a file to save a copy to Files.")), .action(1, text("Экспортировать всю папку", "Export entire folder"), "")]
            for (index, file) in savedFiles.enumerated() { entries.append(.action(1000 + Int32(index), file.fileName, ayuGramBytes(file.bytes))) }
        }
        return (ItemListControllerState(presentationData: ItemListPresentationData(data), title: .text(title), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: data.strings.Common_Back)), (ItemListNodeState(presentationData: ItemListPresentationData(data), entries: entries, style: .blocks, animateChanges: false), arguments))
    }
    let controller = ItemListController(context: context, state: signal)
    push = { [weak controller] in controller?.push($0) }
    present = { [weak controller] in controller?.present($0, in: .window(.root)) }
    native = { [weak controller] in controller?.present($0, animated: true) }
    return controller
}

private func ayuGramArchiveRecordController(context: AccountContext, record: AyuGramArchiveRecord) -> ViewController {
    var native: ((UIViewController) -> Void)?
    var savedFiles: [AyuGramSavedAttachment] = []
    let arguments = AyuGramArguments(action: { id in
        let index = Int(id - 1000)
        guard index >= 0, index < savedFiles.count, let url = context.engine.messages.ayuGramAttachmentURL(fileName: savedFiles[index].fileName) else { return }
        native?(UIDocumentPickerViewController(forExporting: [url], asCopy: true))
    })
    let signal: Signal<AyuGramControllerState, NoError> = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, context.engine.messages.ayuGramSavedAttachments())
    |> map { data, attachments -> AyuGramControllerState in
        var entries: [AyuGramEntry] = [
            .header(0, record.kind == .deleted ? "DEL" : "EDIT"),
            .text(1, "\(record.chatTitle)\n\(record.author)\n\(ayuGramDate(record.timestamp))\nID: \(record.messageId)"),
            .text(2, record.text.isEmpty ? ayuGramText(data, "Сообщение содержало вложение.", "The message contained an attachment.") : record.text), .text(3, ayuGramText(data, "Сохранено: \(ayuGramDate(record.capturedAt))", "Saved: \(ayuGramDate(record.capturedAt))"))
        ]
        savedFiles = attachments.0.filter { $0.peerId == record.peerId && $0.messageId == record.messageId && record.savedAttachmentNames.contains($0.fileName) }
        for (index, file) in savedFiles.enumerated() { entries.append(.action(1000 + Int32(index), file.fileName, ayuGramBytes(file.bytes))) }
        return (ItemListControllerState(presentationData: ItemListPresentationData(data), title: .text("AyuGram"), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: data.strings.Common_Back)), (ItemListNodeState(presentationData: ItemListPresentationData(data), entries: entries, style: .blocks, animateChanges: false), arguments))
    }
    let controller = ItemListController(context: context, state: signal)
    native = { [weak controller] in controller?.present($0, animated: true) }
    return controller
}
