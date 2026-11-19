import Foundation
import TelegramUIPreferences
import DeviceModel

/// The cellular data interfaces' name prefix. The modem's driver creates them whether or not a SIM is in, and only on a
/// device that has a modem, so a Wi-Fi-only iPad has none.
private let cellularDataInterfacePrefix = "pdp_ip"

/// Whether the device can use cellular data at all, now or once a SIM goes in. Every iPhone has a modem; anything else
/// has one when a cellular data interface exists. This needs no table of model identifiers, so it holds for models
/// newer than the app. Telephony APIs cannot answer it: they describe the SIM's carrier, not the hardware.
func deviceHasCellularCapability(modelCode: String, interfaceNames: [String]) -> Bool {
    if modelCode.hasPrefix("iPhone") {
        return true
    }
    return interfaceNames.contains(where: { $0.hasPrefix(cellularDataInterfacePrefix) })
}

/// The model the capability is decided for: a simulator takes the model it simulates (the Mac it runs on has no cellular
/// interface), so an iPhone simulator keeps the cellular settings and an iPad one does not.
func cellularCapabilityModelCode(machine: String, simulatorModelIdentifier: String?) -> String {
    if let simulatorModelIdentifier, !simulatorModelIdentifier.isEmpty {
        return simulatorModelIdentifier
    }
    return machine
}

/// Names of every network interface, up or down: a modem's interfaces are listed in airplane mode and without a SIM.
private func currentInterfaceNames() -> [String] {
    var result: [String] = []
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0 else {
        return result
    }
    defer {
        freeifaddrs(list)
    }
    var cursor = list
    while let item = cursor {
        cursor = item.pointee.ifa_next
        result.append(String(cString: item.pointee.ifa_name))
    }
    return result
}

/// Read each time it is asked (a few microseconds) rather than once per process, so that a launch made before the
/// modem's interfaces come up cannot hide the cellular settings until the app restarts.
func currentDeviceHasCellularCapability() -> Bool {
    let simulatorModelIdentifier: String?
    #if targetEnvironment(simulator)
    simulatorModelIdentifier = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"]
    #else
    simulatorModelIdentifier = nil
    #endif
    return deviceHasCellularCapability(
        modelCode: cellularCapabilityModelCode(machine: DeviceModel.currentModelCode(), simulatorModelIdentifier: simulatorModelIdentifier),
        interfaceNames: currentInterfaceNames()
    )
}

/// The connection types Data and Storage offers auto-download settings for, in display order.
func automaticDownloadConnectionTypes(hasCellular: Bool) -> [AutomaticDownloadConnectionType] {
    if hasCellular {
        return [.cellular, .wifi]
    } else {
        return [.wifi]
    }
}

/// Whether "Reset Auto-Download Settings" has anything to reset among the connection types on screen.
func isAutomaticDownloadResetEnabled(settings: MediaAutoDownloadSettings, hasCellular: Bool) -> Bool {
    let defaultSettings = MediaAutoDownloadSettings.defaultSettings
    return automaticDownloadConnectionTypes(hasCellular: hasCellular).contains(where: { connectionType in
        switch connectionType {
        case .cellular:
            return settings.cellular != defaultSettings.cellular
        case .wifi:
            return settings.wifi != defaultSettings.wifi
        }
    })
}
