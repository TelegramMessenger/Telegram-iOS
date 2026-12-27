enum Api {
    enum Authorization {
        struct Fields {
            let flags: Int32
            let hash: Int64
            let deviceModel: String
            let platform: String
            let systemVersion: String
            let apiId: Int32
            let appName: String
            let appVersion: String
            let dateCreated: Int32
            let dateActive: Int32
            let ip: String
            let country: String
            let region: String
        }

        case authorization(Fields)
    }
}

private func sessionFromInput(_ input: [String: Any]) -> RecentAccountSession {
    let fields = Api.Authorization.Fields(
        flags: input["wireFlags"] as? Int32 ?? 0,
        hash: Int64(input["hash"] as? String ?? "0")!,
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
    )
    return RecentAccountSession(apiAuthorization: .authorization(fields))
}

private func sessionMetadata(_ session: RecentAccountSession) -> [String: Any] {
    return [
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

func run(_ x: [String: Any]) -> Any {
    if x["emptyFlags"] as? Bool == true {
        return AccountSessionFlags().rawValue
    }

    var session = sessionFromInput(x)
    if let comparisons = x["comparisons"] as? [[String: Any]] {
        return comparisons.map { changes in
            let input = x.merging(changes, uniquingKeysWith: { _, change in change })
            return session == sessionFromInput(input)
        }
    }

    var steps: [Int32] = []
    for change in x["updates"] as? [[String: Bool]] ?? [] {
        if let accepts = change["secretChats"] {
            session = session.withUpdatedAcceptsSecretChats(accepts)
        } else {
            session = session.withUpdatedAcceptsIncomingCalls(change["incomingCalls"]!)
        }
        steps.append(session.flags.rawValue)
    }

    var result: [String: Any] = ["hash": String(session.hash), "isCurrent": session.isCurrent, "flags": session.flags.rawValue]
    if !steps.isEmpty {
        result["steps"] = steps
    }
    if x["includeMetadata"] as? Bool == true {
        result["metadata"] = sessionMetadata(session)
    }
    return result
}
