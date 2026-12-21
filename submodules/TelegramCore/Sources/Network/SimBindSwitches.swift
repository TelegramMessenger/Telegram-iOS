import Foundation
import Postbox
import SwiftSignalKit
import SimBindRules

/// The server's SIM-binding switches for the account (`sim_bind_enabled`, `sim_bind_native`, `sim_bind_prompt_interval`
/// in `help.getAppConfig`), read tolerantly (`SimBindSwitches(enabled:native:promptInterval:)`). DEBUG builds lay Debug
/// Settings' "SIM Binding UI" over them (`SimBindDebug.uiOverride`).
func simBindSwitches(postbox: Postbox) -> Signal<SimBindSwitches, NoError> {
    let server = postbox.preferencesView(keys: [PreferencesKeys.appConfiguration])
    |> map { view -> SimBindSwitches in
        guard let data = (view.values[PreferencesKeys.appConfiguration]?.get(AppConfiguration.self) ?? .defaultValue).data else {
            return .off
        }
        return SimBindSwitches(enabled: data["sim_bind_enabled"], native: data["sim_bind_native"], promptInterval: data["sim_bind_prompt_interval"])
    }
    #if DEBUG
    return combineLatest(server, SimBindDebug.uiOverrideSignal)
    |> map { switches, uiOverride -> SimBindSwitches in
        var switches = switches
        switch uiOverride {
        case .on:
            switches.uiEnabled = true
            switches.nativeEnabled = false
        case .onNative:
            switches.uiEnabled = true
            switches.nativeEnabled = true
        case nil:
            break
        }
        return switches
    }
    |> distinctUntilChanged
    #else
    return server
    |> distinctUntilChanged
    #endif
}

/// The server's `sim_bind_diagnostics` cohort switch: nil while the app configuration has no data (a new sign-in's store,
/// before `help.getAppConfig` answers), so that "not known yet" is never read as "off" and nothing queued is dropped for
/// it. DEBUG builds read `true` while Debug Settings ▸ "SIM Diagnostics" is on (`SimBindDebug.diagnosticsOverride`).
func simBindDiagnosticsSwitch(postbox: Postbox) -> Signal<Bool?, NoError> {
    let server = postbox.preferencesView(keys: [PreferencesKeys.appConfiguration])
    |> map { view -> Bool? in
        guard let data = view.values[PreferencesKeys.appConfiguration]?.get(AppConfiguration.self)?.data else {
            return nil
        }
        return simBindSwitchValue(data["sim_bind_diagnostics"])
    }
    #if DEBUG
    return combineLatest(server, SimBindDebug.diagnosticsOverrideSignal)
    |> map { value, diagnosticsOverride -> Bool? in
        return diagnosticsOverride ? true : value
    }
    |> distinctUntilChanged
    #else
    return server
    |> distinctUntilChanged
    #endif
}
