import XCTest
@testable import TelegramCore

final class UtilsTextTests: XCTestCase {
    func testRestrictionPlatformMatching() throws {
        try replay("utils-text", evaluate: observeRestrictionPlatformMatching)
    }

    func observeRestrictionPlatformMatching(_ input: [String: Any]) throws -> Any {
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
}
