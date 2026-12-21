import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives

public enum MessageActionCallbackResult {
    case none
    case alert(String)
    case toast(String)
    case url(String)
}

public enum MessageActionCallbackError {
    case generic
    case twoStepAuthMissing
    case twoStepAuthTooFresh(Int32)
    case authSessionTooFresh(Int32)
    case limitExceeded
    case requestPassword
    case invalidPassword
    case restricted
    case userBlocked
}

func _internal_requestMessageActionCallbackPasswordCheck(account: Account, messageId: MessageId, isGame: Bool, data: MemoryBuffer?) -> Signal<Never, MessageActionCallbackError> {
    if Namespaces.Message.allEphemeral.contains(messageId.namespace) {
        return .fail(.generic)
    }

    return account.postbox.loadedPeerWithId(messageId.peerId)
     |> castError(MessageActionCallbackError.self)
     |> take(1)
     |> mapToSignal { peer in
         if let inputPeer = apiInputPeer(peer) {
             var flags: Int32 = 0
             var dataBuffer: Buffer?
             if let data = data {
                 flags |= Int32(1 << 0)
                 dataBuffer = Buffer(data: data.makeData())
             }
             if isGame {
                 flags |= Int32(1 << 1)
             }
            
            return account.network.request(Api.functions.messages.getBotCallbackAnswer(flags: flags, peer: inputPeer, msgId: messageId.id, data: dataBuffer, password: .inputCheckPasswordEmpty))
            |> mapError { error -> MessageActionCallbackError in
                if error.errorDescription == "PASSWORD_HASH_INVALID" {
                    return .requestPassword
                } else if error.errorDescription == "PASSWORD_MISSING" {
                    return .twoStepAuthMissing
                } else if error.errorDescription.hasPrefix("PASSWORD_TOO_FRESH_") {
                    let timeout = String(error.errorDescription[error.errorDescription.index(error.errorDescription.startIndex, offsetBy: "PASSWORD_TOO_FRESH_".count)...])
                    if let value = Int32(timeout) {
                        return .twoStepAuthTooFresh(value)
                    }
                } else if error.errorDescription.hasPrefix("SESSION_TOO_FRESH_") {
                    let timeout = String(error.errorDescription[error.errorDescription.index(error.errorDescription.startIndex, offsetBy: "SESSION_TOO_FRESH_".count)...])
                    if let value = Int32(timeout) {
                        return .authSessionTooFresh(value)
                    }
                } else if error.errorDescription == "USER_PRIVACY_RESTRICTED" {
                    return .restricted
                } else if error.errorDescription == "USER_BLOCKED" {
                    return .userBlocked
                }
                return .generic
            }
            |> mapToSignal { _ -> Signal<Never, MessageActionCallbackError> in
                return .complete()
            }
         } else {
            return .fail(.generic)
        }
    }
}

func _internal_requestMessageActionCallback(account: Account, messageId: MessageId, isGame :Bool, password: String?, data: MemoryBuffer?) -> Signal<MessageActionCallbackResult, MessageActionCallbackError> {
    if Namespaces.Message.allEphemeral.contains(messageId.namespace) {
        if isGame || password != nil {
            return .fail(.generic)
        }

        return account.postbox.loadedPeerWithId(messageId.peerId)
        |> castError(MessageActionCallbackError.self)
        |> take(1)
        |> mapToSignal { peer in
            guard let inputPeer = apiInputPeer(peer) else {
                return .single(.none)
            }

            var flags: Int32 = 0
            var dataBuffer: Buffer?
            if let data {
                flags |= Int32(1 << 1)
                dataBuffer = Buffer(data: data.makeData())
            }

            return account.network.request(Api.functions.ephemeral.getCallbackAnswer(flags: flags, peer: inputPeer, id: messageId.id, data: dataBuffer))
            |> mapError { error -> MessageActionCallbackError in
                if error.errorDescription.hasPrefix("FLOOD_WAIT") {
                    return .limitExceeded
                } else {
                    return .generic
                }
            }
            |> map { result -> MessageActionCallbackResult in
                switch result {
                case let .botCallbackAnswer(botCallbackAnswerData):
                    let (flags, message, url) = (botCallbackAnswerData.flags, botCallbackAnswerData.message, botCallbackAnswerData.url)
                    if let message = message {
                        if (flags & (1 << 1)) != 0 {
                            return .alert(message)
                        } else {
                            return .toast(message)
                        }
                    } else if let url = url {
                        return .url(url)
                    } else {
                        return .none
                    }
                }
            }
        }
    }

    return account.postbox.loadedPeerWithId(messageId.peerId)
    |> castError(MessageActionCallbackError.self)
    |> take(1)
    |> mapToSignal { peer in
        if let inputPeer = apiInputPeer(peer) {
            var flags: Int32 = 0
            var dataBuffer: Buffer?
            if let data = data {
                flags |= Int32(1 << 0)
                dataBuffer = Buffer(data: data.makeData())
            }
            if isGame {
                flags |= Int32(1 << 1)
            }
            
            let checkPassword: Signal<Api.InputCheckPasswordSRP?, MessageActionCallbackError>
            if let password = password, !password.isEmpty {
                flags |= Int32(1 << 2)
                
                checkPassword = _internal_twoStepAuthData(account.network)
                |> mapError { error -> MessageActionCallbackError in
                    if error.errorDescription.hasPrefix("FLOOD_WAIT") {
                        return .limitExceeded
                    } else {
                        return .generic
                    }
                }
                |> mapToSignal { authData -> Signal<Api.InputCheckPasswordSRP?, MessageActionCallbackError> in
                    if let currentPasswordDerivation = authData.currentPasswordDerivation, let srpSessionData = authData.srpSessionData {
                        guard let kdfResult = passwordKDF(encryptionProvider: account.network.encryptionProvider, keychain: account.network.context.keychain, password: password, derivation: currentPasswordDerivation, srpSessionData: srpSessionData) else {
                            return .fail(.generic)
                        }
                        return .single(.inputCheckPasswordSRP(.init(srpId: kdfResult.id, A: Buffer(data: kdfResult.A), M1: Buffer(data: kdfResult.M1))))
                    } else {
                        return .fail(.twoStepAuthMissing)
                    }
                }
            } else {
                checkPassword = .single(nil)
            }
        
            return checkPassword
            |> mapToSignal { password -> Signal<MessageActionCallbackResult, MessageActionCallbackError> in
                return account.network.request(Api.functions.messages.getBotCallbackAnswer(flags: flags, peer: inputPeer, msgId: messageId.id, data: dataBuffer, password: password))
                |> map(Optional.init)
                |> mapError { error -> MessageActionCallbackError in
                    if error.errorDescription.hasPrefix("FLOOD_WAIT") {
                        return .limitExceeded
                    } else if error.errorDescription == "PASSWORD_HASH_INVALID" {
                        return .invalidPassword
                    } else if error.errorDescription == "PASSWORD_MISSING" {
                        return .twoStepAuthMissing
                    } else if error.errorDescription.hasPrefix("PASSWORD_TOO_FRESH_") {
                        let timeout = String(error.errorDescription[error.errorDescription.index(error.errorDescription.startIndex, offsetBy: "PASSWORD_TOO_FRESH_".count)...])
                        if let value = Int32(timeout) {
                            return .twoStepAuthTooFresh(value)
                        }
                    } else if error.errorDescription.hasPrefix("SESSION_TOO_FRESH_") {
                        let timeout = String(error.errorDescription[error.errorDescription.index(error.errorDescription.startIndex, offsetBy: "SESSION_TOO_FRESH_".count)...])
                        if let value = Int32(timeout) {
                            return .authSessionTooFresh(value)
                        }
                    } else if error.errorDescription == "USER_PRIVACY_RESTRICTED" {
                        return .restricted
                    } else if error.errorDescription == "USER_BLOCKED" {
                        return .userBlocked
                    }
                    return .generic
                }
                |> map { result -> MessageActionCallbackResult in
                    guard let result = result else {
                        return .none
                    }
                    switch result {
                        case let .botCallbackAnswer(botCallbackAnswerData):
                            let (flags, message, url) = (botCallbackAnswerData.flags, botCallbackAnswerData.message, botCallbackAnswerData.url)
                            if let message = message {
                                if (flags & (1 << 1)) != 0 {
                                    return .alert(message)
                                } else {
                                    return .toast(message)
                                }
                            } else if let url = url {
                                return .url(url)
                            } else {
                                return .none
                            }
                    }
                }
            }
        } else {
            return .single(.none)
        }
    }
}

public enum MessageActionUrlAuthResult {
    public struct Flags: OptionSet {
        public var rawValue: Int32
        
        public init(rawValue: Int32) {
            self.rawValue = rawValue
        }
        
        public static let requestWriteAccess = Flags(rawValue: 1 << 0)
        public static let requestPhoneNumber = Flags(rawValue: 1 << 1)
        public static let showMatchCodesFirst = Flags(rawValue: 1 << 2)
    }
    
    public struct ClientData  : Equatable {
        public let browser: String
        public let platform: String
        public let ip: String
        public let region: String
        public let isApp: Bool
        public let appName: String?
        
        public init(browser: String, platform: String, ip: String, region: String, isApp: Bool, appName: String?) {
            self.browser = browser
            self.platform = platform
            self.ip = ip
            self.region = region
            self.isApp = isApp
            self.appName = appName
        }
    }
    
    case `default`
    case accepted(url: String?)
    case request(domain: String, bot: Peer, clientData: ClientData?, flags: Flags, matchCodes: [String]?, userIdHint: EnginePeer.Id?)
}

public enum MessageActionUrlAuthError {
    case generic
    case urlExpired
}

public enum MessageActionUrlSubject {
    case message(id: MessageId, buttonId: Int32)
    case url(url: String, inAppOrigin: String?)
}

func _internal_requestMessageActionUrlAuth(account: Account, subject: MessageActionUrlSubject) -> Signal<MessageActionUrlAuthResult, NoError> {
    let request: Signal<Api.UrlAuthResult?, MTRpcError>
    var flags: Int32 = 0
    switch subject {
    case let .message(messageId, buttonId):
        flags |= (1 << 1)
        request = account.postbox.loadedPeerWithId(messageId.peerId)
        |> take(1)
        |> castError(MTRpcError.self)
        |> mapToSignal { peer -> Signal<Api.UrlAuthResult?, MTRpcError> in
            if let inputPeer = apiInputPeer(peer) {
                return account.network.request(Api.functions.messages.requestUrlAuth(flags: flags, peer: inputPeer, msgId: messageId.id, buttonId: buttonId, url: nil, inAppOrigin: nil))
                |> map(Optional.init)
            } else {
                return .single(nil)
            }
        }
    case let .url(url, inAppOrigin):
        flags |= (1 << 2)
        if let _ = inAppOrigin {
            flags |= (1 << 3)
        }
        request = account.network.request(Api.functions.messages.requestUrlAuth(flags: flags, peer: nil, msgId: nil, buttonId: nil, url: url, inAppOrigin: inAppOrigin))
        |> map(Optional.init)
    }
    
    return request
    |> `catch` { _ -> Signal<Api.UrlAuthResult?, NoError> in
        return .single(nil)
    }
    |> map { result -> MessageActionUrlAuthResult in
        guard let result = result else {
            return .default
        }
        switch result {
        case .urlAuthResultDefault:
            return .default
        case let .urlAuthResultAccepted(urlAuthResultAcceptedData):
            let url = urlAuthResultAcceptedData.url
            return .accepted(url: url)
        case let .urlAuthResultRequest(urlAuthResultRequestData):
            let (apiFlags, bot, domain) = (urlAuthResultRequestData.flags, urlAuthResultRequestData.bot, urlAuthResultRequestData.domain)
            var clientData: MessageActionUrlAuthResult.ClientData?
            if let browser = urlAuthResultRequestData.browser, let platform = urlAuthResultRequestData.platform, let ip = urlAuthResultRequestData.ip, let region = urlAuthResultRequestData.region {
                clientData = MessageActionUrlAuthResult.ClientData(
                    browser: browser,
                    platform: platform,
                    ip: ip,
                    region: region,
                    isApp: (apiFlags & (1 << 6)) != 0,
                    appName: urlAuthResultRequestData.verifiedAppName
                )
            }
            var flags: MessageActionUrlAuthResult.Flags = []
            if (apiFlags & (1 << 0)) != 0 {
                flags.insert(.requestWriteAccess)
            }
            if (apiFlags & (1 << 1)) != 0 {
                flags.insert(.requestPhoneNumber)
            }
            if (apiFlags & (1 << 5)) != 0 {
                flags.insert(.showMatchCodesFirst)
            }
            return .request(domain: domain, bot: TelegramUser(user: bot), clientData: clientData, flags: flags, matchCodes: urlAuthResultRequestData.matchCodes, userIdHint: urlAuthResultRequestData.userIdHint.flatMap { EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value($0)) })
        }
    }
}

func _internal_declineUrlAuth(account: Account, url: String) -> Signal<Never, NoError> {
    return account.network.request(Api.functions.messages.declineUrlAuth(url: url))
    |> `catch` { _ -> Signal<Api.Bool, NoError> in
        return .single(.boolFalse)
    }
    |> ignoreValues
}

func _internal_acceptMessageActionUrlAuth(account: Account, subject: MessageActionUrlSubject, allowWriteAccess: Bool, sharePhoneNumber: Bool, matchCode: String? = nil) -> Signal<MessageActionUrlAuthResult, MessageActionUrlAuthError> {
    var flags: Int32 = 0
    if allowWriteAccess {
        flags |= Int32(1 << 0)
    }
    if sharePhoneNumber {
        flags |= Int32(1 << 3)
    }
    if matchCode != nil {
        flags |= Int32(1 << 4)
    }

    let request: Signal<Api.UrlAuthResult?, MTRpcError>
    switch subject {
        case let .message(messageId, buttonId):
            flags |= (1 << 1)
            request = account.postbox.loadedPeerWithId(messageId.peerId)
            |> take(1)
            |> castError(MTRpcError.self)
            |> mapToSignal { peer -> Signal<Api.UrlAuthResult?, MTRpcError> in
                if let inputPeer = apiInputPeer(peer) {
                    var msgFlags: Int32 = 1 << 1
                    if matchCode != nil {
                        msgFlags |= Int32(1 << 4)
                    }
                    return account.network.request(Api.functions.messages.acceptUrlAuth(flags: msgFlags, peer: inputPeer, msgId: messageId.id, buttonId: buttonId, url: nil, matchCode: matchCode, tonconnectSession: nil))
                    |> map(Optional.init)
                } else {
                    return .single(nil)
                }
            }
        case let .url(url, _):
            flags |= (1 << 2)
            request = account.network.request(Api.functions.messages.acceptUrlAuth(flags: flags, peer: nil, msgId: nil, buttonId: nil, url: url, matchCode: matchCode, tonconnectSession: nil))
            |> map(Optional.init)
    }
    

    return request
    |> mapError { _ -> MessageActionUrlAuthError in
        return .generic
    }
    |> map { result -> MessageActionUrlAuthResult in
        switch result {
            case let .urlAuthResultAccepted(urlAuthResultAcceptedData):
                let url = urlAuthResultAcceptedData.url
                return .accepted(url: url)
            default:
                return .default
        }
    }
}

func _internal_checkUrlAuthMatchCode(account: Account, url: String, matchCode: String) -> Signal<Bool, NoError> {
    return account.network.request(Api.functions.messages.checkUrlAuthMatchCode(url: url, matchCode: matchCode))
    |> `catch` { _ -> Signal<Api.Bool, NoError> in
        return .single(.boolFalse)
    }
    |> map { result in
        return result == .boolTrue
    }
}
