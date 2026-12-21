import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives

public struct BotWidgetUserWallet: Equatable, Sendable {
    public let address: String
    public let balance: Int64
    public let publicKey: Data?
    public let stateInit: Data?

    public init(address: String, balance: Int64) {
        self.address = address
        self.balance = balance
        self.publicKey = nil
        self.stateInit = nil
    }

    public init(address: String, balance: Int64, publicKey: Data, stateInit: Data) {
        self.address = address
        self.balance = balance
        self.publicKey = publicKey
        self.stateInit = stateInit
    }

    var apiWallet: Api.UserWallet {
        .userWallet(.init(flags: publicKey == nil ? 0 : 1, address: address, balance: balance, publicKey: publicKey.map { Buffer(data: $0) }, stateInit: stateInit.map { Buffer(data: $0) }))
    }
}

public enum BotWidgetQueryType: Equatable, Sendable {
    case data(withWallet: Bool)
    case signData(wallet: BotWidgetUserWallet, data: String)
    case sentTransaction(wallet: BotWidgetUserWallet, messageHash: String)

    var apiType: Api.WidgetQueryType {
        switch self {
        case let .data(withWallet):
            return .widgetQueryTypeData(.init(flags: withWallet ? 1 : 0))
        case let .signData(wallet, data):
            return .widgetQueryTypeSignData(.init(wallet: wallet.apiWallet, signData: .dataJSON(.init(data: data))))
        case let .sentTransaction(wallet, messageHash):
            return .widgetQueryTypeSentTransaction(.init(wallet: wallet.apiWallet, msgHash: messageHash))
        }
    }
}

public typealias EngineUserWallet = BotWidgetUserWallet

public extension BotWidgetUserWallet {
    struct Signing: Equatable, Sendable {
        public let publicKey: Data
        public let stateInit: Data

        public init(publicKey: Data, stateInit: Data) {
            self.publicKey = publicKey
            self.stateInit = stateInit
        }
    }

    init(address: String, balance: Int64, signing: Signing?) {
        if let signing {
            self.init(address: address, balance: balance, publicKey: signing.publicKey, stateInit: signing.stateInit)
        } else {
            self.init(address: address, balance: balance)
        }
    }
}

public extension BotWidgetQueryType {
    static func signData(wallet: EngineUserWallet, json: String) -> Self {
        return .signData(wallet: wallet, data: json)
    }

    static func sentTransaction(wallet: EngineUserWallet, msgHash: String) -> Self {
        return .sentTransaction(wallet: wallet, messageHash: msgHash)
    }
}

public enum BotWidgetQueryError: Error, Equatable {
    case timeout
    case rateLimited
    case failed
}

func botWidgetQueryError(_ error: MTRpcError) -> BotWidgetQueryError {
    if error.errorDescription == "WIDGET_RESPONSE_TIMEOUT" {
        return .timeout
    } else if error.errorDescription.hasPrefix("FLOOD_WAIT_") {
        return .rateLimited
    } else {
        return .failed
    }
}

func _internal_requestBotWidgetQueryAnswer(postbox: Postbox, network: Network, messageId: MessageId, data: Data, queryType: BotWidgetQueryType = .data(withWallet: false), timeout guardTimeout: Double = 30.0) -> Signal<Data?, BotWidgetQueryError> {
    if messageId.namespace != Namespaces.Message.Cloud {
        return .fail(.failed)
    }
    return postbox.transaction { transaction -> Api.InputPeer? in
        return transaction.getPeer(messageId.peerId).flatMap(apiInputPeer)
    }
    |> castError(BotWidgetQueryError.self)
    |> mapToSignal { inputPeer -> Signal<Data?, BotWidgetQueryError> in
        guard let inputPeer else {
            return .fail(.failed)
        }
        return network.request(Api.functions.messages.getBotWidgetQueryAnswer(peer: inputPeer, msgId: messageId.id, queryType: queryType.apiType, data: Buffer(data: data)), automaticFloodWait: false)
        |> mapError(botWidgetQueryError)
        |> map { answer -> Data? in
            switch answer {
            case let .botWidgetQueryAnswer(botWidgetQueryAnswerData):
                return botWidgetQueryAnswerData.result.map { Data($0.utf8) }
            }
        }
    }
    |> timeout(guardTimeout, queue: Queue.concurrentDefaultQueue(), alternate: .fail(.timeout))
}
