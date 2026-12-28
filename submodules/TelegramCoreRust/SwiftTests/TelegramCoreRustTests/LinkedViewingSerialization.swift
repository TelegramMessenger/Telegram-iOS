#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import TelegramApi
@testable import TelegramCore

private typealias WireFields = [String: Any]

private func wireRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func wireField<T>(_ input: WireFields, _ key: String) throws -> T {
    try wireRequire(input[key] as? T)
}

private func wireData(_ input: WireFields, _ key: String) throws -> Data {
    let bytes: [UInt8] = try wireField(input, key)
    return Data(bytes)
}

private func wireDescriptions(_ desc: FunctionDescription) -> WireFields {
    ["full": apiFunctionDescription(of: desc), "short": apiShortFunctionDescription(of: desc)]
}

private func wireFunction(_ input: WireFields) throws -> WireFields {
    let name: String = try wireField(input, "name")
    switch name {
    case "help.getConfig":
        return wireDescriptions(Api.functions.help.getConfig().0)
    case "auth.exportAuthorization":
        return wireDescriptions(Api.functions.auth.exportAuthorization(dcId: try wireField(input, "dc")).0)
    case "auth.importAuthorization":
        return wireDescriptions(Api.functions.auth.importAuthorization(id: try wireField(input, "id"), bytes: Buffer(data: try wireData(input, "bytes"))).0)
    case "messages.getWebPagePreview":
        let bold: [Int32] = try wireField(input, "bold")
        let entities = bold.map { Api.MessageEntity.messageEntityBold(.init(offset: $0, length: 2)) }
        return wireDescriptions(Api.functions.messages.getWebPagePreview(flags: 1 << 3, message: try wireField(input, "message"), entities: entities).0)
    case "agent.connect":
        return wireDescriptions(Api.functions.agent.connect(provider: try wireField(input, "provider"), key: try wireField(input, "key")).0)
    case "account.getTmpPassword":
        return wireDescriptions(Api.functions.account.getTmpPassword(password: .inputCheckPasswordEmpty, period: try wireField(input, "period")).0)
    case "payments.withdrawStarsRevenueToWallet":
        return wireDescriptions(Api.functions.payments.withdrawStarsRevenueToWallet(flags: 0, peer: .inputPeerEmpty, amount: input["amount"] as? Int64, tmpPassword: Buffer(data: try wireData(input, "password"))).0)
    case "phone.createConferenceCall":
        let words: [Int64] = try wireField(input, "key")
        let key = Int256(_0: words[0], _1: words[1], _2: words[2], _3: words[3])
        return wireDescriptions(Api.functions.phone.createConferenceCall(flags: 1 << 3, randomId: try wireField(input, "random"), publicKey: key, block: Buffer(data: try wireData(input, "block")), params: .dataJSON(.init(data: try wireField(input, "params")))).0)
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedViewingSerialization(_ input: [String: Any]) throws -> Any {
    _ = contractLogger
    let previous = Logger.shared.redactSensitiveData
    defer { Logger.shared.redactSensitiveData = previous }
    Logger.shared.redactSensitiveData = try wireField(input, "redact")
    let serialization = Serialization()
    let steps: [WireFields] = try wireField(input, "steps")
    return try steps.map { step -> Any in
        let operation: String = try wireField(step, "op")
        switch operation {
        case "layer":
            return serialization.currentLayer()
        case "parse":
            guard let message = serialization.parseMessage(try wireData(step, "bytes")) else { return NSNull() }
            return try wireRequire(message as? BoxedMessage).description
        case "function":
            return try wireFunction(step)
        case "export":
            var request: NSData?
            let parser = serialization.exportAuthorization(try wireField(step, "dc"), data: &request)
            let parsed = try wireRequire(parser)(try wireData(step, "reply"))
            var result: Any = NSNull()
            if let parsed {
                result = ["id": parsed.authorizationId, "bytes": Array(parsed.authorizationBytes)] as WireFields
            }
            return ["request": Array(try wireRequire(request) as Data), "result": result] as WireFields
        case "import":
            return Array(try wireRequire(serialization.importAuthorization(try wireField(step, "id"), bytes: try wireData(step, "bytes"))))
        case "datacenters":
            var request: NSData?
            let parser = serialization.requestDatacenterAddress(with: &request)
            let parsed = try wireRequire(parser)(try wireData(step, "reply"))
            let result: Any = parsed.map { list -> Any in
                list.addressList.keys.sorted { $0.intValue < $1.intValue }.map { key -> WireFields in
                    let addresses = (list.addressList[key] ?? []).compactMap { $0 as? MTDatacenterAddress }
                    return ["dc": key.intValue, "addresses": addresses.map { address -> WireFields in
                        ["ip": address.ip ?? "", "port": address.port, "media": address.preferForMedia, "tcp": address.restrictToTcp,
                         "cdn": address.cdn, "proxy": address.preferForProxy, "secret": address.secret.map { Array($0) as Any } ?? NSNull()]
                    }]
                }
            } ?? NSNull()
            return ["request": Array(try wireRequire(request) as Data), "result": result] as WireFields
        case "noop":
            var request: NSData?
            let parser = serialization.requestNoop(&request)
            let parsed = try wireRequire(parser)(try wireData(step, "reply"))
            return ["request": Array(try wireRequire(request) as Data), "result": parsed.map { $0 as Any } ?? NSNull()] as WireFields
        default: throw CocoaError(.featureUnsupported)
        }
    }
}
#endif
