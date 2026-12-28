#if RUST_REFERENCE
import Foundation
import Postbox
import TelegramApi
@testable import TelegramCore

private func msgLeftoversWire(_ value: TypeConstructorDescription) -> String {
    let buffer = Buffer()
    Api.serializeObject(value, buffer: buffer, boxed: true)
    return buffer.makeData().map { String(format: "%02x", $0) }.joined()
}

func observeLinkedMsgLeftovers(_ input: [String: Any]) throws -> Any {
    initializeAccountManagement()
    let parsed = Api.parse(Buffer(data: Data(input["bytes"] as! [UInt8])))
    switch input["op"] as! String {
    case "theme":
        let theme = TelegramTheme(apiTheme: parsed as! Api.Theme)
        let settings = theme.settings?.map { msgLeftoversWire($0.apiInputThemeSettings) } ?? []
        return [msgStoreDump(theme) ?? "-", settings] as [Any]
    case "rights":
        guard let rights = TelegramChatAdminRights(apiAdminRights: parsed as! Api.ChatAdminRights) else { return "-" }
        return [msgStoreDump(rights) ?? "-", msgLeftoversWire(rights.apiAdminRights)] as [Any]
    case "game":
        return msgStoreDump(TelegramMediaGame(apiGame: parsed as! Api.Game)) ?? "-"
    case "action":
        return telegramMediaActionFromApiAction(parsed as! Api.MessageAction).flatMap { msgStoreDump($0) } ?? "-"
    default:
        return "unknown"
    }
}
#endif
