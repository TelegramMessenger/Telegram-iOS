#if RUST_REFERENCE
import Foundation
import Postbox
import TelegramApi
@testable import TelegramCore

private func codecOwner(_ owner: StarGift.UniqueGift.Owner?) -> Any {
    switch owner {
    case let .peerId(peerId): return ["peer", peerId.toInt64(), peerId.id._internalGetInt64Value()] as [Any]
    case let .name(name): return ["name", name]
    case let .address(address): return ["address", address]
    case .none: return NSNull()
    }
}

private func codecRarity(_ rarity: StarGift.UniqueGift.Attribute.Rarity) -> [Any] {
    return [rarity.permilleValue, rarity.isPermille]
}

private func codecAttribute(_ attribute: StarGift.UniqueGift.Attribute) -> [Any] {
    switch attribute {
    case let .model(name, file, rarity, crafted):
        return ["model", name, file.fileId.id, codecRarity(rarity), crafted]
    case let .pattern(name, file, rarity):
        return ["pattern", name, file.fileId.id, codecRarity(rarity)]
    case let .backdrop(name, id, innerColor, outerColor, patternColor, textColor, rarity):
        return ["backdrop", name, id, [innerColor, outerColor, patternColor, textColor], codecRarity(rarity)]
    case let .originalInfo(sender, recipient, date, text, entities):
        return ["original", sender?.toInt64() as Any, recipient.toInt64(), date, text as Any, entities?.count as Any]
    }
}

private func codecUnique(_ gift: StarGift.UniqueGift) -> [Any] {
    let resell: Any = gift.resellAmounts.map { $0.map { [$0.amount.value, $0.currency == .ton ? "ton" : "stars"] as [Any] } } as Any
    let numbers: [Any] = [gift.id, gift.giftId, gift.title, gift.number, gift.slug]
    let extra: [Any] = [codecOwner(gift.owner), gift.attributes.map(codecAttribute), [gift.availability.issued, gift.availability.total], resell, gift.resellForTonOnly]
    let tail: [Any] = [gift.hostPeerId?.toInt64() as Any, gift.feeBps as Any, gift.craftChancePermille as Any, gift.flags.rawValue]
    return numbers + extra + tail
}

private func codecGift(_ gift: StarGift.Gift) -> [Any] {
    return [gift.id, gift.title as Any, gift.file.fileId.id, gift.price, gift.convertStars, gift.flags.rawValue, gift.availability?.remains as Any, gift.upgradeStars as Any]
}

private func codecWrapped(_ gift: StarGift) -> [Any] {
    switch gift {
    case let .generic(gift): return ["generic", codecGift(gift)]
    case let .unique(gift): return ["unique", codecUnique(gift)]
    }
}

private func codecFile() -> TelegramMediaFile {
    return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 70), partialReference: nil, resource: CloudDocumentMediaResource(datacenterId: 2, fileId: 70, accessHash: 71, size: 10, fileReference: Data([1]), fileName: nil), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: 10, attributes: [], alternativeRepresentations: [])
}

private func codecApiGift(_ value: Any) throws -> StarGift {
    guard let api = Api.parse(Buffer(data: Data(value as! [UInt8]))) as? Api.StarGift, let gift = StarGift(apiStarGift: api) else {
        throw CocoaError(.coderReadCorrupt)
    }
    return gift
}

private func codecJSON(_ value: Any) throws -> Data {
    let fileEncoder = PostboxEncoder()
    fileEncoder.encodeRootObject(codecFile())
    let fileData = fileEncoder.makeData().base64EncodedString()
    let fileObject = String(decoding: try JSONEncoder().encode(codecFile()), as: UTF8.self)
    let text = (value as! String)
        .replacingOccurrences(of: "\"@data\"", with: "\"\(fileData)\"")
        .replacingOccurrences(of: "\"@file\"", with: fileObject)
    return Data(text.utf8)
}

private func codecPostbox<T: PostboxCoding>(_ value: T, _ decode: (PostboxDecoder) -> T) -> T {
    let encoder = PostboxEncoder()
    value.encode(encoder)
    return decode(PostboxDecoder(buffer: encoder.readBufferNoCopy()))
}

func observeLinkedPayGiftCodecs(_ input: [String: Any]) throws -> Any {
    initializeAccountManagement()
    var results: [Any] = []
    for a in input["actions"] as! [[Any]] {
        switch a[0] as! String {
        case "gift":
            do {
                let gift = try JSONDecoder().decode(StarGift.Gift.self, from: codecJSON(a[1]))
                results.append(codecGift(gift))
            } catch {
                results.append("error")
            }
        case "unique":
            do {
                let gift = try JSONDecoder().decode(StarGift.UniqueGift.self, from: codecJSON(a[1]))
                let restored = codecPostbox(gift) { StarGift.UniqueGift(decoder: $0) }
                let recoded = try JSONDecoder().decode(StarGift.UniqueGift.self, from: JSONEncoder().encode(gift))
                results.append([codecUnique(gift), codecUnique(restored), recoded == gift] as [Any])
            } catch {
                results.append("error")
            }
        case "wrapped":
            do {
                let gift = try JSONDecoder().decode(StarGift.self, from: codecJSON(a[1]))
                let recoded = try JSONDecoder().decode(StarGift.self, from: JSONEncoder().encode(gift))
                results.append([codecWrapped(gift), recoded == gift] as [Any])
            } catch {
                results.append("error")
            }
        case "bareGift":
            guard case let .generic(gift) = try codecApiGift(a[1]) else { throw CocoaError(.featureUnsupported) }
            let encoder = PostboxEncoder()
            gift.encode(encoder)
            results.append(codecWrapped(StarGift(decoder: PostboxDecoder(buffer: encoder.readBufferNoCopy()))))
        case "wrappedPostbox":
            let gift = try codecApiGift(a[1])
            results.append([codecWrapped(codecPostbox(gift) { StarGift(decoder: $0) }), codecPostbox(gift) { StarGift(decoder: $0) } == gift] as [Any])
        case "legacyPostbox":
            let fields = a[1] as! [String: Any]
            let encoder = PostboxEncoder()
            encoder.encodeInt64(1, forKey: "id")
            encoder.encodeInt64(2, forKey: "giftId")
            encoder.encodeString("Old", forKey: "title")
            encoder.encodeInt32(3, forKey: "number")
            encoder.encodeString("old", forKey: "slug")
            encoder.encodeObject(StarGift.UniqueGift.Availability(issued: 4, total: 5), forKey: "availability")
            for (key, value) in fields {
                if let text = value as? String {
                    encoder.encodeString(text, forKey: key)
                } else if key == "ownerPeerId" || key == "resellStars" {
                    encoder.encodeInt64(value as! Int64, forKey: key)
                } else {
                    encoder.encodeInt32(Int32(value as! Int64), forKey: key)
                }
            }
            results.append(codecUnique(StarGift.UniqueGift(decoder: PostboxDecoder(buffer: encoder.readBufferNoCopy()))))
        case "withers":
            guard case let .unique(gift) = try codecApiGift(a[1]) else { throw CocoaError(.featureUnsupported) }
            let owned = gift.withOwner(.address(a[2] as! String))
            let hosted = gift.withHostPeerId(PeerId(a[3] as! Int64))
            let crafted = gift.withCraftChancePermille(Int32(a[4] as! Int))
            let restored: [Bool] = [
                gift.owner.map { owned.withOwner($0) == gift } ?? false,
                hosted.withHostPeerId(gift.hostPeerId) == gift,
                crafted.withCraftChancePermille(gift.craftChancePermille) == gift,
                owned == gift,
                hosted == gift,
                crafted == gift
            ]
            results.append([codecUnique(gift), codecUnique(owned), codecUnique(hosted), codecUnique(crafted), restored, gift.owner?.peerId?.toInt64() as Any, owned.owner?.peerId as Any] as [Any])
        case "kinds":
            guard case let .unique(gift) = try codecApiGift(a[1]) else { throw CocoaError(.featureUnsupported) }
            results.append(gift.attributes.map { "\($0.attributeType)" })
        case "messageReference":
            let messageId = MessageId(peerId: PeerId(a[2] as! Int64), namespace: Namespaces.Message.Cloud, id: Int32(a[3] as! Int))
            let encoded = String(decoding: try JSONEncoder().encode(messageId), as: UTF8.self)
            let template = (a[1] as! String).replacingOccurrences(of: "\"@messageId\"", with: encoded)
            guard let saved = try? JSONDecoder().decode(ProfileGiftsContext.State.StarGift.self, from: codecJSON(template)) else {
                results.append("error")
                continue
            }
            let recoded = try JSONDecoder().decode(ProfileGiftsContext.State.StarGift.self, from: JSONEncoder().encode(saved))
            guard case let .message(restored)? = recoded.reference else { throw CocoaError(.coderReadCorrupt) }
            results.append([restored.peerId.toInt64(), restored.id, saved.reference == recoded.reference, saved.date, saved.pinnedToTop, saved.isRefunded] as [Any])
        case "lists":
            let first = StarGiftsList(items: try (a[1] as! [Any]).map(codecApiGift), hashValue: Int32(a[2] as! Int))
            let second = StarGiftsList(items: try (a[3] as! [Any]).map(codecApiGift), hashValue: Int32(a[4] as! Int))
            results.append([first == second, first == first] as [Any])
        default: throw CocoaError(.featureUnsupported)
        }
    }
    return ["results": results]
}
#endif
