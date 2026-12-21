import Foundation

/// The server's switches (spec A, §3): `sim_bind_enabled`, `sim_bind_native`, `sim_bind_prompt_interval`.
public struct SimBindSwitches: Equatable {
    public var uiEnabled: Bool
    /// Only with `uiEnabled`.
    public var nativeEnabled: Bool
    public var promptInterval: Int32

    public static let defaultPromptInterval: Int32 = 86400
    public static let off = SimBindSwitches(uiEnabled: false, nativeEnabled: false, promptInterval: SimBindSwitches.defaultPromptInterval)

    public init(uiEnabled: Bool, nativeEnabled: Bool, promptInterval: Int32) {
        self.uiEnabled = uiEnabled
        self.nativeEnabled = nativeEnabled
        self.promptInterval = promptInterval
    }

    /// From the app configuration's raw values.
    public init(enabled: Any?, native: Any?, promptInterval: Any?) {
        let uiEnabled = simBindSwitchValue(enabled)
        self.uiEnabled = uiEnabled
        self.nativeEnabled = uiEnabled && simBindSwitchValue(native)
        self.promptInterval = simBindPromptInterval(promptInterval)
    }
}

/// A switch read tolerantly: `true`, a non-zero number, or a string other than "", "0", "false", "no".
public func simBindSwitchValue(_ value: Any?) -> Bool {
    switch value {
    case let value as Bool:
        return value
    case let value as Double:
        return value != 0.0
    case let value as Int:
        return value != 0
    case let value as Int32:
        return value != 0
    case let value as Int64:
        return value != 0
    case let value as String:
        return !["", "0", "false", "no"].contains(value.lowercased())
    default:
        return false
    }
}

private func simBindPromptInterval(_ value: Any?) -> Int32 {
    var seconds: Double?
    switch value {
    case let value as Double:
        seconds = value
    case let value as Int:
        seconds = Double(value)
    case let value as Int32:
        seconds = Double(value)
    case let value as Int64:
        seconds = Double(value)
    case let value as String:
        seconds = Double(value)
    default:
        break
    }
    guard let seconds, seconds.isFinite, seconds >= 1.0 else {
        return SimBindSwitches.defaultPromptInterval
    }
    return Int32(min(seconds, Double(Int32.max)).rounded(.down))
}
