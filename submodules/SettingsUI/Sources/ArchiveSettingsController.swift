import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import FormScreen
import PresentationDataUtils
import AccountContext
import UndoUI

private final class ArchiveSettingsControllerArguments {
    let updateUnmuted: (Bool) -> Void
    let updateFolders: (Bool) -> Void
    let updateUnknown: (Bool?) -> Void
    
    init(
        updateUnmuted: @escaping (Bool) -> Void,
        updateFolders: @escaping (Bool) -> Void,
        updateUnknown: @escaping (Bool?) -> Void
    ) {
        self.updateUnmuted = updateUnmuted
        self.updateFolders = updateFolders
        self.updateUnknown = updateUnknown
    }
}

private enum ArchiveSettingsSection: Int32 {
    case unmuted
    case folders
    case unknown
}

private enum ArchiveSettingsControllerEntry: Comparable {
    case unmutedHeader
    case unmutedValue(Bool)
    case unmutedFooter
    
    case foldersHeader
    case foldersValue(Bool)
    case foldersFooter
    
    case unknownHeader
    case unknownValue(isOn: Bool, isLocked: Bool)
    case unknownFooter
    
    var section: Int32 {
        switch self {
        case .unmutedHeader, .unmutedValue, .unmutedFooter:
            return ArchiveSettingsSection.unmuted.rawValue
        case .foldersHeader, .foldersValue, .foldersFooter:
            return ArchiveSettingsSection.folders.rawValue
        case .unknownHeader, .unknownValue, .unknownFooter:
            return ArchiveSettingsSection.unknown.rawValue
        }
    }
    
    var stableId: Int32 {
        switch self {
        case .unmutedHeader:
            return 0
        case .unmutedValue:
            return 1
        case .unmutedFooter:
            return 2
        case .foldersHeader:
            return 3
        case .foldersValue:
            return 4
        case .foldersFooter:
            return 5
        case .unknownHeader:
            return 6
        case .unknownValue:
            return 7
        case .unknownFooter:
            return 8
        }
    }
        
    static func <(lhs: ArchiveSettingsControllerEntry, rhs: ArchiveSettingsControllerEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }
    
    func formElement(presentationData: PresentationData, arguments: ArchiveSettingsControllerArguments) -> FormElement {
        switch self {
        case .unmutedHeader:
            return .header(presentationData.strings.ArchiveSettings_UnmutedChatsHeader)
        case let .unmutedValue(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: presentationData.strings.ArchiveSettings_KeepArchived, isOn: value, isEnabled: true, updated: { value in
                arguments.updateUnmuted(value)
            }))))
        case .unmutedFooter:
            return .footer(.markdown(presentationData.strings.ArchiveSettings_UnmutedChatsFooter))
        case .foldersHeader:
            return .header(presentationData.strings.ArchiveSettings_FolderChatsHeader)
        case let .foldersValue(value):
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: presentationData.strings.ArchiveSettings_KeepArchived, isOn: value, isEnabled: true, updated: { value in
                arguments.updateFolders(value)
            }))))
        case .foldersFooter:
            return .footer(.markdown(presentationData.strings.ArchiveSettings_FolderChatsFooter))
        case .unknownHeader:
            return .header(presentationData.strings.ArchiveSettings_UnknownChatsHeader)
        case let .unknownValue(isOn, isLocked):
            // Locked for an account that may not set it: a tap on the row explains why (ItemList's `displayLocked` and
            // `activatedWhileDisabled`).
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .toggle(FormToggle(title: presentationData.strings.ArchiveSettings_AutomaticallyArchive, isOn: isOn, isEnabled: true, mode: isLocked ? .locked : .regular, updated: { value in
                arguments.updateUnknown(value)
            }, activatedWhileLocked: {
                arguments.updateUnknown(nil)
            }))))
        case .unknownFooter:
            return .footer(.markdown(presentationData.strings.ArchiveSettings_UnknownChatsFooter))
        }
    }
}

private func archiveSettingsControllerEntries(
    presentationData: PresentationData,
    settings: GlobalPrivacySettings,
    isPremium: Bool,
    isPremiumEnabled: Bool
) -> [ArchiveSettingsControllerEntry] {
    var entries: [ArchiveSettingsControllerEntry] = []
    
    entries.append(.unmutedHeader)
    entries.append(.unmutedValue(settings.keepArchivedUnmuted))
    entries.append(.unmutedFooter)
    
    if !settings.keepArchivedUnmuted {
        entries.append(.foldersHeader)
        entries.append(.foldersValue(settings.keepArchivedFolders))
        entries.append(.foldersFooter)
    }
    
    if isPremium || isPremiumEnabled {
        entries.append(.unknownHeader)
        entries.append(.unknownValue(isOn: isPremium && settings.automaticallyArchiveAndMuteNonContacts, isLocked: !isPremium))
        entries.append(.unknownFooter)
    }
    
    return entries
}

public func archiveSettingsController(context: AccountContext) -> ViewController {
    let updateDisposable = MetaDisposable()
    
    updateDisposable.set(context.engine.privacy.requestAccountPrivacySettings().start())
    
    var presentUndoImpl: ((UndoOverlayContent) -> Void)?
    var presentPremiumImpl: (() -> Void)?
    
    let arguments = ArchiveSettingsControllerArguments(
        updateUnmuted: { value in
            let _ = context.engine.privacy.updateAccountKeepArchivedUnmuted(value: value).start()
        },
        updateFolders: { value in
            let _ = context.engine.privacy.updateAccountKeepArchivedFolders(value: value).start()
        },
        updateUnknown: { value in
            if let value {
                let _ = context.engine.privacy.updateAccountAutoArchiveChats(value: value).start()
            } else {
                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                presentUndoImpl?(.premiumPaywall(title: nil, text: presentationData.strings.ArchiveSettings_TooltipPremiumRequired, customUndoText: nil, timeout: nil, linkAction: { _ in
                    presentPremiumImpl?()
                }))
            }
        }
    )
    
    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.GlobalPrivacy()),
        context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.App()),
        context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
    )
    |> deliverOnMainQueue
    |> map { presentationData, settings, appConfiguration, accountPeer -> FormScreenContent in
        var presentationData = presentationData

        let updatedTheme = presentationData.theme.withModalBlocksBackground()
        presentationData = presentationData.withUpdated(theme: updatedTheme)
        
        let isPremium = accountPeer?.isPremium ?? false
        let isPremiumDisabled = PremiumConfiguration.with(appConfiguration: appConfiguration).isPremiumDisabled
        
        let entries = archiveSettingsControllerEntries(
            presentationData: presentationData,
            settings: settings,
            isPremium: isPremium,
            isPremiumEnabled: !isPremiumDisabled
        )
        return FormScreenContent(
            presentationData: presentationData,
            title: presentationData.strings.ArchiveSettings_Title,
            backTitle: presentationData.strings.Common_Back,
            rightButton: nil,
            animateChanges: true,
            sections: formSections(entries, section: { AnyHashable($0.section) }, element: { $0.formElement(presentationData: presentationData, arguments: arguments) })
        )
    }
    
    let controller = FormScreen(context: context, content: signal)
    controller.navigationPresentation = .modal
    
    presentUndoImpl = { [weak controller] content in
        guard let controller else {
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        controller.present(UndoOverlayController(presentationData: presentationData, content: content, elevatedLayout: false, action: { _ in
            return false
        }), in: .current)
    }
    presentPremiumImpl = { [weak controller] in
        guard let controller else {
            return
        }
        let premiumController = context.sharedContext.makePremiumIntroController(context: context, source: .settings, forceDark: false, dismissed: nil)
        controller.push(premiumController)
    }
    
    return controller
}
