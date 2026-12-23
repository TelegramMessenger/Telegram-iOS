import Foundation

// The device's power state as the AV1 send rule reads it.
public struct Av1SendPowerState: Equatable {
    public var isLowPowerModeEnabled: Bool
    // UIDevice.batteryLevel: 0...1, or -1 when unknown (monitoring off, the simulator).
    public var batteryLevel: Float
    public var thermalState: ProcessInfo.ThermalState

    public init(isLowPowerModeEnabled: Bool, batteryLevel: Float, thermalState: ProcessInfo.ThermalState) {
        self.isLowPowerModeEnabled = isLowPowerModeEnabled
        self.batteryLevel = batteryLevel
        self.thermalState = thermalState
    }
}

// Whether a 1:1 call may send AV1 (OngoingCallContext.setVideoSendAv1AllowedByPower). AV1 encoding runs on the CPU,
// so a device leaves it at once in Low Power Mode, below 20% battery or at a serious/critical thermal state, and comes
// back only with all three clear, the battery at 25% or more (or unknown), and 30 s after the switch away, so that a
// level hovering at a threshold does not flip the encoder. Charging is not read: a charging phone heats up, and the
// thermal state covers it.
public struct Av1SendPowerPolicy {
    public static let returnDwellSeconds: Double = 30.0

    public private(set) var isAv1Allowed: Bool = true
    private var switchedAwayAt: Double?

    public init() {
    }

    public mutating func update(state: Av1SendPowerState, now: Double) -> Bool {
        let isHot = state.thermalState == .serious || state.thermalState == .critical
        if self.isAv1Allowed {
            let isBatteryLow = state.batteryLevel >= 0.0 && state.batteryLevel < 0.20
            if state.isLowPowerModeEnabled || isBatteryLow || isHot {
                self.isAv1Allowed = false
                self.switchedAwayAt = now
            }
        } else {
            let isBatteryFine = state.batteryLevel < 0.0 || state.batteryLevel >= 0.25
            let hasDwelt = now - (self.switchedAwayAt ?? now) >= Av1SendPowerPolicy.returnDwellSeconds
            if !state.isLowPowerModeEnabled && isBatteryFine && !isHot && hasDwelt {
                self.isAv1Allowed = true
                self.switchedAwayAt = nil
            }
        }
        return self.isAv1Allowed
    }
}
