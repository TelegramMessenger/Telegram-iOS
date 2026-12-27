#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private typealias LinkedAccountInput = [String: Any]
private typealias LinkedAccountRecord = AccountRecord<TelegramAccountRecordAttribute>

private func linkedAccountField<T>(_ input: LinkedAccountInput, _ key: String) throws -> T {
    guard let value = input[key] as? T else {
        throw CocoaError(.fileReadCorruptFile)
    }
    return value
}

private func linkedAccountDecoder(_ bytes: [UInt8]) -> PostboxDecoder {
    PostboxDecoder(buffer: MemoryBuffer(data: Data(bytes)))
}

private func linkedAccountBytes(_ value: any PostboxCoding) -> [UInt8] {
    let encoder = PostboxEncoder()
    value.encode(encoder)
    return Array(encoder.makeData())
}

private func linkedAccountModel(_ input: LinkedAccountInput) throws -> any PostboxCoding {
    let model: String = try linkedAccountField(input, "model")
    let decoder = linkedAccountDecoder(try linkedAccountField(input, "bytes"))
    switch model {
    case "sentCode": return SentAuthorizationCodeType(decoder: decoder)
    case "code": return AuthorizationCode(decoder: decoder)
    case "contents": return UnauthorizedAccountStateContents(decoder: decoder)
    case "terms": return UnauthorizedAccountTermsOfService(decoder: decoder)
    case "unauthorized": return UnauthorizedAccountState(decoder: decoder)
    case "authorized": return AuthorizedAccountState(decoder: decoder)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedAccountEqual(_ lhs: any PostboxCoding, _ rhs: any PostboxCoding) throws -> Bool {
    switch (lhs, rhs) {
    case let (lhs as any AccountState, rhs as any AccountState): return lhs.equalsTo(rhs)
    case let (lhs as UnauthorizedAccountStateContents, rhs as UnauthorizedAccountStateContents): return lhs == rhs
    case let (lhs as UnauthorizedAccountTermsOfService, rhs as UnauthorizedAccountTermsOfService): return lhs == rhs
    case let (lhs as SentAuthorizationCodeType, rhs as SentAuthorizationCodeType): return lhs == rhs
    case let (lhs as AuthorizationCode, rhs as AuthorizationCode): return lhs == rhs
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedAccountJSON<T: Codable>(_ type: T.Type, _ input: Any) throws -> T {
    try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: input))
}

private func linkedAccountJSON<T: Encodable>(_ value: T) throws -> Any {
    try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
}

private func linkedAccountTransitions(_ input: LinkedAccountInput) throws -> Any {
    let original = AuthorizedAccountState(decoder: linkedAccountDecoder(try linkedAccountField(input, "initial")))
    var state = original
    var snapshots: [[UInt8]] = []
    let actions: [LinkedAccountInput] = try linkedAccountField(input, "actions")
    for action in actions {
        let operation: String = try linkedAccountField(action, "op")
        switch operation {
        case "changedState":
            let next = AuthorizedAccountState.State(decoder: linkedAccountDecoder(try linkedAccountField(action, "bytes")))
            state = state.changedState(next)
        case "withInvalidatedChannels":
            let channels: [[UInt8]] = try linkedAccountField(action, "channels")
            state = state.withInvalidatedChannels(channels.map {
                AuthorizedAccountState.InvalidatedChannel(decoder: linkedAccountDecoder($0))
            })
        case "reload":
            state = AuthorizedAccountState(decoder: linkedAccountDecoder(linkedAccountBytes(state)))
        default:
            throw CocoaError(.featureUnsupported)
        }
        snapshots.append(linkedAccountBytes(state))
    }
    return ["original": linkedAccountBytes(original), "snapshots": snapshots] as LinkedAccountInput
}

func observeLinkedAccounts(_ input: [String: Any]) throws -> Any {
    let operation: String = try linkedAccountField(input, "op")
    switch operation {
    case "postbox":
        return linkedAccountBytes(try linkedAccountModel(input))
    case "equals":
        let lhs = try linkedAccountModel(linkedAccountField(input, "lhs"))
        let rhs = try linkedAccountModel(linkedAccountField(input, "rhs"))
        return try linkedAccountEqual(lhs, rhs)
    case "authorizedTransitions":
        return try linkedAccountTransitions(input)
    case "identity":
        let values: [String] = try linkedAccountField(input, "ids")
        let ids = try values.map { value -> AccountRecordId in
            guard let id = Int64(value) else { throw CocoaError(.fileReadCorruptFile) }
            return AccountRecordId(rawValue: id)
        }
        return [
            "ids": ids.map { String($0.int64) },
            "sorted": ids.sorted().map { String($0.int64) },
            "distinct": Set(ids).count,
            "paths": ids.map(accountRecordIdPathName)
        ] as LinkedAccountInput
    case "record":
        let record: LinkedAccountInput = try linkedAccountField(input, "record")
        return try linkedAccountJSON(linkedAccountJSON(LinkedAccountRecord.self, record))
    case "recordEquals":
        let lhs: LinkedAccountInput = try linkedAccountField(input, "lhs")
        let rhs: LinkedAccountInput = try linkedAccountField(input, "rhs")
        return try linkedAccountJSON(LinkedAccountRecord.self, lhs) == linkedAccountJSON(LinkedAccountRecord.self, rhs)
    case "entityJSON":
        let entity: LinkedAccountInput = try linkedAccountField(input, "entity")
        let value = try linkedAccountJSON(MessageTextEntity.self, entity)
        return ["entity": try linkedAccountJSON(value), "bytes": linkedAccountBytes(value)] as LinkedAccountInput
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
