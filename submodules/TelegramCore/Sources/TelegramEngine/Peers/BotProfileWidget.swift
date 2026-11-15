import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import MtProtoKit

public struct BotProfileWidget: Codable, Equatable, Sendable {
    public let canQuery: Bool
    public let backgroundQuery: Bool
    public let payload: Data
    public let publicData: Data?
    public let publicDataHash: Int64?
    public let chatData: Data?

    public init(canQuery: Bool, backgroundQuery: Bool, payload: Data, publicData: Data?, publicDataHash: Int64?, chatData: Data?) {
        self.canQuery = canQuery
        self.backgroundQuery = backgroundQuery
        self.payload = payload
        self.publicData = publicData
        self.publicDataHash = publicDataHash
        self.chatData = chatData
    }

    init(apiWidget: Api.BotProfileWidget) {
        switch apiWidget {
        case let .botProfileWidget(botProfileWidgetData):
            self.init(
                canQuery: (botProfileWidgetData.flags & (1 << 0)) != 0,
                backgroundQuery: (botProfileWidgetData.flags & (1 << 1)) != 0,
                payload: botProfileWidgetData.payload.makeData(),
                publicData: botProfileWidgetData.publicData.flatMap { $0.isEmpty ? nil : Data($0.utf8) },
                publicDataHash: botProfileWidgetData.publicDataHash,
                chatData: botProfileWidgetData.chatData.flatMap { $0.isEmpty ? nil : Data($0.utf8) }
            )
        }
    }

    func withUpdatedChatData(_ chatData: Data?) -> BotProfileWidget {
        return BotProfileWidget(canQuery: self.canQuery, backgroundQuery: self.backgroundQuery, payload: self.payload, publicData: self.publicData, publicDataHash: self.publicDataHash, chatData: chatData)
    }

    func withUpdatedPublicData(_ publicData: Data?, hash: Int64?) -> BotProfileWidget {
        return BotProfileWidget(canQuery: self.canQuery, backgroundQuery: self.backgroundQuery, payload: self.payload, publicData: publicData, publicDataHash: hash, chatData: self.chatData)
    }
}

public enum BotProfileWidgetPublicData: Equatable, Sendable {
    case notModified(period: Int32)
    case updated(hash: Int64, data: Data, period: Int32)
}

public enum BotProfileWidgetError: Error, Equatable {
    case generic
}

func _internal_requestBotProfileWidgetQueryAnswer(account: Account, botId: PeerId, data: Data, queryType: BotWidgetQueryType, timeout guardTimeout: Double = 30.0) -> Signal<Data?, BotWidgetQueryError> {
    let network = account.network
    return account.postbox.transaction { transaction -> Api.InputUser? in
        return transaction.getPeer(botId).flatMap(apiInputUser)
    }
    |> castError(BotWidgetQueryError.self)
    |> mapToSignal { inputUser -> Signal<Data?, BotWidgetQueryError> in
        guard let inputUser else {
            return .fail(.failed)
        }
        return network.request(Api.functions.bots.getProfileWidgetQueryAnswer(bot: inputUser, queryType: queryType.apiType, data: Buffer(data: data)), automaticFloodWait: false)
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

func _internal_requestBotProfileWidgetPublicData(account: Account, botId: PeerId, hash: Int64?) -> Signal<BotProfileWidgetPublicData, BotProfileWidgetError> {
    let postbox = account.postbox
    let network = account.network
    return postbox.transaction { transaction -> Api.InputUser? in
        return transaction.getPeer(botId).flatMap(apiInputUser)
    }
    |> castError(BotProfileWidgetError.self)
    |> mapToSignal { inputUser -> Signal<BotProfileWidgetPublicData, BotProfileWidgetError> in
        guard let inputUser else {
            return .fail(.generic)
        }
        return network.request(Api.functions.bots.getProfileWidgetPublicData(bot: inputUser, hash: hash ?? 0))
        |> mapError { _ -> BotProfileWidgetError in
            return .generic
        }
        |> mapToSignal { result -> Signal<BotProfileWidgetPublicData, BotProfileWidgetError> in
            switch result {
            case let .widgetPublicDataNotModified(widgetPublicDataNotModifiedData):
                return .single(.notModified(period: widgetPublicDataNotModifiedData.period))
            case let .widgetPublicData(widgetPublicDataData):
                let data = Data(widgetPublicDataData.data.utf8)
                let updatedHash = widgetPublicDataData.hash
                return postbox.transaction { transaction -> BotProfileWidgetPublicData in
                    transaction.updatePeerCachedData(peerIds: Set([botId]), update: { _, current in
                        guard let current = current as? CachedUserData, let widget = current.botProfileWidget else {
                            return current
                        }
                        return current.withUpdatedBotProfileWidget(widget.withUpdatedPublicData(data.isEmpty ? nil : data, hash: updatedHash))
                    })
                    return .updated(hash: updatedHash, data: data, period: widgetPublicDataData.period)
                }
                |> castError(BotProfileWidgetError.self)
            }
        }
    }
}

private let botProfileWidgetMinimumPollPeriod: Double = 5.0
private let botProfileWidgetMaximumPollPeriod: Double = 3600.0
private let botProfileWidgetFailedPollPeriod: Double = 30.0

func botProfileWidgetPollDelay(period: Int32) -> Double {
    return min(max(Double(period), botProfileWidgetMinimumPollPeriod), botProfileWidgetMaximumPollPeriod)
}

private func botProfileWidgetPollLoop(account: Account, botId: PeerId, hash: Int64?) -> Signal<Never, NoError> {
    return _internal_requestBotProfileWidgetPublicData(account: account, botId: botId, hash: hash)
    |> map { value -> BotProfileWidgetPublicData? in
        return value
    }
    |> `catch` { _ -> Signal<BotProfileWidgetPublicData?, NoError> in
        return .single(nil)
    }
    |> mapToSignal { result -> Signal<Never, NoError> in
        var nextHash = hash
        var waitSeconds = botProfileWidgetFailedPollPeriod
        switch result {
        case let .notModified(period):
            waitSeconds = botProfileWidgetPollDelay(period: period)
        case let .updated(updatedHash, _, period):
            nextHash = updatedHash
            waitSeconds = botProfileWidgetPollDelay(period: period)
        case .none:
            break
        }
        return Signal<Void, NoError>.single(Void())
        |> delay(waitSeconds, queue: Queue.concurrentDefaultQueue())
        |> mapToSignal { _ -> Signal<Never, NoError> in
            return botProfileWidgetPollLoop(account: account, botId: botId, hash: nextHash)
        }
    }
}

func _internal_pollBotProfileWidgetPublicData(account: Account, botId: PeerId) -> Signal<Never, NoError> {
    return account.postbox.transaction { transaction -> Int64? in
        return (transaction.getPeerCachedData(peerId: botId) as? CachedUserData)?.botProfileWidget?.publicDataHash
    }
    |> mapToSignal { storedHash -> Signal<Never, NoError> in
        return botProfileWidgetPollLoop(account: account, botId: botId, hash: storedHash)
    }
}

func _internal_editBotProfileWidgetData(account: Account, publicData: String, cacheTime: Int32?) -> Signal<Never, BotProfileWidgetError> {
    var flags: Int32 = 0
    if cacheTime != nil {
        flags |= (1 << 0)
    }
    return account.network.request(Api.functions.bots.editProfileWidgetData(flags: flags, cacheTime: cacheTime, publicData: publicData))
    |> mapError { _ -> BotProfileWidgetError in
        return .generic
    }
    |> mapToSignal { result -> Signal<Never, BotProfileWidgetError> in
        guard case .boolTrue = result else {
            return .fail(.generic)
        }
        return .complete()
    }
}

func _internal_editBotProfileWidgetChatData(account: Account, userId: PeerId, chatData: String) -> Signal<Never, BotProfileWidgetError> {
    let network = account.network
    return account.postbox.transaction { transaction -> Api.InputUser? in
        return transaction.getPeer(userId).flatMap(apiInputUser)
    }
    |> castError(BotProfileWidgetError.self)
    |> mapToSignal { inputUser -> Signal<Never, BotProfileWidgetError> in
        guard let inputUser else {
            return .fail(.generic)
        }
        return network.request(Api.functions.bots.editProfileWidgetChatData(userId: inputUser, chatData: chatData))
        |> mapError { _ -> BotProfileWidgetError in
            return .generic
        }
        |> mapToSignal { result -> Signal<Never, BotProfileWidgetError> in
            guard case .boolTrue = result else {
                return .fail(.generic)
            }
            return .complete()
        }
    }
}

extension UpdateInterpreter {
    mutating func applyBotProfileWidget(_ updateBotProfileWidgetData: Api.Update.Cons_updateBotProfileWidget) {
        let botPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(updateBotProfileWidgetData.botId))
        let widget = updateBotProfileWidgetData.widget.map(BotProfileWidget.init(apiWidget:))
        updatedState.updateCachedPeerData(botPeerId, { current in
            guard let previous = current as? CachedUserData else {
                return current
            }
            return previous.withUpdatedBotProfileWidget(widget)
        })
    }

    mutating func applyBotProfileWidgetData(_ updateBotProfileWidgetDataData: Api.Update.Cons_updateBotProfileWidgetData) {
        let botPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(updateBotProfileWidgetDataData.botId))
        let chatData = messageWidgetDataChange(updateBotProfileWidgetDataData.chatData)
        updatedState.updateCachedPeerData(botPeerId, { current in
            guard let previous = current as? CachedUserData, let widget = previous.botProfileWidget else {
                return current
            }
            guard case let .set(value) = chatData else {
                return current
            }
            return previous.withUpdatedBotProfileWidget(widget.withUpdatedChatData(value))
        })
    }
}
