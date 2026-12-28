#if RUST_REFERENCE
import Foundation
import Postbox
import TelegramApi
@testable import TelegramCore

private func linkedEncoded(_ value: PostboxCoding) -> String {
    linkedHex(linkedRecord { value.encode($0) })
}

private func linkedPeerType(_ value: ReplyMarkupButtonRequestPeerType) throws -> String {
    linkedHex(try AdaptedPostboxEncoder().encode(value))
}

private func linkedMarkupCodecs() -> [String: LinkedCodec] {
    var action = linkedPostbox(ReplyMarkupButtonAction.self)
    action.probe = { value, _ in
        guard case let .switchInline(_, _, peerTypes) = value as! ReplyMarkupButtonAction, let types = peerTypes.requestPeerTypes else {
            return NSNull()
        }
        return try types.map(linkedPeerType)
    }
    var attribute = linkedPostbox(ReplyMarkupMessageAttribute.self)
    attribute.probe = { value, _ in linkedDump((value as! ReplyMarkupMessageAttribute).associatedMediaIds) }
    return [
        "action": action,
        "button": linkedPostbox(ReplyMarkupButton.self),
        "row": linkedPostbox(ReplyMarkupRow.self),
        "attribute": attribute,
        "peerType": linkedCodable(ReplyMarkupButtonRequestPeerType.self)
    ]
}

private func linkedRebuiltPeerType(_ value: ReplyMarkupButtonRequestPeerType) -> ReplyMarkupButtonRequestPeerType {
    switch value {
    case let .user(user):
        return .user(ReplyMarkupButtonRequestPeerType.User(isBot: user.isBot, isPremium: user.isPremium))
    case let .group(group):
        return .group(ReplyMarkupButtonRequestPeerType.Group(isCreator: group.isCreator, hasUsername: group.hasUsername, isForum: group.isForum, botParticipant: group.botParticipant, userAdminRights: group.userAdminRights, botAdminRights: group.botAdminRights))
    case let .channel(channel):
        return .channel(ReplyMarkupButtonRequestPeerType.Channel(isCreator: channel.isCreator, hasUsername: channel.hasUsername, userAdminRights: channel.userAdminRights, botAdminRights: channel.botAdminRights))
    case let .createBot(bot):
        return .createBot(ReplyMarkupButtonRequestPeerType.CreateBot(suggestedName: bot.suggestedName, suggestedUsername: bot.suggestedUsername))
    }
}

private func linkedMarkupMade(_ input: [String: Any]) throws -> Any {
    let records = (input["records"] as? [String] ?? []).map(linkedData)
    switch input["made"] as! String {
    case "styles":
        return records.map { data -> String in
            let style = Api.parse(TelegramApi.Buffer(data: data)) as! Api.KeyboardButtonStyle
            return linkedEncoded(ReplyMarkupButton.Style(apiStyle: style))
        }
    case "peerTypes":
        return try records.map { data in
            try linkedPeerType(linkedRebuiltPeerType(try AdaptedPostboxDecoder().decode(ReplyMarkupButtonRequestPeerType.self, from: data)))
        }
    case "attribute":
        let value = ReplyMarkupMessageAttribute(decoder: linkedDecoder(records[0]))
        let rows = value.rows.map { row in
            ReplyMarkupRow(buttons: row.buttons.map { ReplyMarkupButton(title: $0.title, titleWhenForwarded: $0.titleWhenForwarded, action: $0.action, style: $0.style.map { ReplyMarkupButton.Style(color: $0.color, iconFileId: $0.iconFileId) }) })
        }
        return [linkedEncoded(ReplyMarkupMessageAttribute(rows: rows, flags: value.flags, placeholder: value.placeholder))]
    default:
        let messageFlags: [ReplyMarkupMessageFlags] = [ReplyMarkupMessageFlags(), .once, .personal, .setupReply, .inline, .fit, .persistent]
        return [messageFlags.map { $0.rawValue }, ReplyMarkupButtonAction.PeerTypes().rawValue] as [Any]
    }
}

func observeLinkedCodecReplyMarkup(_ input: [String: Any]) throws -> Any {
    if input["made"] != nil {
        _ = contractLogger
        initializeAccountManagement()
        return try linkedMarkupMade(input)
    }
    return try linkedCodecRun(input, linkedMarkupCodecs())
}
#endif
