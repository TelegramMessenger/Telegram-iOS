import Foundation

// The threshold's positions on the slider: off (4), 5% to 95% in 5% steps, always (96). iOS reports the battery level
// in 5% steps (`automaticEnergyUsageShouldBeOn`), so a finer threshold could not be told apart from the step below it.
let energyUsageBatteryLevelSliderPositionCount = 21

// A threshold stored before the steps (44) shows at the nearest step until the slider moves.
func energyUsageBatteryLevelSliderPosition(threshold: Int32) -> Int {
    if threshold <= 4 {
        return 0
    } else if threshold >= 96 {
        return energyUsageBatteryLevelSliderPositionCount - 1
    } else {
        return max(1, min(energyUsageBatteryLevelSliderPositionCount - 2, Int((Double(threshold) / 5.0).rounded())))
    }
}

func energyUsageBatteryLevelThreshold(sliderPosition: Int) -> Int32 {
    if sliderPosition <= 0 {
        return 4
    } else if sliderPosition >= energyUsageBatteryLevelSliderPositionCount - 1 {
        return 96
    } else {
        return Int32(sliderPosition * 5)
    }
}
