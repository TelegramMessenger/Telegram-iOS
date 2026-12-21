import Foundation
import UIKit
import MessageUI
import TelegramCore
import SimBindRules
import SimBindingModel

/// Whether this device can confirm a SIM (Part 2's rule): an iPhone, not an iOS app on a Mac, that can send SMS. In DEBUG
/// builds "Simulate SMS Capability" makes the simulator one.
public func simBindingCanConfirm() -> Bool {
    var canSendText = MFMessageComposeViewController.canSendText()
    #if DEBUG
    if SimBindingCoreDebug.simulatesSmsCapability {
        canSendText = true
    }
    #endif
    return simBindingCanConfirmHere(isPhone: UIDevice.current.userInterfaceIdiom == .phone, isiOSAppOnMac: ProcessInfo.processInfo.isiOSAppOnMac, canSendText: canSendText)
}

/// What this device can do for SIM binding (spec A): confirm, check (iOS 27), bind natively (the server's switch, and no
/// `SIM_BIND_UNAVAILABLE` for it in this process).
public func simBindingDeviceCapability(switches: SimBindSwitches, progress: EngineSimBindProgress) -> SimDeviceCapability {
    return SimDeviceCapability(
        canConfirm: simBindingCanConfirm(),
        checkerAvailable: SimPlanStatus.isAvailable,
        nativeEnabled: switches.nativeEnabled,
        nativeUnavailable: progress.unavailableWays.contains(.native)
    )
}
