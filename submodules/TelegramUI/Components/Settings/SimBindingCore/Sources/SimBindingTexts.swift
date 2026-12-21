import Foundation
import TelegramPresentationData
import SimBindingModel

/// SIM binding's texts (the frozen screen's and Part 3's): `SimBindingModel`'s Hindi table when the app or the phone is in
/// Hindi, otherwise the app's language (English until the translation platform has the keys).
public struct SimBindingTexts {
    public let strings: PresentationStrings
    public let usesHindi: Bool

    public init(strings: PresentationStrings) {
        self.strings = strings
        self.usesHindi = simBindingUsesHindi(appLanguageCode: strings.primaryComponent.languageCode, preferredLanguages: Locale.preferredLanguages)
    }

    /// The text for `key`, with `arguments` in the order of its placeholders (`SimBindingTextKey.placeholders`).
    public func string(_ key: SimBindingTextKey, _ arguments: String...) -> String {
        func argument(_ index: Int) -> String {
            return index < arguments.count ? arguments[index] : ""
        }
        if self.usesHindi {
            let format = simBindingHindiText(key)
            if key.placeholders.isEmpty {
                return format
            }
            return String(format: format, arguments: (0 ..< key.placeholders.count).map { argument($0) as NSString })
        }
        switch key {
        case .thisPhoneTitle:
            return self.strings.SimBinding_ThisPhone_Title
        case .thisPhoneText:
            return self.strings.SimBinding_ThisPhone_Text(argument(0)).string
        case .mainDeviceTitle:
            return self.strings.SimBinding_MainDevice_Title
        case .mainDeviceTextNamed:
            return self.strings.SimBinding_MainDevice_TextNamed(argument(0), argument(1)).string
        case .mainDeviceText:
            return self.strings.SimBinding_MainDevice_Text(argument(0)).string
        case .yourPhoneTitle:
            return self.strings.SimBinding_YourPhone_Title
        case .yourPhoneText:
            return self.strings.SimBinding_YourPhone_Text(argument(0)).string
        case .footer:
            return self.strings.SimBinding_Footer
        case .devices:
            return self.strings.SimBinding_Devices
        case .switchAccount:
            return self.strings.SimBinding_SwitchAccount
        case .logOut:
            return self.strings.SimBinding_LogOut
        case .logOutConfirmationTitle:
            return self.strings.SimBinding_LogOutConfirmation_Title
        case .logOutConfirmationText:
            return self.strings.SimBinding_LogOutConfirmation_Text
        case .cancel:
            return self.strings.SimBinding_Cancel
        case .verificationTitle:
            return self.strings.SimBinding_Verification_Title
        case .verificationMainTitle:
            return self.strings.SimBinding_Verification_Main_Title
        case .verificationMainText:
            return self.strings.SimBinding_Verification_Main_Text(argument(0)).string
        case .verificationAnotherTitleNamed:
            return self.strings.SimBinding_Verification_Another_TitleNamed(argument(0)).string
        case .verificationAnotherTitle:
            return self.strings.SimBinding_Verification_Another_Title
        case .verificationAnotherText:
            return self.strings.SimBinding_Verification_Another_Text(argument(0)).string
        case .verificationNoneTitle:
            return self.strings.SimBinding_Verification_None_Title
        case .verificationNoneText:
            return self.strings.SimBinding_Verification_None_Text(argument(0)).string
        case .verificationPassiveTitle:
            return self.strings.SimBinding_Verification_Passive_Title
        case .verificationPassiveText:
            return self.strings.SimBinding_Verification_Passive_Text(argument(0)).string
        case .verificationPassiveTextNamed:
            return self.strings.SimBinding_Verification_Passive_TextNamed(argument(0), argument(1)).string
        case .verificationEscalation:
            return self.strings.SimBinding_Verification_Escalation
        case .verificationNotNeeded:
            return self.strings.SimBinding_Verification_NotNeeded
        case .actionVerifyNow:
            return self.strings.SimBinding_Action_VerifyNow
        case .actionAllowSimCheck:
            return self.strings.SimBinding_Action_AllowSimCheck
        case .actionConfirmSimCard:
            return self.strings.SimBinding_Action_ConfirmSimCard
        case .actionConfirmAgain:
            return self.strings.SimBinding_Action_ConfirmAgain
        case .actionMakeMainDevice:
            return self.strings.SimBinding_Action_MakeMainDevice
        case .actionSendSms:
            return self.strings.SimBinding_Action_SendSms
        case .actionGetCode:
            return self.strings.SimBinding_Action_GetCode
        case .actionVerifySimCard:
            return self.strings.SimBinding_Action_VerifySimCard
        case .otherWaysHeader:
            return self.strings.SimBinding_OtherWays_Header
        case .otherWaysSms:
            return self.strings.SimBinding_OtherWays_Sms
        case .otherWaysCode:
            return self.strings.SimBinding_OtherWays_Code
        case .flowChecking:
            return self.strings.SimBinding_Flow_Checking
        case .flowWaiting:
            return self.strings.SimBinding_Flow_Waiting
        case .flowTimeLeft:
            return self.strings.SimBinding_Flow_TimeLeft(argument(0)).string
        case .flowOpenMessagesAgain:
            return self.strings.SimBinding_Flow_OpenMessagesAgain
        case .flowSendAgain:
            return self.strings.SimBinding_Flow_SendAgain
        case .flowTryAgain:
            return self.strings.SimBinding_Flow_TryAgain
        case .doneMainDevice:
            return self.strings.SimBinding_Done_MainDevice
        case .doneVerified:
            return self.strings.SimBinding_Done_Verified
        case .doneAnother:
            return self.strings.SimBinding_Done_Another
        case .errorPermission:
            return self.strings.SimBinding_Error_Permission
        case .errorUnsupported:
            return self.strings.SimBinding_Error_Unsupported
        case .errorStrongPrimary:
            return self.strings.SimBinding_Error_StrongPrimary
        case .errorSenderMismatch:
            return self.strings.SimBinding_Error_SenderMismatch(argument(0)).string
        case .errorSmsExpired:
            return self.strings.SimBinding_Error_SmsExpired
        case .errorTooMany:
            return self.strings.SimBinding_Error_TooMany(argument(0)).string
        case .errorFailed:
            return self.strings.SimBinding_Error_Failed
        case .sheetBindTitle:
            return self.strings.SimBinding_Sheet_BindTitle
        case .sheetWarningTitle:
            return self.strings.SimBinding_Sheet_WarningTitle
        case .sheetPermissionTitle:
            return self.strings.SimBinding_Sheet_PermissionTitle
        case .sheetBindText:
            return self.strings.SimBinding_Sheet_BindText(argument(0)).string
        case .sheetWarningText:
            return self.strings.SimBinding_Sheet_WarningText(argument(0)).string
        case .sheetPermissionText:
            return self.strings.SimBinding_Sheet_PermissionText(argument(0)).string
        case .sheetNotNow:
            return self.strings.SimBinding_Sheet_NotNow
        case .noticePromptTitle:
            return self.strings.SimBinding_Notice_PromptTitle
        case .noticePromptText:
            return self.strings.SimBinding_Notice_PromptText
        case .noticeLimitedTitle:
            return self.strings.SimBinding_Notice_LimitedTitle
        case .noticeLimitedText:
            return self.strings.SimBinding_Notice_LimitedText
        case .noticeLimitedPassiveText:
            return self.strings.SimBinding_Notice_LimitedPassiveText
        case .toastLimited:
            return self.strings.SimBinding_Toast_Limited
        case .toastLimitedPassive:
            return self.strings.SimBinding_Toast_LimitedPassive
        case .toastVerify:
            return self.strings.SimBinding_Toast_Verify
        }
    }
}
