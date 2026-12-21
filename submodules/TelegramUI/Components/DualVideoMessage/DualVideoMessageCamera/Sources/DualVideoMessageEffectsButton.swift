/// What a tap on the effects button does: off, the signs go on and their bar comes up (show one to the camera, or tap it
/// there); on with the bar away, the bar comes back; on with the bar up, they go off.
enum DualVideoMessageEffectsButtonAction {
    case turnOnAndShowSigns
    case showSigns
    case turnOff

    static func of(isOn: Bool, isBarShown: Bool) -> DualVideoMessageEffectsButtonAction {
        guard isOn else {
            return .turnOnAndShowSigns
        }
        return isBarShown ? .turnOff : .showSigns
    }
}
