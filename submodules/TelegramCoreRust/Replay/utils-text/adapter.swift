public struct RestrictionRule {
    let platform: String
    let reason: String
    let text: String
}

func run(_ input: [String: Any]) -> Any {
    let platform = input["platform"] as! String
    let settings = ContentSettings(
        ignoreContentRestrictionReasons: Set(input["ignore"] as? [String] ?? []),
        addContentRestrictionReasons: input["additional"] as? [String] ?? []
    )
    let rules = (input["rules"] as! [[String]]).map {
        RestrictionRule(platform: $0[0], reason: $0[1], text: "")
    }
    let matches = rules.map { $0.appliesTo(platform: platform, contentSettings: settings) }
    let sensitive = rules.containsSensitiveRule(platform: platform, contentSettings: settings)
    return ["matches": matches, "sensitive": sensitive] as [String: Any]
}
