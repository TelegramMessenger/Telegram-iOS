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

enum AutomaticDownloadConnectionType {
    case cellular
    case wifi
    
    var automaticDownloadNetworkType: MediaAutoDownloadNetworkType {
        switch self {
            case .cellular:
                return .cellular
            case .wifi:
                return .wifi
        }
    }
}

private final class AutodownloadMediaConnectionTypeControllerArguments {
    let toggleMaster: (Bool) -> Void
    let changePreset: (AutomaticDownloadDataUsage) -> Void
    let customize: (AutomaticDownloadCategory) -> Void
    
    init(toggleMaster: @escaping (Bool) -> Void, changePreset: @escaping (AutomaticDownloadDataUsage) -> Void, customize: @escaping (AutomaticDownloadCategory) -> Void) {
        self.toggleMaster = toggleMaster
        self.changePreset = changePreset
        self.customize = customize
    }
}

private enum AutodownloadMediaCategorySection: Int32 {
    case master
    case dataUsage
    case types
}

public enum AutodownloadMediaCategoryEntryTag: Hashable {
    case master
    case usage
    case photos
    case stories
    case videos
    case files
}

private enum AutodownloadMediaCategoryEntry: Comparable {
    case master(PresentationTheme, String, Bool)
    case dataUsageHeader(PresentationTheme, String)
    case dataUsageItem(PresentationTheme, PresentationStrings, AutomaticDownloadDataUsage, Int?, Bool)
    case typesHeader(PresentationTheme, String)
    case photos(PresentationTheme, String, String, Bool)
    case stories(PresentationTheme, String, String, Bool)
    case videos(PresentationTheme, String, String, Bool)
    case files(PresentationTheme, String, String, Bool)
    case voiceMessagesInfo(PresentationTheme, String)
    
    var section: Int32 {
        switch self {
            case .master:
                return AutodownloadMediaCategorySection.master.rawValue
            case .dataUsageHeader, .dataUsageItem:
                return AutodownloadMediaCategorySection.dataUsage.rawValue
            case .typesHeader, .photos, .stories, .videos, .files, .voiceMessagesInfo:
                return AutodownloadMediaCategorySection.types.rawValue
        }
    }
    
    var stableId: Int32 {
        switch self {
            case .master:
                return 0
            case .dataUsageHeader:
                return 1
            case .dataUsageItem:
                return 2
            case .typesHeader:
                return 3
            case .photos:
                return 4
            case .stories:
                return 5
            case .videos:
                return 6
            case .files:
                return 7
            case .voiceMessagesInfo:
                return 8
        }
    }
    
    static func ==(lhs: AutodownloadMediaCategoryEntry, rhs: AutodownloadMediaCategoryEntry) -> Bool {
        switch lhs {
            case let .master(lhsTheme, lhsText, lhsValue):
                if case let .master(rhsTheme, rhsText, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .dataUsageHeader(lhsTheme, lhsText):
                if case let .dataUsageHeader(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
            case let .dataUsageItem(lhsTheme, lhsStrings, lhsValue, lhsCustomPosition, lhsEnabled):
                if case let .dataUsageItem(rhsTheme, rhsStrings, rhsValue, rhsCustomPosition, rhsEnabled) = rhs, lhsTheme === rhsTheme, lhsStrings == rhsStrings, lhsValue == rhsValue, lhsCustomPosition == rhsCustomPosition, lhsEnabled == rhsEnabled {
                    return true
                } else {
                    return false
                }
            case let .typesHeader(lhsTheme, lhsText):
                if case let .typesHeader(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
            case let .photos(lhsTheme, lhsText, lhsValue, lhsEnabled):
                if case let .photos(rhsTheme, rhsText, rhsValue, rhsEnabled) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue, lhsEnabled == rhsEnabled {
                    return true
                } else {
                    return false
                }
            case let .stories(lhsTheme, lhsText, lhsValue, lhsEnabled):
                if case let .stories(rhsTheme, rhsText, rhsValue, rhsEnabled) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue, lhsEnabled == rhsEnabled {
                    return true
                } else {
                    return false
                }
            case let .videos(lhsTheme, lhsText, lhsValue, lhsEnabled):
                if case let .videos(rhsTheme, rhsText, rhsValue, rhsEnabled) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue, lhsEnabled == rhsEnabled {
                    return true
                } else {
                    return false
                }
            case let .files(lhsTheme, lhsText, lhsValue, lhsEnabled):
                if case let .files(rhsTheme, rhsText, rhsValue, rhsEnabled) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue, lhsEnabled == rhsEnabled {
                    return true
                } else {
                    return false
                }
            case let .voiceMessagesInfo(lhsTheme, lhsText):
                if case let .voiceMessagesInfo(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
        }
    }
    
    static func <(lhs: AutodownloadMediaCategoryEntry, rhs: AutodownloadMediaCategoryEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }
    
    func formElement(arguments: AutodownloadMediaConnectionTypeControllerArguments) -> FormElement {
        let id = AnyHashable(self.stableId)
        switch self {
            case let .master(_, text, value):
                return .row(FormRow(id: id, tag: AutodownloadMediaCategoryEntryTag.master, kind: .toggle(FormToggle(title: text, isOn: value, isEnabled: true, updated: { value in
                    arguments.toggleMaster(value)
                }))))
            case let .dataUsageHeader(_, text):
                return .header(text)
            case let .dataUsageItem(_, strings, value, customPosition, enabled):
                let labels = autodownloadDataUsageLabels(low: strings.AutoDownloadSettings_DataUsageLow, medium: strings.AutoDownloadSettings_DataUsageMedium, high: strings.AutoDownloadSettings_DataUsageHigh, custom: strings.AutoDownloadSettings_DataUsageCustom, customPosition: customPosition)
                return .row(FormRow(id: id, tag: AutodownloadMediaCategoryEntryTag.usage, kind: .slider(FormSlider(
                    content: .stops(labels: labels, selectedIndex: autodownloadDataUsageStop(value, customPosition: customPosition), markPositions: true),
                    title: nil,
                    isEnabled: enabled,
                    accessibilityLabel: strings.AutoDownloadSettings_DataUsage,
                    updated: { value in
                        if case let .stop(stop) = value, let usage = autodownloadDataUsage(stop: stop, customPosition: customPosition) {
                            arguments.changePreset(usage)
                        }
                    }
                ))))
            case let .typesHeader(_, text):
                return .header(text)
            case let .photos(_, text, value, enabled):
                return .row(FormRow(id: id, tag: AutodownloadMediaCategoryEntryTag.photos, kind: .disclosure(FormDisclosure(title: text, value: "", detail: value, icon: PresentationResourcesSettings.photos, titleIcon: nil, isEnabled: enabled, action: {
                    arguments.customize(.photo)
                }))))
            case let .stories(_, text, value, enabled):
                return .row(FormRow(id: id, tag: AutodownloadMediaCategoryEntryTag.stories, kind: .disclosure(FormDisclosure(title: text, value: "", detail: value, icon: PresentationResourcesSettings.stories, titleIcon: nil, isEnabled: enabled, action: {
                    arguments.customize(.story)
                }))))
            case let .videos(_, text, value, enabled):
                return .row(FormRow(id: id, tag: AutodownloadMediaCategoryEntryTag.videos, kind: .disclosure(FormDisclosure(title: text, value: "", detail: value, icon: PresentationResourcesSettings.videos, titleIcon: nil, isEnabled: enabled, action: {
                    arguments.customize(.video)
                }))))
            case let .files(_, text, value, enabled):
                return .row(FormRow(id: id, tag: AutodownloadMediaCategoryEntryTag.files, kind: .disclosure(FormDisclosure(title: text, value: "", detail: value, icon: PresentationResourcesSettings.files, titleIcon: nil, isEnabled: enabled, action: {
                    arguments.customize(.file)
                }))))
            case let .voiceMessagesInfo(_, text):
                return .footer(.plain(text))
        }
    }
}

private struct AutomaticDownloadPeers {
    let contacts: Bool
    let otherPrivate: Bool
    let groups: Bool
    let channels: Bool
    let size: Int64?
    
    init(category: MediaAutoDownloadCategory) {
        self.contacts = category.contacts
        self.otherPrivate = category.otherPrivate
        self.groups = category.groups
        self.channels = category.channels
        self.size = category.sizeLimit
    }
}

private func stringForAutomaticDownloadPeers(strings: PresentationStrings, decimalSeparator: String, peers: AutomaticDownloadPeers, category: AutomaticDownloadCategory) -> String {
    if case .story = category {
        if peers.contacts && peers.otherPrivate {
            return strings.AutoDownloadSettings_OnForAll
        } else if peers.contacts {
            return strings.AutoDownloadSettings_OnForContacts
        } else {
            return strings.AutoDownloadSettings_OffForAll
        }
    }
    
    var size: String?
    if var peersSize = peers.size, category == .video || category == .file {
        if peersSize == Int32.max {
            peersSize = 1536 * 1024 * 1024
        }
        size = autodownloadDataSizeString(Int64(peersSize), decimalSeparator: decimalSeparator)
    }
    
    if peers.contacts && peers.otherPrivate && peers.groups && peers.channels {
        if let size = size {
            return strings.AutoDownloadSettings_UpToForAll(size).string
        } else {
            return strings.AutoDownloadSettings_OnForAll
        }
    } else {
        var types: [String] = []
        if peers.contacts {
            types.append(strings.AutoDownloadSettings_TypeContacts)
        }
        if peers.otherPrivate {
            types.append(strings.AutoDownloadSettings_TypePrivateChats)
        }
        if peers.groups {
            types.append(strings.AutoDownloadSettings_TypeGroupChats)
        }
        if peers.channels {
            types.append(strings.AutoDownloadSettings_TypeChannels)
        }
    
        if types.isEmpty {
            return strings.AutoDownloadSettings_OffForAll
        }
        
        var string: String = ""
        for i in 0 ..< types.count {
            if !string.isEmpty {
                if i == types.count - 1 {
                    string.append(strings.AutoDownloadSettings_LastDelimeter)
                } else {
                    string.append(strings.AutoDownloadSettings_Delimeter)
                }
            }
            string.append(types[i])
        }
        
        if let size = size {
            return strings.AutoDownloadSettings_UpToFor(size, string).string
        } else {
            return strings.AutoDownloadSettings_OnFor(string).string
        }
    }
}

private func autodownloadMediaConnectionTypeControllerEntries(presentationData: PresentationData, connectionType: AutomaticDownloadConnectionType, settings: MediaAutoDownloadSettings) -> [AutodownloadMediaCategoryEntry] {
    var entries: [AutodownloadMediaCategoryEntry] = []
    
    let connection = settings.connectionSettings(for: connectionType.automaticDownloadNetworkType)
    let categories = effectiveAutodownloadCategories(settings: settings, networkType: connectionType.automaticDownloadNetworkType)
    
    let master = connection.enabled
    let photo = AutomaticDownloadPeers(category: categories.photo)
    let video = AutomaticDownloadPeers(category: categories.video)
    let file = AutomaticDownloadPeers(category: categories.file)
    let stories = AutomaticDownloadPeers(category: categories.stories)
    
    entries.append(.master(presentationData.theme, presentationData.strings.AutoDownloadSettings_AutoDownload, master))
    
    entries.append(.dataUsageHeader(presentationData.theme, presentationData.strings.AutoDownloadSettings_DataUsage))
    
    var customPosition: Int?
    if let custom = connection.custom {
        let sortedPresets = [settings.presets.low, settings.presets.medium, settings.presets.high, custom].sorted()
        customPosition = sortedPresets.firstIndex(of: custom) ?? 0
    }
    
    entries.append(.dataUsageItem(presentationData.theme, presentationData.strings, AutomaticDownloadDataUsage(preset: connection.preset), customPosition, master))
    
    entries.append(.typesHeader(presentationData.theme, presentationData.strings.AutoDownloadSettings_MediaTypes))
    entries.append(.photos(presentationData.theme, presentationData.strings.AutoDownloadSettings_Photos, stringForAutomaticDownloadPeers(strings: presentationData.strings, decimalSeparator: presentationData.dateTimeFormat.decimalSeparator, peers: photo, category: .photo), master))
    entries.append(.stories(presentationData.theme, presentationData.strings.AutoDownloadSettings_Stories, stringForAutomaticDownloadPeers(strings: presentationData.strings, decimalSeparator: presentationData.dateTimeFormat.decimalSeparator, peers: stories, category: .story), master))
    entries.append(.videos(presentationData.theme, presentationData.strings.AutoDownloadSettings_Videos, stringForAutomaticDownloadPeers(strings: presentationData.strings, decimalSeparator: presentationData.dateTimeFormat.decimalSeparator, peers: video, category: .video), master))
    entries.append(.files(presentationData.theme, presentationData.strings.AutoDownloadSettings_Files, stringForAutomaticDownloadPeers(strings: presentationData.strings, decimalSeparator: presentationData.dateTimeFormat.decimalSeparator, peers: file, category: .file), master))
    entries.append(.voiceMessagesInfo(presentationData.theme, presentationData.strings.AutoDownloadSettings_VoiceMessagesInfo))
    
    return entries
}

func autodownloadMediaConnectionTypeController(context: AccountContext, connectionType: AutomaticDownloadConnectionType, focusOnItemTag: AutodownloadMediaCategoryEntryTag? = nil) -> ViewController {
    var pushControllerImpl: ((ViewController) -> Void)?
    
    let arguments = AutodownloadMediaConnectionTypeControllerArguments(toggleMaster: { value in
        let _ = updateMediaDownloadSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
            var settings = settings
            switch connectionType {
                case .cellular:
                    settings.cellular.enabled = value
                case .wifi:
                    settings.wifi.enabled = value
            }
            return settings
        }).start()
    }, changePreset: { value in
        let _ = updateMediaDownloadSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
            var settings = settings
            let preset: MediaAutoDownloadPreset
            switch value {
                case .low:
                    preset = .low
                case .medium:
                    preset = .medium
                case .high:
                    preset = .high
                case .custom:
                    preset = .custom
            }
            switch connectionType {
                case .cellular:
                    settings.cellular.preset = preset
                case .wifi:
                    settings.wifi.preset = preset
            }
            return settings
        }).start()
    }, customize: { category in
        let controller = autodownloadMediaCategoryController(context: context, connectionType: connectionType, category: category)
        pushControllerImpl?(controller)
    })
    
    let signal = combineLatest(context.sharedContext.presentationData, context.sharedContext.accountManager.sharedData(keys: [SharedDataKeys.autodownloadSettings, ApplicationSpecificSharedDataKeys.automaticMediaDownloadSettings]))
        |> deliverOnMainQueue
        |> map { presentationData, sharedData -> FormScreenContent in
            var automaticMediaDownloadSettings: MediaAutoDownloadSettings
            if let value = sharedData.entries[ApplicationSpecificSharedDataKeys.automaticMediaDownloadSettings]?.get(MediaAutoDownloadSettings.self) {
                automaticMediaDownloadSettings = value
            } else {
                automaticMediaDownloadSettings = MediaAutoDownloadSettings.defaultSettings
            }
            
            var autodownloadSettings: AutodownloadSettings
            if let value = sharedData.entries[SharedDataKeys.autodownloadSettings]?.get(AutodownloadSettings.self) {
                autodownloadSettings = value
                automaticMediaDownloadSettings = automaticMediaDownloadSettings.updatedWithAutodownloadSettings(autodownloadSettings)
            } else {
                autodownloadSettings = .defaultSettings
            }
            
            let title: String
            switch connectionType {
                case .cellular:
                    title = presentationData.strings.AutoDownloadSettings_CellularTitle
                case .wifi:
                    title = presentationData.strings.AutoDownloadSettings_WifiTitle
            }
            
            let entries = autodownloadMediaConnectionTypeControllerEntries(presentationData: presentationData, connectionType: connectionType, settings: automaticMediaDownloadSettings)
            return FormScreenContent(
                presentationData: presentationData,
                title: title,
                backTitle: presentationData.strings.Common_Back,
                rightButton: nil,
                animateChanges: false,
                sections: formSections(entries, section: { AnyHashable($0.section) }, element: { $0.formElement(arguments: arguments) })
            )
    }
    
    let controller = FormScreen(context: context, content: signal, focusTag: focusOnItemTag)
    pushControllerImpl = { [weak controller] c in
        if let controller = controller {
            (controller.navigationController as? NavigationController)?.pushViewController(c)
        }
    }
    
    return controller
}
