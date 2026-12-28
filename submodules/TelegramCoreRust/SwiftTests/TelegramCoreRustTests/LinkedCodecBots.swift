#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private func linkedBotCodecs() -> [String: LinkedCodec] {
    [
        "info": linkedPostbox(BotInfo.self),
        "command": linkedPostbox(BotCommand.self),
        "menu": linkedPostbox(BotMenuButton.self),
        "app": linkedPostbox(BotAppSettings.self),
        "verifier": linkedPostbox(BotVerifierSettings.self),
        "premium": linkedCodable(PremiumPromoConfiguration.self).probing { (value: PremiumPromoConfiguration) in
            value.videos.keys.sorted()
        },
        "option": linkedCodable(PremiumPromoConfiguration.PremiumProductOption.self),
        "localization": linkedCodable(Localization.self).probing { (value: Localization) in
            [
                "version": value.version,
                "keys": value.entries.map(\.key),
                "entries": linkedDump(value.entries)
            ] as [String: Any]
        },
        "component": linkedCodable(LocalizationComponent.self),
        "localizationSettings": linkedCodable(LocalizationSettings.self),
        "language": linkedPostbox(LocalizationInfo.self),
        "codedLanguage": linkedCodable(LocalizationInfo.self)
    ]
}

func observeLinkedCodecBots(_ input: [String: Any]) throws -> Any {
    _ = contractLogger
    initializeAccountManagement()
    if input["defaultPremium"] != nil {
        return linkedHex(try AdaptedPostboxEncoder().encode(PremiumPromoConfiguration.defaultValue))
    }
    return try linkedCodecRun(input, linkedBotCodecs())
}
#endif
