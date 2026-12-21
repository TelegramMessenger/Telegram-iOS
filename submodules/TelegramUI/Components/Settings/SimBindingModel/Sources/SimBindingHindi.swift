import Foundation

/// SIM binding's texts (the frozen screen's, and Part 3's screen, sheet, notice and toast), by their `Localizable.strings`
/// key (English there, Hindi here).
public enum SimBindingTextKey: String, CaseIterable {
    case thisPhoneTitle = "SimBinding.ThisPhone.Title"
    case thisPhoneText = "SimBinding.ThisPhone.Text"
    case mainDeviceTitle = "SimBinding.MainDevice.Title"
    case mainDeviceTextNamed = "SimBinding.MainDevice.TextNamed"
    case mainDeviceText = "SimBinding.MainDevice.Text"
    case yourPhoneTitle = "SimBinding.YourPhone.Title"
    case yourPhoneText = "SimBinding.YourPhone.Text"
    case footer = "SimBinding.Footer"
    case devices = "SimBinding.Devices"
    case switchAccount = "SimBinding.SwitchAccount"
    case logOut = "SimBinding.LogOut"
    case logOutConfirmationTitle = "SimBinding.LogOutConfirmation.Title"
    case logOutConfirmationText = "SimBinding.LogOutConfirmation.Text"
    case cancel = "SimBinding.Cancel"
    // Part 3 (docs/superpowers/specs/2026-12-20-sim-binding-part3-design.md, N).
    case verificationTitle = "SimBinding.Verification.Title"
    case verificationMainTitle = "SimBinding.Verification.Main.Title"
    case verificationMainText = "SimBinding.Verification.Main.Text"
    case verificationAnotherTitleNamed = "SimBinding.Verification.Another.TitleNamed"
    case verificationAnotherTitle = "SimBinding.Verification.Another.Title"
    case verificationAnotherText = "SimBinding.Verification.Another.Text"
    case verificationNoneTitle = "SimBinding.Verification.None.Title"
    case verificationNoneText = "SimBinding.Verification.None.Text"
    case verificationPassiveTitle = "SimBinding.Verification.Passive.Title"
    case verificationPassiveText = "SimBinding.Verification.Passive.Text"
    case verificationPassiveTextNamed = "SimBinding.Verification.Passive.TextNamed"
    case verificationEscalation = "SimBinding.Verification.Escalation"
    case verificationNotNeeded = "SimBinding.Verification.NotNeeded"
    case actionVerifyNow = "SimBinding.Action.VerifyNow"
    case actionAllowSimCheck = "SimBinding.Action.AllowSimCheck"
    case actionConfirmSimCard = "SimBinding.Action.ConfirmSimCard"
    case actionConfirmAgain = "SimBinding.Action.ConfirmAgain"
    case actionMakeMainDevice = "SimBinding.Action.MakeMainDevice"
    case actionSendSms = "SimBinding.Action.SendSms"
    case actionGetCode = "SimBinding.Action.GetCode"
    case actionVerifySimCard = "SimBinding.Action.VerifySimCard"
    case otherWaysHeader = "SimBinding.OtherWays.Header"
    case otherWaysSms = "SimBinding.OtherWays.Sms"
    case otherWaysCode = "SimBinding.OtherWays.Code"
    case flowChecking = "SimBinding.Flow.Checking"
    case flowWaiting = "SimBinding.Flow.Waiting"
    case flowTimeLeft = "SimBinding.Flow.TimeLeft"
    case flowOpenMessagesAgain = "SimBinding.Flow.OpenMessagesAgain"
    case flowSendAgain = "SimBinding.Flow.SendAgain"
    case flowTryAgain = "SimBinding.Flow.TryAgain"
    case doneMainDevice = "SimBinding.Done.MainDevice"
    case doneVerified = "SimBinding.Done.Verified"
    case doneAnother = "SimBinding.Done.Another"
    case errorPermission = "SimBinding.Error.Permission"
    case errorUnsupported = "SimBinding.Error.Unsupported"
    case errorStrongPrimary = "SimBinding.Error.StrongPrimary"
    case errorSenderMismatch = "SimBinding.Error.SenderMismatch"
    case errorSmsExpired = "SimBinding.Error.SmsExpired"
    case errorTooMany = "SimBinding.Error.TooMany"
    case errorFailed = "SimBinding.Error.Failed"
    case sheetBindTitle = "SimBinding.Sheet.BindTitle"
    case sheetWarningTitle = "SimBinding.Sheet.WarningTitle"
    case sheetPermissionTitle = "SimBinding.Sheet.PermissionTitle"
    case sheetBindText = "SimBinding.Sheet.BindText"
    case sheetWarningText = "SimBinding.Sheet.WarningText"
    case sheetPermissionText = "SimBinding.Sheet.PermissionText"
    case sheetNotNow = "SimBinding.Sheet.NotNow"
    case noticePromptTitle = "SimBinding.Notice.PromptTitle"
    case noticePromptText = "SimBinding.Notice.PromptText"
    case noticeLimitedTitle = "SimBinding.Notice.LimitedTitle"
    case noticeLimitedText = "SimBinding.Notice.LimitedText"
    case noticeLimitedPassiveText = "SimBinding.Notice.LimitedPassiveText"
    case toastLimited = "SimBinding.Toast.Limited"
    case toastLimitedPassive = "SimBinding.Toast.LimitedPassive"
    case toastVerify = "SimBinding.Toast.Verify"

    /// The text's format placeholders, in the order of their arguments: one (`%@`: the formatted phone number, the main
    /// device's name, a time or a duration), or the main device's name and the number (`%1$@`, `%2$@`, in either order
    /// in the text).
    public var placeholders: [String] {
        switch self {
        case .thisPhoneText, .mainDeviceText, .yourPhoneText:
            return ["%@"]
        case .mainDeviceTextNamed, .verificationPassiveTextNamed:
            return ["%1$@", "%2$@"]
        case .verificationMainText, .verificationAnotherText, .verificationNoneText, .verificationPassiveText, .sheetBindText, .sheetWarningText, .sheetPermissionText, .errorSenderMismatch:
            // The formatted number.
            return ["%@"]
        case .verificationAnotherTitleNamed:
            // The main device's name.
            return ["%@"]
        case .flowTimeLeft, .errorTooMany:
            // A time left, a duration.
            return ["%@"]
        default:
            return []
        }
    }
}

/// The Hindi text (drafts of 2026-12-18 and 2026-12-20, `docs/superpowers/specs/2026-12-18-sim-binding-part2-design.md`
/// and the Part 3 plan; to be reviewed by a native speaker before the server enables the freeze or the UI for real users).
public func simBindingHindiText(_ key: SimBindingTextKey) -> String {
    switch key {
    case .thisPhoneTitle:
        return "अपने सिम कार्ड की पुष्टि करें"
    case .thisPhoneText:
        return "Telegram को यह पुष्टि करनी है कि %@ नंबर वाला सिम कार्ड इसी फ़ोन में है। आपकी चैट सुरक्षित हैं और पुष्टि होते ही वापस आ जाएँगी।"
    case .mainDeviceTitle:
        return "अपने मुख्य डिवाइस पर पुष्टि करें"
    case .mainDeviceTextNamed:
        return "%1$@ पर Telegram खोलें, जिसमें %2$@ नंबर वाला सिम कार्ड है। वहाँ सिम कार्ड की पुष्टि होते ही यह डिवाइस अपने-आप अनलॉक हो जाएगा।"
    case .mainDeviceText, .yourPhoneText:
        return "उस फ़ोन पर Telegram खोलें जिसमें %@ नंबर वाला सिम कार्ड है। वहाँ सिम कार्ड की पुष्टि होते ही यह डिवाइस अपने-आप अनलॉक हो जाएगा।"
    case .yourPhoneTitle:
        return "अपने फ़ोन पर पुष्टि करें"
    case .footer:
        return "भारतीय दूरसंचार नियमों के अनुसार भारतीय नंबर वाले खातों के लिए यह ज़रूरी है।"
    case .devices:
        return "डिवाइस"
    case .switchAccount:
        return "खाता बदलें"
    case .logOut:
        return "लॉग आउट करें"
    case .logOutConfirmationTitle:
        return "लॉग आउट करें?"
    case .logOutConfirmationText:
        return "इस डिवाइस की सीक्रेट चैट हट जाएँगी।"
    case .cancel:
        return "रद्द करें"
    case .verificationTitle:
        return "सिम सत्यापन"
    case .verificationMainTitle:
        return "यह iPhone आपका मुख्य डिवाइस है"
    case .verificationMainText:
        return "Telegram समय-समय पर जाँचता है कि %@ का सिम कार्ड इसी iPhone में है।"
    case .verificationAnotherTitleNamed:
        return "आपका मुख्य डिवाइस %@ है"
    case .verificationAnotherTitle:
        return "कोई दूसरा डिवाइस आपका मुख्य डिवाइस है"
    case .verificationAnotherText:
        return "%@ के सिम की जाँच आपके मुख्य डिवाइस पर होती है। सिम की जाँच इस iPhone पर करवाने के लिए इसे मुख्य डिवाइस बनाएँ।"
    case .verificationNoneTitle:
        return "अपने सिम कार्ड की पुष्टि करें"
    case .verificationNoneText:
        return "भारतीय दूरसंचार नियमों के तहत Telegram को पुष्टि करनी होती है कि %@ का सिम कार्ड आपके फ़ोन में है। यह iPhone आपका मुख्य डिवाइस बन जाएगा।"
    case .verificationPassiveTitle:
        return "सिम की जाँच आपके फ़ोन पर होती है"
    case .verificationPassiveText:
        return "Telegram %@ के सिम कार्ड की पुष्टि आपके मुख्य फ़ोन पर करता है। वहाँ कहे जाने पर Telegram खोलें।"
    case .verificationPassiveTextNamed:
        return "Telegram %2$@ के सिम कार्ड की पुष्टि %1$@ पर करता है। वहाँ कहे जाने पर Telegram खोलें।"
    case .verificationEscalation:
        return "Telegram को अब भी आपके सिम कार्ड की नई पुष्टि चाहिए।"
    case .verificationNotNeeded:
        return "इस खाते के लिए सिम सत्यापन ज़रूरी नहीं है।"
    case .actionVerifyNow:
        return "अभी सत्यापित करें"
    case .actionAllowSimCheck:
        return "सिम जाँच की अनुमति दें"
    case .actionConfirmSimCard:
        return "सिम कार्ड की पुष्टि करें"
    case .actionConfirmAgain:
        return "सिम कार्ड की फिर से पुष्टि करें"
    case .actionMakeMainDevice:
        return "इस iPhone को मुख्य डिवाइस बनाएँ"
    case .actionSendSms:
        return "SMS भेजें"
    case .actionGetCode:
        return "SMS से कोड पाएँ"
    case .actionVerifySimCard:
        return "सिम कार्ड सत्यापित करें"
    case .otherWaysHeader:
        return "अन्य तरीके"
    case .otherWaysSms:
        return "इस iPhone से SMS भेजें"
    case .otherWaysCode:
        return "SMS से कोड पाएँ"
    case .flowChecking:
        return "जाँच हो रही है…"
    case .flowWaiting:
        return "आपके SMS के पहुँचने का इंतज़ार है…"
    case .flowTimeLeft:
        return "%@ बाकी"
    case .flowOpenMessagesAgain:
        return "Messages फिर से खोलें"
    case .flowSendAgain:
        return "फिर से भेजें"
    case .flowTryAgain:
        return "फिर से कोशिश करें"
    case .doneMainDevice:
        return "अब यह iPhone आपका मुख्य डिवाइस है।"
    case .doneVerified:
        return "सिम कार्ड सत्यापित हो गया।"
    case .doneAnother:
        return "कोई दूसरा डिवाइस आपका मुख्य डिवाइस बन गया।"
    case .errorPermission:
        return "आपकी अनुमति के बिना Telegram सिम कार्ड की जाँच नहीं कर सकता।"
    case .errorUnsupported:
        return "iOS इस iPhone में सिम कार्ड की पुष्टि नहीं कर सकता। इसकी जगह SMS भेजें।"
    case .errorStrongPrimary:
        return "आपके मुख्य डिवाइस की पुष्टि SMS से हुई थी। मुख्य डिवाइस को इस iPhone पर लाने के लिए इस iPhone से SMS भेजें।"
    case .errorSenderMismatch:
        return "SMS किसी दूसरे नंबर से आया। इसे %@ के सिम कार्ड से भेजें।"
    case .errorSmsExpired:
        return "SMS समय पर नहीं पहुँचा।"
    case .errorTooMany:
        return "बहुत ज़्यादा कोशिशें हो गईं। %@ बाद फिर से कोशिश करें।"
    case .errorFailed:
        return "सिम कार्ड की पुष्टि नहीं हो सकी। फिर से कोशिश करें।"
    case .sheetBindTitle:
        return "अपने सिम कार्ड की पुष्टि करें"
    case .sheetWarningTitle:
        return "अपना सिम कार्ड सत्यापित करें"
    case .sheetPermissionTitle:
        return "सिम जाँच की अनुमति दें"
    case .sheetBindText:
        return "भारतीय दूरसंचार नियमों के तहत Telegram को पुष्टि करनी होती है कि %@ का सिम कार्ड आपके फ़ोन में है।"
    case .sheetWarningText:
        return "Telegram को जाँचना है कि %@ का सिम कार्ड अब भी इसी iPhone में है।"
    case .sheetPermissionText:
        return "Telegram को यह जाँचने के लिए आपकी अनुमति चाहिए कि %@ का सिम कार्ड इसी iPhone में है। iOS आपसे पूछेगा।"
    case .sheetNotNow:
        return "अभी नहीं"
    case .noticePromptTitle:
        return "अपने सिम कार्ड की पुष्टि करें"
    case .noticePromptText:
        return "भारतीय नंबर वाले खातों के लिए ज़रूरी।"
    case .noticeLimitedTitle:
        return "कुछ काम रुके हुए हैं"
    case .noticeLimitedText:
        return "उन्हें फिर से शुरू करने के लिए अपना सिम कार्ड सत्यापित करें।"
    case .noticeLimitedPassiveText:
        return "आपका मुख्य डिवाइस सिम कार्ड सत्यापित करते ही वे फिर से शुरू हो जाएँगे।"
    case .toastLimited:
        return "आपके सिम कार्ड सत्यापित करने तक रुका हुआ है।"
    case .toastLimitedPassive:
        return "आपके मुख्य डिवाइस के सिम कार्ड सत्यापित करने तक रुका हुआ है।"
    case .toastVerify:
        return "सत्यापित करें"
    }
}
