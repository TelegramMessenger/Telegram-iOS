#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

func observeLinkedR9Leftovers(_ input: [String: Any]) throws -> Any {
    switch input["case"] as! String {
    case "classic_sound":
        let id = (input["id"] as! NSNumber).int32Value
        let settings = MessageNotificationSettings(enabled: true, displayPreviews: false, sound: .bundledClassic(id: id), storySettings: .default)
        let stored = try JSONEncoder().encode(settings)
        var fields = try JSONSerialization.jsonObject(with: stored) as! [String: Any]
        fields["stor"] = nil
        let restored = try JSONDecoder().decode(MessageNotificationSettings.self, from: stored)
        var sound: Any = NSNull()
        if case let .cloud(id) = restored.sound {
            sound = ["cloud", String(id)] as [Any]
        }
        return ["fields": fields, "restored": sound] as [String: Any]
    default:
        let bytes = (input["update"] as! [NSNumber]).map(\.uint8Value)
        let update = Api.parse(Buffer(data: Data(bytes))) as! Api.Update
        let initial = AccountInitialState(state: .init(pts: 1, qts: 0, date: 1, seq: 0), peerIds: [], peerIdsRequiringLocalChatState: [], channelStates: [:], peerChatInfos: [:], locallyGeneratedMessageTimestamps: [:], channelsToPollExplicitely: [])
        let state = AccountMutableState(initialState: initial, initialPeers: [:], initialReferencedReplyMessageIds: ReferencedReplyMessageIds(), initialReferencedGeneralMessageIds: Set(), initialStoredMessages: Set(), initialStoredStories: [:], initialReadInboxMaxIds: [:], storedMessagesByPeerIdAndTimestamp: [:], initialSentScheduledMessageIds: Set())
        var interpreter = UpdateInterpreter(accountPeerId: PeerId(1000), state: state, updatesDate: nil, serverTime: 100)
        interpreter.apply(update)
        return ["update": String(describing: update).split(separator: "(").first.map(String.init) ?? "", "operations": interpreter.updatedState.operations.count] as [String: Any]
    }
}
#endif
