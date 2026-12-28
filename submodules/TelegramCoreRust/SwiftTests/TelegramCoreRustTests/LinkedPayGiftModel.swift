#if RUST_REFERENCE
import Foundation
import Postbox
import TelegramApi
@testable import TelegramCore

private func giftHex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

private func giftObject(_ gift: TelegramCore.StarGift) -> Data {
    let encoder = PostboxEncoder()
    encoder.encodeRootObject(gift)
    return encoder.makeData()
}

private func giftSale(_ gift: TelegramCore.StarGift) -> Any {
    guard case let .unique(unique) = gift else { return NSNull() }
    return [unique.isMySale, unique.usesOnchainSale, unique.isListedOnchain, unique.canChangeOnchainSalePrice]
}

func observeLinkedPayGiftModel(_ input: [String: Any]) throws -> Any {
    initializeAccountManagement()
    return (input["gifts"] as! [[UInt8]]).map { bytes -> Any in
        let parsed = Api.parse(TelegramApi.Buffer(data: Data(bytes))) as! Api.StarGift
        guard let gift = TelegramCore.StarGift(apiStarGift: parsed) else { return NSNull() }
        let stored = CodableEntry(gift)!.data
        let object = giftObject(gift)
        let fromStored = CodableEntry(data: stored).get(TelegramCore.StarGift.self)!
        let fromObject = PostboxDecoder(buffer: MemoryBuffer(data: object)).decodeObjectForKey("_", decoder: { TelegramCore.StarGift(decoder: $0) }) as! TelegramCore.StarGift
        return [
            "stored": giftHex(stored),
            "object": giftHex(object),
            "restored": giftHex(CodableEntry(fromStored)!.data),
            "rebuilt": giftHex(giftObject(fromObject)),
            "equal": [fromStored == gift, fromObject == gift],
            "info": [gift.giftId, gift.title, gift.releasedBy.map { $0.toInt64() } as Any] as [Any],
            "sale": giftSale(gift)
        ] as [String: Any]
    }
}
#endif
