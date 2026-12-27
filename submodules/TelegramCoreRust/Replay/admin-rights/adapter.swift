func run(_ input: [String: Any]) -> Any {
    let flags: TelegramChatAdminRightsFlags
    switch input["preset"] as? String {
    case "all": flags = .all
    case "channel": flags = .allChannel
    case "group": flags = .internal_groupSpecific
    case "broadcast": flags = .internal_broadcastSpecific
    case "community": flags = .allCommunity
    default: flags = TelegramChatAdminRightsFlags(rawValue: (input["raw"] as! NSNumber).int32Value)
    }
    return [flags.rawValue, flags.count] as [Any]
}
