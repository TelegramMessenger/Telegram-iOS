import XCTest
@testable import TelegramCore

private func accountSession(_ input: [String: Any]) throws -> RecentAccountSession {
    let hash = try XCTUnwrap(Int64(input["hash"] as? String ?? "0"))
    return RecentAccountSession(apiAuthorization: .authorization(.init(
        flags: input["wireFlags"] as? Int32 ?? 0,
        hash: hash,
        deviceModel: input["deviceModel"] as? String ?? "Workstation",
        platform: input["platform"] as? String ?? "Desktop",
        systemVersion: input["systemVersion"] as? String ?? "15.4",
        apiId: input["apiId"] as? Int32 ?? 101,
        appName: input["appName"] as? String ?? "Telegram",
        appVersion: input["appVersion"] as? String ?? "12.0",
        dateCreated: input["dateCreated"] as? Int32 ?? 1001,
        dateActive: input["dateActive"] as? Int32 ?? 2002,
        ip: input["ip"] as? String ?? "192.0.2.1",
        country: input["country"] as? String ?? "US",
        region: input["region"] as? String ?? "West"
    )))
}

private func sessionMetadata(_ session: RecentAccountSession) -> [String: Any] {
    [
        "deviceModel": session.deviceModel,
        "platform": session.platform,
        "systemVersion": session.systemVersion,
        "apiId": session.apiId,
        "appName": session.appName,
        "appVersion": session.appVersion,
        "creationDate": session.creationDate,
        "activityDate": session.activityDate,
        "ip": session.ip,
        "country": session.country,
        "region": session.region
    ]
}

final class SessionTests: XCTestCase {
    func testAccountSessionFlags() throws {
        try replay("account-session") { input in
            if input["emptyFlags"] as? Bool == true {
                return AccountSessionFlags().rawValue
            }
            let original = try accountSession(input)
            if let comparisons = input["comparisons"] as? [[String: Any]] {
                return try comparisons.map { changes in
                    let changedInput = input.merging(changes, uniquingKeysWith: { _, change in change })
                    return original == (try accountSession(changedInput))
                }
            }

            var session = original
            var steps: [Int32] = []
            for update in input["updates"] as? [[String: Bool]] ?? [] {
                if let accepts = update["secretChats"] {
                    session = session.withUpdatedAcceptsSecretChats(accepts)
                } else {
                    session = session.withUpdatedAcceptsIncomingCalls(try XCTUnwrap(update["incomingCalls"]))
                }
                steps.append(session.flags.rawValue)
            }
            var result: [String: Any] = ["hash": String(session.hash), "isCurrent": session.isCurrent, "flags": session.flags.rawValue]
            if !steps.isEmpty {
                result["steps"] = steps
            }
            if input["includeMetadata"] as? Bool == true {
                result["metadata"] = sessionMetadata(session)
            }
            return result
        }
    }
}
