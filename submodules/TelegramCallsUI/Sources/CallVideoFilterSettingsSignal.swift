import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import TelegramUIPreferences
import CallScreen
import CallVideoFilter

/// The video layer's log lines (the upscaler's sessions, a screen share's `screen share timing`) go to the app log as
/// `[CallVideoSR] …`.
func installCallVideoFilterLog() {
    if PrivateCallVideoLayer.log == nil {
        PrivateCallVideoLayer.log = { line in
            Logger.shared.log("CallVideoSR", line)
        }
    }
}

/// Call video's filter from the server's keys (`ios_call_video_sharpening`, `ios_call_video_super_resolution`) and
/// Debug Settings' overrides. Design: docs/superpowers/specs/2026-12-08-call-video-adaptive-sharpening-design.md.
func callVideoFilterSettings(appConfigurationData: JSON?, experimental: ExperimentalUISettings, isEnergySaving: Bool) -> CallVideoFilterSettings {
    return CallVideoFilterSettings.resolve(
        serverSharpening: appConfigurationData?["ios_call_video_sharpening"] as? Double,
        serverSuperResolution: appConfigurationData?["ios_call_video_super_resolution"] as? Double,
        sharpeningOverride: experimental.callVideoSharpeningOverride,
        superResolutionOverride: experimental.callVideoSuperResolutionOverride,
        strengthMultiplier: experimental.callVideoSharpeningStrength,
        isEnergySaving: isEnergySaving
    )
}

/// The filter, following Debug Settings live (the server's keys are read once, by the caller).
func callVideoFilterSettingsSignal(sharedContext: SharedAccountContext, appConfigurationData: JSON?, isEnergySaving: Bool) -> Signal<CallVideoFilterSettings, NoError> {
    return sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.experimentalUISettings])
    |> map { sharedData -> CallVideoFilterSettings in
        let experimental = sharedData.entries[ApplicationSpecificSharedDataKeys.experimentalUISettings]?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
        return callVideoFilterSettings(appConfigurationData: appConfigurationData, experimental: experimental, isEnergySaving: isEnergySaving)
    }
    |> distinctUntilChanged
}
