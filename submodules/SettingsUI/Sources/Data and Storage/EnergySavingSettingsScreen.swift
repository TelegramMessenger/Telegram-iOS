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

public enum EnergySavingItemType: CaseIterable {
    case autoplayVideo
    case autoplayGif
    case loopStickers
    case loopEmoji
    case fullTranslucency
    case autodownloadInBackground
    case extendBackgroundWork
    
    var settingsKeyPath: WritableKeyPath<EnergyUsageSettings, Bool> {
        switch self {
        case .autoplayVideo:
            return \.autoplayVideo
        case .autoplayGif:
            return \.autoplayGif
        case .loopStickers:
            return \.loopStickers
        case .loopEmoji:
            return \.loopEmoji
        case .fullTranslucency:
            return \.fullTranslucency
        case .extendBackgroundWork:
            return \.extendBackgroundWork
        case .autodownloadInBackground:
            return \.autodownloadInBackground
        }
    }
    
    func title(strings: PresentationStrings) -> (UIImage?, String, String) {
        switch self {
        case .autoplayVideo:
            return (
                PresentationResourcesSettings.videos,
                strings.PowerSavingScreen_OptionAutoplayVideoTitle,
                strings.PowerSavingScreen_OptionAutoplayVideoText
            )
        case .autoplayGif:
            return (
                PresentationResourcesSettings.gifs,
                strings.PowerSavingScreen_OptionAutoplayGifTitle,
                strings.PowerSavingScreen_OptionAutoplayGifText
            )
        case .loopStickers:
            return (
                PresentationResourcesSettings.stickersGreen,
                strings.PowerSavingScreen_OptionAutoplayStickersTitle,
                strings.PowerSavingScreen_OptionAutoplayStickersText
            )
        case .loopEmoji:
            return (
                PresentationResourcesSettings.emojiTeal,
                strings.PowerSavingScreen_OptionAutoplayEmojiTitle,
                strings.PowerSavingScreen_OptionAutoplayEmojiText
            )
        case .fullTranslucency:
            return (
                PresentationResourcesSettings.effects,
                strings.PowerSavingScreen_OptionAutoplayEffectsTitle,
                strings.PowerSavingScreen_OptionAutoplayEffectsText
            )
        case .extendBackgroundWork:
            return (
                PresentationResourcesSettings.clock,
                strings.PowerSavingScreen_OptionBackgroundTitle,
                strings.PowerSavingScreen_OptionBackgroundText
            )
        case .autodownloadInBackground:
            return (
                PresentationResourcesSettings.photosBlue,
                strings.PowerSavingScreen_OptionPreloadTitle,
                strings.PowerSavingScreen_OptionPreloadText
            )
        }
    }
}

private final class EnergeSavingSettingsScreenArguments {
    let updateThreshold: (Int32) -> Void
    let toggleItem: (EnergySavingItemType) -> Void
    let displayDisabledTooltip: () -> Void
    
    init(updateThreshold: @escaping (Int32) -> Void, toggleItem: @escaping (EnergySavingItemType) -> Void, displayDisabledTooltip: @escaping () -> Void) {
        self.updateThreshold = updateThreshold
        self.toggleItem = toggleItem
        self.displayDisabledTooltip = displayDisabledTooltip
    }
}

private enum EnergeSavingSettingsScreenSection: Int32 {
    case all
    case items
}

public enum EnergySavingEntryTag: Hashable {
    case item(EnergySavingItemType)
}

private enum EnergeSavingSettingsScreenEntry: Comparable {
    enum StableId: Hashable {
        case allHeader
        case all
        case allFooter
        case itemsHeader
        case item(EnergySavingItemType)
    }
    
    case allHeader(Bool?)
    case all(Int32)
    case allFooter(String)
    case item(index: Int, type: EnergySavingItemType, value: Bool, enabled: Bool)
    case itemsHeader
    
    var section: Int32 {
        switch self {
        case .allHeader, .all, .allFooter:
            return EnergeSavingSettingsScreenSection.all.rawValue
        case .item, .itemsHeader:
            return EnergeSavingSettingsScreenSection.items.rawValue
        }
    }
    
    var sortIndex: Int {
        switch self {
        case .allHeader:
            return -4
        case .all:
            return -3
        case .allFooter:
            return -2
        case .itemsHeader:
            return -1
        case let .item(index, _, _, _):
            return index
        }
    }
    
    var stableId: StableId {
        switch self {
        case .allHeader:
            return .allHeader
        case .all:
            return .all
        case .allFooter:
            return .allFooter
        case .itemsHeader:
            return .itemsHeader
        case let .item(_, type, _, _):
            return .item(type)
        }
    }
    
    static func <(lhs: EnergeSavingSettingsScreenEntry, rhs: EnergeSavingSettingsScreenEntry) -> Bool {
        return lhs.sortIndex < rhs.sortIndex
    }
    
    func formElement(presentationData: PresentationData, arguments: EnergeSavingSettingsScreenArguments) -> FormElement {
        switch self {
        case let .allHeader(value):
            let text: String
            if let value {
                if value {
                    text = presentationData.strings.PowerSavingScreen_ToggleHeaderOn
                } else {
                    text = presentationData.strings.PowerSavingScreen_ToggleHeaderOff
                }
            } else {
                text = presentationData.strings.PowerSavingScreen_ToggleHeaderEmpty
            }
            return .header(text)
        case let .all(value):
            // The ends' labels only: with a title the slider shows the first and last label.
            let labels = [presentationData.strings.PowerSaving_BatteryLevelLimit_Off] + Array(repeating: "", count: energyUsageBatteryLevelSliderPositionCount - 2) + [presentationData.strings.PowerSaving_BatteryLevelLimit_On]
            let title: String
            if value <= 4 {
                title = presentationData.strings.PowerSaving_BatteryLevelLimit_AlwaysOff
            } else if value >= 96 {
                title = presentationData.strings.PowerSaving_BatteryLevelLimit_AlwaysOn
            } else {
                title = presentationData.strings.PowerSaving_BatteryLevelLimit_WhenBelow("\(value)").string
            }
            return .row(FormRow(id: AnyHashable(self.stableId), tag: nil, kind: .slider(FormSlider(
                content: .stops(labels: labels, selectedIndex: energyUsageBatteryLevelSliderPosition(threshold: value), markPositions: false),
                title: title,
                accessibilityLabel: presentationData.strings.Settings_PowerSaving,
                updated: { value in
                    if case let .stop(index) = value {
                        arguments.updateThreshold(energyUsageBatteryLevelThreshold(sliderPosition: index))
                    }
                }
            ))))
        case let .allFooter(text):
            return .footer(.plain(text))
        case .itemsHeader:
            return .header(presentationData.strings.PowerSavingScreen_OptionsHeader)
        case let .item(_, type, value, enabled):
            let (icon, title, text) = type.title(strings: presentationData.strings)
            return .row(FormRow(id: AnyHashable(self.stableId), tag: EnergySavingEntryTag.item(type), kind: .toggle(FormToggle(title: title, isOn: value, isEnabled: enabled, icon: icon, detail: text, updated: { _ in
                arguments.toggleItem(type)
            }, activatedWhileDisabled: {
                arguments.displayDisabledTooltip()
            }))))
        }
    }
}

#if DEBUG
/// DEBUG only: `TG_DEBUG_POWER_SAVING_THRESHOLD` (a percentage) stands in for the stored threshold on this screen, so
/// that its disabled options can be checked on a simulator, whose battery never runs low. Nothing is written.
private let energySavingDebugThreshold: Int32? = ProcessInfo.processInfo.environment["TG_DEBUG_POWER_SAVING_THRESHOLD"].flatMap { Int32($0) }
#endif

/// The settings this screen shows: the stored ones, or in a DEBUG build the stored ones under
/// `TG_DEBUG_POWER_SAVING_THRESHOLD`'s threshold.
private func energySavingDisplayedSettings(_ settings: MediaAutoDownloadSettings) -> MediaAutoDownloadSettings {
    var settings = settings
    #if DEBUG
    if let threshold = energySavingDebugThreshold {
        settings.energyUsageSettings.activationThreshold = threshold
    }
    #endif
    return settings
}

private func energeSavingSettingsScreenEntries(
    presentationData: PresentationData,
    settings: MediaAutoDownloadSettings
) -> [EnergeSavingSettingsScreenEntry] {
    var entries: [EnergeSavingSettingsScreenEntry] = []
    
    let isOn = automaticEnergyUsageShouldBeOnNow(settings: settings)
    
    let allIsOn: Bool?
    if settings.energyUsageSettings.activationThreshold <= 4 || settings.energyUsageSettings.activationThreshold >= 96 {
        allIsOn = nil
    } else {
        allIsOn = isOn
    }
    entries.append(.allHeader(allIsOn))
    entries.append(.all(settings.energyUsageSettings.activationThreshold))
    
    let allText: String
    if settings.energyUsageSettings.activationThreshold <= 4 {
        allText = presentationData.strings.PowerSaving_AllDescriptionNever
    } else if settings.energyUsageSettings.activationThreshold >= 96 {
        allText = presentationData.strings.PowerSaving_AllDescriptionAlways
    } else {
        allText = presentationData.strings.PowerSaving_AllDescriptionLimit("\(settings.energyUsageSettings.activationThreshold)").string
    }
    entries.append(.allFooter(allText))
    
    let itemsEnabled: Bool
    if settings.energyUsageSettings.activationThreshold <= 4 {
        itemsEnabled = true
    } else if settings.energyUsageSettings.activationThreshold >= 96 {
        itemsEnabled = false
    } else if isOn {
        itemsEnabled = false
    } else {
        itemsEnabled = true
    }
    
    entries.append(.itemsHeader)
    for type in EnergySavingItemType.allCases {
        entries.append(.item(index: entries.count, type: type, value: settings.energyUsageSettings[keyPath: type.settingsKeyPath] && itemsEnabled, enabled: itemsEnabled))
    }
    
    return entries
}

public func energySavingSettingsScreen(context: AccountContext, focusOnItemTag: EnergySavingEntryTag? = nil) -> ViewController {
    var displayTooltipImpl: ((UndoOverlayContent) -> Void)?
    
    let arguments = EnergeSavingSettingsScreenArguments(
        updateThreshold: { value in
            let _ = updateMediaDownloadSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                var settings = settings
                settings.energyUsageSettings.activationThreshold = max(4, min(96, value))
                return settings
            }).start()
        },
        toggleItem: { type in
            // Flips the stored flag rather than taking the switch's value, as the screen always has (an enabled switch
            // shows the stored flag, so the two agree but for a change arriving between the tap and the write).
            let _ = updateMediaDownloadSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                var settings = settings
                settings.energyUsageSettings[keyPath: type.settingsKeyPath] = !settings.energyUsageSettings[keyPath: type.settingsKeyPath]
                return settings
            }).start()
        },
        displayDisabledTooltip: {
            let text: String
            if energySavingDisplayedSettings(context.sharedContext.currentAutomaticMediaDownloadSettings).energyUsageSettings.activationThreshold >= 96 {
                text = (context.sharedContext.currentPresentationData.with { $0 }).strings.PowerSavingScreen_OptionChangeAlertAlways
            } else {
                text = (context.sharedContext.currentPresentationData.with { $0 }).strings.PowerSavingScreen_OptionChangeAlertConditional
            }
            displayTooltipImpl?(.universal(animation: "lowbattery_30", scale: 1.0, colors: [:], title: nil, text: text, customUndoText: nil, timeout: 5.0))
        }
    )
    
    let signal = combineLatest(
        context.sharedContext.presentationData,
        context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.automaticMediaDownloadSettings]))
        |> deliverOnMainQueue
        |> map { presentationData, sharedData -> FormScreenContent in
            var automaticMediaDownloadSettings: MediaAutoDownloadSettings
            if let value = sharedData.entries[ApplicationSpecificSharedDataKeys.automaticMediaDownloadSettings]?.get(MediaAutoDownloadSettings.self) {
                automaticMediaDownloadSettings = value
            } else {
                automaticMediaDownloadSettings = MediaAutoDownloadSettings.defaultSettings
            }
            automaticMediaDownloadSettings = energySavingDisplayedSettings(automaticMediaDownloadSettings)
            
            let entries = energeSavingSettingsScreenEntries(presentationData: presentationData, settings: automaticMediaDownloadSettings)
            return FormScreenContent(
                presentationData: presentationData,
                title: presentationData.strings.PowerSavingScreen_Title,
                backTitle: presentationData.strings.Common_Back,
                rightButton: nil,
                animateChanges: true,
                sections: formSections(entries, section: { AnyHashable($0.section) }, element: { $0.formElement(presentationData: presentationData, arguments: arguments) })
            )
    }
    
    let controller = FormScreen(context: context, content: signal, focusTag: focusOnItemTag)
    displayTooltipImpl = { [weak controller] c in
        if let controller = controller {
            let presentationData = context.sharedContext.currentPresentationData.with({ $0 })
            controller.present(UndoOverlayController(presentationData: presentationData, content: c, elevatedLayout: false, action: { _ in return false }), in: .current)
        }
    }
    
    return controller
}
