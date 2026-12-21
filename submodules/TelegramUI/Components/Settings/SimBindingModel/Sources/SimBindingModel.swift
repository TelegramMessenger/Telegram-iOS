import Foundation

/// SIM binding (India): which text the frozen screen shows, i.e. where the user confirms the SIM.
public enum SimBindingVariant: Equatable {
    /// This phone confirms it: it is the account's main device, or the account has none yet and this phone can be it.
    case thisPhone
    /// Another device is the main device; its name when Active Sessions has it.
    case mainDevice(name: String?)
    /// A phone with the SIM confirms it: this device cannot, and the account has no other main device.
    case yourPhone
}

/// The frozen screen's text, from the server's state (`bound`, `primary`) and whether this device can confirm a SIM.
public func simBindingVariant(bound: Bool, primary: Bool, canConfirmHere: Bool, mainDeviceName: String?) -> SimBindingVariant {
    if bound && !primary {
        return .mainDevice(name: mainDeviceName)
    }
    if canConfirmHere {
        return .thisPhone
    }
    return .yourPhone
}

/// Whether this device can confirm a SIM: an iPhone, not an iOS app on a Mac, that can send a text message.
public func simBindingCanConfirmHere(isPhone: Bool, isiOSAppOnMac: Bool, canSendText: Bool) -> Bool {
    return isPhone && !isiOSAppOnMac && canSendText
}

private func simBindingIsHindi(_ languageCode: String) -> Bool {
    let code = languageCode.lowercased()
    return code == "hi" || code.hasPrefix("hi-") || code.hasPrefix("hi_")
}

/// Whether the frozen screen speaks Hindi: the app's language is Hindi, or the phone's first preferred language is. The
/// app's other languages come from language packs, which a frozen session cannot download, so Hindi is bundled.
public func simBindingUsesHindi(appLanguageCode: String?, preferredLanguages: [String]) -> Bool {
    if let appLanguageCode, simBindingIsHindi(appLanguageCode) {
        return true
    }
    if let first = preferredLanguages.first, simBindingIsHindi(first) {
        return true
    }
    return false
}

/// What the app does with the block on a state.
public enum SimBindingBlockAction: Equatable {
    case none
    /// Without animation at launch, before the first frame; sliding up during use.
    case present(animated: Bool)
    case dismiss
}

/// The block follows `restricted` and nothing else: shown while restricted, lifted otherwise. The caller updates
/// `isShown` at once after each action, so states that flap faster than an animation leave exactly one block, or none.
public func simBindingBlockAction(isShown: Bool, restricted: Bool, isInitial: Bool) -> SimBindingBlockAction {
    if restricted && !isShown {
        return .present(animated: !isInitial)
    }
    if !restricted && isShown {
        return .dismiss
    }
    return .none
}

/// The frozen screen's button (Part 3, spec J), with the UI on and a device that can confirm: Verify SIM Card where this
/// phone confirms, Make This iPhone the Main Device where another device is the main one. None otherwise.
public enum SimBindingFrozenButton: Equatable {
    case verify
    case makeMainDevice
}

public func simBindingFrozenButton(variant: SimBindingVariant, uiEnabled: Bool, canConfirm: Bool) -> SimBindingFrozenButton? {
    guard uiEnabled, canConfirm else {
        return nil
    }
    switch variant {
    case .thisPhone:
        return .verify
    case .mainDevice:
        return .makeMainDevice
    case .yourPhone:
        return nil
    }
}
