#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private func linkedBytes(_ value: PostboxCoding) -> String {
    linkedHex(linkedRecord { value.encode($0) })
}

private func linkedActionProbe(_ action: TelegramMediaAction) -> Any {
    let other = TelegramMediaUnsupported()
    var result: [String: Any] = [
        "peerIds": action.peerIds.map(linkedDump),
        "keepsSending": action.preventsAutomaticMessageSendingFailure(),
        "foreign": [action.isEqual(to: other), action.isSemanticallyEqual(to: other)],
        "same": [action == action, action.isSemanticallyEqual(to: action)]
    ]
    if case let .starGiftOnchainOffer(offer) = action.action {
        result["offer"] = [
            "owner": offer.ownerAmount,
            "bought": offer.statusShowsBoughtGift,
            "displayedHost": {
                guard case let .unique(gift) = offer.displayedGift else {
                    return NSNull()
                }
                return gift.hostPeerId.map(linkedDump) ?? NSNull()
            }() as Any
        ] as [String: Any]
    }
    return result
}

private var linkedActionTypes: [String: LinkedCodec] {
    var action = linkedPostbox(TelegramMediaAction.self)
    action.probe = { value, _ in linkedActionProbe(value as! TelegramMediaAction) }
    return ["action": action]
}

private func linkedCustomText(_ value: Int?) -> TelegramMediaAction {
    let attributes = value.map {
        TelegramMediaActionType.CustomTextAttributes(attributes: [(NSRange(location: 0, length: $0), NSAttributedString.Key("k"), $0)])
    }
    return TelegramMediaAction(action: .customText(text: "a", entities: [], additionalAttributes: attributes))
}

func observeLinkedCodecActions(_ input: [String: Any]) throws -> Any {
    if input["made"] as? String == "attributes" {
        return [
            "equal": [
                linkedCustomText(1) == linkedCustomText(2),
                linkedCustomText(1) == linkedCustomText(nil),
                linkedCustomText(nil) == linkedCustomText(nil)
            ],
            "bytes": [linkedBytes(linkedCustomText(1)), linkedBytes(linkedCustomText(nil))],
            "bidFlags": [
                TelegramMediaActionType.StarGiftAuctionBidFlags.isAcquired,
                .isOutbid,
                .isReturned,
                .isFinal
            ].map(\.rawValue)
        ] as [String: Any]
    }
    if input["made"] != nil {
        let wallpaper = TelegramWallpaper.color(7)
        return [
            linkedBytes(TelegramMediaAction(action: .setChatWallpaper(wallpaper: wallpaper, forBoth: true))),
            linkedBytes(TelegramMediaAction(action: .setSameChatWallpaper(wallpaper: wallpaper)))
        ]
    }
    return try linkedCodecRun(input, linkedActionTypes)
}
#endif
