import Foundation
import UIKit
import AccountContext
import ContextUI
import Display
import PresentationDataUtils
import SearchBarNode
import SearchUI
import SupportTemplates
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import UndoUI

private func supportTemplatesSizeText(presentationData: PresentationData) -> String {
    return dataSizeString(supportTemplatesMaxFileSize, formatting: DataSizeStringFormatting(presentationData: presentationData))
}

public func supportTemplatesErrorText(_ error: SupportTemplatesError, presentationData: PresentationData) -> String {
    let strings = presentationData.strings
    switch error {
    case let .file(name, problem):
        switch problem {
        case .wrongName:
            return strings.Support_Templates_ErrorWrongName.replacingOccurrences(of: "{name}", with: name)
        case .notText:
            return strings.Support_Templates_ErrorNotText.replacingOccurrences(of: "{name}", with: name)
        case .noTemplates:
            return strings.Support_Templates_ErrorNoTemplates.replacingOccurrences(of: "{name}", with: name)
        case .tooLarge:
            return strings.Support_Templates_ErrorTooLarge.replacingOccurrences(of: "{size}", with: supportTemplatesSizeText(presentationData: presentationData)).replacingOccurrences(of: "{name}", with: name)
        }
    case let .importFailed(name):
        return strings.Support_Templates_ErrorImport.replacingOccurrences(of: "{name}", with: name)
    case let .unreadable(name):
        return strings.Support_Templates_ErrorUnreadable.replacingOccurrences(of: "{name}", with: name)
    case let .invalidUrl(name, url):
        return strings.Support_Templates_ErrorInvalidUrl.replacingOccurrences(of: "{url}", with: url).replacingOccurrences(of: "{name}", with: name)
    case let .updateFailed(name, url, problem):
        let text: String
        switch problem {
        case let .fetch(.network(description)):
            text = strings.Support_Templates_ErrorUpdateNetwork.replacingOccurrences(of: "{reason}", with: description)
        case .fetch(.noData):
            text = strings.Support_Templates_ErrorUpdateNoData
        case let .fetch(.http(status)):
            text = strings.Support_Templates_ErrorUpdateHttp.replacingOccurrences(of: "{status}", with: "\(status)")
        case .fetch(.tooLarge):
            text = strings.Support_Templates_ErrorUpdateTooLarge.replacingOccurrences(of: "{size}", with: supportTemplatesSizeText(presentationData: presentationData))
        case .notText:
            text = strings.Support_Templates_ErrorUpdateNotText
        case .noTemplates:
            text = strings.Support_Templates_ErrorUpdateNoTemplates
        }
        return text.replacingOccurrences(of: "{url}", with: url).replacingOccurrences(of: "{name}", with: name)
    case let .saveFailed(name):
        return strings.Support_Templates_ErrorSave.replacingOccurrences(of: "{name}", with: name)
    }
}

public func supportTemplatesFileChangeErrorText(_ error: SupportTemplatesFileChangeError, presentationData: PresentationData) -> String {
    let strings = presentationData.strings
    switch error {
    case .wrongName:
        return strings.Support_Templates_FileErrorWrongName
    case .nameTaken:
        return strings.Support_Templates_FileErrorNameTaken
    case .fileMissing:
        return strings.Support_Templates_FileErrorMissing
    case .invalidUrl:
        return strings.Support_Templates_FileErrorInvalidUrl
    case let .fetch(.network(description)):
        return strings.Support_Templates_FileErrorNetwork.replacingOccurrences(of: "{reason}", with: description)
    case .fetch(.noData):
        return strings.Support_Templates_FileErrorNoData
    case let .fetch(.http(status)):
        return strings.Support_Templates_FileErrorHttp.replacingOccurrences(of: "{status}", with: "\(status)")
    case .fetch(.tooLarge):
        return strings.Support_Templates_FileErrorTooLarge.replacingOccurrences(of: "{size}", with: supportTemplatesSizeText(presentationData: presentationData))
    case .notText:
        return strings.Support_Templates_FileErrorNotText
    case .noTemplates:
        return strings.Support_Templates_FileErrorNoTemplates
    case .saveFailed:
        return strings.Support_Templates_FileErrorSave
    }
}

public func supportPresentTemplatesReloadResult(context: AccountContext, result: SupportTemplatesReloadResult, repoFailures: [SupportTemplateRepoFailure] = [], successText: String, elevatedLayout: Bool, present: @escaping (ViewController) -> Void) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let errors = repoFailures.map { failure in
        return presentationData.strings.Support_Templates_RepoFileError.replacingOccurrences(of: "{error}", with: supportTemplatesFileChangeErrorText(failure.error, presentationData: presentationData)).replacingOccurrences(of: "{name}", with: failure.fileName)
    } + result.errors.map { supportTemplatesErrorText($0, presentationData: presentationData) }
    var updated: String?
    if !result.updatedFiles.isEmpty {
        updated = presentationData.strings.Support_Templates_Updated.replacingOccurrences(of: "{files}", with: result.updatedFiles.joined(separator: ", "))
    }
    if errors.isEmpty {
        let text = updated.flatMap { "\(successText) \($0)" } ?? successText
        present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: text, timeout: nil, customUndoText: nil), elevatedLayout: elevatedLayout, action: { _ in
            return false
        }))
    } else {
        let text = (errors + (updated.flatMap { [$0] } ?? [])).joined(separator: "\n\n")
        present(textAlertController(context: context, title: presentationData.strings.Support_Templates_ErrorsTitle, text: text, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {
        })]))
    }
}

public func supportReloadTemplatesAction(context: AccountContext, present: @escaping (ViewController) -> Void) -> () -> Void {
    guard let supportContext = context.supportContext, let manager = context.supportTemplates else {
        return {}
    }
    let reload: () -> Void = {
        guard supportContext.allowsHardwarePress(of: .reloadTemplates) else {
            return
        }
        manager.reload(completion: { result in
            Queue.mainQueue().async {
                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                supportPresentTemplatesReloadResult(context: context, result: result, successText: presentationData.strings.Support_Templates_Reloaded, elevatedLayout: true, present: present)
            }
        })
    }
    return reload
}

public func supportTemplatesReloadKeyShortcuts(context: AccountContext, strings: PresentationStrings, present: @escaping (ViewController) -> Void) -> [KeyShortcut] {
    guard let supportContext = context.supportContext else {
        return []
    }
    return supportKeyShortcuts(combos: supportContext.shortcutCombos(.reloadTemplates), title: supportShortcutTitle(.reloadTemplates, strings: strings), perform: supportReloadTemplatesAction(context: context, present: present))
}

public func supportShortcutTitle(_ action: SupportShortcutAction, strings: PresentationStrings) -> String {
    switch action {
    case .previousChat:
        return strings.Support_Shortcuts_PreviousChat
    case .nextChat:
        return strings.Support_Shortcuts_NextChat
    case .previousOpenedChat:
        return strings.Support_Shortcuts_PreviousOpenedChat
    case .nextOpenedChat:
        return strings.Support_Shortcuts_NextOpenedChat
    case .muteChat:
        return strings.Support_Shortcuts_MuteChat
    case .sendAndStay:
        return strings.Support_Shortcuts_SendAndStay
    case .closeChat:
        return strings.Support_Shortcuts_CloseChat
    case .reloadTemplates:
        return strings.Support_Templates_Reload
    case .showCurrentChat:
        return strings.Support_Shortcuts_ShowCurrentChat
    case .openAbuseBot:
        return strings.Support_Shortcuts_OpenAbuseBot
    }
}

public func supportTypedText(_ key: UIKey, appending: Bool) -> String? {
    var modifiers: SupportKeyCombo.Modifiers = []
    if key.modifierFlags.contains(.shift) {
        modifiers.insert(.shift)
    }
    if key.modifierFlags.contains(.control) {
        modifiers.insert(.control)
    }
    if key.modifierFlags.contains(.alternate) {
        modifiers.insert(.alternate)
    }
    if key.modifierFlags.contains(.command) {
        modifiers.insert(.command)
    }
    return supportSearchTypedText(key.characters, modifiers: modifiers, appending: appending)
}

public func chatListSupportIsOnScreen(_ list: ViewController, layout: ContainerViewLayout?) -> Bool {
    guard let tabController = list.parent as? TabBarController else {
        return false
    }
    if let layout, case .regular = layout.metrics.widthClass {
        return true
    }
    return (list.navigationController as? NavigationController)?.topViewController === tabController
}

public func chatListSupportHasOpenChat(_ list: ViewController) -> Bool {
    return (list.navigationController as? NavigationController)?.viewControllers.contains(where: { $0 is ChatController }) ?? false
}

public func chatListSupportTakesTypedText(_ list: ViewController, layout: ContainerViewLayout?) -> Bool {
    guard let tabController = list.parent as? TabBarController, let navigationController = list.navigationController as? NavigationController else {
        return false
    }
    return chatListSupportIsOnScreen(list, layout: layout) && !chatListSupportHasOpenChat(list) && navigationController.viewControllers.last === tabController && !navigationController.displayNode.accessibilityElementsHidden && !tabController.displayNode.accessibilityElementsHidden && !navigationController.globalOverlayControllers.contains(where: { $0 is ContextController })
}

public func chatListSupportAttachTabBarSearchBar(_ list: ViewController, searchDisplayController: SearchDisplayController?, pendingText: String?) {
    if let searchBarNode = list.currentTabBarSearchNode?() as? SearchBarNode {
        searchDisplayController?.setSearchBar(searchBarNode)
        searchBarNode.activate()
        if let pendingText {
            searchBarNode.text = pendingText
        }
    }
}

public func chatListSupportAppendTabBarSearchText(_ list: ViewController, text: String) -> Bool {
    guard let searchBarNode = list.currentTabBarSearchNode?() as? SearchBarNode else {
        return false
    }
    searchBarNode.text += text
    searchBarNode.activate()
    return true
}

public struct ChatListSupportKeyShortcutActions {
    public let present: (ViewController) -> Void
    public let selectChat: (_ downward: Bool) -> Void
    public let showCurrentChat: () -> Void
    public let openAbuseBot: () -> Void
    public let openChatHistory: (_ steps: Int) -> Void

    public init(present: @escaping (ViewController) -> Void, selectChat: @escaping (_ downward: Bool) -> Void, showCurrentChat: @escaping () -> Void, openAbuseBot: @escaping () -> Void, openChatHistory: @escaping (_ steps: Int) -> Void) {
        self.present = present
        self.selectChat = selectChat
        self.showCurrentChat = showCurrentChat
        self.openAbuseBot = openAbuseBot
        self.openChatHistory = openChatHistory
    }
}

public func chatListSupportKeyShortcuts(context: AccountContext, list: ViewController, layout: @escaping () -> ContainerViewLayout?, strings: PresentationStrings, actions: ChatListSupportKeyShortcutActions) -> [KeyShortcut] {
    guard let supportContext = context.supportContext else {
        return []
    }
    var shortcuts: [KeyShortcut] = []
    shortcuts.append(contentsOf: supportTemplatesReloadKeyShortcuts(context: context, strings: strings, present: actions.present))
    shortcuts.append(contentsOf: supportKeyShortcuts(combos: supportContext.shortcutCombos(.previousChat), title: nil, perform: {
        actions.selectChat(false)
    }))
    shortcuts.append(contentsOf: supportKeyShortcuts(combos: supportContext.shortcutCombos(.nextChat), title: nil, perform: {
        actions.selectChat(true)
    }))
    shortcuts.append(contentsOf: supportKeyShortcuts(combos: supportContext.shortcutCombos(.showCurrentChat), title: supportShortcutTitle(.showCurrentChat, strings: strings), perform: actions.showCurrentChat))
    shortcuts.append(contentsOf: supportKeyShortcuts(combos: supportContext.shortcutCombos(.openAbuseBot), title: supportShortcutTitle(.openAbuseBot, strings: strings), perform: { [weak list] in
        guard let list, chatListSupportIsOnScreen(list, layout: layout()), supportContext.allowsHardwarePress(of: .openAbuseBot) else {
            return
        }
        actions.openAbuseBot()
    }))
    if !chatListSupportHasOpenChat(list) {
        for (action, steps) in [(SupportShortcutAction.previousOpenedChat, 0), (SupportShortcutAction.nextOpenedChat, 1)] {
            shortcuts.append(contentsOf: supportKeyShortcuts(combos: supportContext.shortcutCombos(action), title: supportShortcutTitle(action, strings: strings), perform: {
                actions.openChatHistory(steps)
            }))
        }
    }
    return shortcuts
}

public func chatListSupportOpenChatHistory(context: AccountContext, list: ViewController, layout: ContainerViewLayout?, steps: Int, open: @escaping (EnginePeer) -> Void) {
    guard let supportContext = context.supportContext, chatListSupportIsOnScreen(list, layout: layout), !chatListSupportHasOpenChat(list), supportContext.allowsHardwarePress(of: .chatHistory), let peerId = supportContext.chatHistoryTarget(steps: steps) else {
        return
    }
    let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
    |> deliverOnMainQueue).startStandalone(next: { [weak list] peer in
        guard let list, let peer, !chatListSupportHasOpenChat(list), supportContext.chatHistoryTarget(steps: steps) == peerId else {
            return
        }
        supportContext.moveChatHistory(steps: steps)
        open(peer)
    })
}

public func chatListSupportInstallPreviewShortcuts(context: AccountContext, list: ViewController, contextController: ContextController, peer: EnginePeer?, open: @escaping (EnginePeer) -> Void, move: @escaping (ContextController, _ downward: Bool) -> Void) {
    guard let supportContext = context.supportContext else {
        return
    }
    list.view.window?.endEditing(true)
    contextController.returnKeyAction = { [weak list, weak contextController] in
        guard list != nil, let contextController, let peer, supportContext.allowsHardwarePress(of: .composerReturn) else {
            return
        }
        contextController.additionalKeyShortcuts = []
        contextController.returnKeyAction = nil
        contextController.dismissWithoutContent()
        open(peer)
    }
    contextController.additionalKeyShortcuts = supportKeyShortcuts(combos: supportContext.shortcutCombos(.previousChat), title: nil, wantsPriorityOverText: true, perform: { [weak list, weak contextController] in
        if list != nil, let contextController {
            move(contextController, false)
        }
    }) + supportKeyShortcuts(combos: supportContext.shortcutCombos(.nextChat), title: nil, wantsPriorityOverText: true, perform: { [weak list, weak contextController] in
        if list != nil, let contextController {
            move(contextController, true)
        }
    })
}

public func chatListSupportPreviewNeighbour(context: AccountContext, peerId: EnginePeer.Id, chatListFilterId: Int32?, downward: Bool) -> Signal<EnginePeer?, NoError> {
    let accountPeerId = context.account.peerId
    return context.engine.messages.supportChatListNeighbour(peerId: peerId, chatListFilterId: chatListFilterId, downward: downward, getFilterPredicate: { data in
        return chatListFilterPredicate(filter: data, accountPeerId: accountPeerId)
    })
}

public func chatListSupportSwitchPreview(_ contextController: ContextController, to rowNode: ChatListItemNode) {
    contextController.additionalKeyShortcuts = []
    contextController.returnKeyAction = nil
    contextController.dismissWithoutContent()
    rowNode.supportActivatePreview()
}

public func supportKeyShortcuts(combos: [SupportKeyCombo], title: String?, wantsPriorityOverText: Bool = false, perform: @escaping () -> Void) -> [KeyShortcut] {
    return combos.enumerated().map { index, combo in
        return KeyShortcut(title: index == 0 ? (title ?? "") : "", input: supportKeyCommandInput(combo.key), modifiers: supportKeyCommandModifiers(combo.modifiers), wantsPriorityOverText: wantsPriorityOverText, action: perform)
    }
}

private func supportKeyCommandInput(_ key: String) -> String {
    switch key {
    case SupportKeyCombo.escapeKey:
        return UIKeyCommand.inputEscape
    case SupportKeyCombo.upKey:
        return UIKeyCommand.inputUpArrow
    case SupportKeyCombo.downKey:
        return UIKeyCommand.inputDownArrow
    case "Left":
        return UIKeyCommand.inputLeftArrow
    case "Right":
        return UIKeyCommand.inputRightArrow
    default:
        if key.hasPrefix("F"), Int(key.dropFirst()) != nil {
            return "UIKeyInput\(key)"
        }
        return key
    }
}

private func supportKeyCommandModifiers(_ modifiers: SupportKeyCombo.Modifiers) -> UIKeyModifierFlags {
    var result: UIKeyModifierFlags = []
    if modifiers.contains(.shift) {
        result.insert(.shift)
    }
    if modifiers.contains(.control) {
        result.insert(.control)
    }
    if modifiers.contains(.alternate) {
        result.insert(.alternate)
    }
    if modifiers.contains(.command) {
        result.insert(.command)
    }
    return result
}
