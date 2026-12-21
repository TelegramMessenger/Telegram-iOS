import Foundation
import SimBindRules

/// The label of SIM Verification's main button (spec H), which the prompt sheet's button repeats; nil when the screen
/// shows none.
public func simVerificationMainActionTitle(_ action: SimVerificationMainAction, texts: SimBindingTexts) -> String? {
    switch action {
    case .none, .notNeeded:
        return nil
    case .verifyNow:
        return texts.string(.actionVerifyNow)
    case .allowSimCheck:
        return texts.string(.actionAllowSimCheck)
    case let .confirmSimCard(way):
        switch way {
        case .native:
            return texts.string(.actionConfirmSimCard)
        case .sms:
            return texts.string(.actionSendSms)
        case .code:
            return texts.string(.actionGetCode)
        }
    case .makeMainDevice:
        return texts.string(.actionMakeMainDevice)
    case .confirmAgain:
        return texts.string(.actionConfirmAgain)
    }
}
