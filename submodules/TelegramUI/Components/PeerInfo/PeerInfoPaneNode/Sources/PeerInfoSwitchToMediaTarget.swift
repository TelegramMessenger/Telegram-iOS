import Foundation
import TelegramCore

public struct PeerInfoSwitchToMediaTarget: Equatable {
    public enum Kind: Equatable {
        case photoVideo
        case file
    }
    
    public let kind: Kind
    public let messageIndex: EngineMessage.Index
    
    public init(kind: Kind, messageIndex: EngineMessage.Index) {
        self.kind = kind
        self.messageIndex = messageIndex
    }
}
