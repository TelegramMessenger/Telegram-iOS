public protocol PostboxCoding {
    init(decoder: PostboxDecoder)
    func encode(_ encoder: PostboxEncoder)
}

public final class PostboxDecoder {
    let fields: [String: Any]

    init(_ fields: [String: Any]) {
        self.fields = fields
    }

    func decodeInt32ForKey(_ key: String, orElse defaultValue: Int32) -> Int32 {
        fields[key] as? Int32 ?? defaultValue
    }

    func decodeStringForKey(_ key: String, orElse defaultValue: String) -> String {
        fields[key] as? String ?? defaultValue
    }
}

public final class PostboxEncoder {
    var fields: [String: Any] = [:]

    func encodeInt32(_ value: Int32, forKey key: String) {
        fields[key] = value
    }

    func encodeString(_ value: String, forKey key: String) {
        fields[key] = value
    }
}

typealias NoticeEntryKey = String
typealias CodableEntry = String

final class Transaction {
    var entries: [[String: String]] = []

    func setNoticeEntry(key: NoticeEntryKey, value: CodableEntry) {
        entries.append(["key": key, "value": value])
    }
}

func run(_ x: [String: Any]) -> Any {
    switch x["operation"] as! String {
    case "code":
        let code = AuthorizationCode(decoder: PostboxDecoder(x["fields"] as! [String: Any]))
        let decoded: (kind: String, value: String)
        switch code {
        case let .phoneCode(code):
            decoded = ("phoneCode", code)
        case let .emailVerification(.emailCode(code)):
            decoded = ("emailCode", code)
        case let .emailVerification(.appleToken(token)):
            decoded = ("appleToken", token)
        case let .emailVerification(.googleToken(token)):
            decoded = ("googleToken", token)
        }
        let encoder = PostboxEncoder()
        code.encode(encoder)
        return ["kind": decoded.kind, "value": decoded.value, "encoded": encoder.fields] as [String: Any]
    case "simCheckRequired":
        return ["required": authorizationSignUpSimCheckRequired(flags: x["flags"] as! Int32)]
    case "simCheckNotice":
        let transaction = Transaction()
        let notice = x["notice"] as? [String: String]
        var calls = 0
        setSignUpSimCheckNotice(transaction: transaction, simCheckRequired: x["required"] as! Bool) {
            calls += 1
            return notice.map { ($0["key"]!, $0["value"]!) }
        }
        return ["calls": calls, "entries": transaction.entries] as [String: Any]
    default:
        fatalError("Unknown authorization replay operation")
    }
}
