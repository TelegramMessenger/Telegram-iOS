import Foundation
import Postbox
import NetworkPrimitives
import SwiftSignalKit
internal import TelegramApi

public final class StarGiftsList: Codable, Equatable {
    public let items: [StarGift]
    public let hashValue: Int32

    public init(items: [StarGift], hashValue: Int32) {
        self.items = items
        self.hashValue = hashValue
    }

    public static func ==(lhs: StarGiftsList, rhs: StarGiftsList) -> Bool {
        if lhs === rhs {
            return true
        }
        if lhs.items != rhs.items {
            return false
        }
        if lhs.hashValue != rhs.hashValue {
            return false
        }
        return true
    }
}

public enum StarGift: Equatable, Codable, PostboxCoding {
    enum CodingKeys: String, CodingKey {
        case type
        case value
    }
    
    public struct Gift: Equatable, Codable, PostboxCoding {
        public struct Flags: OptionSet {
            public var rawValue: Int32
            
            public init(rawValue: Int32) {
                self.rawValue = rawValue
            }
            
            public static let isBirthdayGift = Flags(rawValue: 1 << 0)
            public static let requiresPremium = Flags(rawValue: 1 << 1)
            public static let peerColorAvailable = Flags(rawValue: 1 << 2)
            public static let isAuction = Flags(rawValue: 1 << 3)
            /// `starGift.new`: the Gift Market marks the collection NEW.
            public static let isNew = Flags(rawValue: 1 << 4)
        }
        
        enum CodingKeys: String, CodingKey {
            case id
            case title
            case file
            case price
            case convertStars
            case availability
            case soldOut
            case flags
            case upgradeStars
            case releasedBy
            case perUserLimit
            case lockedUntilDate
            case auctionSlug
            case auctionGiftsPerRound
            case auctionStartDate
            case upgradeVariantsCount
            case background
        }
        
        public struct Availability: Equatable, Codable, PostboxCoding {
            enum CodingKeys: String, CodingKey {
                case remains
                case total
                case resale
                case minResaleStars
            }

            public let remains: Int32
            public let total: Int32
            public let resale: Int64
            public let minResaleStars: Int64?
            
            public init(remains: Int32, total: Int32, resale: Int64, minResaleStars: Int64?) {
                self.remains = remains
                self.total = total
                self.resale = resale
                self.minResaleStars = minResaleStars
            }
            
            public init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                self.remains = try container.decode(Int32.self, forKey: .remains)
                self.total = try container.decode(Int32.self, forKey: .total)
                self.resale = (try? container.decodeIfPresent(Int64.self, forKey: .resale)) ?? 0
                self.minResaleStars = try? container.decodeIfPresent(Int64.self, forKey: .minResaleStars)
            }
            
            public init(decoder: PostboxDecoder) {
                self.remains = decoder.decodeInt32ForKey(CodingKeys.remains.rawValue, orElse: 0)
                self.total = decoder.decodeInt32ForKey(CodingKeys.total.rawValue, orElse: 0)
                self.resale = decoder.decodeInt64ForKey(CodingKeys.resale.rawValue, orElse: 0)
                self.minResaleStars = decoder.decodeInt64ForKey(CodingKeys.minResaleStars.rawValue, orElse: 0)
            }
            
            public func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(self.remains, forKey: .remains)
                try container.encode(self.total, forKey: .total)
                try container.encode(self.resale, forKey: .resale)
                try container.encodeIfPresent(self.minResaleStars, forKey: .minResaleStars)
            }
            
            public func encode(_ encoder: PostboxEncoder) {
                encoder.encodeInt32(self.remains, forKey: CodingKeys.remains.rawValue)
                encoder.encodeInt32(self.total, forKey: CodingKeys.total.rawValue)
                encoder.encodeInt64(self.resale, forKey: CodingKeys.resale.rawValue)
                if let minResaleStars = self.minResaleStars {
                    encoder.encodeInt64(minResaleStars, forKey: CodingKeys.minResaleStars.rawValue)
                } else {
                    encoder.encodeNil(forKey: CodingKeys.minResaleStars.rawValue)
                }
            }
        }
        
        public struct SoldOut: Equatable, Codable, PostboxCoding {
            enum CodingKeys: String, CodingKey {
                case firstSale
                case lastSale
            }

            public let firstSale: Int32
            public let lastSale: Int32
            
            public init(firstSale: Int32, lastSale: Int32) {
                self.firstSale = firstSale
                self.lastSale = lastSale
            }
            
            public init(decoder: PostboxDecoder) {
                self.firstSale = decoder.decodeInt32ForKey(CodingKeys.firstSale.rawValue, orElse: 0)
                self.lastSale = decoder.decodeInt32ForKey(CodingKeys.lastSale.rawValue, orElse: 0)
            }
            
            public func encode(_ encoder: PostboxEncoder) {
                encoder.encodeInt32(self.firstSale, forKey: CodingKeys.firstSale.rawValue)
                encoder.encodeInt32(self.lastSale, forKey: CodingKeys.lastSale.rawValue)
            }
        }
        
        public struct PerUserLimit: Equatable, Codable, PostboxCoding {
            enum CodingKeys: String, CodingKey {
                case total
                case remains
            }

            public let total: Int32
            public let remains: Int32
            
            public init(total: Int32, remains: Int32) {
                self.total = total
                self.remains = remains
            }
            
            public init(decoder: PostboxDecoder) {
                self.total = decoder.decodeInt32ForKey(CodingKeys.total.rawValue, orElse: 0)
                self.remains = decoder.decodeInt32ForKey(CodingKeys.remains.rawValue, orElse: 0)
            }
            
            public func encode(_ encoder: PostboxEncoder) {
                encoder.encodeInt32(self.total, forKey: CodingKeys.total.rawValue)
                encoder.encodeInt32(self.remains, forKey: CodingKeys.remains.rawValue)
            }
        }
        
        public struct Background: Equatable, Codable, PostboxCoding {
            enum CodingKeys: String, CodingKey {
                case centerColor
                case edgeColor
                case textColor
            }

            public let centerColor: Int32
            public let edgeColor: Int32
            public let textColor: Int32
            
            public init(
                centerColor: Int32,
                edgeColor: Int32,
                textColor: Int32
            ) {
                self.centerColor = centerColor
                self.edgeColor = edgeColor
                self.textColor = textColor
            }
            
            public init(decoder: PostboxDecoder) {
                self.centerColor = decoder.decodeInt32ForKey(CodingKeys.centerColor.rawValue, orElse: 0)
                self.edgeColor = decoder.decodeInt32ForKey(CodingKeys.edgeColor.rawValue, orElse: 0)
                self.textColor = decoder.decodeInt32ForKey(CodingKeys.textColor.rawValue, orElse: 0)
            }
            
            public func encode(_ encoder: PostboxEncoder) {
                encoder.encodeInt32(self.centerColor, forKey: CodingKeys.centerColor.rawValue)
                encoder.encodeInt32(self.edgeColor, forKey: CodingKeys.edgeColor.rawValue)
                encoder.encodeInt32(self.textColor, forKey: CodingKeys.textColor.rawValue)
            }
        }
        
        public enum DecodingError: Error {
            case generic
        }
        
        public let id: Int64
        public let title: String?
        public let file: TelegramMediaFile
        public let price: Int64
        public let convertStars: Int64
        public let availability: Availability?
        public let soldOut: SoldOut?
        public let flags: Flags
        public let upgradeStars: Int64?
        public let releasedBy: EnginePeer.Id?
        public let perUserLimit: PerUserLimit?
        public let lockedUntilDate: Int32?
        public let auctionSlug: String?
        public let auctionGiftsPerRound: Int32?
        public let auctionStartDate: Int32?
        public let upgradeVariantsCount: Int32?
        public let background: Background?
        
        public init(id: Int64, title: String?, file: TelegramMediaFile, price: Int64, convertStars: Int64, availability: Availability?, soldOut: SoldOut?, flags: Flags, upgradeStars: Int64?, releasedBy: EnginePeer.Id?, perUserLimit: PerUserLimit?, lockedUntilDate: Int32?, auctionSlug: String?, auctionGiftsPerRound: Int32?, auctionStartDate: Int32?, upgradeVariantsCount: Int32?, background: Background?) {
            self.id = id
            self.title = title
            self.file = file
            self.price = price
            self.convertStars = convertStars
            self.availability = availability
            self.soldOut = soldOut
            self.flags = flags
            self.upgradeStars = upgradeStars
            self.releasedBy = releasedBy
            self.perUserLimit = perUserLimit
            self.lockedUntilDate = lockedUntilDate
            self.auctionSlug = auctionSlug
            self.auctionGiftsPerRound = auctionGiftsPerRound
            self.auctionStartDate = auctionStartDate
            self.upgradeVariantsCount = upgradeVariantsCount
            self.background = background
        }
        
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.id = try container.decode(Int64.self, forKey: .id)
            self.title = try container.decodeIfPresent(String.self, forKey: .title)
            
            if let fileData = try container.decodeIfPresent(Data.self, forKey: .file), let file = PostboxDecoder(buffer: MemoryBuffer(data: fileData)).decodeRootObject() as? TelegramMediaFile {
                self.file = file
            } else {
                throw DecodingError.generic
            }
            
            self.price = try container.decode(Int64.self, forKey: .price)
            self.convertStars = try container.decodeIfPresent(Int64.self, forKey: .convertStars) ?? 0
            self.availability = try container.decodeIfPresent(Availability.self, forKey: .availability)
            self.soldOut = try container.decodeIfPresent(SoldOut.self, forKey: .soldOut)
            self.flags = Flags(rawValue: try container .decodeIfPresent(Int32.self, forKey: .flags) ?? 0)
            self.upgradeStars = try container.decodeIfPresent(Int64.self, forKey: .upgradeStars)
            self.releasedBy = try container.decodeIfPresent(EnginePeer.Id.self, forKey: .releasedBy)
            self.perUserLimit = try container.decodeIfPresent(PerUserLimit.self, forKey: .perUserLimit)
            self.lockedUntilDate = try container.decodeIfPresent(Int32.self, forKey: .lockedUntilDate)
            self.auctionSlug = try container.decodeIfPresent(String.self, forKey: .auctionSlug)
            self.auctionGiftsPerRound = try container.decodeIfPresent(Int32.self, forKey: .auctionGiftsPerRound)
            self.auctionStartDate = try container.decodeIfPresent(Int32.self, forKey: .auctionStartDate)
            self.upgradeVariantsCount = try container.decodeIfPresent(Int32.self, forKey: .upgradeVariantsCount)
            self.background = try container.decodeIfPresent(Background.self, forKey: .background)
        }
        
        public init(decoder: PostboxDecoder) {
            self.id = decoder.decodeInt64ForKey(CodingKeys.id.rawValue, orElse: 0)
            self.title = decoder.decodeOptionalStringForKey(CodingKeys.title.rawValue)
            self.file = decoder.decodeObjectForKey(CodingKeys.file.rawValue) as! TelegramMediaFile
            self.price = decoder.decodeInt64ForKey(CodingKeys.price.rawValue, orElse: 0)
            self.convertStars = decoder.decodeInt64ForKey(CodingKeys.convertStars.rawValue, orElse: 0)
            self.availability = decoder.decodeObjectForKey(CodingKeys.availability.rawValue, decoder: { StarGift.Gift.Availability(decoder: $0) }) as? StarGift.Gift.Availability
            self.soldOut = decoder.decodeObjectForKey(CodingKeys.soldOut.rawValue, decoder: { StarGift.Gift.SoldOut(decoder: $0) }) as? StarGift.Gift.SoldOut
            self.flags = Flags(rawValue: decoder.decodeInt32ForKey(CodingKeys.flags.rawValue, orElse: 0))
            self.upgradeStars = decoder.decodeOptionalInt64ForKey(CodingKeys.upgradeStars.rawValue)
            self.releasedBy = decoder.decodeOptionalInt64ForKey(CodingKeys.releasedBy.rawValue).flatMap { EnginePeer.Id($0) }
            self.perUserLimit = decoder.decodeObjectForKey(CodingKeys.perUserLimit.rawValue, decoder: { StarGift.Gift.PerUserLimit(decoder: $0) }) as? StarGift.Gift.PerUserLimit
            self.lockedUntilDate = decoder.decodeOptionalInt32ForKey(CodingKeys.lockedUntilDate.rawValue)
            self.auctionSlug = decoder.decodeOptionalStringForKey(CodingKeys.auctionSlug.rawValue)
            self.auctionGiftsPerRound = decoder.decodeOptionalInt32ForKey(CodingKeys.auctionGiftsPerRound.rawValue)
            self.auctionStartDate = decoder.decodeOptionalInt32ForKey(CodingKeys.auctionStartDate.rawValue)
            self.upgradeVariantsCount = decoder.decodeOptionalInt32ForKey(CodingKeys.upgradeVariantsCount.rawValue)
            self.background = decoder.decodeObjectForKey(CodingKeys.background.rawValue, decoder: { StarGift.Gift.Background(decoder: $0) }) as? StarGift.Gift.Background
        }
        
        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(self.id, forKey: .id)
            try container.encodeIfPresent(self.title, forKey: .title)
        
            let encoder = PostboxEncoder()
            encoder.encodeRootObject(self.file)
            let fileData = encoder.makeData()
            try container.encode(fileData, forKey: .file)
            
            try container.encode(self.price, forKey: .price)
            try container.encode(self.convertStars, forKey: .convertStars)
            try container.encodeIfPresent(self.availability, forKey: .availability)
            try container.encodeIfPresent(self.soldOut, forKey: .soldOut)
            try container.encode(self.flags.rawValue, forKey: .flags)
            try container.encodeIfPresent(self.upgradeStars, forKey: .upgradeStars)
            try container.encodeIfPresent(self.releasedBy, forKey: .releasedBy)
            try container.encodeIfPresent(self.perUserLimit, forKey: .perUserLimit)
            try container.encodeIfPresent(self.lockedUntilDate, forKey: .lockedUntilDate)
            try container.encodeIfPresent(self.auctionSlug, forKey: .auctionSlug)
            try container.encodeIfPresent(self.auctionGiftsPerRound, forKey: .auctionGiftsPerRound)
            try container.encodeIfPresent(self.auctionStartDate, forKey: .auctionStartDate)
            try container.encodeIfPresent(self.upgradeVariantsCount, forKey: .upgradeVariantsCount)
            try container.encodeIfPresent(self.background, forKey: .background)
        }
        
        public func encode(_ encoder: PostboxEncoder) {
            encoder.encodeInt64(self.id, forKey: CodingKeys.id.rawValue)
            if let title = self.title {
                encoder.encodeString(title, forKey: CodingKeys.title.rawValue)
            } else {
                encoder.encodeNil(forKey: CodingKeys.title.rawValue)
            }
            encoder.encodeObject(self.file, forKey: CodingKeys.file.rawValue)
            encoder.encodeInt64(self.price, forKey: CodingKeys.price.rawValue)
            encoder.encodeInt64(self.convertStars, forKey: CodingKeys.convertStars.rawValue)
            if let availability = self.availability {
                encoder.encodeObject(availability, forKey: CodingKeys.availability.rawValue)
            } else {
                encoder.encodeNil(forKey: CodingKeys.availability.rawValue)
            }
            if let soldOut = self.soldOut {
                encoder.encodeObject(soldOut, forKey: CodingKeys.soldOut.rawValue)
            } else {
                encoder.encodeNil(forKey: CodingKeys.soldOut.rawValue)
            }
            encoder.encodeInt32(self.flags.rawValue, forKey: CodingKeys.flags.rawValue)
            if let upgradeStars = self.upgradeStars {
                encoder.encodeInt64(upgradeStars, forKey: CodingKeys.upgradeStars.rawValue)
            } else {
                encoder.encodeNil(forKey: CodingKeys.upgradeStars.rawValue)
            }
            if let releasedBy = self.releasedBy {
                encoder.encodeInt64(releasedBy.toInt64(), forKey: CodingKeys.releasedBy.rawValue)
            } else {
                encoder.encodeNil(forKey: CodingKeys.releasedBy.rawValue)
            }
            if let perUserLimit = self.perUserLimit {
                encoder.encodeObject(perUserLimit, forKey: CodingKeys.perUserLimit.rawValue)
            } else {
                encoder.encodeNil(forKey: CodingKeys.perUserLimit.rawValue)
            }
            if let lockedUntilDate = self.lockedUntilDate {
                encoder.encodeInt32(lockedUntilDate, forKey: CodingKeys.lockedUntilDate.rawValue)
            } else {
                encoder.encodeNil(forKey: CodingKeys.lockedUntilDate.rawValue)
            }
            if let auctionSlug = self.auctionSlug {
                encoder.encodeString(auctionSlug, forKey: CodingKeys.auctionSlug.rawValue)
            } else {
                encoder.encodeNil(forKey: CodingKeys.auctionSlug.rawValue)
            }
            if let auctionGiftsPerRound = self.auctionGiftsPerRound {
                encoder.encodeInt32(auctionGiftsPerRound, forKey: CodingKeys.auctionGiftsPerRound.rawValue)
            } else {
                encoder.encodeNil(forKey: CodingKeys.auctionGiftsPerRound.rawValue)
            }
            if let auctionStartDate = self.auctionStartDate {
                encoder.encodeInt32(auctionStartDate, forKey: CodingKeys.auctionStartDate.rawValue)
            } else {
                encoder.encodeNil(forKey: CodingKeys.auctionStartDate.rawValue)
            }
            if let upgradeVariantsCount = self.upgradeVariantsCount {
                encoder.encodeInt32(upgradeVariantsCount, forKey: CodingKeys.upgradeVariantsCount.rawValue)
            } else {
                encoder.encodeNil(forKey: CodingKeys.upgradeVariantsCount.rawValue)
            }
            if let background = self.background {
                encoder.encodeObject(background, forKey: CodingKeys.background.rawValue)
            } else {
                encoder.encodeNil(forKey: CodingKeys.background.rawValue)
            }
        }
    }
    
    public struct UniqueGift: Equatable, Codable, PostboxCoding {
        enum CodingKeys: String, CodingKey {
            case id
            case giftId
            case title
            case number
            case slug
            case ownerPeerId
            case ownerName
            case ownerAddress
            case attributes
            case availability
            case giftAddress
            case resellStars
            case resellAmounts
            case resellForTonOnly
            case releasedBy
            case valueAmount
            case valueCurrency
            case valueUsdAmount
            case flags
            case themePeerId
            case peerColor
            case hostPeerId
            case minOfferStars
            case minOfferNanotons
            case feeBps
            case resaleFeeBasisPoints
            case craftChancePermille
            case valueWeekAgoUsdAmount
        }
        
        public struct Flags: OptionSet {
            public var rawValue: Int32
            
            public init(rawValue: Int32) {
                self.rawValue = rawValue
            }
            
            public static let isThemeAvailable = Flags(rawValue: 1 << 0)
            public static let isBurned = Flags(rawValue: 1 << 1)
            /// `onchain_sale`: the gift is sold through the on-chain methods (`listStarGiftOnchain`,
            /// `updateStarGiftOnchainPrice`, `buyStarGiftOnchain`, …) rather than the Stars resale ones
            /// (`updateStarGiftPrice`). This flag alone picks the methods: whether the gift is minted (`giftAddress`)
            /// does not matter.
            public static let isOnchainSale = Flags(rawValue: 1 << 2)
            /// `fixed_sale`: the on-chain lot changes its price in place with `updateStarGiftOnchainPrice`, without
            /// being unlisted first. Only set together with `isOnchainSale`. While listed the NFT sits in the sale
            /// contract's escrow, so `owner` may be that contract's address.
            public static let isFixedSale = Flags(rawValue: 1 << 3)
            /// `my_sale`: the requesting user operates the gift's current on-chain sale, so they can re-price it
            /// (`updateStarGiftOnchainPrice`) and take it off sale (`cancelStarGiftOnchainSale`). Identifies the user's
            /// own lot while its NFT sits in the sale contract, whether or not the gift is shown on a profile. The server
            /// also sets it, without `onchain_sale`, on the user's listed gift that it keeps in custody (minted, owned
            /// by the user's id; measured 2026-11-18): the iOS app manages that one with `updateStarGiftPrice`.
            public static let isMySale = Flags(rawValue: 1 << 4)
        }
        
        public enum Attribute: Equatable, Codable, PostboxCoding {
            enum CodingKeys: String, CodingKey {
                case type
                case name
                case file
                case id
                case innerColor
                case outerColor
                case patternColor
                case textColor
                case sendPeerId
                case recipientPeerId
                case date
                case text
                case entities
                case rarity
                case rarityType
                case crafted
            }

            public enum AttributeType {
                case model
                case pattern
                case backdrop
                case originalInfo
            }

            public enum Rarity: Equatable, Codable {
                case permille(Int32)
                case rare
                case epic
                case legendary
                case uncommon

                public var permilleValue: Int32 {
                    switch self {
                    case let .permille(value):
                        return value
                    case .rare, .epic, .legendary, .uncommon:
                        return 0
                    }
                }

                public var isPermille: Bool {
                    if case .permille = self {
                        return true
                    }
                    return false
                }

                
            }

            case model(name: String, file: TelegramMediaFile, rarity: Rarity, crafted: Bool)
            case pattern(name: String, file: TelegramMediaFile, rarity: Rarity)
            case backdrop(name: String, id: Int32, innerColor: Int32, outerColor: Int32, patternColor: Int32, textColor: Int32, rarity: Rarity)
            case originalInfo(senderPeerId: EnginePeer.Id?, recipientPeerId: EnginePeer.Id, date: Int32, text: String?, entities: [MessageTextEntity]?)
            
            public var attributeType: AttributeType {
                switch self {
                case .model:
                    return .model
                case .pattern:
                    return .pattern
                case .backdrop:
                    return .backdrop
                case .originalInfo:
                    return .originalInfo
                }
            }
            
            public init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)

                func decodeRarity() throws -> Rarity {
                    let rarityType = try container.decodeIfPresent(Int32.self, forKey: .rarityType) ?? 0
                    switch rarityType {
                    case 1:
                        return .rare
                    case 2:
                        return .epic
                    case 3:
                        return .legendary
                    case 4:
                        return .uncommon
                    default:
                        let permille = try container.decodeIfPresent(Int32.self, forKey: .rarity) ?? 0
                        return .permille(permille)
                    }
                }

                let type = try container.decode(Int32.self, forKey: .type)
                switch type {
                case 0:
                    self = .model(
                        name: try container.decode(String.self, forKey: .name),
                        file: try container.decode(TelegramMediaFile.self, forKey: .file),
                        rarity: try decodeRarity(),
                        crafted: try container.decodeIfPresent(Bool.self, forKey: .crafted) ?? false
                    )
                case 1:
                    self = .pattern(
                        name: try container.decode(String.self, forKey: .name),
                        file: try container.decode(TelegramMediaFile.self, forKey: .file),
                        rarity: try decodeRarity()
                    )
                case 2:
                    self = .backdrop(
                        name: try container.decode(String.self, forKey: .name),
                        id: try container.decodeIfPresent(Int32.self, forKey: .id) ?? 0,
                        innerColor: try container.decode(Int32.self, forKey: .innerColor),
                        outerColor: try container.decode(Int32.self, forKey: .outerColor),
                        patternColor: try container.decode(Int32.self, forKey: .patternColor),
                        textColor: try container.decode(Int32.self, forKey: .textColor),
                        rarity: try decodeRarity()
                    )
                case 3:
                    self = .originalInfo(
                        senderPeerId: try container.decodeIfPresent(Int64.self, forKey: .sendPeerId).flatMap { EnginePeer.Id($0) },
                        recipientPeerId: EnginePeer.Id(try container.decode(Int64.self, forKey: .recipientPeerId)),
                        date: try container.decode(Int32.self, forKey: .date),
                        text: try container.decodeIfPresent(String.self, forKey: .text),
                        entities: try container.decodeIfPresent([MessageTextEntity].self, forKey: .entities)
                    )
                default:
                    throw DecodingError.generic
                }
            }
            
            public init(decoder: PostboxDecoder) {
                func decodeRarity() -> Rarity {
                    let rarityType = decoder.decodeInt32ForKey(CodingKeys.rarityType.rawValue, orElse: 0)
                    switch rarityType {
                    case 1:
                        return .rare
                    case 2:
                        return .epic
                    case 3:
                        return .legendary
                    case 4:
                        return .uncommon
                    default:
                        let permille = decoder.decodeInt32ForKey(CodingKeys.rarity.rawValue, orElse: 0)
                        return .permille(permille)
                    }
                }

                let type = decoder.decodeInt32ForKey(CodingKeys.type.rawValue, orElse: 0)

                switch type {
                case 0:
                    self = .model(
                        name: decoder.decodeStringForKey(CodingKeys.name.rawValue, orElse: ""),
                        file: decoder.decodeObjectForKey(CodingKeys.file.rawValue) as! TelegramMediaFile,
                        rarity: decodeRarity(),
                        crafted: decoder.decodeBoolForKey(CodingKeys.crafted.rawValue, orElse: false)
                    )
                case 1:
                    self = .pattern(
                        name: decoder.decodeStringForKey(CodingKeys.name.rawValue, orElse: ""),
                        file: decoder.decodeObjectForKey(CodingKeys.file.rawValue) as! TelegramMediaFile,
                        rarity: decodeRarity()
                    )
                case 2:
                    self = .backdrop(
                        name: decoder.decodeStringForKey(CodingKeys.name.rawValue, orElse: ""),
                        id: decoder.decodeInt32ForKey(CodingKeys.id.rawValue, orElse: 0),
                        innerColor: decoder.decodeInt32ForKey(CodingKeys.innerColor.rawValue, orElse: 0),
                        outerColor: decoder.decodeInt32ForKey(CodingKeys.outerColor.rawValue, orElse: 0),
                        patternColor: decoder.decodeInt32ForKey(CodingKeys.patternColor.rawValue, orElse: 0),
                        textColor: decoder.decodeInt32ForKey(CodingKeys.textColor.rawValue, orElse: 0),
                        rarity: decodeRarity()
                    )
                case 3:
                    self = .originalInfo(
                        senderPeerId: decoder.decodeOptionalInt64ForKey(CodingKeys.sendPeerId.rawValue).flatMap { EnginePeer.Id($0) },
                        recipientPeerId: EnginePeer.Id(decoder.decodeInt64ForKey(CodingKeys.recipientPeerId.rawValue, orElse: 0)),
                        date: decoder.decodeInt32ForKey(CodingKeys.date.rawValue, orElse: 0),
                        text: decoder.decodeOptionalStringForKey(CodingKeys.text.rawValue),
                        entities: decoder.decodeObjectArrayWithDecoderForKey(CodingKeys.entities.rawValue)
                    )
                default:
                    fatalError()
                }
            }
        
            public func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)

                func encodeRarity(_ rarity: Rarity) throws {
                    switch rarity {
                    case let .permille(value):
                        try container.encode(Int32(0), forKey: .rarityType)
                        try container.encode(value, forKey: .rarity)
                    case .rare:
                        try container.encode(Int32(1), forKey: .rarityType)
                    case .epic:
                        try container.encode(Int32(2), forKey: .rarityType)
                    case .legendary:
                        try container.encode(Int32(3), forKey: .rarityType)
                    case .uncommon:
                        try container.encode(Int32(4), forKey: .rarityType)
                    }
                }

                switch self {
                case let .model(name, file, rarity, crafted):
                    try container.encode(Int32(0), forKey: .type)
                    try container.encode(name, forKey: .name)
                    try container.encode(file, forKey: .file)
                    try encodeRarity(rarity)
                    try container.encode(crafted, forKey: .crafted)
                case let .pattern(name, file, rarity):
                    try container.encode(Int32(1), forKey: .type)
                    try container.encode(name, forKey: .name)
                    try container.encode(file, forKey: .file)
                    try encodeRarity(rarity)
                case let .backdrop(name, id, innerColor, outerColor, patternColor, textColor, rarity):
                    try container.encode(Int32(2), forKey: .type)
                    try container.encode(name, forKey: .name)
                    try container.encode(id, forKey: .id)
                    try container.encode(innerColor, forKey: .innerColor)
                    try container.encode(outerColor, forKey: .outerColor)
                    try container.encode(patternColor, forKey: .patternColor)
                    try container.encode(textColor, forKey: .textColor)
                    try encodeRarity(rarity)
                case let .originalInfo(senderPeerId, recipientPeerId, date, text, entities):
                    try container.encode(Int32(3), forKey: .type)
                    try container.encodeIfPresent(senderPeerId?.toInt64(), forKey: .sendPeerId)
                    try container.encode(recipientPeerId.toInt64(), forKey: .recipientPeerId)
                    try container.encode(date, forKey: .date)
                    try container.encodeIfPresent(text, forKey: .text)
                    try container.encodeIfPresent(entities, forKey: .entities)
                }
            }
            
            public func encode(_ encoder: PostboxEncoder) {
                func encodeRarity(_ rarity: Rarity) {
                    switch rarity {
                    case let .permille(value):
                        encoder.encodeInt32(0, forKey: CodingKeys.rarityType.rawValue)
                        encoder.encodeInt32(value, forKey: CodingKeys.rarity.rawValue)
                    case .rare:
                        encoder.encodeInt32(1, forKey: CodingKeys.rarityType.rawValue)
                    case .epic:
                        encoder.encodeInt32(2, forKey: CodingKeys.rarityType.rawValue)
                    case .legendary:
                        encoder.encodeInt32(3, forKey: CodingKeys.rarityType.rawValue)
                    case .uncommon:
                        encoder.encodeInt32(4, forKey: CodingKeys.rarityType.rawValue)
                    }
                }

                switch self {
                case let .model(name, file, rarity, crafted):
                    encoder.encodeInt32(0, forKey: CodingKeys.type.rawValue)
                    encoder.encodeString(name, forKey: CodingKeys.name.rawValue)
                    encoder.encodeObject(file, forKey: CodingKeys.file.rawValue)
                    encodeRarity(rarity)
                    encoder.encodeBool(crafted, forKey: CodingKeys.crafted.rawValue)
                case let .pattern(name, file, rarity):
                    encoder.encodeInt32(1, forKey: CodingKeys.type.rawValue)
                    encoder.encodeString(name, forKey: CodingKeys.name.rawValue)
                    encoder.encodeObject(file, forKey: CodingKeys.file.rawValue)
                    encodeRarity(rarity)
                case let .backdrop(name, id, innerColor, outerColor, patternColor, textColor, rarity):
                    encoder.encodeInt32(2, forKey: CodingKeys.type.rawValue)
                    encoder.encodeString(name, forKey: CodingKeys.name.rawValue)
                    encoder.encodeInt32(id, forKey: CodingKeys.id.rawValue)
                    encoder.encodeInt32(innerColor, forKey: CodingKeys.innerColor.rawValue)
                    encoder.encodeInt32(outerColor, forKey: CodingKeys.outerColor.rawValue)
                    encoder.encodeInt32(patternColor, forKey: CodingKeys.patternColor.rawValue)
                    encoder.encodeInt32(textColor, forKey: CodingKeys.textColor.rawValue)
                    encodeRarity(rarity)
                case let .originalInfo(senderPeerId, recipientPeerId, date, text, entities):
                    encoder.encodeInt32(3, forKey: CodingKeys.type.rawValue)
                    if let senderPeerId {
                        encoder.encodeInt64(senderPeerId.toInt64(), forKey: CodingKeys.sendPeerId.rawValue)
                    } else {
                        encoder.encodeNil(forKey: CodingKeys.sendPeerId.rawValue)
                    }
                    encoder.encodeInt64(recipientPeerId.toInt64(), forKey: CodingKeys.recipientPeerId.rawValue)
                    encoder.encodeInt32(date, forKey: CodingKeys.date.rawValue)
                    if let text {
                        encoder.encodeString(text, forKey: CodingKeys.text.rawValue)
                        if let entities {
                            encoder.encodeObjectArray(entities, forKey: CodingKeys.entities.rawValue)
                        } else {
                            encoder.encodeNil(forKey: CodingKeys.entities.rawValue)
                        }
                    } else {
                        encoder.encodeNil(forKey: CodingKeys.text.rawValue)
                        encoder.encodeNil(forKey: CodingKeys.entities.rawValue)
                    }
                }
            }
        }
        
        public struct Availability: Equatable, Codable, PostboxCoding {
            enum CodingKeys: String, CodingKey {
                case issued
                case total
            }

            public let issued: Int32
            public let total: Int32
            
            public init(issued: Int32, total: Int32) {
                self.issued = issued
                self.total = total
            }
            
            public init(decoder: PostboxDecoder) {
                self.issued = decoder.decodeInt32ForKey(CodingKeys.issued.rawValue, orElse: 0)
                self.total = decoder.decodeInt32ForKey(CodingKeys.total.rawValue, orElse: 0)
            }
            
            public func encode(_ encoder: PostboxEncoder) {
                encoder.encodeInt32(self.issued, forKey: CodingKeys.issued.rawValue)
                encoder.encodeInt32(self.total, forKey: CodingKeys.total.rawValue)
            }
        }
        
        public enum Owner: Equatable {
            case peerId(EnginePeer.Id)
            case name(String)
            case address(String)
            
            public var peerId: EnginePeer.Id? {
                if case let .peerId(peerId) = self {
                    return peerId
                }
                return nil
            }
        }
        
        public struct ValueInfo: Equatable {
            public let isLastSaleOnFragment: Bool
            public let valueIsAverage: Bool
            public let value: Int64
            public let currency: String
            public let initialSaleDate: Int32
            public let initialSaleStars: Int64
            public let initialSalePrice: Int64
            public let lastSaleDate: Int32?
            public let lastSalePrice: Int64?
            public let floorPrice: Int64?
            public let averagePrice: Int64?
            public let listedCount: Int32?
            public let fragmentListedCount: Int32?
            public let fragmentListedUrl: String?
        }
                
        public enum DecodingError: Error {
            case generic
        }
        
        public let id: Int64
        public let giftId: Int64
        public let title: String
        public let number: Int32
        public let slug: String
        public let owner: Owner?
        public let attributes: [Attribute]
        public let availability: Availability
        public let giftAddress: String?
        public let resellAmounts: [CurrencyAmount]?
        public let resellForTonOnly: Bool
        public let releasedBy: EnginePeer.Id?
        public let valueAmount: Int64?
        public let valueCurrency: String?
        public let valueUsdAmount: Int64?
        public let flags: Flags
        public let themePeerId: EnginePeer.Id?
        public let peerColor: PeerCollectibleColor?
        public let hostPeerId: EnginePeer.Id?
        public let minOfferStars: Int64?
        public let minOfferNanotons: Int64?
        /// The royalty of an active on-chain sale in basis points, charged on top of the base price
        /// (`resellAmounts`): 200 for a fixed sale, the on-chain royalty (usually 500) for a Fragment listing.
        public let feeBps: Int32?

        public var isMySale: Bool {
            return self.flags.contains(.isMySale)
        }

        public var usesOnchainSale: Bool {
            return self.isMySale || self.flags.contains(.isOnchainSale)
        }

        public var isListedOnchain: Bool {
            return self.usesOnchainSale && self.resellAmounts?.contains(where: { $0.currency == .ton && $0.amount.value > 0 }) == true
        }

        public var canChangeOnchainSalePrice: Bool {
            return self.isListedOnchain && (self.flags.contains(.isFixedSale) || (self.isMySale && !self.flags.contains(.isOnchainSale)))
        }
        public let craftChancePermille: Int32?
        /// The gift's value in USD cents a week ago: the value row shows the week's change from it.
        public let valueWeekAgoUsdAmount: Int64?
        
        public init(id: Int64, giftId: Int64, title: String, number: Int32, slug: String, owner: Owner?, attributes: [Attribute], availability: Availability, giftAddress: String?, resellAmounts: [CurrencyAmount]?, resellForTonOnly: Bool, releasedBy: EnginePeer.Id?, valueAmount: Int64?, valueCurrency: String?, valueUsdAmount: Int64?, flags: Flags, themePeerId: EnginePeer.Id?, peerColor: PeerCollectibleColor?, hostPeerId: EnginePeer.Id?, minOfferStars: Int64?, minOfferNanotons: Int64? = nil, feeBps: Int32? = nil, craftChancePermille: Int32?, valueWeekAgoUsdAmount: Int64? = nil) {
            self.id = id
            self.giftId = giftId
            self.title = title
            self.number = number
            self.slug = slug
            self.owner = owner
            self.attributes = attributes
            self.availability = availability
            self.giftAddress = giftAddress
            self.resellAmounts = resellAmounts
            self.resellForTonOnly = resellForTonOnly
            self.releasedBy = releasedBy
            self.valueAmount = valueAmount
            self.valueCurrency = valueCurrency
            self.valueUsdAmount = valueUsdAmount
            self.flags = flags
            self.themePeerId = themePeerId
            self.peerColor = peerColor
            self.hostPeerId = hostPeerId
            self.minOfferStars = minOfferStars
            self.minOfferNanotons = minOfferNanotons
            self.feeBps = feeBps
            self.craftChancePermille = craftChancePermille
            self.valueWeekAgoUsdAmount = valueWeekAgoUsdAmount
        }
        
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.id = try container.decode(Int64.self, forKey: .id)
            self.giftId = try container.decode(Int64.self, forKey: .giftId)
            self.title = try container.decode(String.self, forKey: .title)
            self.number = try container.decode(Int32.self, forKey: .number)
            self.slug = try container.decodeIfPresent(String.self, forKey: .slug) ?? ""
            if let ownerId = try container.decodeIfPresent(Int64.self, forKey: .ownerPeerId) {
                self.owner = .peerId(EnginePeer.Id(ownerId))
            } else if let ownerAddress = try container.decodeIfPresent(String.self, forKey: .ownerAddress) {
                self.owner = .address(ownerAddress)
            } else if let ownerName = try container.decodeIfPresent(String.self, forKey: .ownerName) {
                self.owner = .name(ownerName)
            } else {
                self.owner = nil
            }
            self.attributes = try container.decode([UniqueGift.Attribute].self, forKey: .attributes)
            self.availability = try container.decode(UniqueGift.Availability.self, forKey: .availability)
            self.giftAddress = try container.decodeIfPresent(String.self, forKey: .giftAddress)
            if let resellAmounts = try container.decodeIfPresent([CurrencyAmount].self, forKey: .resellAmounts) {
                self.resellAmounts = resellAmounts
            } else if let resellStars = try container.decodeIfPresent(Int64.self, forKey: .resellStars) {
                self.resellAmounts = [CurrencyAmount(amount: StarsAmount(value: resellStars, nanos: 0), currency: .stars)]
            } else {
                self.resellAmounts = []
            }
            self.resellForTonOnly = try container.decodeIfPresent(Bool.self, forKey: .resellForTonOnly) ?? false
            self.releasedBy = try container.decodeIfPresent(EnginePeer.Id.self, forKey: .releasedBy)
            self.valueAmount = try container.decodeIfPresent(Int64.self, forKey: .valueAmount)
            self.valueCurrency = try container.decodeIfPresent(String.self, forKey: .valueCurrency)
            self.valueUsdAmount = try container.decodeIfPresent(Int64.self, forKey: .valueUsdAmount)
            self.flags = try container.decodeIfPresent(Int32.self, forKey: .flags).flatMap { Flags(rawValue: $0) } ?? []
            self.themePeerId = try container.decodeIfPresent(Int64.self, forKey: .themePeerId).flatMap { EnginePeer.Id($0) }
            self.peerColor = try container.decodeIfPresent(PeerCollectibleColor.self, forKey: .peerColor)
            self.hostPeerId = try container.decodeIfPresent(Int64.self, forKey: .hostPeerId).flatMap { EnginePeer.Id($0) }
            self.minOfferStars = try container.decodeIfPresent(Int64.self, forKey: .minOfferStars)
            self.minOfferNanotons = try container.decodeIfPresent(Int64.self, forKey: .minOfferNanotons)
            self.feeBps = try container.decodeIfPresent(Int32.self, forKey: .feeBps)
                ?? container.decodeIfPresent(Int32.self, forKey: .resaleFeeBasisPoints)
            self.craftChancePermille = try container.decodeIfPresent(Int32.self, forKey: .craftChancePermille)
            self.valueWeekAgoUsdAmount = try container.decodeIfPresent(Int64.self, forKey: .valueWeekAgoUsdAmount)
        }
        
        public init(decoder: PostboxDecoder) {
            self.id = decoder.decodeInt64ForKey(CodingKeys.id.rawValue, orElse: 0)
            self.giftId = decoder.decodeInt64ForKey(CodingKeys.giftId.rawValue, orElse: 0)
            self.title = decoder.decodeStringForKey(CodingKeys.title.rawValue, orElse: "")
            self.number = decoder.decodeInt32ForKey(CodingKeys.number.rawValue, orElse: 0)
            self.slug = decoder.decodeStringForKey(CodingKeys.slug.rawValue, orElse: "")
            if let ownerId = decoder.decodeOptionalInt64ForKey(CodingKeys.ownerPeerId.rawValue) {
                self.owner = .peerId(EnginePeer.Id(ownerId))
            } else if let ownerAddress = decoder.decodeOptionalStringForKey(CodingKeys.ownerAddress.rawValue) {
                self.owner = .address(ownerAddress)
            } else if let ownerName = decoder.decodeOptionalStringForKey(CodingKeys.ownerName.rawValue) {
                self.owner = .name(ownerName)
            } else {
                self.owner = nil
            }
            self.attributes = (try? decoder.decodeObjectArrayWithCustomDecoderForKey(CodingKeys.attributes.rawValue, decoder: { UniqueGift.Attribute(decoder: $0) })) ?? []
            self.availability = decoder.decodeObjectForKey(CodingKeys.availability.rawValue, decoder: { UniqueGift.Availability(decoder: $0) }) as! UniqueGift.Availability
            self.giftAddress = decoder.decodeOptionalStringForKey(CodingKeys.giftAddress.rawValue)
            if let resellAmounts = decoder.decodeCodable([CurrencyAmount].self, forKey: CodingKeys.resellAmounts.rawValue) {
                self.resellAmounts = resellAmounts
            } else if let resellStars = decoder.decodeOptionalInt64ForKey(CodingKeys.resellStars.rawValue) {
                self.resellAmounts = [CurrencyAmount(amount: StarsAmount(value: resellStars, nanos: 0), currency: .stars)]
            } else {
                self.resellAmounts = nil
            }
            self.resellForTonOnly = decoder.decodeBoolForKey(CodingKeys.resellForTonOnly.rawValue, orElse: false)
            self.releasedBy = decoder.decodeOptionalInt64ForKey(CodingKeys.releasedBy.rawValue).flatMap { EnginePeer.Id($0) }
            self.valueAmount = decoder.decodeOptionalInt64ForKey(CodingKeys.valueAmount.rawValue)
            self.valueCurrency = decoder.decodeOptionalStringForKey(CodingKeys.valueCurrency.rawValue)
            self.valueUsdAmount = decoder.decodeOptionalInt64ForKey(CodingKeys.valueUsdAmount.rawValue)
            self.flags = decoder.decodeOptionalInt32ForKey(CodingKeys.flags.rawValue).flatMap { Flags(rawValue: $0) } ?? []
            self.themePeerId = decoder.decodeOptionalInt64ForKey(CodingKeys.themePeerId.rawValue).flatMap { EnginePeer.Id($0) }
            self.peerColor = decoder.decodeCodable(PeerCollectibleColor.self, forKey: CodingKeys.peerColor.rawValue)
            self.hostPeerId = decoder.decodeOptionalInt64ForKey(CodingKeys.hostPeerId.rawValue).flatMap { EnginePeer.Id($0) }
            self.minOfferStars = decoder.decodeOptionalInt64ForKey(CodingKeys.minOfferStars.rawValue)
            self.minOfferNanotons = decoder.decodeOptionalInt64ForKey(CodingKeys.minOfferNanotons.rawValue)
            self.feeBps = decoder.decodeOptionalInt32ForKey(CodingKeys.feeBps.rawValue)
                ?? decoder.decodeOptionalInt32ForKey(CodingKeys.resaleFeeBasisPoints.rawValue)
            self.craftChancePermille = decoder.decodeOptionalInt32ForKey(CodingKeys.craftChancePermille.rawValue)
            self.valueWeekAgoUsdAmount = decoder.decodeOptionalInt64ForKey(CodingKeys.valueWeekAgoUsdAmount.rawValue)
        }
        
        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(self.id, forKey: .id)
            try container.encode(self.giftId, forKey: .giftId)
            try container.encode(self.title, forKey: .title)
            try container.encode(self.number, forKey: .number)
            try container.encode(self.slug, forKey: .slug)
            switch self.owner {
            case let .peerId(peerId):
                try container.encode(peerId.toInt64(), forKey: .ownerPeerId)
            case let .name(name):
                try container.encode(name, forKey: .ownerName)
            case let .address(address):
                try container.encode(address, forKey: .ownerAddress)
            default:
                break
            }
            try container.encode(self.attributes, forKey: .attributes)
            try container.encode(self.availability, forKey: .availability)
            try container.encodeIfPresent(self.giftAddress, forKey: .giftAddress)
            try container.encodeIfPresent(self.resellAmounts, forKey: .resellAmounts)
            try container.encode(self.resellForTonOnly, forKey: .resellForTonOnly)
            try container.encodeIfPresent(self.releasedBy, forKey: .releasedBy)
            try container.encodeIfPresent(self.valueAmount, forKey: .valueAmount)
            try container.encodeIfPresent(self.valueCurrency, forKey: .valueCurrency)
            try container.encodeIfPresent(self.valueUsdAmount, forKey: .valueUsdAmount)
            try container.encode(self.flags.rawValue, forKey: .flags)
            try container.encodeIfPresent(self.themePeerId?.toInt64(), forKey: .themePeerId)
            try container.encodeIfPresent(self.peerColor, forKey: .peerColor)
            try container.encodeIfPresent(self.hostPeerId?.toInt64(), forKey: .hostPeerId)
            try container.encodeIfPresent(self.minOfferStars, forKey: .minOfferStars)
            try container.encodeIfPresent(self.minOfferNanotons, forKey: .minOfferNanotons)
            try container.encodeIfPresent(self.feeBps, forKey: .feeBps)
            try container.encodeIfPresent(self.craftChancePermille, forKey: .craftChancePermille)
            try container.encodeIfPresent(self.valueWeekAgoUsdAmount, forKey: .valueWeekAgoUsdAmount)
        }
        
        public func encode(_ encoder: PostboxEncoder) {
            encoder.encodeInt64(self.id, forKey: CodingKeys.id.rawValue)
            encoder.encodeInt64(self.giftId, forKey: CodingKeys.giftId.rawValue)
            encoder.encodeString(self.title, forKey: CodingKeys.title.rawValue)
            encoder.encodeInt32(self.number, forKey: CodingKeys.number.rawValue)
            encoder.encodeString(self.slug, forKey: CodingKeys.slug.rawValue)
            switch self.owner {
            case let .peerId(peerId):
                encoder.encodeInt64(peerId.toInt64(), forKey: CodingKeys.ownerPeerId.rawValue)
            case let .name(name):
                encoder.encodeString(name, forKey: CodingKeys.ownerName.rawValue)
            case let .address(address):
                encoder.encodeString(address, forKey: CodingKeys.ownerAddress.rawValue)
            default:
                break
            }
            encoder.encodeObjectArray(self.attributes, forKey: CodingKeys.attributes.rawValue)
            encoder.encodeObject(self.availability, forKey: CodingKeys.availability.rawValue)
            if let giftAddress = self.giftAddress {
                encoder.encodeString(giftAddress, forKey: CodingKeys.giftAddress.rawValue)
            } else {
                encoder.encodeNil(forKey: CodingKeys.giftAddress.rawValue)
            }
            if let resellAmounts = self.resellAmounts {
                encoder.encodeCodable(resellAmounts, forKey: CodingKeys.resellAmounts.rawValue)
            } else {
                encoder.encodeNil(forKey: CodingKeys.resellAmounts.rawValue)
            }
            encoder.encodeBool(self.resellForTonOnly, forKey: CodingKeys.resellForTonOnly.rawValue)
            if let releasedBy = self.releasedBy {
                encoder.encodeInt64(releasedBy.toInt64(), forKey: CodingKeys.releasedBy.rawValue)
            } else {
                encoder.encodeNil(forKey: CodingKeys.releasedBy.rawValue)
            }
            if let valueAmount = self.valueAmount, let valueCurrency = self.valueCurrency {
                encoder.encodeInt64(valueAmount, forKey: CodingKeys.valueAmount.rawValue)
                encoder.encodeString(valueCurrency, forKey: CodingKeys.valueCurrency.rawValue)
            } else {
                encoder.encodeNil(forKey: CodingKeys.valueAmount.rawValue)
                encoder.encodeNil(forKey: CodingKeys.valueCurrency.rawValue)
            }
            if let valueUsdAmount = self.valueUsdAmount {
                encoder.encodeInt64(valueUsdAmount, forKey: CodingKeys.valueUsdAmount.rawValue)
            } else {
                encoder.encodeNil(forKey: CodingKeys.valueUsdAmount.rawValue)
            }
            encoder.encodeInt32(self.flags.rawValue, forKey: CodingKeys.flags.rawValue)
            if let themePeerId = self.themePeerId {
                encoder.encodeInt64(themePeerId.toInt64(), forKey: CodingKeys.themePeerId.rawValue)
            } else {
                encoder.encodeNil(forKey: CodingKeys.themePeerId.rawValue)
            }
            if let peerColor = self.peerColor {
                encoder.encodeCodable(peerColor, forKey: CodingKeys.peerColor.rawValue)
            } else {
                encoder.encodeNil(forKey: CodingKeys.peerColor.rawValue)
            }
            if let hostPeerId = self.hostPeerId {
                encoder.encodeInt64(hostPeerId.toInt64(), forKey: CodingKeys.hostPeerId.rawValue)
            } else {
                encoder.encodeNil(forKey: CodingKeys.hostPeerId.rawValue)
            }
            if let minOfferStars = self.minOfferStars {
                encoder.encodeInt64(minOfferStars, forKey: CodingKeys.minOfferStars.rawValue)
            } else {
                encoder.encodeNil(forKey: CodingKeys.minOfferStars.rawValue)
            }
            if let minOfferNanotons = self.minOfferNanotons {
                encoder.encodeInt64(minOfferNanotons, forKey: CodingKeys.minOfferNanotons.rawValue)
            } else {
                encoder.encodeNil(forKey: CodingKeys.minOfferNanotons.rawValue)
            }
            if let feeBps = self.feeBps {
                encoder.encodeInt32(feeBps, forKey: CodingKeys.feeBps.rawValue)
            } else {
                encoder.encodeNil(forKey: CodingKeys.feeBps.rawValue)
            }
            if let craftChancePermille = self.craftChancePermille {
                encoder.encodeInt32(craftChancePermille, forKey: CodingKeys.craftChancePermille.rawValue)
            } else {
                encoder.encodeNil(forKey: CodingKeys.craftChancePermille.rawValue)
            }
            if let valueWeekAgoUsdAmount = self.valueWeekAgoUsdAmount {
                encoder.encodeInt64(valueWeekAgoUsdAmount, forKey: CodingKeys.valueWeekAgoUsdAmount.rawValue)
            } else {
                encoder.encodeNil(forKey: CodingKeys.valueWeekAgoUsdAmount.rawValue)
            }
        }
        
        public func withResellAmounts(_ resellAmounts: [CurrencyAmount]?) -> UniqueGift {
            return UniqueGift(
                id: self.id,
                giftId: self.giftId,
                title: self.title,
                number: self.number,
                slug: self.slug,
                owner: self.owner,
                attributes: self.attributes,
                availability: self.availability,
                giftAddress: self.giftAddress,
                resellAmounts: resellAmounts,
                resellForTonOnly: self.resellForTonOnly,
                releasedBy: self.releasedBy,
                valueAmount: self.valueAmount,
                valueCurrency: self.valueCurrency,
                valueUsdAmount: self.valueUsdAmount,
                flags: self.flags,
                themePeerId: self.themePeerId,
                peerColor: self.peerColor,
                hostPeerId: self.hostPeerId,
                minOfferStars: self.minOfferStars,
                minOfferNanotons: self.minOfferNanotons,
                feeBps: self.feeBps,
                craftChancePermille: self.craftChancePermille,
                valueWeekAgoUsdAmount: self.valueWeekAgoUsdAmount
            )
        }
        
        public func withResellForTonOnly(_ resellForTonOnly: Bool) -> UniqueGift {
            return UniqueGift(
                id: self.id,
                giftId: self.giftId,
                title: self.title,
                number: self.number,
                slug: self.slug,
                owner: self.owner,
                attributes: self.attributes,
                availability: self.availability,
                giftAddress: self.giftAddress,
                resellAmounts: self.resellAmounts,
                resellForTonOnly: resellForTonOnly,
                releasedBy: self.releasedBy,
                valueAmount: self.valueAmount,
                valueCurrency: self.valueCurrency,
                valueUsdAmount: self.valueUsdAmount,
                flags: self.flags,
                themePeerId: self.themePeerId,
                peerColor: self.peerColor,
                hostPeerId: self.hostPeerId,
                minOfferStars: self.minOfferStars,
                minOfferNanotons: self.minOfferNanotons,
                feeBps: self.feeBps,
                craftChancePermille: self.craftChancePermille,
                valueWeekAgoUsdAmount: self.valueWeekAgoUsdAmount
            )
        }
        
        public func withThemePeerId(_ themePeerId: EnginePeer.Id?) -> UniqueGift {
            return UniqueGift(
                id: self.id,
                giftId: self.giftId,
                title: self.title,
                number: self.number,
                slug: self.slug,
                owner: self.owner,
                attributes: self.attributes,
                availability: self.availability,
                giftAddress: self.giftAddress,
                resellAmounts: self.resellAmounts,
                resellForTonOnly: self.resellForTonOnly,
                releasedBy: self.releasedBy,
                valueAmount: self.valueAmount,
                valueCurrency: self.valueCurrency,
                valueUsdAmount: self.valueUsdAmount,
                flags: self.flags,
                themePeerId: themePeerId,
                peerColor: self.peerColor,
                hostPeerId: self.hostPeerId,
                minOfferStars: self.minOfferStars,
                minOfferNanotons: self.minOfferNanotons,
                feeBps: self.feeBps,
                craftChancePermille: self.craftChancePermille,
                valueWeekAgoUsdAmount: self.valueWeekAgoUsdAmount
            )
        }
        
        public func withFlags(_ flags: Flags) -> UniqueGift {
            return UniqueGift(
                id: self.id,
                giftId: self.giftId,
                title: self.title,
                number: self.number,
                slug: self.slug,
                owner: self.owner,
                attributes: self.attributes,
                availability: self.availability,
                giftAddress: self.giftAddress,
                resellAmounts: self.resellAmounts,
                resellForTonOnly: self.resellForTonOnly,
                releasedBy: self.releasedBy,
                valueAmount: self.valueAmount,
                valueCurrency: self.valueCurrency,
                valueUsdAmount: self.valueUsdAmount,
                flags: flags,
                themePeerId: self.themePeerId,
                peerColor: self.peerColor,
                hostPeerId: self.hostPeerId,
                minOfferStars: self.minOfferStars,
                minOfferNanotons: self.minOfferNanotons,
                feeBps: self.feeBps,
                craftChancePermille: self.craftChancePermille,
                valueWeekAgoUsdAmount: self.valueWeekAgoUsdAmount
            )
        }
        
        public func withOwner(_ owner: Owner) -> UniqueGift {
            return UniqueGift(
                id: self.id,
                giftId: self.giftId,
                title: self.title,
                number: self.number,
                slug: self.slug,
                owner: owner,
                attributes: self.attributes,
                availability: self.availability,
                giftAddress: self.giftAddress,
                resellAmounts: self.resellAmounts,
                resellForTonOnly: self.resellForTonOnly,
                releasedBy: self.releasedBy,
                valueAmount: self.valueAmount,
                valueCurrency: self.valueCurrency,
                valueUsdAmount: self.valueUsdAmount,
                flags: self.flags,
                themePeerId: self.themePeerId,
                peerColor: self.peerColor,
                hostPeerId: self.hostPeerId,
                minOfferStars: self.minOfferStars,
                minOfferNanotons: self.minOfferNanotons,
                feeBps: self.feeBps,
                craftChancePermille: self.craftChancePermille,
                valueWeekAgoUsdAmount: self.valueWeekAgoUsdAmount
            )
        }
        
        public func withHostPeerId(_ hostPeerId: EnginePeer.Id?) -> UniqueGift {
            return UniqueGift(
                id: self.id,
                giftId: self.giftId,
                title: self.title,
                number: self.number,
                slug: self.slug,
                owner: self.owner,
                attributes: self.attributes,
                availability: self.availability,
                giftAddress: self.giftAddress,
                resellAmounts: self.resellAmounts,
                resellForTonOnly: self.resellForTonOnly,
                releasedBy: self.releasedBy,
                valueAmount: self.valueAmount,
                valueCurrency: self.valueCurrency,
                valueUsdAmount: self.valueUsdAmount,
                flags: self.flags,
                themePeerId: self.themePeerId,
                peerColor: self.peerColor,
                hostPeerId: hostPeerId,
                minOfferStars: self.minOfferStars,
                minOfferNanotons: self.minOfferNanotons,
                feeBps: self.feeBps,
                craftChancePermille: self.craftChancePermille,
                valueWeekAgoUsdAmount: self.valueWeekAgoUsdAmount
            )
        }
        
        public func withAttributes(_ attributes: [Attribute]) -> UniqueGift {
            return UniqueGift(
                id: self.id,
                giftId: self.giftId,
                title: self.title,
                number: self.number,
                slug: self.slug,
                owner: self.owner,
                attributes: attributes,
                availability: self.availability,
                giftAddress: self.giftAddress,
                resellAmounts: self.resellAmounts,
                resellForTonOnly: self.resellForTonOnly,
                releasedBy: self.releasedBy,
                valueAmount: self.valueAmount,
                valueCurrency: self.valueCurrency,
                valueUsdAmount: self.valueUsdAmount,
                flags: self.flags,
                themePeerId: self.themePeerId,
                peerColor: self.peerColor,
                hostPeerId: self.hostPeerId,
                minOfferStars: self.minOfferStars,
                minOfferNanotons: self.minOfferNanotons,
                feeBps: self.feeBps,
                craftChancePermille: self.craftChancePermille,
                valueWeekAgoUsdAmount: self.valueWeekAgoUsdAmount
            )
        }
        
        public func withCraftChancePermille(_ craftChancePermille: Int32?) -> UniqueGift {
            return UniqueGift(
                id: self.id,
                giftId: self.giftId,
                title: self.title,
                number: self.number,
                slug: self.slug,
                owner: self.owner,
                attributes: self.attributes,
                availability: self.availability,
                giftAddress: self.giftAddress,
                resellAmounts: self.resellAmounts,
                resellForTonOnly: self.resellForTonOnly,
                releasedBy: self.releasedBy,
                valueAmount: self.valueAmount,
                valueCurrency: self.valueCurrency,
                valueUsdAmount: self.valueUsdAmount,
                flags: self.flags,
                themePeerId: self.themePeerId,
                peerColor: self.peerColor,
                hostPeerId: self.hostPeerId,
                minOfferStars: self.minOfferStars,
                minOfferNanotons: self.minOfferNanotons,
                feeBps: self.feeBps,
                craftChancePermille: craftChancePermille,
                valueWeekAgoUsdAmount: self.valueWeekAgoUsdAmount
            )
        }
    }
    
    public enum DecodingError: Error {
        case generic
    }
    
    case generic(StarGift.Gift)
    case unique(StarGift.UniqueGift)
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        
        let type = try container.decode(Int32.self, forKey: .type)
        switch type {
        case 0:
            self = .generic(try container.decode(StarGift.Gift.self, forKey: .value))
        case 1:
            self = .unique(try container.decode(StarGift.UniqueGift.self, forKey: .value))
        default:
            throw DecodingError.generic
        }
    }
    
    public init(decoder: PostboxDecoder) {
        let type = decoder.decodeInt32ForKey(CodingKeys.type.rawValue, orElse: -1)
        
        switch type {
        case -1:
            self = .generic(Gift(decoder: decoder))
        case 0:
            self = .generic(decoder.decodeObjectForKey(CodingKeys.value.rawValue, decoder: { StarGift.Gift(decoder: $0) }) as! StarGift.Gift)
        case 1:
            self = .unique(decoder.decodeObjectForKey(CodingKeys.value.rawValue, decoder: { StarGift.UniqueGift(decoder: $0) }) as! StarGift.UniqueGift)
        default:
            fatalError()
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        
        switch self {
        case let .generic(gift):
            try container.encode(Int32(0), forKey: .type)
            try container.encode(gift, forKey: .value)
        case let .unique(uniqueGift):
            try container.encode(Int32(1), forKey: .type)
            try container.encode(uniqueGift, forKey: .value)
        }
    }
    
    public func encode(_ encoder: PostboxEncoder) {
        switch self {
        case let .generic(gift):
            encoder.encodeInt32(0, forKey: CodingKeys.type.rawValue)
            encoder.encodeObject(gift, forKey: CodingKeys.value.rawValue)
        case let .unique(uniqueGift):
            encoder.encodeInt32(1, forKey: CodingKeys.type.rawValue)
            encoder.encodeObject(uniqueGift, forKey: CodingKeys.value.rawValue)
        }
    }
}

public extension StarGift {
    var giftId: Int64 {
        switch self {
        case let .generic(gift):
            return gift.id
        case let .unique(gift):
            return gift.giftId
        }
    }
    
    var title: String {
        switch self {
        case let .generic(gift):
            return gift.title ?? ""
        case let .unique(gift):
            return gift.title
        }
    }
    
    var releasedBy: EnginePeer.Id? {
        switch self {
        case let .generic(gift):
            return gift.releasedBy
        case let .unique(gift):
            return gift.releasedBy
        }
    }
}

extension StarGift {
    init?(apiStarGift: Api.StarGift) {
        switch apiStarGift {
        case let .starGift(starGiftData):
            let (apiFlags, id, sticker, stars, availabilityRemains, availabilityTotal, availabilityResale, convertStars, firstSale, lastSale, upgradeStars, minResaleStars, title, releasedBy, perUserTotal, perUserRemains, lockedUntilDate, auctionSlug, giftsPerRound, auctionStartDate, upgradeVariantsCount, apiBackground) = (starGiftData.flags, starGiftData.id, starGiftData.sticker, starGiftData.stars, starGiftData.availabilityRemains, starGiftData.availabilityTotal, starGiftData.availabilityResale, starGiftData.convertStars, starGiftData.firstSaleDate, starGiftData.lastSaleDate, starGiftData.upgradeStars, starGiftData.resellMinStars, starGiftData.title, starGiftData.releasedBy, starGiftData.perUserTotal, starGiftData.perUserRemains, starGiftData.lockedUntilDate, starGiftData.auctionSlug, starGiftData.giftsPerRound, starGiftData.auctionStartDate, starGiftData.upgradeVariants, starGiftData.background)
            var flags = StarGift.Gift.Flags()
            if (apiFlags & (1 << 2)) != 0 {
                flags.insert(.isBirthdayGift)
            }
            if (apiFlags & (1 << 7)) != 0 {
                flags.insert(.requiresPremium)
            }
            if (apiFlags & (1 << 10)) != 0 {
                flags.insert(.peerColorAvailable)
            }
            if (apiFlags & (1 << 11)) != 0 {
                flags.insert(.isAuction)
            }
            if (apiFlags & (1 << 14)) != 0 {
                flags.insert(.isNew)
            }

            var availability: StarGift.Gift.Availability?
            if let availabilityRemains, let availabilityTotal {
                availability = StarGift.Gift.Availability(
                    remains: availabilityRemains,
                    total: availabilityTotal,
                    resale: availabilityResale ?? 0,
                    minResaleStars: minResaleStars
                )
            }
            var soldOut: StarGift.Gift.SoldOut?
            if let firstSale, let lastSale {
                soldOut = StarGift.Gift.SoldOut(firstSale: firstSale, lastSale: lastSale)
            }
            var perUserLimit: StarGift.Gift.PerUserLimit?
            if let perUserTotal, let perUserRemains {
                perUserLimit = StarGift.Gift.PerUserLimit(total: perUserTotal, remains: perUserRemains)
            }
            var background: StarGift.Gift.Background?
            switch apiBackground {
            case let .starGiftBackground(starGiftBackgroundData):
                let (centerColor, edgeColor, textColor) = (starGiftBackgroundData.centerColor, starGiftBackgroundData.edgeColor, starGiftBackgroundData.textColor)
                background = StarGift.Gift.Background(centerColor: centerColor, edgeColor: edgeColor, textColor: textColor)
            default:
                break
            }
            guard let file = telegramMediaFileFromApiDocument(sticker, altDocuments: nil) else {
                return nil
            }
            self = .generic(StarGift.Gift(
                id: id,
                title: title,
                file: file,
                price: stars,
                convertStars: convertStars,
                availability: availability,
                soldOut: soldOut,
                flags: flags,
                upgradeStars: upgradeStars,
                releasedBy: releasedBy?.peerId,
                perUserLimit: perUserLimit,
                lockedUntilDate: lockedUntilDate,
                auctionSlug: auctionSlug,
                auctionGiftsPerRound: giftsPerRound,
                auctionStartDate: auctionStartDate,
                upgradeVariantsCount: upgradeVariantsCount,
                background: background
            ))
        case let .starGiftUnique(starGiftUniqueData):
            let (apiFlags, id, giftId, title, slug, num, ownerPeerId, ownerName, ownerAddress, attributes, availabilityIssued, availabilityTotal, giftAddress, apiResellAmount, releasedBy, valueAmount, valueCurrency, valueUsdAmount, themePeer, peerColor, hostPeerId, minOfferStars, craftChancePermille) = (starGiftUniqueData.flags, starGiftUniqueData.id, starGiftUniqueData.giftId, starGiftUniqueData.title, starGiftUniqueData.slug, starGiftUniqueData.num, starGiftUniqueData.ownerId, starGiftUniqueData.ownerName, starGiftUniqueData.ownerAddress, starGiftUniqueData.attributes, starGiftUniqueData.availabilityIssued, starGiftUniqueData.availabilityTotal, starGiftUniqueData.giftAddress, starGiftUniqueData.resellAmount, starGiftUniqueData.releasedBy, starGiftUniqueData.valueAmount, starGiftUniqueData.valueCurrency, starGiftUniqueData.valueUsdAmount, starGiftUniqueData.themePeer, starGiftUniqueData.peerColor, starGiftUniqueData.hostId, starGiftUniqueData.offerMinStars, starGiftUniqueData.craftChancePermille)
            let owner: StarGift.UniqueGift.Owner?
            if let ownerAddress {
                owner = .address(ownerAddress)
            } else if let ownerId = ownerPeerId?.peerId {
                owner = .peerId(ownerId)
            } else if let ownerName {
                owner = .name(ownerName)
            } else {
                owner = .none
            }
            let resellAmounts = apiResellAmount?.compactMap { CurrencyAmount(apiAmount: $0) }
            var flags = StarGift.UniqueGift.Flags()
            if (apiFlags & (1 << 9)) != 0 {
                flags.insert(.isThemeAvailable)
            }
            if (apiFlags & (1 << 14)) != 0 {
                flags.insert(.isBurned)
            }
            if (apiFlags & (1 << 17)) != 0 {
                flags.insert(.isOnchainSale)
            }
            if (apiFlags & (1 << 19)) != 0 {
                // `fixed_sale` is only defined for on-chain lots, but the server has sent it without `onchain_sale`;
                // such a lot is still managed through the on-chain methods.
                flags.insert(.isFixedSale)
                flags.insert(.isOnchainSale)
            }
            if (apiFlags & (1 << 21)) != 0 {
                flags.insert(.isMySale)
            }
            var peerCollectibleColor: PeerCollectibleColor?
            switch peerColor {
            case let .peerColorCollectible(peerColorCollectibleData):
                let (collectibleId, giftEmojiId, backgroundEmojiId, accentColor, colors, darkAccentColor, darkColors) = (peerColorCollectibleData.collectibleId, peerColorCollectibleData.giftEmojiId, peerColorCollectibleData.backgroundEmojiId, peerColorCollectibleData.accentColor, peerColorCollectibleData.colors, peerColorCollectibleData.darkAccentColor, peerColorCollectibleData.darkColors)
                peerCollectibleColor = PeerCollectibleColor(
                    collectibleId: collectibleId,
                    giftEmojiFileId: giftEmojiId,
                    backgroundEmojiId: backgroundEmojiId,
                    accentColor: UInt32(bitPattern: accentColor),
                    colors: colors.map { UInt32(bitPattern: $0) },
                    darkAccentColor: darkAccentColor.flatMap { UInt32(bitPattern: $0) },
                    darkColors: darkColors.flatMap { $0.map { UInt32(bitPattern: $0) } }
                )
            default:
                break
            }
            
            self = .unique(StarGift.UniqueGift(
                id: id,
                giftId: giftId,
                title: title,
                number: num,
                slug: slug,
                owner: owner,
                attributes: attributes.compactMap { UniqueGift.Attribute(apiAttribute: $0) },
                availability: UniqueGift.Availability(issued: availabilityIssued, total: availabilityTotal),
                giftAddress: giftAddress,
                resellAmounts: resellAmounts,
                resellForTonOnly: (apiFlags & (1 << 7)) != 0,
                releasedBy: releasedBy?.peerId,
                valueAmount: valueAmount,
                valueCurrency: valueCurrency,
                valueUsdAmount: valueUsdAmount,
                flags: flags,
                themePeerId: themePeer?.peerId,
                peerColor: peerCollectibleColor,
                hostPeerId: hostPeerId?.peerId,
                minOfferStars: minOfferStars.flatMap { Int64($0) },
                minOfferNanotons: starGiftUniqueData.offerMinAmount,
                feeBps: starGiftUniqueData.feeBps,
                craftChancePermille: craftChancePermille,
                valueWeekAgoUsdAmount: starGiftUniqueData.valueWeekAgoUsdAmount
            ))
        }
    }
}

func _internal_cachedStarGifts(postbox: Postbox) -> Signal<StarGiftsList?, NoError> {
    let viewKey: PostboxViewKey = .preferences(keys: Set([PreferencesKeys.starGifts()]))
    return postbox.combinedView(keys: [viewKey])
    |> map { views -> StarGiftsList? in
        guard let view = views.views[viewKey] as? PreferencesView else {
            return nil
        }
        guard let value = view.values[PreferencesKeys.starGifts()]?.get(StarGiftsList.self) else {
            return nil
        }
        return value
    }
}

/// One refresh of the star gift catalogue (launch sync time, Part 4b): `payments.getStarGifts` with the stored hash when
/// `sendsHash`, the answer's peers and list stored, then the outcome; an error stores nothing.
func synchronizeStarGiftsOnce(postbox: Postbox, network: Network, accountPeerId: EnginePeer.Id, sendsHash: Bool) -> Signal<RefreshOutcome, NoError> {
    return _internal_cachedStarGifts(postbox: postbox)
    |> take(1)
    |> mapToSignal { list -> Signal<RefreshAnswer<Api.payments.StarGifts>, NoError> in
        return refreshAnswer(network.request(Api.functions.payments.getStarGifts(hash: sendsHash ? (list?.hashValue ?? 0) : 0)))
    }
    |> mapToSignal { answer -> Signal<RefreshOutcome, NoError> in
        let result: Api.payments.StarGifts
        switch answer {
        case let .error(error):
            return .single(refreshOutcome(failure: error))
        case let .value(value):
            result = value
        }
        return postbox.transaction { transaction -> RefreshOutcome in
            switch result {
            case let .starGifts(starGiftsData):
                let (hash, gifts, chats, users) = (starGiftsData.hash, starGiftsData.gifts, starGiftsData.chats, starGiftsData.users)
                let parsedPeers = AccumulatedPeers(transaction: transaction, chats: chats, users: users)
                updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: parsedPeers)

                let starGiftsLists = StarGiftsList(items: gifts.compactMap { StarGift(apiStarGift: $0) }, hashValue: hash)
                transaction.setPreferencesEntry(key: PreferencesKeys.starGifts(), value: PreferencesEntry(starGiftsLists))
            case .starGiftsNotModified:
                break
            }
            return .answered(nextMillis: nil)
        }
    }
}

func _internal_keepCachedStarGiftsUpdated(postbox: Postbox, network: Network, accountPeerId: EnginePeer.Id) -> Signal<Never, NoError> {
    return synchronizeStarGiftsOnce(postbox: postbox, network: network, accountPeerId: accountPeerId, sendsHash: true)
    |> ignoreValues
}

func managedStarGiftsUpdates(postbox: Postbox, network: Network, accountPeerId: EnginePeer.Id) -> Signal<Never, NoError> {
    let poll = _internal_keepCachedStarGiftsUpdated(postbox: postbox, network: network, accountPeerId: accountPeerId)
    return (poll |> then(.complete() |> suspendAwareDelay(1.0 * 60.0 * 60.0, queue: Queue.concurrentDefaultQueue()))) |> restart
}

func _internal_convertStarGift(account: Account, reference: StarGiftReference) -> Signal<Never, NoError> {
    return account.postbox.transaction { transaction in
        return reference.apiStarGiftReference(transaction: transaction)
    }
    |> mapToSignal { starGift in
        guard let starGift else {
            return .complete()
        }
        return account.network.request(Api.functions.payments.convertStarGift(stargift: starGift))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Api.Bool?, NoError> in
            return .single(nil)
        }
        |> mapToSignal { result in
            if let result, case .boolTrue = result {
                return account.postbox.transaction { transaction -> Void in
                    transaction.updatePeerCachedData(peerIds: Set([account.peerId]), update: { _, cachedData -> CachedPeerData? in
                        if let cachedData = cachedData as? CachedUserData, let starGiftsCount = cachedData.starGiftsCount {
                            var updatedData = cachedData
                            updatedData = updatedData.withUpdatedStarGiftsCount(max(0, starGiftsCount - 1))
                            return updatedData
                        } else {
                            return cachedData
                        }
                    })
                }
            }
            return .complete()
        }
        |> ignoreValues
    }
}

func _internal_deleteStarGift(account: Account, reference: StarGiftReference) -> Signal<Never, NoError> {
    return account.postbox.transaction { transaction in
        return reference.apiStarGiftReference(transaction: transaction)
    }
    |> mapToSignal { starGift in
        guard let starGift else {
            return .complete()
        }
        return account.network.request(Api.functions.payments.deleteStarGift(stargift: starGift))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Api.Bool?, NoError> in
            return .single(nil)
        }
        |> mapToSignal { result in
            if let result, case .boolTrue = result {
                let ownerPeerId: EnginePeer.Id
                if case let .peer(peerId, _) = reference {
                    ownerPeerId = peerId
                } else {
                    ownerPeerId = account.peerId
                }
                return account.postbox.transaction { transaction -> Void in
                    transaction.updatePeerCachedData(peerIds: Set([ownerPeerId]), update: { _, cachedData -> CachedPeerData? in
                        if let cachedData = cachedData as? CachedUserData, let starGiftsCount = cachedData.starGiftsCount {
                            return cachedData.withUpdatedStarGiftsCount(max(0, starGiftsCount - 1))
                        } else if let cachedData = cachedData as? CachedChannelData, let starGiftsCount = cachedData.starGiftsCount {
                            return cachedData.withUpdatedStarGiftsCount(max(0, starGiftsCount - 1))
                        } else {
                            return cachedData
                        }
                    })
                }
            }
            return .complete()
        }
        |> ignoreValues
    }
}

private func requestStarGiftAddedToProfile(account: Account, reference: StarGiftReference, added: Bool) -> Signal<Bool, NoError> {
    return account.postbox.transaction { transaction in
        return reference.apiStarGiftReference(transaction: transaction)
    }
    |> mapToSignal { starGift in
        guard let starGift else {
            return .single(false)
        }
        return account.network.request(Api.functions.payments.saveStarGift(flags: added ? 0 : 1, stargift: starGift))
        |> map { result in
            if case .boolTrue = result {
                return true
            }
            return false
        }
        |> `catch` { _ in .single(false) }
    }
}

func _internal_updateStarGiftAddedToProfile(account: Account, reference: StarGiftReference, added: Bool) -> Signal<Never, NoError> {
    return requestStarGiftAddedToProfile(account: account, reference: reference, added: added)
    |> ignoreValues
}

func _internal_acceptOnchainStarGift(account: Account, messageId: MessageId) -> Signal<Bool, NoError> {
    guard messageId.peerId.namespace == Namespaces.Peer.CloudUser, messageId.peerId != account.peerId else {
        return .single(false)
    }
    return account.postbox.transaction { transaction in
        return transaction.getMessage(messageId)?.flags.contains(.Incoming) == true
    }
    |> mapToSignal { incoming in
        return incoming ? requestStarGiftAddedToProfile(account: account, reference: .message(messageId: messageId), added: true) : .single(false)
    }
    |> mapToSignal { accepted in
        guard accepted else {
            return .single(false)
        }
        return account.postbox.transaction { transaction in
            transaction.updateMessage(messageId) { message in
                let media: [Media] = message.media.map { media in
                    guard let action = media as? TelegramMediaAction,
                          case let .starGiftUnique(gift, upgraded, transferred, saved, canExportDate, transferStars, refunded, prepaidUpgrade, peerId, senderId, savedId, amount, canTransferDate, canResaleDate, dropStars, assigned, fromOffer, canCraftAt, crafted, text, entities, nameHidden) = action.action,
                          assigned, !fromOffer, !saved, !refunded, amount?.currency == .ton else {
                        return media
                    }
                    return TelegramMediaAction(action: .starGiftUnique(gift: gift, isUpgrade: upgraded, isTransferred: transferred, savedToProfile: true, canExportDate: canExportDate, transferStars: transferStars, isRefunded: refunded, isPrepaidUpgrade: prepaidUpgrade, peerId: peerId, senderId: senderId, savedId: savedId, resaleAmount: amount, canTransferDate: canTransferDate, canResaleDate: canResaleDate, dropOriginalDetailsStars: dropStars, assigned: assigned, fromOffer: fromOffer, canCraftAt: canCraftAt, isCrafted: crafted, text: text, entities: entities, nameHidden: nameHidden))
                }
                return .update(storeMessageRewritingCurrent(message).withUpdatedMedia(media))
            }
            return true
        }
    }
}

func _internal_updateStarGiftsPinnedToTop(account: Account, peerId: EnginePeer.Id, references: [StarGiftReference]) -> Signal<Never, NoError> {
    return account.postbox.transaction { transaction in
        let peer = transaction.getPeer(peerId)
        let starGifts = references.compactMap { $0.apiStarGiftReference(transaction: transaction) }
        return (peer, starGifts)
    }
    |> mapToSignal { peer, starGifts in
        guard let inputPeer = peer.flatMap(apiInputPeer) else {
            return .complete()
        }
        return account.network.request(Api.functions.payments.toggleStarGiftsPinnedToTop(peer: inputPeer, stargift: starGifts))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Api.Bool?, NoError> in
            return .single(nil)
        }
        |> ignoreValues
    }
}

public enum TransferStarGiftError {
    case generic
    case disallowedStarGift
}

public enum BuyStarGiftError {
    case generic
    case priceChanged(CurrencyAmount)
    case starGiftResellTooEarly(Int32)
    case serverProvided(String)
}

public enum UpdateStarGiftPriceError {
    case generic
    case starGiftResellTooEarly(Int32)
}

public enum UpgradeStarGiftError {
    case generic
    case alreadyUpgraded
}

func _internal_buyStarGift(account: Account, slug: String, peerId: EnginePeer.Id, price: CurrencyAmount?, hideName: Bool = true, text: String? = nil, entities: [MessageTextEntity]? = nil) -> Signal<Never, BuyStarGiftError> {
    let source: BotPaymentInvoiceSource = .starGiftResale(slug: slug, toPeerId: peerId, ton: price?.currency == .ton, hideName: hideName, text: text, entities: entities)
    return _internal_fetchBotPaymentForm(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, source: source, themeParams: nil)
    |> map(Optional.init)
    |> `catch` { error -> Signal<BotPaymentForm?, BuyStarGiftError> in
        if case let .starGiftResellTooEarly(timestamp) = error {
            return .fail(.starGiftResellTooEarly(timestamp))
        }
        return .fail(.generic)
    }
    |> mapToSignal { paymentForm in
        if let paymentForm {
            if let paymentPrice = paymentForm.invoice.prices.first?.amount, let price, paymentPrice > price.amount.value {
                let currencyAmount: CurrencyAmount
                if paymentForm.invoice.currency == "TON" {
                    currencyAmount = CurrencyAmount(amount: StarsAmount(value: paymentPrice, nanos: 0), currency: .ton)
                } else {
                    currencyAmount = CurrencyAmount(amount: StarsAmount(value: paymentPrice, nanos: 0), currency: .stars)
                }
                return .fail(.priceChanged(currencyAmount))
            }
            return _internal_sendStarsPaymentForm(account: account, formId: paymentForm.id, source: source)
            |> mapError { error -> BuyStarGiftError in
                if case let .serverProvided(text) = error {
                    return .serverProvided(text)
                } else {
                    return .generic
                }
            }
            |> ignoreValues
        } else {
            return .fail(.generic)
        }
    }
}

public enum DropStarGiftOriginalDetailsError {
    case generic
}

func _internal_dropStarGiftOriginalDetails(account: Account, reference: StarGiftReference) -> Signal<Never, DropStarGiftOriginalDetailsError> {
    let source: BotPaymentInvoiceSource = .starGiftDropOriginalDetails(reference: reference)
    return _internal_fetchBotPaymentForm(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, source: source, themeParams: nil)
    |> `catch` { error -> Signal<BotPaymentForm, DropStarGiftOriginalDetailsError> in
        return .fail(.generic)
    }
    |> mapToSignal { paymentForm in
        return _internal_sendStarsPaymentForm(account: account, formId: paymentForm.id, source: source)
        |> mapError { _ -> DropStarGiftOriginalDetailsError in
            return .generic
        }
        |> mapToSignal { result in
            if case .done = result, case let .message(messageId) = reference {
                return account.postbox.transaction { transaction in
                    transaction.updateMessage(messageId, update: { currentMessage in
                        var storeForwardInfo: StoreMessageForwardInfo?
                        if let forwardInfo = currentMessage.forwardInfo {
                            storeForwardInfo = StoreMessageForwardInfo(authorId: forwardInfo.author?.id, sourceId: forwardInfo.source?.id, sourceMessageId: forwardInfo.sourceMessageId, date: forwardInfo.date, authorSignature: forwardInfo.authorSignature, psaType: forwardInfo.psaType, flags: forwardInfo.flags)
                        }
                        var media = currentMessage.media
                        if let action = media.first(where: { $0 is TelegramMediaAction }) as? TelegramMediaAction, case let .starGiftUnique(gift, isUpgrade, isTransferred, savedToProfile, canExportDate, transferStars, isRefunded, isPrepaidUpgrade, peerId, senderId, savedId, resaleAmount, canTransferDate, canResaleDate, _, assigned, fromOffer, canCraftAt, isCrafted, text, entities, nameHidden) = action.action, case let .unique(uniqueGift) = gift {
                            let updatedAttributes = uniqueGift.attributes.filter { $0.attributeType != .originalInfo }
                            media = [
                                TelegramMediaAction(
                                    action: .starGiftUnique(
                                        gift: .unique(uniqueGift.withAttributes(updatedAttributes)),
                                        isUpgrade: isUpgrade,
                                        isTransferred: isTransferred,
                                        savedToProfile: savedToProfile,
                                        canExportDate: canExportDate,
                                        transferStars: transferStars,
                                        isRefunded: isRefunded,
                                        isPrepaidUpgrade: isPrepaidUpgrade,
                                        peerId: peerId,
                                        senderId: senderId,
                                        savedId: savedId,
                                        resaleAmount: resaleAmount,
                                        canTransferDate: canTransferDate,
                                        canResaleDate: canResaleDate,
                                        dropOriginalDetailsStars: nil,
                                        assigned: assigned,
                                        fromOffer: fromOffer,
                                        canCraftAt: canCraftAt,
                                        isCrafted: isCrafted,
                                        text: text,
                                        entities: entities,
                                        nameHidden: nameHidden
                                    )
                                )
                            ]
                        }
                        return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: currentMessage.tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: currentMessage.attributes, media: media))
                    })
                }
                |> castError(DropStarGiftOriginalDetailsError.self)
            }
            return .complete()
        }
        |> ignoreValues
    }
}

func _internal_transferStarGift(account: Account, prepaid: Bool, reference: StarGiftReference, peerId: EnginePeer.Id) -> Signal<Never, TransferStarGiftError> {
    return account.postbox.transaction { transaction -> (Api.InputPeer, Api.InputSavedStarGift)? in
        guard let inputPeer = transaction.getPeer(peerId).flatMap(apiInputPeer), let starGift = reference.apiStarGiftReference(transaction: transaction) else {
            return nil
        }
        return (inputPeer, starGift)
    }
    |> castError(TransferStarGiftError.self)
    |> mapToSignal { inputPeerAndStarGift -> Signal<Never, TransferStarGiftError> in
        guard let (inputPeer, starGift) = inputPeerAndStarGift else {
            return .complete()
        }
        if prepaid {
            return account.network.request(Api.functions.payments.transferStarGift(stargift: starGift, toId: inputPeer))
            |> mapError { error -> TransferStarGiftError in
                if error.errorDescription == "USER_DISALLOWED_STARGIFTS" {
                    return .disallowedStarGift
                }
                return .generic
            }
            |> mapToSignal { updates -> Signal<Void, TransferStarGiftError> in
                account.stateManager.addUpdates(updates)
                return .complete()
            }
            |> ignoreValues
        } else {
            let source: BotPaymentInvoiceSource = .starGiftTransfer(reference: reference, toPeerId: peerId)
            return _internal_fetchBotPaymentForm(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, source: source, themeParams: nil)
            |> map(Optional.init)
            |> `catch` { error -> Signal<BotPaymentForm?, TransferStarGiftError> in
                if case .noPaymentNeeded = error {
                    return .single(nil)
                } else if case .disallowedStarGift = error {
                    return .fail(.disallowedStarGift)
                }
                return .fail(.generic)
            }
            |> mapToSignal { paymentForm in
                if let paymentForm {
                    return _internal_sendStarsPaymentForm(account: account, formId: paymentForm.id, source: source)
                    |> mapError { _ -> TransferStarGiftError in
                        return .generic
                    }
                    |> ignoreValues
                } else {
                    return _internal_transferStarGift(account: account, prepaid: true, reference: reference, peerId: peerId)
                }
            }
        }
    }
}

func _internal_upgradeStarGift(account: Account, formId: Int64?, reference: StarGiftReference, keepOriginalInfo: Bool) -> Signal<ProfileGiftsContext.State.StarGift, UpgradeStarGiftError> {
    let signal: Signal<ProfileGiftsContext.State.StarGift, UpgradeStarGiftError>
    if let formId {
        let source: BotPaymentInvoiceSource = .starGiftUpgrade(keepOriginalInfo: keepOriginalInfo, reference: reference)
        signal = _internal_sendStarsPaymentForm(account: account, formId: formId, source: source)
        |> mapError { error -> UpgradeStarGiftError in
            if case .serverProvided("STARGIFT_ALREADY_UPGRADED") = error {
                return .alreadyUpgraded
            }
            return .generic
        }
        |> mapToSignal { result in
            if case let .done(_, _, gift) = result, let gift {
                return .single(gift)
            } else {
                return .fail(.generic)
            }
        }
    } else {
        var flags: Int32 = 0
        if keepOriginalInfo {
            flags |= (1 << 0)
        }
        signal = account.postbox.transaction { transaction in
            return reference.apiStarGiftReference(transaction: transaction)
        }
        |> castError(UpgradeStarGiftError.self)
        |> mapToSignal { starGift in
            guard let starGift else {
                return .fail(.generic)
            }
            return account.network.request(Api.functions.payments.upgradeStarGift(flags: flags, stargift: starGift))
            |> mapError { error -> UpgradeStarGiftError in
                if error.errorDescription == "STARGIFT_ALREADY_UPGRADED" {
                    return .alreadyUpgraded
                }
                return .generic
            }
            |> mapToSignal { updates in
                account.stateManager.addUpdates(updates)
                for update in updates.allUpdates {
                    switch update {
                    case let .updateNewMessage(updateNewMessageData):
                        let message = updateNewMessageData.message
                        if let message = StoreMessage(apiMessage: message, accountPeerId: account.peerId, peerIsForum: false) {
                            for media in message.media {
                                if let action = media as? TelegramMediaAction, case let .starGiftUnique(gift, _, _, savedToProfile, canExportDate, transferStars, _, _, peerId, _, savedId, _, canTransferDate, canResaleDate, dropOriginalDetailsStars, _, _, canCraftAt, _, text, entities, nameHidden) = action.action, case let .Id(messageId) = message.id {
                                    let reference: StarGiftReference
                                    if let peerId, let savedId {
                                        reference = .peer(peerId: peerId, id: savedId)
                                    } else {
                                        reference = .message(messageId: messageId)
                                    }
                                    return .single(ProfileGiftsContext.State.StarGift(
                                        gift: gift,
                                        reference: reference,
                                        fromPeer: nil,
                                        date: message.timestamp,
                                        text: text,
                                        entities: entities,
                                        nameHidden: nameHidden,
                                        savedToProfile: savedToProfile,
                                        pinnedToTop: false,
                                        convertStars: nil,
                                        canUpgrade: false,
                                        canExportDate: canExportDate,
                                        upgradeStars: nil,
                                        transferStars: transferStars,
                                        canTransferDate: canTransferDate,
                                        canResaleDate: canResaleDate,
                                        collectionIds: nil,
                                        prepaidUpgradeHash: nil,
                                        upgradeSeparate: false,
                                        dropOriginalDetailsStars: dropOriginalDetailsStars,
                                        number: nil,
                                        isRefunded: false,
                                        canCraftAt: canCraftAt
                                    ))
                                }
                            }
                        }
                    default:
                        break
                    }
                }
                return .fail(.generic)
            }
        }
    }

    return signal
    |> `catch` { error -> Signal<ProfileGiftsContext.State.StarGift, UpgradeStarGiftError> in
        guard case .alreadyUpgraded = error else {
            return .fail(error)
        }

        return account.postbox.transaction { transaction in
            return reference.apiStarGiftReference(transaction: transaction)
        }
        |> castError(UpgradeStarGiftError.self)
        |> mapToSignal { starGift -> Signal<ProfileGiftsContext.State.StarGift, UpgradeStarGiftError> in
            guard let starGift else {
                return .fail(error)
            }
            return account.network.request(Api.functions.payments.getSavedStarGift(stargift: [starGift]))
            |> mapError { _ in error }
            |> mapToSignal { result -> Signal<ProfileGiftsContext.State.StarGift, UpgradeStarGiftError> in
                return account.postbox.transaction { transaction -> Signal<ProfileGiftsContext.State.StarGift, UpgradeStarGiftError> in
                    let peerId: PeerId
                    if case let .peer(referencePeerId, _) = reference {
                        peerId = referencePeerId
                    } else {
                        peerId = account.peerId
                    }
                    switch result {
                    case let .savedStarGifts(data):
                        let parsedPeers = AccumulatedPeers(transaction: transaction, chats: data.chats, users: data.users)
                        updatePeers(transaction: transaction, accountPeerId: account.peerId, peers: parsedPeers)

                        for apiGift in data.gifts {
                            if let gift = ProfileGiftsContext.State.StarGift(apiSavedStarGift: apiGift, peerId: peerId, transaction: transaction), case .unique = gift.gift {
                                return .single(gift)
                            }
                        }
                        return .fail(error)
                    }
                }
                |> castError(UpgradeStarGiftError.self)
                |> switchToLatest
            }
        }
    }
}

public struct StarGiftUpgradePreview: Equatable {
    public struct Price: Equatable {
        public let stars: Int64
        public let date: Int32
    }
    public let attributes: [StarGift.UniqueGift.Attribute]
    public let prices: [Price]
    public let nextPrices: [Price]
    
    public init(attributes: [StarGift.UniqueGift.Attribute], prices: [Price], nextPrices: [Price]) {
        self.attributes = attributes
        self.prices = prices
        self.nextPrices = nextPrices
    }
    
    public func withAttributes(_ attributes: [StarGift.UniqueGift.Attribute]) -> StarGiftUpgradePreview {
        return StarGiftUpgradePreview(attributes: attributes, prices: self.prices, nextPrices: self.nextPrices)
    }
}

func _internal_starGiftUpgradePreview(account: Account, giftId: Int64) -> Signal<StarGiftUpgradePreview?, NoError> {
    return account.network.request(Api.functions.payments.getStarGiftUpgradePreview(giftId: giftId))
    |> map(Optional.init)
    |> `catch` { _ -> Signal<Api.payments.StarGiftUpgradePreview?, NoError> in
        return .single(nil)
    }
    |> map { result in
        guard let result else {
            return nil
        }
        switch result {
        case let .starGiftUpgradePreview(starGiftUpgradePreviewData):
            let (apiSampleAttributes, apiPrices, apiNextPrices) = (starGiftUpgradePreviewData.sampleAttributes, starGiftUpgradePreviewData.prices, starGiftUpgradePreviewData.nextPrices)
            let attributes = apiSampleAttributes.compactMap { StarGift.UniqueGift.Attribute(apiAttribute: $0) }
            var prices: [StarGiftUpgradePreview.Price] = []
            var nextPrices: [StarGiftUpgradePreview.Price] = []
            for price in apiPrices {
                switch price {
                case let .starGiftUpgradePrice(starGiftUpgradePriceData):
                    let (date, upgradeStars) = (starGiftUpgradePriceData.date, starGiftUpgradePriceData.upgradeStars)
                    prices.append(StarGiftUpgradePreview.Price(stars: upgradeStars, date: date))
                }
            }
            for price in apiNextPrices {
                switch price {
                case let .starGiftUpgradePrice(starGiftUpgradePriceData):
                    let (date, upgradeStars) = (starGiftUpgradePriceData.date, starGiftUpgradePriceData.upgradeStars)
                    nextPrices.append(StarGiftUpgradePreview.Price(stars: upgradeStars, date: date))
                }
            }
            return StarGiftUpgradePreview(attributes: attributes, prices: prices, nextPrices: nextPrices)
        }
    }
}

public enum CanSendGiftResult {
    case available
    case unavailable(text: String, entities: [MessageTextEntity])
    case failed
}

func _internal_checkCanSendStarGift(account: Account, giftId: Int64) -> Signal<CanSendGiftResult, NoError> {
    return account.network.request(Api.functions.payments.checkCanSendGift(giftId: giftId))
    |> map(Optional.init)
    |> `catch` { _ -> Signal<Api.payments.CheckCanSendGiftResult?, NoError> in
        return .single(nil)
    }
    |> map { result in
        guard let result else {
            return .unavailable(text: "", entities: [])
        }
        switch result {
        case .checkCanSendGiftResultOk:
            return .available
        case let .checkCanSendGiftResultFail(checkCanSendGiftResultFailData):
            let reason = checkCanSendGiftResultFailData.reason
            switch reason {
            case let .textWithEntities(textWithEntitiesData):
                let (text, entities) = (textWithEntitiesData.text, textWithEntitiesData.entities)
                return .unavailable(text: text, entities: messageTextEntitiesFromApiEntities(entities))
            }
        }
    }
}

final class CachedProfileGifts: Codable {
    enum CodingKeys: String, CodingKey {
        case gifts
        case count
        case notificationsEnabled
    }
    
    var gifts: [ProfileGiftsContext.State.StarGift]
    let count: Int32
    let notificationsEnabled: Bool?
    
    init(gifts: [ProfileGiftsContext.State.StarGift], count: Int32, notificationsEnabled: Bool?) {
        self.gifts = gifts
        self.count = count
        self.notificationsEnabled = notificationsEnabled
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        self.gifts = try container.decode([ProfileGiftsContext.State.StarGift].self, forKey: .gifts)
        self.count = try container.decode(Int32.self, forKey: .count)
        self.notificationsEnabled = try container.decodeIfPresent(Bool.self, forKey: .notificationsEnabled)
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        try container.encode(self.gifts, forKey: .gifts)
        try container.encode(self.count, forKey: .count)
        try container.encodeIfPresent(self.notificationsEnabled, forKey: .notificationsEnabled)
    }
    
    func render(transaction: Transaction) {
        for i in 0 ..< self.gifts.count {
            let gift = self.gifts[i]
            if gift.fromPeer == nil, let fromPeerId = gift._fromPeerId, let peer = transaction.getPeer(fromPeerId) {
                self.gifts[i] = gift.withFromPeer(EnginePeer(peer))
            }
        }
    }
}

func giftsEntryId(peerId: EnginePeer.Id, collectionId: Int32?) -> ItemCacheEntryId {
    let cacheKey: ValueBoxKey
    if let collectionId {
        cacheKey = ValueBoxKey(length: 8 + 4)
        cacheKey.setInt64(0, value: peerId.toInt64())
        cacheKey.setInt32(8, value: collectionId)
    } else {
        cacheKey = ValueBoxKey(length: 8)
        cacheKey.setInt64(0, value: peerId.toInt64())
    }
    return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedProfileGifts, key: cacheKey)
}

/// The flags of a `payments.getSavedStarGifts` request. The server filters by what it leaves out. "On sale for TON" is
/// not among its filters (the bit that was, 12, names another field since layer 240): it asks for the unique gifts, the
/// only ones that can be on sale, and `savedStarGiftsOnSalePage` keeps the listed ones.
func savedStarGiftsRequestFlags(filter: ProfileGiftsContext.Filters, sorting: ProfileGiftsContext.Sorting, hasCollection: Bool) -> Int32 {
    var flags: Int32 = 0
    if hasCollection {
        flags |= (1 << 6)
    }
    if case .value = sorting {
        flags |= (1 << 5)
    }
    if filter.contains(.peerColor) {
        flags |= (1 << 9)
        return flags
    }
    let onlyUnique = filter.contains(.onTonSale)
    if !filter.contains(.hidden) {
        flags |= (1 << 0)
    }
    if !filter.contains(.displayed) {
        flags |= (1 << 1)
    }
    if onlyUnique || !filter.contains(.unlimited) {
        flags |= (1 << 2)
    }
    if onlyUnique || !filter.contains(.limitedUpgradable) {
        flags |= (1 << 7)
    }
    if onlyUnique || !filter.contains(.limitedNonUpgradable) {
        flags |= (1 << 8)
    }
    if !onlyUnique && !filter.contains(.unique) {
        flags |= (1 << 4)
    }
    return flags
}

/// One page of the "on sale for TON" filter: the listed gifts of a page of unique ones, and the count to show (the
/// server's, less what this page left out, until the last page tells the real one). A page without a listed gift before
/// the last one continues at once: an empty list would read as "nothing on sale", and nothing on screen could ask for more.
func savedStarGiftsOnSalePage(_ gifts: [ProfileGiftsContext.State.StarGift], loadedBefore: Int, serverCount: Int32, nextOffset: String?) -> (gifts: [ProfileGiftsContext.State.StarGift], count: Int32, continuesAtOnce: Bool) {
    let listed = gifts.filter { gift in
        if case let .unique(uniqueGift) = gift.gift {
            return uniqueGift.isListedOnchain
        }
        return false
    }
    guard nextOffset != nil, serverCount != 0 else {
        return (listed, Int32(loadedBefore + listed.count), false)
    }
    return (listed, max(0, serverCount - Int32(gifts.count - listed.count)), listed.isEmpty)
}

private let confirmedProfileGiftUpdates = ValuePipe<(account: Account, peerId: PeerId, reference: StarGiftReference, gift: StarGift.UniqueGift)>()

private final class ProfileGiftsContextImpl {
    private let queue: Queue
    private let account: Account
    private let peerId: PeerId
    private let collectionId: Int32?
    
    private let disposable = MetaDisposable()
    private let cacheDisposable = MetaDisposable()
    private let actionDisposable = MetaDisposable()
    private let confirmedGiftUpdatesDisposable = MetaDisposable()
    
    private var sorting: ProfileGiftsContext.Sorting
    private var filter: ProfileGiftsContext.Filters
    private var limit: Int32
    
    private var gifts: [ProfileGiftsContext.State.StarGift] = []
    private var count: Int32?
    private var dataState: ProfileGiftsContext.State.DataState = .ready(canLoadMore: true, nextOffset: nil)
    private var unfilteredDataStateBeforeLoad: ProfileGiftsContext.State.DataState?
    private var loadGeneration = 0
    private var confirmedGiftUpdatesDuringLoad: [Int64: StarGift.UniqueGift] = [:]
    
    private var filteredGifts: [ProfileGiftsContext.State.StarGift] = []
    private var filteredCount: Int32?
    private var filteredDataState: ProfileGiftsContext.State.DataState = .ready(canLoadMore: true, nextOffset: nil)
    
    private var notificationsEnabled: Bool?
    
    var _state: ProfileGiftsContext.State?
    private let stateValue = Promise<ProfileGiftsContext.State>()
    var state: Signal<ProfileGiftsContext.State, NoError> {
        return self.stateValue.get()
    }
    
    init(
        queue: Queue,
        account: Account,
        peerId: EnginePeer.Id,
        collectionId: Int32?,
        sorting: ProfileGiftsContext.Sorting,
        filter: ProfileGiftsContext.Filters,
        limit: Int32
    ) {
        self.queue = queue
        self.account = account
        self.peerId = peerId
        self.collectionId = collectionId
        self.sorting = sorting
        self.filter = filter
        self.limit = limit

        self.confirmedGiftUpdatesDisposable.set((confirmedProfileGiftUpdates.signal()
        |> deliverOn(self.queue)).start(next: { [weak self] update in
            guard let self, self.account === update.account, self.peerId == update.peerId else { return }
            self.updateUniqueGiftLocally(reference: update.reference, gift: update.gift, confirmed: true)
        }))
        self.loadMore()
    }
    
    deinit {
        self.disposable.dispose()
        self.cacheDisposable.dispose()
        self.actionDisposable.dispose()
        self.confirmedGiftUpdatesDisposable.dispose()
    }
    
    func reload() {
        self.gifts = []
        self.dataState = .ready(canLoadMore: true, nextOffset: nil)
        if self.filter != .All || self.sorting != .date {
            // A filtered load reads `filteredDataState`: without this a fully loaded filtered list never reloads.
            self.filteredDataState = .ready(canLoadMore: true, nextOffset: nil)
        }
        self.loadMore(reload: true)
    }
    
    func loadMore(reload: Bool = false) {
        let peerId = self.peerId
        let collectionId = self.collectionId
        let accountPeerId = self.account.peerId
        let network = self.account.network
        let postbox = self.account.postbox
        let filter = self.filter
        let sorting = self.sorting
        let limit = self.limit
        
        let isFiltered = self.filter != .All || self.sorting != .date
        if !isFiltered {
            self.filteredGifts = []
            self.filteredCount = nil
        }
        let isUniqueOnlyFilter = self.filter == [.unique, .displayed, .hidden]
        let isPeerColorFilter = self.filter == .peerColor
        
        let dataState = isFiltered ? self.filteredDataState : self.dataState
        
        guard case let .ready(true, initialNextOffset) = dataState else {
            return
        }
        self.loadGeneration &+= 1
        let loadGeneration = self.loadGeneration
        self.confirmedGiftUpdatesDuringLoad.removeAll()
        if !isFiltered || isUniqueOnlyFilter || isPeerColorFilter, self.gifts.isEmpty, initialNextOffset == nil, !reload {
            self.cacheDisposable.set((self.account.postbox.transaction { transaction -> CachedProfileGifts? in
                let cachedGifts = transaction.retrieveItemCacheEntry(id: giftsEntryId(peerId: peerId, collectionId: collectionId))?.get(CachedProfileGifts.self)
                cachedGifts?.render(transaction: transaction)
                return cachedGifts
            } |> deliverOn(self.queue)).start(next: { [weak self] cachedGifts in
                guard let self, self.loadGeneration == loadGeneration, let cachedGifts else {
                    return
                }
                let correctedGifts = self.applyingConfirmedGiftUpdates(to: cachedGifts.gifts)
                if isPeerColorFilter, case .loading = self.filteredDataState {
                    let gifts = correctedGifts.filter({ gift in
                        if case let .unique(uniqueGift) = gift.gift, let _ = uniqueGift.peerColor {
                            return true
                        } else {
                            return false
                        }
                    })
                    self.gifts = gifts
                    self.count = cachedGifts.count
                    self.notificationsEnabled = cachedGifts.notificationsEnabled
                    self.pushState()
                } else if isUniqueOnlyFilter, case .loading = self.filteredDataState {
                    let gifts = correctedGifts.filter({ gift in
                        if case .unique = gift.gift {
                            return true
                        } else {
                            return false
                        }
                    })
                    self.gifts = gifts
                    self.count = cachedGifts.count
                    self.notificationsEnabled = cachedGifts.notificationsEnabled
                    self.pushState()
                } else if case .loading = self.dataState {
                    self.gifts = correctedGifts
                    self.count = cachedGifts.count
                    self.notificationsEnabled = cachedGifts.notificationsEnabled
                    self.pushState()
                }
            }))
        }
        
        if isFiltered {
            if let unfilteredDataStateBeforeLoad = self.unfilteredDataStateBeforeLoad {
                self.dataState = unfilteredDataStateBeforeLoad
                self.unfilteredDataStateBeforeLoad = nil
            }
            self.filteredDataState = .loading
        } else {
            self.unfilteredDataStateBeforeLoad = self.dataState
            self.dataState = .loading
        }
        if !reload {
            self.pushState()
        }
        
        let signal: Signal<([ProfileGiftsContext.State.StarGift], Int32, String?, Bool?), NoError> = self.account.postbox.transaction { transaction -> Api.InputPeer? in
            return transaction.getPeer(peerId).flatMap(apiInputPeer)
        }
        |> mapToSignal { inputPeer -> Signal<([ProfileGiftsContext.State.StarGift], Int32, String?, Bool?), NoError> in
            guard let inputPeer else {
                return .single(([], 0, nil, nil))
            }
            let flags = savedStarGiftsRequestFlags(filter: filter, sorting: sorting, hasCollection: collectionId != nil)
            return network.request(Api.functions.payments.getSavedStarGifts(flags: flags, giftIds: nil, attributes: nil, peer: inputPeer, collectionId: collectionId, offset: initialNextOffset ?? "", limit: limit))
            |> map(Optional.init)
            |> `catch` { _ -> Signal<Api.payments.SavedStarGifts?, NoError> in
                return .single(nil)
            }
            |> mapToSignal { result -> Signal<([ProfileGiftsContext.State.StarGift], Int32, String?, Bool?), NoError> in
                guard let result else {
                    return .single(([], 0, nil, nil))
                }
                return postbox.transaction { transaction -> ([ProfileGiftsContext.State.StarGift], Int32, String?, Bool?) in
                    switch result {
                    case let .savedStarGifts(savedStarGiftsData):
                        let (_, count, apiNotificationsEnabled, apiGifts, nextOffset, chats, users) = (savedStarGiftsData.flags, savedStarGiftsData.count, savedStarGiftsData.chatNotificationsEnabled, savedStarGiftsData.gifts, savedStarGiftsData.nextOffset, savedStarGiftsData.chats, savedStarGiftsData.users)
                        let parsedPeers = AccumulatedPeers(transaction: transaction, chats: chats, users: users)
                        updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: parsedPeers)
                        
                        var notificationsEnabled: Bool?
                        if let apiNotificationsEnabled {
                            if case .boolTrue = apiNotificationsEnabled {
                                notificationsEnabled = true
                            } else {
                                notificationsEnabled = false
                            }
                        }
                        
                        let gifts = apiGifts.compactMap { ProfileGiftsContext.State.StarGift(apiSavedStarGift: $0, peerId: peerId, transaction: transaction) }
                        return (gifts, count, nextOffset, notificationsEnabled)
                    }
                }
            }
        }
        
        self.disposable.set((signal
        |> deliverOn(self.queue)).start(next: { [weak self] (receivedGifts, receivedCount, nextOffset, notificationsEnabled) in
            guard let self, self.loadGeneration == loadGeneration else {
                return
            }
            var gifts = self.applyingConfirmedGiftUpdates(to: receivedGifts)
            self.confirmedGiftUpdatesDuringLoad.removeAll()
            var count = receivedCount
            var continuesAtOnce = false
            if filter.contains(.onTonSale) {
                let loadedBefore = initialNextOffset == nil || reload ? 0 : self.filteredGifts.count
                let page = savedStarGiftsOnSalePage(gifts, loadedBefore: loadedBefore, serverCount: receivedCount, nextOffset: nextOffset)
                gifts = page.gifts
                count = page.count
                continuesAtOnce = page.continuesAtOnce
            }
            if isFiltered {
                if initialNextOffset == nil || reload {
                    self.filteredGifts = gifts
                } else {
                    self.filteredGifts.append(contentsOf: gifts)
                }
                
                let updatedCount = filter.contains(.onTonSale) ? Int32(self.filteredGifts.count) : max(Int32(self.filteredGifts.count), count)
                self.filteredCount = updatedCount
                self.filteredDataState = .ready(canLoadMore: count != 0 && updatedCount > self.filteredGifts.count && nextOffset != nil, nextOffset: nextOffset)
                if continuesAtOnce, case .ready(true, _) = self.filteredDataState {
                    self.notificationsEnabled = notificationsEnabled
                    self.loadMore()
                    return
                }
            } else {
                self.unfilteredDataStateBeforeLoad = nil
                if initialNextOffset == nil || reload {
                    self.gifts = gifts
                    self.cacheDisposable.set(self.account.postbox.transaction { transaction in
                        if let entry = CodableEntry(CachedProfileGifts(gifts: gifts, count: count, notificationsEnabled: notificationsEnabled)) {
                            transaction.putItemCacheEntry(id: giftsEntryId(peerId: peerId, collectionId: collectionId), entry: entry)
                        }
                    }.start())
                } else {
                    self.gifts.append(contentsOf: gifts)
                }
                
                let updatedCount = max(Int32(self.gifts.count), count)
                self.count = updatedCount
                self.dataState = .ready(canLoadMore: count != 0 && updatedCount > self.gifts.count && nextOffset != nil, nextOffset: nextOffset)
            }
            
            self.notificationsEnabled = notificationsEnabled
            self.pushState()
        }))
    }
    
    func updateStarGiftAddedToProfile(reference: StarGiftReference, added: Bool) {
        self.actionDisposable.set(
            _internal_updateStarGiftAddedToProfile(account: self.account, reference: reference, added: added).startStrict()
        )
        
        if let index = self.gifts.firstIndex(where: { $0.reference == reference }) {
            if !added && self.gifts[index].pinnedToTop {
                let pinnedGifts = self.gifts.filter { $0.pinnedToTop && $0.reference != reference }
                let existingGifts = Set(pinnedGifts.compactMap { $0.reference })
                
                var updatedGifts: [ProfileGiftsContext.State.StarGift] = []
                for gift in self.gifts {
                    if let reference = gift.reference, existingGifts.contains(reference) {
                        continue
                    }
                    var gift = gift
                    if gift.reference == reference {
                        gift = gift.withPinnedToTop(false).withSavedToProfile(false)
                    }
                    updatedGifts.append(gift)
                }
                updatedGifts.sort { lhs, rhs in
                    lhs.date > rhs.date
                }
                updatedGifts.insert(contentsOf: pinnedGifts, at: 0)
                self.gifts = updatedGifts
            } else {
                self.gifts[index] = self.gifts[index].withSavedToProfile(added)
            }
        }
        
        if let index = self.filteredGifts.firstIndex(where: { $0.reference == reference }) {
            self.filteredGifts[index] = self.filteredGifts[index].withSavedToProfile(added)
            if !self.filter.contains(.hidden) && !added {
                self.filteredGifts.remove(at: index)
            }
        }
        self.pushState()
    }
    
    func updateStarGiftPinnedToTop(reference: StarGiftReference, pinnedToTop: Bool) {
        var pinnedGifts = self.gifts.filter { $0.pinnedToTop }
        var saveToProfile = false
        if var gift = self.gifts.first(where: { $0.reference == reference }) {
            gift = gift.withPinnedToTop(pinnedToTop)
            if pinnedToTop {
                if !gift.savedToProfile {
                    gift = gift.withSavedToProfile(true)
                    saveToProfile = true
                }
                pinnedGifts.append(gift)
            } else {
                pinnedGifts.removeAll(where: { $0.reference == reference })
            }
        }
        let existingGifts = Set(pinnedGifts.compactMap { $0.reference })
        var updatedGifts: [ProfileGiftsContext.State.StarGift] = []
        for gift in self.gifts {
            if let reference = gift.reference, existingGifts.contains(reference) {
                continue
            }
            var gift = gift
            if gift.reference == reference {
                gift = gift.withPinnedToTop(pinnedToTop)
            }
            updatedGifts.append(gift)
        }
        updatedGifts.sort { lhs, rhs in
            lhs.date > rhs.date
        }
        updatedGifts.insert(contentsOf: pinnedGifts, at: 0)
        self.gifts = updatedGifts
        
        var effectiveReferences = pinnedGifts.compactMap { $0.reference }
        if !self.filteredGifts.isEmpty {
            var filteredPinnedGifts = self.filteredGifts.filter { $0.pinnedToTop }
            if var gift = self.filteredGifts.first(where: { $0.reference == reference }) {
                gift = gift.withPinnedToTop(pinnedToTop)
                if pinnedToTop {
                    if !gift.savedToProfile {
                        gift = gift.withSavedToProfile(true)
                    }
                    filteredPinnedGifts.append(gift)
                } else {
                    filteredPinnedGifts.removeAll(where: { $0.reference == reference })
                }
            }
            let existingFilteredGifts = Set(filteredPinnedGifts.compactMap { $0.reference })
            var updatedFilteredGifts: [ProfileGiftsContext.State.StarGift] = []
            for gift in self.filteredGifts {
                if let reference = gift.reference, existingFilteredGifts.contains(reference) {
                    continue
                }
                var gift = gift
                if gift.reference == reference {
                    gift = gift.withPinnedToTop(pinnedToTop)
                }
                updatedFilteredGifts.append(gift)
            }
            updatedFilteredGifts.sort { lhs, rhs in
                lhs.date > rhs.date
            }
            updatedFilteredGifts.insert(contentsOf: filteredPinnedGifts, at: 0)
            self.filteredGifts = updatedFilteredGifts
            
            effectiveReferences = filteredPinnedGifts.compactMap { $0.reference }
        }

        self.pushState()
        
        var signal = _internal_updateStarGiftsPinnedToTop(account: self.account, peerId: self.peerId, references: effectiveReferences)
        if saveToProfile {
            signal = _internal_updateStarGiftAddedToProfile(account: self.account, reference: reference, added: true)
            |> then(signal)
        }
        self.actionDisposable.set(
            (signal |> deliverOn(self.queue)).startStrict(completed: { [weak self] in
                self?.reload()
            })
        )
    }
    
    public func updatePinnedToTopStarGifts(references: [StarGiftReference]) {
        let existingGifts = Set(references)
        var saveSignals: [Signal<Never, NoError>] = []
        let currentPinnedGifts = self.gifts.filter { gift in
            if let reference = gift.reference {
                return existingGifts.contains(reference)
            } else {
                return false
            }
        }.map { gift in
            if !gift.savedToProfile, let reference = gift.reference {
                saveSignals.append(_internal_updateStarGiftAddedToProfile(account: self.account, reference: reference, added: true))
            }
            return gift.withPinnedToTop(true).withSavedToProfile(true)
        }
        
        var updatedGifts: [ProfileGiftsContext.State.StarGift] = []
        for gift in self.gifts {
            if let reference = gift.reference, existingGifts.contains(reference) {
                continue
            }
            updatedGifts.append(gift.withPinnedToTop(false))
        }
        updatedGifts.sort { lhs, rhs in
            lhs.date > rhs.date
        }
        
        var pinnedGifts: [ProfileGiftsContext.State.StarGift] = []
        for reference in references {
            if let gift = currentPinnedGifts.first(where: { $0.reference == reference }) {
                pinnedGifts.append(gift)
            }
        }
        updatedGifts.insert(contentsOf: pinnedGifts, at: 0)
        self.gifts = updatedGifts
        
        self.pushState()
        
        var signal = _internal_updateStarGiftsPinnedToTop(account: self.account, peerId: self.peerId, references: pinnedGifts.compactMap { $0.reference })
        if !saveSignals.isEmpty {
            signal = combineLatest(saveSignals)
            |> ignoreValues
            |> then(signal)
        }
        self.actionDisposable.set(
            (signal |> deliverOn(self.queue)).startStrict(completed: { [weak self] in
                self?.reload()
            })
        )
    }
    
    public func dropOriginalDetails(reference: StarGiftReference) -> Signal<Never, DropStarGiftOriginalDetailsError> {
        if let index = self.gifts.firstIndex(where: { $0.reference == reference }), case let .unique(uniqueGift) = self.gifts[index].gift {
            let updatedUniqueGift = uniqueGift.withAttributes(uniqueGift.attributes.filter { $0.attributeType != .originalInfo })
            self.gifts[index] = self.gifts[index].withGift(.unique(updatedUniqueGift))
        }
        if let index = self.filteredGifts.firstIndex(where: { $0.reference == reference }), case let .unique(uniqueGift) = self.filteredGifts[index].gift {
            let updatedUniqueGift = uniqueGift.withAttributes(uniqueGift.attributes.filter { $0.attributeType != .originalInfo })
            self.filteredGifts[index] = self.filteredGifts[index].withGift(.unique(updatedUniqueGift))
        }

        self.pushState()
        
        return _internal_dropStarGiftOriginalDetails(account: self.account, reference: reference)
    }
        
    func convertStarGift(reference: StarGiftReference) {
        self.actionDisposable.set(
            _internal_convertStarGift(account: self.account, reference: reference).startStrict()
        )
        if let count = self.count {
            self.count = max(0, count - 1)
        }
        self.gifts.removeAll(where: { $0.reference == reference })
        self.filteredGifts.removeAll(where: { $0.reference == reference })
        self.pushState()
    }
    
    func deleteStarGift(reference: StarGiftReference) {
        self.actionDisposable.set(
            _internal_deleteStarGift(account: self.account, reference: reference).startStrict()
        )
        if let count = self.count {
            self.count = max(0, count - 1)
        }
        self.gifts.removeAll(where: { $0.reference == reference })
        self.filteredGifts.removeAll(where: { $0.reference == reference })
        self.pushState()
    }
    
    func transferStarGift(prepaid: Bool, reference: StarGiftReference, peerId: EnginePeer.Id) -> Signal<Never, TransferStarGiftError> {
        if let count = self.count {
            self.count = max(0, count - 1)
        }
        self.gifts.removeAll(where: { $0.reference == reference })
        self.filteredGifts.removeAll(where: { $0.reference == reference })
        self.pushState()
        
        return _internal_transferStarGift(account: self.account, prepaid: prepaid, reference: reference, peerId: peerId)
    }
    
    func withdrawStarGift(reference: StarGiftReference, keepOnProfile: Bool, password: String?) -> Signal<Never, WithdrawStarGiftError> {
        return _internal_withdrawStarGift(account: self.account, reference: reference, keepOnProfile: keepOnProfile, password: password)
        |> afterCompleted { [weak self] in
            guard let self else {
                return
            }
            self.queue.async {
                if keepOnProfile {
                    self.reload()
                } else {
                    if let count = self.count {
                        self.count = max(0, count - 1)
                    }
                    self.gifts.removeAll(where: { $0.reference == reference })
                    self.filteredGifts.removeAll(where: { $0.reference == reference })
                    self.pushState()
                }
            }
        }
    }

    func buyStarGift(slug: String, peerId: EnginePeer.Id, price: CurrencyAmount?, hideName: Bool, text: String?, entities: [MessageTextEntity]?) -> Signal<Never, BuyStarGiftError> {
        var listingPrice: CurrencyAmount?
        if let gift = self.gifts.first(where: { gift in
            if case let .unique(uniqueGift) = gift.gift, uniqueGift.slug == slug {
                return true
            }
            return false
        }), case let .unique(uniqueGift) = gift.gift {
            listingPrice = uniqueGift.resellAmounts?.first(where: { $0.currency == .stars })
        }
        
        if listingPrice == nil {
            if let gift = self.filteredGifts.first(where: { gift in
                if case let .unique(uniqueGift) = gift.gift, uniqueGift.slug == slug {
                    return true
                }
                return false
            }), case let .unique(uniqueGift) = gift.gift {
                listingPrice = uniqueGift.resellAmounts?.first(where: { $0.currency == .stars })
            }
        }
                
        return _internal_buyStarGift(account: self.account, slug: slug, peerId: peerId, price: price ?? listingPrice, hideName: hideName, text: text, entities: entities)
        |> afterCompleted { [weak self] in
            guard let self else {
                return
            }
            self.queue.async {
                if let count = self.count {
                    self.count = max(0, count - 1)
                }
                self.gifts.removeAll(where: { gift in
                    if case let .unique(uniqueGift) = gift.gift, uniqueGift.slug == slug {
                        return true
                    }
                    return false
                })
                self.filteredGifts.removeAll(where: { gift in
                    if case let .unique(uniqueGift) = gift.gift, uniqueGift.slug == slug {
                        return true
                    }
                    return false
                })

                self.pushState()
            }
        }
    }
    
    func removeStarGift(gift: TelegramCore.StarGift) {
        // A unique gift is found by its slug: the caller's copy may be a refreshed one (a changed price, a new
        // owner), which is not equal to the list's.
        let matches: (TelegramCore.StarGift) -> Bool = { listedGift in
            if case let .unique(uniqueGift) = gift, case let .unique(listedUniqueGift) = listedGift {
                return listedUniqueGift.slug == uniqueGift.slug
            }
            return listedGift == gift
        }
        let previousCount = self.gifts.count
        self.gifts.removeAll(where: { matches($0.gift) })
        self.filteredGifts.removeAll(where: { matches($0.gift) })
        if let count = self.count {
            self.count = max(0, count - Int32(previousCount - self.gifts.count))
        }
        self.pushState()
    }
    
    func insertStarGifts(gifts: [ProfileGiftsContext.State.StarGift], afterPinned: Bool = false) {
        if afterPinned {
            var added = false
            for index in 0 ..< self.gifts.count {
                if !self.gifts[index].pinnedToTop {
                    added = true
                    self.gifts.insert(contentsOf: gifts, at: index)
                    break
                }
            }
            if !added {
                self.gifts.append(contentsOf: gifts)
            }
        } else {
            self.gifts.insert(contentsOf: gifts, at: 0)
        }
        self.pushState()
        
        let peerId = self.peerId
        let collectionId = self.collectionId
        self.cacheDisposable.set(self.account.postbox.transaction { transaction in
            var updatedGifts: [ProfileGiftsContext.State.StarGift] = []
            var updatedCount: Int32 = 0
            if let cachedGifts = transaction.retrieveItemCacheEntry(id: giftsEntryId(peerId: peerId, collectionId: collectionId))?.get(CachedProfileGifts.self) {
                updatedGifts = cachedGifts.gifts
                updatedCount = cachedGifts.count
            } else {
                updatedGifts = []
            }
            if afterPinned {
                var added = false
                for index in 0 ..< updatedGifts.count {
                    if !updatedGifts[index].pinnedToTop {
                        added = true
                        updatedGifts.insert(contentsOf: gifts, at: index)
                        break
                    }
                }
                if !added {
                    updatedGifts.append(contentsOf: gifts)
                }
            } else {
                updatedGifts.insert(contentsOf: gifts, at: 0)
            }
            updatedCount += Int32(gifts.count)
            if let entry = CodableEntry(CachedProfileGifts(gifts: updatedGifts, count: updatedCount, notificationsEnabled: nil)) {
                transaction.putItemCacheEntry(id: giftsEntryId(peerId: peerId, collectionId: collectionId), entry: entry)
            }
        }.start())
    }
    
    func removeStarGifts(references: [StarGiftReference]) {
        // A gift matches by its reference or, for a `.slug` reference, by its slug: the caller (crafting) may
        // only know a gift by slug, or under another reference kind than the list's.
        let matches: (ProfileGiftsContext.State.StarGift) -> Bool = { gift in
            if let reference = gift.reference, references.contains(reference) {
                return true
            }
            for reference in references {
                if case let .slug(slug) = reference, case let .unique(uniqueGift) = gift.gift, uniqueGift.slug == slug {
                    return true
                }
            }
            return false
        }
        // Both lists: with a filter or a sorting other than by date the screen shows `filteredGifts`.
        let previousCount = self.gifts.count
        self.gifts.removeAll(where: matches)
        if let count = self.count {
            self.count = max(Int32(self.gifts.count), count - Int32(previousCount - self.gifts.count))
        }
        let previousFilteredCount = self.filteredGifts.count
        self.filteredGifts.removeAll(where: matches)
        if let filteredCount = self.filteredCount {
            self.filteredCount = max(Int32(self.filteredGifts.count), filteredCount - Int32(previousFilteredCount - self.filteredGifts.count))
        }
        self.pushState()
        
        let peerId = self.peerId
        let collectionId = self.collectionId
        self.cacheDisposable.set(self.account.postbox.transaction { transaction in
            guard let cachedGifts = transaction.retrieveItemCacheEntry(id: giftsEntryId(peerId: peerId, collectionId: collectionId))?.get(CachedProfileGifts.self) else {
                return
            }
            var updatedGifts = cachedGifts.gifts
            updatedGifts.removeAll(where: matches)
            let updatedCount = max(Int32(updatedGifts.count), cachedGifts.count - Int32(cachedGifts.gifts.count - updatedGifts.count))
            if let entry = CodableEntry(CachedProfileGifts(gifts: updatedGifts, count: updatedCount, notificationsEnabled: nil)) {
                transaction.putItemCacheEntry(id: giftsEntryId(peerId: peerId, collectionId: collectionId), entry: entry)
            }
        }.start())
    }
    
    func reorderStarGifts(references: [StarGiftReference]) {
        let giftsSet = Set(references)
        var giftsMap: [StarGiftReference: ProfileGiftsContext.State.StarGift] = [:]
        for gift in self.gifts {
            if let reference = gift.reference {
                giftsMap[reference] = gift
            }
        }
        var updatedGifts: [ProfileGiftsContext.State.StarGift] = []
        for reference in references {
            if let gift = giftsMap[reference] {
                updatedGifts.append(gift)
            }
        }
        for gift in self.gifts {
            if let reference = gift.reference, giftsSet.contains(reference) {
                continue
            }
            updatedGifts.append(gift)
        }
        self.gifts = updatedGifts
        self.pushState()
        
        let updatedCount = self.count ?? 0
        
        let peerId = self.peerId
        let collectionId = self.collectionId
        self.cacheDisposable.set(self.account.postbox.transaction { transaction in
            if let entry = CodableEntry(CachedProfileGifts(gifts: updatedGifts, count: updatedCount, notificationsEnabled: nil)) {
                transaction.putItemCacheEntry(id: giftsEntryId(peerId: peerId, collectionId: collectionId), entry: entry)
            }
        }.start())
    }
    
    func upgradeStarGift(formId: Int64?, reference: StarGiftReference, keepOriginalInfo: Bool) -> Signal<ProfileGiftsContext.State.StarGift, UpgradeStarGiftError> {
        return Signal { [weak self] subscriber in
            guard let self else {
                return EmptyDisposable
            }
            let disposable = MetaDisposable()
            disposable.set(
                (_internal_upgradeStarGift(
                    account: self.account,
                    formId: formId,
                    reference: reference,
                    keepOriginalInfo: keepOriginalInfo
                )
                |> deliverOn(self.queue)).startStrict(next: { [weak self] result in
                    guard let self else {
                        return
                    }
                    if let index = self.gifts.firstIndex(where: { $0.reference == reference }) {
                        self.gifts[index] = result
                    }
                    if let index = self.filteredGifts.firstIndex(where: { $0.reference == reference }) {
                        self.filteredGifts[index] = result
                    }
                    self.pushState()
                    subscriber.putNext(result)
                }, error: { error in
                    subscriber.putError(error)
                }, completed: {
                    subscriber.putCompletion()
                })
            )
            return disposable
        }
    }
    
    private func applyingConfirmedGiftUpdates(to gifts: [ProfileGiftsContext.State.StarGift]) -> [ProfileGiftsContext.State.StarGift] {
        guard !self.confirmedGiftUpdatesDuringLoad.isEmpty else { return gifts }
        return gifts.map { item in
            guard case let .unique(original) = item.gift, let updated = self.confirmedGiftUpdatesDuringLoad[original.id] else { return item }
            return item.withGift(.unique(updated))
        }
    }

    func confirmUniqueGiftLocally(reference: StarGiftReference, gift: StarGift.UniqueGift) {
        confirmedProfileGiftUpdates.putNext((self.account, self.peerId, reference, gift))
    }

    func updateUniqueGiftLocally(reference: StarGiftReference, gift: StarGift.UniqueGift, confirmed: Bool) {
        let matches: (ProfileGiftsContext.State.StarGift) -> Bool = { item in
            if item.reference == reference {
                return true
            }
            if case let .unique(uniqueGift) = item.gift, uniqueGift.id == gift.id {
                return true
            }
            return false
        }
        if let index = self.gifts.firstIndex(where: matches) {
            self.gifts[index] = self.gifts[index].withGift(.unique(gift))
        }
        if let index = self.filteredGifts.firstIndex(where: matches) {
            if confirmed, self.filter.contains(.onTonSale), !gift.isListedOnchain {
                self.filteredGifts.remove(at: index)
                self.filteredCount = self.filteredCount.map { max(Int32(self.filteredGifts.count), $0 - 1) }
            } else {
                self.filteredGifts[index] = self.filteredGifts[index].withGift(.unique(gift))
            }
        }
        if confirmed {
            if case .loading = self.dataState {
                self.confirmedGiftUpdatesDuringLoad[gift.id] = gift
            } else if case .loading = self.filteredDataState {
                self.confirmedGiftUpdatesDuringLoad[gift.id] = gift
            }
            let cacheId = giftsEntryId(peerId: self.peerId, collectionId: self.collectionId)
            _ = self.account.postbox.transaction { transaction in
                guard let cached = transaction.retrieveItemCacheEntry(id: cacheId)?.get(CachedProfileGifts.self),
                      let index = cached.gifts.firstIndex(where: matches) else { return }
                cached.gifts[index] = cached.gifts[index].withGift(.unique(gift))
                if let entry = CodableEntry(cached) {
                    transaction.putItemCacheEntry(id: cacheId, entry: entry)
                }
            }.startStandalone()
        }
        self.pushState()
    }
    
    func applyStarGiftResellPrice(reference: StarGiftReference, price: CurrencyAmount?, id: Int64?) {
        if let index = self.gifts.firstIndex(where: { gift in
            if gift.reference == reference {
                return true
            }
            switch gift.gift {
            case let .generic(gift):
                if gift.id == id {
                    return true
                }
            case let .unique(uniqueGift):
                if uniqueGift.id == id {
                    return true
                }
            }
            return false
        }) {
            if case let .unique(uniqueGift) = self.gifts[index].gift {
                let updatedUniqueGift = uniqueGift.withResellAmounts(price.flatMap { [$0] }).withResellForTonOnly(price?.currency == .ton)
                let updatedGift = self.gifts[index].withGift(.unique(updatedUniqueGift))
                self.gifts[index] = updatedGift
            }
        }
        
        if let index = self.filteredGifts.firstIndex(where: { gift in
            if gift.reference == reference {
                return true
            }
            switch gift.gift {
            case let .generic(gift):
                if gift.id == id {
                    return true
                }
            case let .unique(uniqueGift):
                if uniqueGift.id == id {
                    return true
                }
            }
            return false
        }) {
            if case let .unique(uniqueGift) = self.filteredGifts[index].gift {
                let updatedUniqueGift = uniqueGift.withResellAmounts(price.flatMap { [$0] }).withResellForTonOnly(price?.currency == .ton)
                let updatedGift = self.filteredGifts[index].withGift(.unique(updatedUniqueGift))
                self.filteredGifts[index] = updatedGift
            }
        }
        
        self.pushState()
    }
    
    func updateStarGiftResellPrice(reference: StarGiftReference, price: CurrencyAmount?, id: Int64?) -> Signal<Never, UpdateStarGiftPriceError> {
        return Signal { [weak self] subscriber in
            guard let self else {
                return EmptyDisposable
            }
            
            let signal = _internal_updateStarGiftResalePrice(account: self.account, reference: reference, price: price)
            let disposable = MetaDisposable()
            disposable.set(
                (signal
                |> deliverOn(self.queue)).startStrict(error: { error in
                    subscriber.putError(error)
                }, completed: {
                    self.applyStarGiftResellPrice(reference: reference, price: price, id: id)
                    
                    subscriber.putCompletion()
                })
            )
            return disposable
        }
    }
    
    func toggleStarGiftsNotifications(enabled: Bool) {
        self.actionDisposable.set(
            _internal_toggleStarGiftsNotifications(account: self.account, peerId: self.peerId, enabled: enabled).startStrict()
        )
        self.notificationsEnabled = enabled
        self.pushState()
    }
    
    func updateFilter(_ filter: ProfileGiftsContext.Filters) {
        guard self.filter != filter else {
            return
        }
        self.filter = filter
        self.filteredDataState = .ready(canLoadMore: true, nextOffset: nil)
        self.pushState()
        
        self.loadMore()
    }
    
    func updateSorting(_ sorting: ProfileGiftsContext.Sorting) {
        guard self.sorting != sorting else {
            return
        }
        self.sorting = sorting
        self.filteredDataState = .ready(canLoadMore: true, nextOffset: nil)
        self.pushState()
        
        self.loadMore()
    }
        
    private func pushState() {
        let useMainData = (self.filter == .All && self.sorting == .date) || self.filteredCount == nil
        
        let effectiveGifts = useMainData ? self.gifts : self.filteredGifts
        let effectiveCount = useMainData ? self.count : self.filteredCount
        let effectiveDataState = useMainData ? self.dataState : self.filteredDataState
        
        let state = ProfileGiftsContext.State(
            filter: self.filter,
            sorting: self.sorting,
            gifts: self.gifts,
            filteredGifts: effectiveGifts,
            count: effectiveCount,
            dataState: effectiveDataState,
            notificationsEnabled: self.notificationsEnabled
        )
        self._state = state
        self.stateValue.set(.single(state))
    }
}

public final class ProfileGiftsContext {
    public struct Filters: OptionSet {
        public var rawValue: Int32
        
        public init(rawValue: Int32) {
            self.rawValue = rawValue
        }
        
        public static let unlimited = Filters(rawValue: 1 << 0)
        public static let limitedUpgradable = Filters(rawValue: 1 << 1)
        public static let limitedNonUpgradable = Filters(rawValue: 1 << 2)
        public static let unique = Filters(rawValue: 1 << 3)
        public static let displayed = Filters(rawValue: 1 << 4)
        public static let hidden = Filters(rawValue: 1 << 5)
        public static let peerColor = Filters(rawValue: 1 << 6)
        /// Only gifts listed for TON on-chain (fixed sales included); not part of `All`, it narrows whatever else is set.
        public static let onTonSale = Filters(rawValue: 1 << 7)
        
        public static var All: Filters {
            return [.unlimited, .limitedUpgradable, .limitedNonUpgradable, .unique, .displayed, .hidden]
        }
    }
    
    public enum Sorting: Equatable {
        case date
        case value
    }
    
    public struct State: Equatable {
        public struct StarGift: Equatable, Codable {
            enum CodingKeys: String, CodingKey {
                case gift
                case reference
                case fromPeerId
                case date
                case text
                case entities
                case messageId
                case nameHidden
                case savedToProfile
                case pinnedToTop
                case convertStars
                case canUpgrade
                case canExportDate
                case upgradeStars
                case transferStars
                case giftAddress
                case canTransferDate
                case canResaleDate
                case collectionIds
                case prepaidUpgradeHash
                case upgradeSeparate
                case dropOriginalDetailsStars
                case number
                case isRefunded
                case canCraftAt
            }
            
            public let gift: TelegramCore.StarGift
            public let reference: StarGiftReference?
            public let fromPeer: EnginePeer?
            public let date: Int32
            public let text: String?
            public let entities: [MessageTextEntity]?
            public let nameHidden: Bool
            public let savedToProfile: Bool
            public let pinnedToTop: Bool
            public let convertStars: Int64?
            public let canUpgrade: Bool
            public let canExportDate: Int32?
            public let upgradeStars: Int64?
            public let transferStars: Int64?
            public let canTransferDate: Int32?
            public let canResaleDate: Int32?
            public let collectionIds: [Int32]?
            public let prepaidUpgradeHash: String?
            public let upgradeSeparate: Bool
            public let dropOriginalDetailsStars: Int64?
            public let number: Int32?
            public let isRefunded: Bool
            public let canCraftAt: Int32?
            
            fileprivate let _fromPeerId: EnginePeer.Id?
            
            public enum DecodingError: Error {
                case generic
            }
            
            public init (
                gift: TelegramCore.StarGift,
                reference: StarGiftReference?,
                fromPeer: EnginePeer?,
                date: Int32,
                text: String?,
                entities: [MessageTextEntity]?,
                nameHidden: Bool,
                savedToProfile: Bool,
                pinnedToTop: Bool,
                convertStars: Int64?,
                canUpgrade: Bool,
                canExportDate: Int32?,
                upgradeStars: Int64?,
                transferStars: Int64?,
                canTransferDate: Int32?,
                canResaleDate: Int32?,
                collectionIds: [Int32]?,
                prepaidUpgradeHash: String?,
                upgradeSeparate: Bool,
                dropOriginalDetailsStars: Int64?,
                number: Int32?,
                isRefunded: Bool,
                canCraftAt: Int32?
            ) {
                self.gift = gift
                self.reference = reference
                self.fromPeer = fromPeer
                self._fromPeerId = fromPeer?.id
                self.date = date
                self.text = text
                self.entities = entities
                self.nameHidden = nameHidden
                self.savedToProfile = savedToProfile
                self.pinnedToTop = pinnedToTop
                self.convertStars = convertStars
                self.canUpgrade = canUpgrade
                self.canExportDate = canExportDate
                self.upgradeStars = upgradeStars
                self.transferStars = transferStars
                self.canTransferDate = canTransferDate
                self.canResaleDate = canResaleDate
                self.collectionIds = collectionIds
                self.prepaidUpgradeHash = prepaidUpgradeHash
                self.upgradeSeparate = upgradeSeparate
                self.dropOriginalDetailsStars = dropOriginalDetailsStars
                self.number = number
                self.isRefunded = isRefunded
                self.canCraftAt = canCraftAt
            }
            
            public init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                
                self.gift = try container.decode(TelegramCore.StarGift.self, forKey: .gift)
                if let reference = try container.decodeIfPresent(StarGiftReference.self, forKey: .reference) {
                    self.reference = reference
                } else if let messageId = try container.decodeIfPresent(EngineMessage.Id.self, forKey: .messageId) {
                    self.reference = .message(messageId: messageId)
                } else {
                    self.reference = nil
                }
                self.fromPeer = nil
                self._fromPeerId = try container.decodeIfPresent(EnginePeer.Id.self, forKey: .fromPeerId)
                self.date = try container.decode(Int32.self, forKey: .date)
                self.text = try container.decodeIfPresent(String.self, forKey: .text)
                self.entities = try container.decodeIfPresent([MessageTextEntity].self, forKey: .entities)
                self.nameHidden = try container.decode(Bool.self, forKey: .nameHidden)
                self.savedToProfile = try container.decode(Bool.self, forKey: .savedToProfile)
                self.pinnedToTop = try container.decodeIfPresent(Bool.self, forKey: .pinnedToTop) ?? false
                self.convertStars = try container.decodeIfPresent(Int64.self, forKey: .convertStars)
                self.canUpgrade = try container.decode(Bool.self, forKey: .canUpgrade)
                self.canExportDate = try container.decodeIfPresent(Int32.self, forKey: .canExportDate)
                self.upgradeStars = try container.decodeIfPresent(Int64.self, forKey: .upgradeStars)
                self.transferStars = try container.decodeIfPresent(Int64.self, forKey: .transferStars)
                self.canTransferDate = try container.decodeIfPresent(Int32.self, forKey: .canTransferDate)
                self.canResaleDate = try container.decodeIfPresent(Int32.self, forKey: .canResaleDate)
                self.collectionIds = try container.decodeIfPresent([Int32].self, forKey: .collectionIds)
                self.prepaidUpgradeHash = try container.decodeIfPresent(String.self, forKey: .prepaidUpgradeHash)
                self.upgradeSeparate = try container.decodeIfPresent(Bool.self, forKey: .upgradeSeparate) ?? false
                self.dropOriginalDetailsStars = try container.decodeIfPresent(Int64.self, forKey: .dropOriginalDetailsStars)
                self.number = try container.decodeIfPresent(Int32.self, forKey: .number)
                self.isRefunded = try container.decodeIfPresent(Bool.self, forKey: .isRefunded) ?? false
                self.canCraftAt = try container.decodeIfPresent(Int32.self, forKey: .canCraftAt)
            }
            
            public func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                
                try container.encode(self.gift, forKey: .gift)
                try container.encodeIfPresent(self.reference, forKey: .reference)
                try container.encodeIfPresent(self.fromPeer?.id, forKey: .fromPeerId)
                try container.encode(self.date, forKey: .date)
                try container.encodeIfPresent(self.text, forKey: .text)
                try container.encodeIfPresent(self.entities, forKey: .entities)
                try container.encode(self.nameHidden, forKey: .nameHidden)
                try container.encode(self.savedToProfile, forKey: .savedToProfile)
                try container.encode(self.pinnedToTop, forKey: .pinnedToTop)
                try container.encodeIfPresent(self.convertStars, forKey: .convertStars)
                try container.encode(self.canUpgrade, forKey: .canUpgrade)
                try container.encodeIfPresent(self.canExportDate, forKey: .canExportDate)
                try container.encodeIfPresent(self.upgradeStars, forKey: .upgradeStars)
                try container.encodeIfPresent(self.transferStars, forKey: .transferStars)
                try container.encodeIfPresent(self.canTransferDate, forKey: .canTransferDate)
                try container.encodeIfPresent(self.canResaleDate, forKey: .canResaleDate)
                try container.encodeIfPresent(self.collectionIds, forKey: .collectionIds)
                try container.encodeIfPresent(self.prepaidUpgradeHash, forKey: .prepaidUpgradeHash)
                try container.encode(self.upgradeSeparate, forKey: .upgradeSeparate)
                try container.encodeIfPresent(self.dropOriginalDetailsStars, forKey: .dropOriginalDetailsStars)
                try container.encodeIfPresent(self.number, forKey: .number)
                try container.encode(self.isRefunded, forKey: .isRefunded)
                try container.encodeIfPresent(self.canCraftAt, forKey: .canCraftAt)
            }
            
            public func withGift(_ gift: TelegramCore.StarGift) -> StarGift {
                return StarGift(
                    gift: gift,
                    reference: self.reference,
                    fromPeer: self.fromPeer,
                    date: self.date,
                    text: self.text,
                    entities: self.entities,
                    nameHidden: self.nameHidden,
                    savedToProfile: self.savedToProfile,
                    pinnedToTop: self.pinnedToTop,
                    convertStars: self.convertStars,
                    canUpgrade: self.canUpgrade,
                    canExportDate: self.canExportDate,
                    upgradeStars: self.upgradeStars,
                    transferStars: self.transferStars,
                    canTransferDate: self.canTransferDate,
                    canResaleDate: self.canResaleDate,
                    collectionIds: self.collectionIds,
                    prepaidUpgradeHash: self.prepaidUpgradeHash,
                    upgradeSeparate: self.upgradeSeparate,
                    dropOriginalDetailsStars: self.dropOriginalDetailsStars,
                    number: self.number,
                    isRefunded: self.isRefunded,
                    canCraftAt: self.canCraftAt
                )
            }
            
            public func withSavedToProfile(_ savedToProfile: Bool) -> StarGift {
                return StarGift(
                    gift: self.gift,
                    reference: self.reference,
                    fromPeer: self.fromPeer,
                    date: self.date,
                    text: self.text,
                    entities: self.entities,
                    nameHidden: self.nameHidden,
                    savedToProfile: savedToProfile,
                    pinnedToTop: self.pinnedToTop,
                    convertStars: self.convertStars,
                    canUpgrade: self.canUpgrade,
                    canExportDate: self.canExportDate,
                    upgradeStars: self.upgradeStars,
                    transferStars: self.transferStars,
                    canTransferDate: self.canTransferDate,
                    canResaleDate: self.canResaleDate,
                    collectionIds: self.collectionIds,
                    prepaidUpgradeHash: self.prepaidUpgradeHash,
                    upgradeSeparate: self.upgradeSeparate,
                    dropOriginalDetailsStars: self.dropOriginalDetailsStars,
                    number: self.number,
                    isRefunded: self.isRefunded,
                    canCraftAt: self.canCraftAt
                )
            }
            
            public func withPinnedToTop(_ pinnedToTop: Bool) -> StarGift {
                return StarGift(
                    gift: self.gift,
                    reference: self.reference,
                    fromPeer: self.fromPeer,
                    date: self.date,
                    text: self.text,
                    entities: self.entities,
                    nameHidden: self.nameHidden,
                    savedToProfile: self.savedToProfile,
                    pinnedToTop: pinnedToTop,
                    convertStars: self.convertStars,
                    canUpgrade: self.canUpgrade,
                    canExportDate: self.canExportDate,
                    upgradeStars: self.upgradeStars,
                    transferStars: self.transferStars,
                    canTransferDate: self.canTransferDate,
                    canResaleDate: self.canResaleDate,
                    collectionIds: self.collectionIds,
                    prepaidUpgradeHash: self.prepaidUpgradeHash,
                    upgradeSeparate: self.upgradeSeparate,
                    dropOriginalDetailsStars: self.dropOriginalDetailsStars,
                    number: self.number,
                    isRefunded: self.isRefunded,
                    canCraftAt: self.canCraftAt
                )
            }
            fileprivate func withFromPeer(_ fromPeer: EnginePeer?) -> StarGift {
                return StarGift(
                    gift: self.gift,
                    reference: self.reference,
                    fromPeer: fromPeer,
                    date: self.date,
                    text: self.text,
                    entities: self.entities,
                    nameHidden: self.nameHidden,
                    savedToProfile: self.savedToProfile,
                    pinnedToTop: self.pinnedToTop,
                    convertStars: self.convertStars,
                    canUpgrade: self.canUpgrade,
                    canExportDate: self.canExportDate,
                    upgradeStars: self.upgradeStars,
                    transferStars: self.transferStars,
                    canTransferDate: self.canTransferDate,
                    canResaleDate: self.canResaleDate,
                    collectionIds: self.collectionIds,
                    prepaidUpgradeHash: self.prepaidUpgradeHash,
                    upgradeSeparate: self.upgradeSeparate,
                    dropOriginalDetailsStars: self.dropOriginalDetailsStars,
                    number: self.number,
                    isRefunded: self.isRefunded,
                    canCraftAt: self.canCraftAt
                )
            }
            
            public func withCollectionIds(_ collectionIds: [Int32]?) -> StarGift {
                return StarGift(
                    gift: self.gift,
                    reference: self.reference,
                    fromPeer: self.fromPeer,
                    date: self.date,
                    text: self.text,
                    entities: self.entities,
                    nameHidden: self.nameHidden,
                    savedToProfile: self.savedToProfile,
                    pinnedToTop: self.pinnedToTop,
                    convertStars: self.convertStars,
                    canUpgrade: self.canUpgrade,
                    canExportDate: self.canExportDate,
                    upgradeStars: self.upgradeStars,
                    transferStars: self.transferStars,
                    canTransferDate: self.canTransferDate,
                    canResaleDate: self.canResaleDate,
                    collectionIds: collectionIds,
                    prepaidUpgradeHash: self.prepaidUpgradeHash,
                    upgradeSeparate: self.upgradeSeparate,
                    dropOriginalDetailsStars: self.dropOriginalDetailsStars,
                    number: self.number,
                    isRefunded: self.isRefunded,
                    canCraftAt: self.canCraftAt
                )
            }
        }
        
        public enum DataState: Equatable {
            case loading
            case ready(canLoadMore: Bool, nextOffset: String?)
        }
        
        public var filter: Filters
        public var sorting: Sorting
        public var gifts: [ProfileGiftsContext.State.StarGift]
        public var filteredGifts: [ProfileGiftsContext.State.StarGift]
        public var count: Int32?
        public var dataState: ProfileGiftsContext.State.DataState
        public var notificationsEnabled: Bool?
    }
    
    private let queue: Queue = .mainQueue()
    private let impl: QueueLocalObject<ProfileGiftsContextImpl>
    
    public var state: Signal<ProfileGiftsContext.State, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            
            self.impl.with { impl in
                disposable.set(impl.state.start(next: { value in
                    subscriber.putNext(value)
                }))
            }
            
            return disposable
        }
    }
    
    public let peerId: EnginePeer.Id
    public let collectionId: Int32?
    
    public init(
        account: Account,
        peerId: EnginePeer.Id,
        collectionId: Int32? = nil,
        sorting: ProfileGiftsContext.Sorting = .date,
        filter: ProfileGiftsContext.Filters = .All,
        limit: Int32 = 36
    ) {
        self.peerId = peerId
        self.collectionId = collectionId
        
        let queue = self.queue
        self.impl = QueueLocalObject(queue: queue, generate: {
            return ProfileGiftsContextImpl(queue: queue, account: account, peerId: peerId, collectionId: collectionId, sorting: sorting, filter: filter, limit: limit)
        })
    }
    
    public func loadMore() {
        self.impl.with { impl in
            impl.loadMore()
        }
    }
    
    public func reload() {
        self.impl.with { impl in
            impl.reload()
        }
    }
    
    public func updateStarGiftAddedToProfile(reference: StarGiftReference, added: Bool) {
        self.impl.with { impl in
            impl.updateStarGiftAddedToProfile(reference: reference, added: added)
        }
    }
    
    public func updateStarGiftPinnedToTop(reference: StarGiftReference, pinnedToTop: Bool) {
        self.impl.with { impl in
            impl.updateStarGiftPinnedToTop(reference: reference, pinnedToTop: pinnedToTop)
        }
    }
    
    public func updatePinnedToTopStarGifts(references: [StarGiftReference]) {
        self.impl.with { impl in
            impl.updatePinnedToTopStarGifts(references: references)
        }
    }
    
    public func dropOriginalDetails(reference: StarGiftReference) -> Signal<Never, DropStarGiftOriginalDetailsError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.dropOriginalDetails(reference: reference).start(error: { error in
                    subscriber.putError(error)
                }, completed: {
                    subscriber.putCompletion()
                }))
            }
            return disposable
        }
    }
    
    public func convertStarGift(reference: StarGiftReference) {
        self.impl.with { impl in
            impl.convertStarGift(reference: reference)
        }
    }
    
    public func deleteStarGift(reference: StarGiftReference) {
        self.impl.with { impl in
            impl.deleteStarGift(reference: reference)
        }
    }
    
    public func buyStarGift(slug: String, peerId: EnginePeer.Id, price: CurrencyAmount? = nil, hideName: Bool = true, text: String? = nil, entities: [MessageTextEntity]? = nil) -> Signal<Never, BuyStarGiftError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.buyStarGift(slug: slug, peerId: peerId, price: price, hideName: hideName, text: text, entities: entities).start(error: { error in
                    subscriber.putError(error)
                }, completed: {
                    subscriber.putCompletion()
                }))
            }
            return disposable
        }
    }
    
    public func removeStarGift(gift: TelegramCore.StarGift) {
        self.impl.with { impl in
            impl.removeStarGift(gift: gift)
        }
    }
    
    public func insertStarGifts(gifts: [ProfileGiftsContext.State.StarGift], afterPinned: Bool = false) {
        self.impl.with { impl in
            impl.insertStarGifts(gifts: gifts, afterPinned: afterPinned)
        }
    }
    
    public func removeStarGifts(references: [StarGiftReference]) {
        self.impl.with { impl in
            impl.removeStarGifts(references: references)
        }
    }
    
    public func reorderStarGifts(references: [StarGiftReference]) {
        self.impl.with { impl in
            impl.reorderStarGifts(references: references)
        }
    }

    public func transferStarGift(prepaid: Bool, reference: StarGiftReference, peerId: EnginePeer.Id) -> Signal<Never, TransferStarGiftError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.transferStarGift(prepaid: prepaid, reference: reference, peerId: peerId).start(error: { error in
                    subscriber.putError(error)
                }, completed: {
                    subscriber.putCompletion()
                }))
            }
            return disposable
        }
    }

    public func withdrawStarGift(reference: StarGiftReference, keepOnProfile: Bool, password: String?) -> Signal<Never, WithdrawStarGiftError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.withdrawStarGift(reference: reference, keepOnProfile: keepOnProfile, password: password).start(error: { error in
                    subscriber.putError(error)
                }, completed: {
                    subscriber.putCompletion()
                }))
            }
            return disposable
        }
    }

    public func upgradeStarGift(formId: Int64?, reference: StarGiftReference, keepOriginalInfo: Bool) -> Signal<ProfileGiftsContext.State.StarGift, UpgradeStarGiftError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.upgradeStarGift(formId: formId, reference: reference, keepOriginalInfo: keepOriginalInfo).start(next: { value in
                    subscriber.putNext(value)
                }, error: { error in
                    subscriber.putError(error)
                }, completed: {
                    subscriber.putCompletion()
                }))
            }
            return disposable
        }
    }
    
    /// Replaces a gift in the profile. A confirmed update also reconciles other open contexts for the profile,
    /// its profile cache, and in-flight responses that predate the update.
    public func updateUniqueGiftLocally(reference: StarGiftReference, gift: StarGift.UniqueGift, confirmed: Bool = false) {
        self.impl.with { impl in
            if confirmed {
                impl.confirmUniqueGiftLocally(reference: reference, gift: gift)
            } else {
                impl.updateUniqueGiftLocally(reference: reference, gift: gift, confirmed: false)
            }
        }
    }
    
    public func updateStarGiftResellPrice(reference: StarGiftReference, price: CurrencyAmount?, id: Int64? = nil) -> Signal<Never, UpdateStarGiftPriceError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.updateStarGiftResellPrice(reference: reference, price: price, id: id).start(error: { error in
                    subscriber.putError(error)
                }, completed: {
                    subscriber.putCompletion()
                }))
            }
            return disposable
        }
    }
    
    public func toggleStarGiftsNotifications(enabled: Bool) {
        self.impl.with { impl in
            impl.toggleStarGiftsNotifications(enabled: enabled)
        }
    }
    
    public func updateFilter(_ filter: ProfileGiftsContext.Filters) {
        self.impl.with { impl in
            impl.updateFilter(filter)
        }
    }
    
    public func updateSorting(_ sorting: ProfileGiftsContext.Sorting) {
        self.impl.with { impl in
            impl.updateSorting(sorting)
        }
    }
    
    public var currentState: ProfileGiftsContext.State? {
        var state: ProfileGiftsContext.State?
        self.impl.syncWith { impl in
            state = impl._state
        }
        return state
    }
}

// MARK: - CraftGiftsContext

private final class CraftGiftsContextImpl {
    private let queue: Queue
    private let account: Account
    private let giftId: Int64

    private let disposable = MetaDisposable()
    private let craftDisposable = MetaDisposable()
    private var limit: Int32

    private var gifts: [ProfileGiftsContext.State.StarGift] = []
    private var count: Int32 = 0
    private var dataState: ProfileGiftsContext.State.DataState = .ready(canLoadMore: true, nextOffset: nil)

    var _state: CraftGiftsContext.State?
    private let stateValue = Promise<CraftGiftsContext.State>()
    var state: Signal<CraftGiftsContext.State, NoError> {
        return self.stateValue.get()
    }

    init(
        queue: Queue,
        account: Account,
        giftId: Int64,
        limit: Int32
    ) {
        self.queue = queue
        self.account = account
        self.giftId = giftId
        self.limit = limit

        self.loadMore()
    }

    deinit {
        self.disposable.dispose()
        self.craftDisposable.dispose()
    }

    func craft(references: [StarGiftReference]) -> Signal<ProfileGiftsContext.State.StarGift, CraftStarGiftError> {
        return _internal_craftStarGift(account: self.account, references: references)
    }

    func removeGifts(references: [StarGiftReference]) {
        let referencesSet = Set(references)
        self.gifts.removeAll { gift in
            guard let ref = gift.reference else { return false }
            return referencesSet.contains(ref)
        }
        self.count = max(0, self.count - Int32(references.count))
        self.pushState()
    }

    func reload() {
        self.gifts = []
        self.dataState = .ready(canLoadMore: true, nextOffset: nil)
        self.loadMore()
    }

    func loadMore() {
        let giftId = self.giftId
        let accountPeerId = self.account.peerId
        let network = self.account.network
        let postbox = self.account.postbox
        let limit = self.limit

        guard case let .ready(true, initialNextOffset) = self.dataState else {
            return
        }

        self.dataState = .loading
        self.pushState()

        let signal: Signal<([ProfileGiftsContext.State.StarGift], Int32, String?), NoError> = network.request(Api.functions.payments.getCraftStarGifts(giftId: giftId, offset: initialNextOffset ?? "", limit: limit))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Api.payments.SavedStarGifts?, NoError> in
            return .single(nil)
        }
        |> mapToSignal { result -> Signal<([ProfileGiftsContext.State.StarGift], Int32, String?), NoError> in
            guard let result else {
                return .single(([], 0, nil))
            }
            return postbox.transaction { transaction -> ([ProfileGiftsContext.State.StarGift], Int32, String?) in
                switch result {
                case let .savedStarGifts(savedStarGiftsData):
                    let (_, count, _, apiGifts, nextOffset, chats, users) = (savedStarGiftsData.flags, savedStarGiftsData.count, savedStarGiftsData.chatNotificationsEnabled, savedStarGiftsData.gifts, savedStarGiftsData.nextOffset, savedStarGiftsData.chats, savedStarGiftsData.users)
                    let parsedPeers = AccumulatedPeers(transaction: transaction, chats: chats, users: users)
                    updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: parsedPeers)

                    let gifts = apiGifts.compactMap { ProfileGiftsContext.State.StarGift(apiSavedStarGift: $0, peerId: accountPeerId, transaction: transaction) }
                    return (gifts, count, nextOffset)
                }
            }
        }

        self.disposable.set((signal
        |> deliverOn(self.queue)).start(next: { [weak self] (gifts, count, nextOffset) in
            guard let self else {
                return
            }
            if initialNextOffset == nil {
                self.gifts = gifts
            } else {
                self.gifts.append(contentsOf: gifts)
            }

            let updatedCount = max(Int32(self.gifts.count), count)
            self.count = updatedCount
            self.dataState = .ready(canLoadMore: count != 0 && updatedCount > self.gifts.count && nextOffset != nil, nextOffset: nextOffset)

            self.pushState()
        }))
    }

    private func pushState() {
        let state = CraftGiftsContext.State(
            gifts: self.gifts,
            count: self.count,
            dataState: self.dataState
        )
        self._state = state
        self.stateValue.set(.single(state))
    }
}

public final class CraftGiftsContext {
    public struct State: Equatable {
        public var gifts: [ProfileGiftsContext.State.StarGift]
        public var count: Int32
        public var dataState: ProfileGiftsContext.State.DataState
    }

    private let queue: Queue = .mainQueue()
    private let impl: QueueLocalObject<CraftGiftsContextImpl>

    public var state: Signal<CraftGiftsContext.State, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.state.start(next: { value in
                    subscriber.putNext(value)
                }))
            }

            return disposable
        }
    }

    public let giftId: Int64

    public init(
        account: Account,
        giftId: Int64,
        limit: Int32 = 36
    ) {
        self.giftId = giftId

        let queue = self.queue
        self.impl = QueueLocalObject(queue: queue, generate: {
            return CraftGiftsContextImpl(queue: queue, account: account, giftId: giftId, limit: limit)
        })
    }

    public func loadMore() {
        self.impl.with { impl in
            impl.loadMore()
        }
    }

    public func reload() {
        self.impl.with { impl in
            impl.reload()
        }
    }
    
    public func removeGifts(references: [StarGiftReference]) {
        self.impl.with { impl in
            impl.removeGifts(references: references)
        }
    }

    public func craft(references: [StarGiftReference]) -> Signal<ProfileGiftsContext.State.StarGift, CraftStarGiftError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.craft(references: references).start(next: { value in
                    subscriber.putNext(value)
                }, error: { error in
                    subscriber.putError(error)
                }, completed: {
                    subscriber.putCompletion()
                }))
            }
            return disposable
        }
    }

    public var currentState: CraftGiftsContext.State? {
        var state: CraftGiftsContext.State?
        self.impl.syncWith { impl in
            state = impl._state
        }
        return state
    }
}

public enum CraftStarGiftError {
    case generic
    case tooEarly(Int32)
    case craftFailed
    case unavailable
}

func _internal_craftStarGift(account: Account, references: [StarGiftReference]) -> Signal<ProfileGiftsContext.State.StarGift, CraftStarGiftError> {
    return account.postbox.transaction { transaction -> [Api.InputSavedStarGift] in
        return references.compactMap { $0.apiStarGiftReference(transaction: transaction) }
    }
    |> castError(CraftStarGiftError.self)
    |> mapToSignal { starGifts -> Signal<ProfileGiftsContext.State.StarGift, CraftStarGiftError> in
        guard !starGifts.isEmpty else {
            return .fail(.generic)
        }
        return account.network.request(Api.functions.payments.craftStarGift(stargift: starGifts))
        |> mapError { error -> CraftStarGiftError in
            if error.errorDescription.hasPrefix("STARGIFT_CRAFT_TOO_EARLY_") {
                let timeout = String(error.errorDescription[error.errorDescription.index(error.errorDescription.startIndex, offsetBy: "STARGIFT_CRAFT_TOO_EARLY_".count)...])
                if let value = Int32(timeout) {
                    return .tooEarly(value)
                }
            } else if error.errorDescription == "STARGIFT_CRAFT_UNAVAILABLE" {
                return .unavailable
            }
            return .generic
        }
        |> mapToSignal { updates -> Signal<ProfileGiftsContext.State.StarGift, CraftStarGiftError> in
            account.stateManager.addUpdates(updates)
            for update in updates.allUpdates {
                switch update {
                case let .updateNewMessage(updateNewMessageData):
                    let message = updateNewMessageData.message
                    if let message = StoreMessage(apiMessage: message, accountPeerId: account.peerId, peerIsForum: false) {
                        for media in message.media {
                            if let action = media as? TelegramMediaAction, case let .starGiftUnique(gift, _, _, savedToProfile, canExportDate, transferStars, _, _, peerId, _, savedId, _, canTransferDate, canResaleDate, dropOriginalDetailsStars, _, _, canCraftAt, _, text, entities, nameHidden) = action.action, case let .Id(messageId) = message.id {
                                let reference: StarGiftReference
                                if let peerId, let savedId {
                                    reference = .peer(peerId: peerId, id: savedId)
                                } else {
                                    reference = .message(messageId: messageId)
                                }
                                return .single(ProfileGiftsContext.State.StarGift(
                                    gift: gift,
                                    reference: reference,
                                    fromPeer: nil,
                                    date: message.timestamp,
                                    text: text,
                                    entities: entities,
                                    nameHidden: nameHidden,
                                    savedToProfile: savedToProfile,
                                    pinnedToTop: false,
                                    convertStars: nil,
                                    canUpgrade: false,
                                    canExportDate: canExportDate,
                                    upgradeStars: nil,
                                    transferStars: transferStars,
                                    canTransferDate: canTransferDate,
                                    canResaleDate: canResaleDate,
                                    collectionIds: nil,
                                    prepaidUpgradeHash: nil,
                                    upgradeSeparate: false,
                                    dropOriginalDetailsStars: dropOriginalDetailsStars,
                                    number: nil,
                                    isRefunded: false,
                                    canCraftAt: canCraftAt
                                ))
                            }
                        }
                    }
                default:
                    break
                }
            }
            return .fail(.craftFailed)
        }
    }
}

extension ProfileGiftsContext.State.StarGift {
    init?(apiSavedStarGift: Api.SavedStarGift, peerId: EnginePeer.Id, transaction: Transaction) {
        switch apiSavedStarGift {
        case let .savedStarGift(savedStarGiftData):
            let (flags, fromId, date, apiGift, message, msgId, savedId, convertStars, upgradeStars, canExportDate, transferStars, canTransferAt, canResaleAt, collectionIds, prepaidUpgradeHash, dropOriginalDetailsStars, number, canCraftAt) = (savedStarGiftData.flags, savedStarGiftData.fromId, savedStarGiftData.date, savedStarGiftData.gift, savedStarGiftData.message, savedStarGiftData.msgId, savedStarGiftData.savedId, savedStarGiftData.convertStars, savedStarGiftData.upgradeStars, savedStarGiftData.canExportAt, savedStarGiftData.transferStars, savedStarGiftData.canTransferAt, savedStarGiftData.canResellAt, savedStarGiftData.collectionId, savedStarGiftData.prepaidUpgradeHash, savedStarGiftData.dropOriginalDetailsStars, savedStarGiftData.giftNum, savedStarGiftData.canCraftAt)
            guard let gift = StarGift(apiStarGift: apiGift) else {
                return nil
            }
            self.gift = gift
            if let fromPeerId = fromId?.peerId {
                self.fromPeer = transaction.getPeer(fromPeerId).flatMap(EnginePeer.init)
            } else {
                self.fromPeer = nil
            }
            self._fromPeerId = self.fromPeer?.id
            self.date = date

            if let message {
                switch message {
                case let .textWithEntities(textWithEntitiesData):
                    let (text, entities) = (textWithEntitiesData.text, textWithEntitiesData.entities)
                    self.text = text
                    self.entities = messageTextEntitiesFromApiEntities(entities)
                }
            } else {
                self.text = nil
                self.entities = nil
            }
            if let savedId {
                self.reference = .peer(peerId: peerId, id: savedId)
            } else if let msgId {
                if let fromPeer = self.fromPeer {
                    self.reference = .message(messageId: EngineMessage.Id(peerId: fromPeer.id, namespace: Namespaces.Message.Cloud, id: msgId))
                } else if case .unique = gift {
                    self.reference = .message(messageId: EngineMessage.Id(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(0)), namespace: Namespaces.Message.Cloud, id: msgId))
                } else {
                    self.reference = nil
                }
            } else {
                self.reference = nil
            }
            self.nameHidden = (flags & (1 << 0)) != 0
            self.savedToProfile = (flags & (1 << 5)) == 0
            self.pinnedToTop = (flags & (1 << 12)) != 0
            self.convertStars = convertStars
            self.canUpgrade = (flags & (1 << 10)) != 0
            self.canExportDate = canExportDate
            self.upgradeStars = upgradeStars
            self.transferStars = transferStars
            self.canTransferDate = canTransferAt
            self.canResaleDate = canResaleAt
            self.collectionIds = collectionIds
            self.prepaidUpgradeHash = prepaidUpgradeHash
            self.upgradeSeparate = (flags & (1 << 17)) != 0
            self.dropOriginalDetailsStars = dropOriginalDetailsStars
            self.number = number
            self.isRefunded = (flags & (1 << 9)) != 0
            self.canCraftAt = canCraftAt
        }
    }
}

extension StarGift.UniqueGift.Attribute {
    init?(apiAttribute: Api.StarGiftAttribute) {
        func parseRarity(_ apiRarity: Api.StarGiftAttributeRarity) -> Rarity {
            switch apiRarity {
            case let .starGiftAttributeRarity(starGiftAttributeRarityData):
                let permille = starGiftAttributeRarityData.permille
                return .permille(permille)
            case .starGiftAttributeRarityRare:
                return .rare
            case .starGiftAttributeRarityEpic:
                return .epic
            case .starGiftAttributeRarityLegendary:
                return .legendary
            case .starGiftAttributeRarityUncommon:
                return .uncommon
            }
        }

        switch apiAttribute {
        case let .starGiftAttributeModel(starGiftAttributeModelData):
            let (flags, name, document, rarity) = (starGiftAttributeModelData.flags, starGiftAttributeModelData.name, starGiftAttributeModelData.document, starGiftAttributeModelData.rarity)
            guard let file = telegramMediaFileFromApiDocument(document, altDocuments: nil) else {
                return nil
            }
            let crafted = (flags & (1 << 0)) != 0
            self = .model(name: name, file: file, rarity: parseRarity(rarity), crafted: crafted)
        case let .starGiftAttributePattern(starGiftAttributePatternData):
            let (name, document, rarity) = (starGiftAttributePatternData.name, starGiftAttributePatternData.document, starGiftAttributePatternData.rarity)
            guard let file = telegramMediaFileFromApiDocument(document, altDocuments: nil) else {
                return nil
            }
            self = .pattern(name: name, file: file, rarity: parseRarity(rarity))
        case let .starGiftAttributeBackdrop(starGiftAttributeBackdropData):
            let (name, id, centerColor, edgeColor, patternColor, textColor, rarity) = (starGiftAttributeBackdropData.name, starGiftAttributeBackdropData.backdropId, starGiftAttributeBackdropData.centerColor, starGiftAttributeBackdropData.edgeColor, starGiftAttributeBackdropData.patternColor, starGiftAttributeBackdropData.textColor, starGiftAttributeBackdropData.rarity)
            self = .backdrop(name: name, id: id, innerColor: centerColor, outerColor: edgeColor, patternColor: patternColor, textColor: textColor, rarity: parseRarity(rarity))
        case let .starGiftAttributeOriginalDetails(starGiftAttributeOriginalDetailsData):
            let (_, sender, recipient, date, message) = (starGiftAttributeOriginalDetailsData.flags, starGiftAttributeOriginalDetailsData.senderId, starGiftAttributeOriginalDetailsData.recipientId, starGiftAttributeOriginalDetailsData.date, starGiftAttributeOriginalDetailsData.message)
            var text: String?
            var entities: [MessageTextEntity]?
            if case let .textWithEntities(textWithEntitiesData) = message {
                text = textWithEntitiesData.text
                entities = messageTextEntitiesFromApiEntities(textWithEntitiesData.entities)
            }
            self = .originalInfo(senderPeerId: sender?.peerId, recipientPeerId: recipient.peerId, date: date, text: text, entities: entities)
        }
    }
}

public enum GetUniqueStarGiftError {
    case generic
    case invalidSlug
    case alreadyBurned
}

private func cachedUniqueStarGiftEntryId(slug: String) -> ItemCacheEntryId {
    return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedUniqueStarGifts, key: ValueBoxKey(slug))
}

func _internal_cachedUniqueStarGift(account: Account, slug: String) -> Signal<StarGift.UniqueGift?, NoError> {
    return account.postbox.transaction { transaction -> StarGift.UniqueGift? in
        guard case let .unique(gift) = transaction.retrieveItemCacheEntry(id: cachedUniqueStarGiftEntryId(slug: slug))?.get(StarGift.self) else {
            return nil
        }
        return gift
    }
}

/// One page of the gifts under the market's filters that are not on sale.
public struct UnlistedStarGiftsPage: Equatable {
    public let gifts: [StarGift.UniqueGift]
    public let count: Int32
    /// Empty or nil: the last page.
    public let nextOffset: String?
}

/// `offerable` picks the gifts the user can make an offer on; without it, the ones they cannot.
func _internal_getUnlistedStarGifts(account: Account, giftIds: [Int64], attributes: [ResaleGiftsContext.Attribute], offerable: Bool, offset: String, limit: Int32) -> Signal<UnlistedStarGiftsPage?, NoError> {
    var flags: Int32 = 0
    if offerable {
        flags |= (1 << 0)
    }
    var apiAttributes: [Api.StarGiftAttributeId]?
    if !attributes.isEmpty {
        flags |= (1 << 1)
        apiAttributes = attributes.map {
            switch $0 {
            case let .model(id):
                return .starGiftAttributeIdModel(.init(documentId: id))
            case let .pattern(id):
                return .starGiftAttributeIdPattern(.init(documentId: id))
            case let .backdrop(id):
                return .starGiftAttributeIdBackdrop(.init(backdropId: id))
            }
        }
    }
    return account.network.request(Api.functions.payments.getUnlistedStarGifts(flags: flags, giftIds: giftIds, attributes: apiAttributes, giftNum: nil, offset: offset, limit: limit))
    |> map(Optional.init)
    |> `catch` { error -> Signal<Api.payments.UnlistedStarGifts?, NoError> in
        Logger.shared.log("UnlistedStarGifts", "giftIds=\(giftIds.count) offerable=\(offerable) -> error=\(error.errorDescription ?? "")")
        return .single(nil)
    }
    |> mapToSignal { result -> Signal<UnlistedStarGiftsPage?, NoError> in
        guard let result else {
            return .single(nil)
        }
        switch result {
        case let .unlistedStarGifts(data):
            return account.postbox.transaction { transaction -> UnlistedStarGiftsPage? in
                let parsedPeers = AccumulatedPeers(transaction: transaction, chats: data.chats, users: data.users)
                updatePeers(transaction: transaction, accountPeerId: account.peerId, peers: parsedPeers)
                let gifts: [StarGift.UniqueGift] = data.gifts.compactMap { gift in
                    if case let .unique(uniqueGift) = StarGift(apiStarGift: gift) {
                        return uniqueGift
                    }
                    return nil
                }
                return UnlistedStarGiftsPage(gifts: gifts, count: data.count, nextOffset: data.nextOffset)
            }
        }
    }
}

func _internal_getUniqueStarGift(account: Account, slug: String) -> Signal<StarGift.UniqueGift, GetUniqueStarGiftError> {
    return account.network.request(Api.functions.payments.getUniqueStarGift(slug: slug))
    |> mapError { error -> GetUniqueStarGiftError in
        if error.errorDescription == "STARGIFT_ALREADY_BURNED" {
            return .alreadyBurned
        } else if error.errorDescription == "STARGIFT_SLUG_INVALID" {
            return .invalidSlug
        }
        return .generic
    }
    |> mapToSignal { result -> Signal<StarGift.UniqueGift, GetUniqueStarGiftError> in
        switch result {
        case let .uniqueStarGift(uniqueStarGiftData):
            let (gift, chats, users) = (uniqueStarGiftData.gift, uniqueStarGiftData.chats, uniqueStarGiftData.users)
            return account.postbox.transaction { transaction -> Signal<StarGift.UniqueGift, GetUniqueStarGiftError> in
                let parsedPeers = AccumulatedPeers(chats: chats, users: users)
                updatePeers(transaction: transaction, accountPeerId: account.peerId, peers: parsedPeers)
                guard case let .unique(uniqueGift) = StarGift(apiStarGift: gift) else {
                    return .fail(.invalidSlug)
                }
                if let entry = CodableEntry(StarGift.unique(uniqueGift)) {
                    transaction.putItemCacheEntry(id: cachedUniqueStarGiftEntryId(slug: slug), entry: entry)
                }
                return .single(uniqueGift)
            }
            |> castError(GetUniqueStarGiftError.self)
            |> switchToLatest
        }
    }
}

func _internal_getUniqueStarGiftValueInfo(account: Account, slug: String) -> Signal<StarGift.UniqueGift.ValueInfo?, NoError> {
    return account.network.request(Api.functions.payments.getUniqueStarGiftValueInfo(slug: slug))
    |> map(Optional.init)
    |> `catch` { _ -> Signal<Api.payments.UniqueStarGiftValueInfo?, NoError> in
        return .single(nil)
    }
    |> map { result -> StarGift.UniqueGift.ValueInfo? in
        if let result {
            switch result {
            case let .uniqueStarGiftValueInfo(uniqueStarGiftValueInfoData):
                let (flags, currency, value, initialSaleDate, initialSaleStars, initialSalePrice, lastSaleDate, lastSalePrice, floorPrice, averagePrice, listedCount, fragmentListedCount, fragmentListedUrl) = (uniqueStarGiftValueInfoData.flags, uniqueStarGiftValueInfoData.currency, uniqueStarGiftValueInfoData.value, uniqueStarGiftValueInfoData.initialSaleDate, uniqueStarGiftValueInfoData.initialSaleStars, uniqueStarGiftValueInfoData.initialSalePrice, uniqueStarGiftValueInfoData.lastSaleDate, uniqueStarGiftValueInfoData.lastSalePrice, uniqueStarGiftValueInfoData.floorPrice, uniqueStarGiftValueInfoData.averagePrice, uniqueStarGiftValueInfoData.listedCount, uniqueStarGiftValueInfoData.fragmentListedCount, uniqueStarGiftValueInfoData.fragmentListedUrl)
                return StarGift.UniqueGift.ValueInfo(
                    isLastSaleOnFragment: flags & (1 << 1) != 0,
                    valueIsAverage: flags & (1 << 6) != 0,
                    value: value,
                    currency: currency,
                    initialSaleDate: initialSaleDate,
                    initialSaleStars: initialSaleStars,
                    initialSalePrice: initialSalePrice,
                    lastSaleDate: lastSaleDate,
                    lastSalePrice: lastSalePrice,
                    floorPrice: floorPrice,
                    averagePrice: averagePrice,
                    listedCount: listedCount,
                    fragmentListedCount: fragmentListedCount,
                    fragmentListedUrl: fragmentListedUrl
                )
            }
        } else {
            return nil
        }
    }
}

public enum StarGiftReference: Equatable, Hashable, Codable {
    enum CodingKeys: String, CodingKey {
        case type
        case messageId
        case peerId
        case id
        case slug
    }
    
    case message(messageId: EngineMessage.Id)
    case peer(peerId: EnginePeer.Id, id: Int64)
    case slug(slug: String)
    
    public enum DecodingError: Error {
        case generic
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        
        let type = try container.decode(Int32.self, forKey: .type)
        switch type {
        case 0:
            self = .message(messageId: try container.decode(EngineMessage.Id.self, forKey: .messageId))
        case 1:
            self = .peer(peerId: try container.decode(EnginePeer.Id.self, forKey: .peerId), id: try container.decode(Int64.self, forKey: .id))
        case 2:
            self = .slug(slug: try container.decode(String.self, forKey: .slug))
        default:
            throw DecodingError.generic
        }
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        
        switch self {
        case let .message(messageId):
            try container.encode(0 as Int32, forKey: .type)
            try container.encode(messageId, forKey: .messageId)
        case let .peer(peerId, id):
            try container.encode(1 as Int32, forKey: .type)
            try container.encode(peerId, forKey: .peerId)
            try container.encode(id, forKey: .id)
        case let .slug(slug):
            try container.encode(2 as Int32, forKey: .type)
            try container.encode(slug, forKey: .slug)
        }
    }
}

extension StarGiftReference {
    func apiStarGiftReference(transaction: Transaction) -> Api.InputSavedStarGift? {
        switch self {
        case let .message(messageId):
            return .inputSavedStarGiftUser(.init(msgId: messageId.id))
        case let .peer(peerId, id):
            guard let inputPeer = transaction.getPeer(peerId).flatMap({ apiInputPeer($0) }) else {
                return nil
            }
            return .inputSavedStarGiftChat(.init(peer: inputPeer, savedId: id))
        case let .slug(slug):
            return .inputSavedStarGiftSlug(.init(slug: slug))
        }
    }
}


public enum RequestStarGiftWithdrawalError : Equatable {
    case generic
    case twoStepAuthMissing
    case twoStepAuthTooFresh(Int32)
    case authSessionTooFresh(Int32)
    case limitExceeded
    case requestPassword
    case invalidPassword
    case serverProvided(text: String)
}

func _internal_checkStarGiftWithdrawalAvailability(account: Account, reference: StarGiftReference) -> Signal<Never, RequestStarGiftWithdrawalError> {
    return account.postbox.transaction { transaction in
        return reference.apiStarGiftReference(transaction: transaction)
    }
    |> castError(RequestStarGiftWithdrawalError.self)
    |> mapToSignal { starGift in
        guard let starGift else {
            return .fail(.generic)
        }
        return account.network.request(Api.functions.payments.getStarGiftWithdrawalUrl(flags: 0, stargift: starGift, tmpPassword: Buffer()))
        |> mapError { error -> RequestStarGiftWithdrawalError in
            if error.errorDescription == "PASSWORD_HASH_INVALID" || error.errorDescription.hasPrefix("TMP_PASSWORD") {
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
            }
            return .generic
        }
        |> ignoreValues
    }
}

private let starGiftWithdrawalTemporaryPasswordPeriod: Int32 = 10 * 60

private func starGiftWithdrawalTemporaryPasswordEntryId() -> ItemCacheEntryId {
    let key = ValueBoxKey(length: 1)
    key.setUInt8(0, value: 1)
    return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedTwoStepToken, key: key)
}

private func _internal_cachedStarGiftWithdrawalTemporaryPassword(account: Account) -> Signal<Data?, NoError> {
    return account.postbox.transaction { transaction -> Data? in
        guard let token = transaction.retrieveItemCacheEntry(id: starGiftWithdrawalTemporaryPasswordEntryId())?.get(TemporaryTwoStepPasswordToken.self) else {
            return nil
        }
        let timestamp = Int32(account.network.getApproximateRemoteTimestamp())
        guard token.validUntilDate > timestamp + 5 else {
            return nil
        }
        return token.token
    }
}

private func _internal_storeStarGiftWithdrawalTemporaryPassword(account: Account, token: TemporaryTwoStepPasswordToken?) -> Signal<Void, NoError> {
    return account.postbox.transaction { transaction -> Void in
        if let token, let entry = CodableEntry(token) {
            transaction.putItemCacheEntry(id: starGiftWithdrawalTemporaryPasswordEntryId(), entry: entry)
        } else {
            transaction.removeItemCacheEntry(id: starGiftWithdrawalTemporaryPasswordEntryId())
        }
    }
}

private func _internal_starGiftWithdrawalTemporaryPassword(account: Account, password: String?) -> Signal<Data, RequestStarGiftWithdrawalError> {
    guard let password else {
        return _internal_cachedStarGiftWithdrawalTemporaryPassword(account: account)
        |> castError(RequestStarGiftWithdrawalError.self)
        |> mapToSignal { token -> Signal<Data, RequestStarGiftWithdrawalError> in
            if let token {
                return .single(token)
            } else {
                return .fail(.requestPassword)
            }
        }
    }
    guard !password.isEmpty else {
        return .fail(.invalidPassword)
    }
    return _internal_requestTemporaryTwoStepPasswordToken(account: account, password: password, period: starGiftWithdrawalTemporaryPasswordPeriod, requiresBiometrics: false)
    |> mapError { error -> RequestStarGiftWithdrawalError in
        switch error {
        case .invalidPassword:
            return .invalidPassword
        case .limitExceeded:
            return .limitExceeded
        case .generic:
            return .generic
        }
    }
    |> mapToSignal { token -> Signal<Data, RequestStarGiftWithdrawalError> in
        return _internal_storeStarGiftWithdrawalTemporaryPassword(account: account, token: token)
        |> castError(RequestStarGiftWithdrawalError.self)
        |> map { _ -> Data in
            return token.token
        }
    }
}

private func starGiftWithdrawalError(_ error: MTRpcError) -> RequestStarGiftWithdrawalError {
    if error.errorCode == 406 {
        return .serverProvided(text: error.errorDescription)
    } else if error.errorDescription.hasPrefix("FLOOD_WAIT") {
        return .limitExceeded
    } else if error.errorDescription == "PASSWORD_HASH_INVALID" || error.errorDescription.hasPrefix("TMP_PASSWORD") {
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
    }
    return .generic
}

private func _internal_performStarGiftWithdrawalRequest<T>(account: Account, reference: StarGiftReference, password: String?, request: @escaping (Api.InputSavedStarGift, Buffer) -> Signal<T, MTRpcError>) -> Signal<T, RequestStarGiftWithdrawalError> {
    return account.postbox.transaction { transaction -> Api.InputSavedStarGift? in
        return reference.apiStarGiftReference(transaction: transaction)
    }
    |> castError(RequestStarGiftWithdrawalError.self)
    |> mapToSignal { starGift -> Signal<T, RequestStarGiftWithdrawalError> in
        guard let starGift else {
            return .fail(.generic)
        }
        return _internal_starGiftWithdrawalTemporaryPassword(account: account, password: password)
        |> mapToSignal { token -> Signal<T, RequestStarGiftWithdrawalError> in
            return request(starGift, Buffer(data: token))
            |> `catch` { error -> Signal<T, RequestStarGiftWithdrawalError> in
                let mappedError = starGiftWithdrawalError(error)
                if case .requestPassword = mappedError {
                    return _internal_storeStarGiftWithdrawalTemporaryPassword(account: account, token: nil)
                    |> castError(RequestStarGiftWithdrawalError.self)
                    |> mapToSignal { _ -> Signal<T, RequestStarGiftWithdrawalError> in
                        return .fail(mappedError)
                    }
                }
                return .fail(mappedError)
            }
        }
    }
}

func _internal_requestStarGiftWithdrawalUrl(account: Account, reference: StarGiftReference, password: String?) -> Signal<String, RequestStarGiftWithdrawalError> {
    return _internal_performStarGiftWithdrawalRequest(account: account, reference: reference, password: password, request: { starGift, temporaryPassword in
        return account.network.request(Api.functions.payments.getStarGiftWithdrawalUrl(flags: 0, stargift: starGift, tmpPassword: temporaryPassword), automaticFloodWait: false)
        |> map { result -> String in
            switch result {
            case let .starGiftWithdrawalUrl(starGiftWithdrawalUrlData):
                return starGiftWithdrawalUrlData.url
            }
        }
    })
}

public enum WithdrawStarGiftError: Equatable {
    case generic
    case twoStepAuthMissing
    case twoStepAuthTooFresh(Int32)
    case authSessionTooFresh(Int32)
    case limitExceeded
    case requestPassword
    case invalidPassword
    case serverProvided(text: String)
}

func _internal_withdrawStarGift(account: Account, reference: StarGiftReference, keepOnProfile: Bool, password: String?) -> Signal<Never, WithdrawStarGiftError> {
    return _internal_performStarGiftWithdrawalRequest(account: account, reference: reference, password: password, request: { starGift, temporaryPassword in
        var flags: Int32 = 0
        if keepOnProfile {
            flags |= (1 << 0)
        }
        return account.network.request(Api.functions.payments.withdrawStarGift(flags: flags, stargift: starGift, tmpPassword: temporaryPassword), automaticFloodWait: false)
    })
    |> mapError { error -> WithdrawStarGiftError in
        switch error {
        case .generic:
            return .generic
        case .twoStepAuthMissing:
            return .twoStepAuthMissing
        case let .twoStepAuthTooFresh(value):
            return .twoStepAuthTooFresh(value)
        case let .authSessionTooFresh(value):
            return .authSessionTooFresh(value)
        case .limitExceeded:
            return .limitExceeded
        case .requestPassword:
            return .requestPassword
        case .invalidPassword:
            return .invalidPassword
        case let .serverProvided(text):
            return .serverProvided(text: text)
        }
    }
    |> ignoreValues
}

public struct StarGiftDepositPayload: Equatable {
    public let nftAddress: String
    public let payload: Data
    public let amount: Int64

    public init(nftAddress: String, payload: Data, amount: Int64) {
        self.nftAddress = nftAddress
        self.payload = payload
        self.amount = amount
    }
}

public enum DepositStarGiftError {
    case generic
}

func _internal_depositStarGift(account: Account, peerId: EnginePeer.Id, slug: String, hideSender: Bool) -> Signal<StarGiftDepositPayload, DepositStarGiftError> {
    return account.postbox.transaction { transaction -> Api.InputPeer? in
        return transaction.getPeer(peerId).flatMap(apiInputPeer)
    }
    |> castError(DepositStarGiftError.self)
    |> mapToSignal { inputPeer -> Signal<StarGiftDepositPayload, DepositStarGiftError> in
        guard let inputPeer else {
            return .fail(.generic)
        }
        var flags: Int32 = 0
        if hideSender {
            flags |= (1 << 0)
        }
        return account.network.request(Api.functions.payments.depositStarGift(flags: flags, peer: inputPeer, slug: slug))
        |> mapError { _ -> DepositStarGiftError in
            return .generic
        }
        |> map { result -> StarGiftDepositPayload in
            switch result {
            case let .starGiftDepositPayload(data):
                return StarGiftDepositPayload(nftAddress: data.nftAddress, payload: data.payload.makeData(), amount: data.amount)
            }
        }
    }
}

public enum DisplayStarGiftError {
    case generic
}

func _internal_displayStarGift(account: Account, peerId: EnginePeer.Id?, slug: String) -> Signal<Never, DisplayStarGiftError> {
    return account.postbox.transaction { transaction -> (peer: Api.InputPeer?, resolved: Bool) in
        guard let peerId else {
            return (nil, true)
        }
        let inputPeer = transaction.getPeer(peerId).flatMap(apiInputPeer)
        return (inputPeer, inputPeer != nil)
    }
    |> castError(DisplayStarGiftError.self)
    |> mapToSignal { result -> Signal<Never, DisplayStarGiftError> in
        guard result.resolved else {
            return .fail(.generic)
        }
        var flags: Int32 = 0
        if result.peer != nil {
            flags |= (1 << 0)
        }
        return account.network.request(Api.functions.payments.displayStarGift(flags: flags, peer: result.peer, slug: slug))
        |> mapError { _ -> DisplayStarGiftError in
            return .generic
        }
        |> ignoreValues
    }
}

func _internal_toggleStarGiftsNotifications(account: Account, peerId: EnginePeer.Id, enabled: Bool) -> Signal<Never, NoError> {
    return account.postbox.transaction { transaction -> Api.InputPeer? in
        return transaction.getPeer(peerId).flatMap(apiInputPeer)
    }
    |> mapToSignal { inputPeer in
        guard let inputPeer else {
            return .complete()
        }
        var flags: Int32 = 0
        if enabled {
            flags |= (1 << 0)
        }
        return account.network.request(Api.functions.payments.toggleChatStarGiftNotifications(flags: flags, peer: inputPeer))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Api.Bool?, NoError> in
            return .single(nil)
        }
        |> ignoreValues
    }
}

func _internal_updateStarGiftResalePrice(account: Account, reference: StarGiftReference, price: CurrencyAmount?) -> Signal<Never, UpdateStarGiftPriceError> {
    return account.postbox.transaction { transaction in
        return reference.apiStarGiftReference(transaction: transaction)
    }
    |> castError(UpdateStarGiftPriceError.self)
    |> mapToSignal { starGift in
        guard let starGift else {
            return .complete()
        }
        let apiAmount = (price ?? CurrencyAmount(amount: .zero, currency: .stars)).apiAmount
        return account.network.request(Api.functions.payments.updateStarGiftPrice(stargift: starGift, resellAmount: apiAmount))
        |> mapError { error -> UpdateStarGiftPriceError in
            if error.errorDescription.hasPrefix("STARGIFT_RESELL_TOO_EARLY_") {
                let timeout = String(error.errorDescription[error.errorDescription.index(error.errorDescription.startIndex, offsetBy: "STARGIFT_RESELL_TOO_EARLY_".count)...])
                if let value = Int32(timeout) {
                    return .starGiftResellTooEarly(value)
                }
            }
            return .generic
        }
        |> mapToSignal { updates -> Signal<Void, UpdateStarGiftPriceError> in
            account.stateManager.addUpdates(updates)
            return .complete()
        }
        |> ignoreValues
    }
}

public extension StarGift.UniqueGift {
    var itemFile: TelegramMediaFile? {
        for attribute in self.attributes {
            if case let .model(_, file, _, _) = attribute {
                return file
            }
        }
        return nil
    }
}

/// Adds a page of resale lots to the ones already listed, and returns how many were new. Pages are asked by offset while
/// the market moves, so one can repeat lots already listed (seen under a backdrop filter, #461). The market's grid has one
/// cell per slug: a lot listed twice left its first slot blank and jumped to the second one while scrolling. A repeated lot
/// keeps its place and takes the newer copy, whose price may have changed.
func mergeResaleGiftsPage(_ page: [StarGift], into gifts: inout [StarGift]) -> Int {
    var indexBySlug: [String: Int] = [:]
    for (index, gift) in gifts.enumerated() {
        if case let .unique(uniqueGift) = gift {
            indexBySlug[uniqueGift.slug] = index
        }
    }
    var addedCount = 0
    for gift in page {
        if case let .unique(uniqueGift) = gift {
            if let index = indexBySlug[uniqueGift.slug] {
                gifts[index] = gift
                continue
            }
            indexBySlug[uniqueGift.slug] = gifts.count
        }
        gifts.append(gift)
        addedCount += 1
    }
    return addedCount
}

private final class ResaleGiftsContextImpl {
    private let queue: Queue
    private let account: Account
    private let source: ResaleGiftsContext.Source
    private let forCrafting: Bool
    private let onchainFixedSalesOnly: Bool
    private let ownListingsExcluded: Bool

    private let disposable = MetaDisposable()

    private var sorting: ResaleGiftsContext.Sorting
    private var filterAttributes: [ResaleGiftsContext.Attribute] = []
    /// The market's collections (empty: every collection) and text query. Unused for a single collection.
    private var giftIds: [Int64] = []
    private var query: String?
    private var currencyFilter: ResaleGiftsContext.CurrencyFilter = []
    
    private var gifts: [StarGift] = []
    /// The current request's attribute catalog (see `ResaleGiftsCatalogKey`) and the current selection's counters,
    /// which the catalog's hash does not cover.
    private var attributes: [StarGift.UniqueGift.Attribute] = []
    private var attributeCount: [ResaleGiftsContext.Attribute: Int32] = [:]
    /// The catalogs read or received so far; the item cache keeps them across screens and launches.
    private var catalogs: [ResaleGiftsCatalogKey: ResaleGiftsCatalog] = [:]
 
    private var consumedOffsets = Set<String>()
    /// The lots bought or removed from this list. The server keeps returning a lot bought from the wallet until the
    /// network confirms the purchase, so a reload (a changed filter or sorting, the next page) would bring it back.
    private var removedSlugs = Set<String>()
    private var count: Int32?
    /// How many gifts under the same filters are off the market; the server sends it on the last page only.
    private var unlistedCount: Int32?
    private var dataState: ResaleGiftsContext.State.DataState = .ready(canLoadMore: true, nextOffset: nil)
        
    var _state: ResaleGiftsContext.State?
    private let stateValue = Promise<ResaleGiftsContext.State>()
    var state: Signal<ResaleGiftsContext.State, NoError> {
        return self.stateValue.get()
    }
    
    init(
        queue: Queue,
        account: Account,
        source: ResaleGiftsContext.Source,
        forCrafting: Bool,
        initialSorting: ResaleGiftsContext.Sorting,
        currencyFilter: ResaleGiftsContext.CurrencyFilter,
        onchainFixedSalesOnly: Bool,
        ownListingsExcluded: Bool
    ) {
        self.queue = queue
        self.account = account
        self.source = source
        self.forCrafting = forCrafting
        if case .collection = source, initialSorting == .valueDescending {
            assertionFailure("getResaleStarGifts has no descending sort")
            self.sorting = .value
        } else {
            self.sorting = initialSorting
        }
        self.onchainFixedSalesOnly = onchainFixedSalesOnly
        self.ownListingsExcluded = ownListingsExcluded
        self.currencyFilter = currencyFilter.intersection(ResaleGiftsContext.CurrencyFilter.supported(source: source, forCrafting: forCrafting, onchainFixedSalesOnly: onchainFixedSalesOnly))
        
        self.loadMore()
    }
    
    deinit {
        self.disposable.dispose()
    }
    
    func reload() {
        self.gifts = []
        self.dataState = .ready(canLoadMore: true, nextOffset: nil)
        self.loadMore(skipLoadingUpdate: true)
    }

    func loadMore(skipLoadingUpdate: Bool = false) {
        let source = self.source
        let giftIds = self.giftIds
        let query = self.query
        let accountPeerId = self.account.peerId
        let network = self.account.network
        let postbox = self.account.postbox
        let sorting = self.sorting
        let currencyFilter = self.currencyFilter
        let forCrafting = self.forCrafting
        let onchainFixedSalesOnly = self.onchainFixedSalesOnly
        let ownListingsExcluded = self.ownListingsExcluded
        let filterAttributes = self.filterAttributes
        let catalogKey = ResaleGiftsCatalogKey(source: source, giftIds: giftIds, query: query, sorting: sorting)
        let knownCatalog = self.catalogs[catalogKey]
        
        let dataState = self.dataState

        if case let .ready(true, initialNextOffset) = dataState {
            if let initialNextOffset {
                self.consumedOffsets.insert(initialNextOffset)
            } else {
                self.consumedOffsets.removeAll()
            }
            self.dataState = .loading
            if !skipLoadingUpdate {
                self.pushState()
            }
            
            var flags: Int32 = 0
            if forCrafting {
                flags |= (1 << 4)
            }
            
            switch sorting {
            case .date:
                break
            case .value:
                flags |= (1 << 1)
            case .valueDescending:
                flags |= (1 << 1)
                if case .market = source {
                    flags |= (1 << 4)
                }
            case .number:
                flags |= (1 << 2)
            }
            
            switch source {
            case .collection:
                flags |= currencyFilter.requestFlags(forCrafting: forCrafting)
            case .market:
                flags |= currencyFilter.intersection([.stars, .ton]).rawValue
            }
          
            var apiAttributes: [Api.StarGiftAttributeId]?
            if !filterAttributes.isEmpty {
                flags |= (1 << 3)
                apiAttributes = filterAttributes.map {
                    switch $0 {
                    case let .model(id):
                        return .starGiftAttributeIdModel(.init(documentId: id))
                    case let .pattern(id):
                        return .starGiftAttributeIdPattern(.init(documentId: id))
                    case let .backdrop(id):
                        return .starGiftAttributeIdBackdrop(.init(backdropId: id))
                    }
                }
            }
                        
            flags |= (1 << 0)
            
            // The hash is the stored catalog's, for this method and collection: the merged method's catalog is one
            // for every request, the old method's one per collection (the server's rules, 2026-12).
            let storedCatalog: Signal<ResaleGiftsCatalog?, NoError>
            if let knownCatalog {
                storedCatalog = .single(knownCatalog)
            } else {
                storedCatalog = postbox.transaction { transaction -> ResaleGiftsCatalog? in
                    return transaction.retrieveItemCacheEntry(id: resaleGiftsCatalogEntryId(catalogKey))?.get(ResaleGiftsCatalog.self)
                }
            }
            
            let signal = storedCatalog
            |> mapToSignal { storedCatalog -> Signal<([StarGift], ResaleGiftsCatalog?, [ResaleGiftsContext.Attribute: Int32]?, Int32, String?, Int32?, Bool), NoError> in
            let attributesHash = storedCatalog?.hash ?? 0
            let request: Signal<Api.payments.ResaleStarGifts, MTRpcError>
            switch source {
            case let .collection(giftId):
                request = network.request(Api.functions.payments.getResaleStarGifts(flags: flags, attributesHash: attributesHash, giftId: giftId, attributes: apiAttributes, offset: initialNextOffset ?? "", limit: 36))
            case .market where giftIds.count == 1 && query == nil && sorting != .valueDescending:
                // One collection goes through the old method: the server sends `unlisted_count` there. It has no
                // `sort_desc`, and its flags are the merged method's otherwise (currency in 5 and 6, no `for_craft`).
                let giftId = giftIds[0]
                let offset = initialNextOffset ?? ""
                request = network.request(Api.functions.payments.getResaleStarGifts(flags: flags & ~(1 << 4), attributesHash: attributesHash, giftId: giftId, attributes: apiAttributes, offset: offset, limit: 36))
                |> afterNext { result in
                    if case let .resaleStarGifts(data) = result {
                        Logger.shared.log("ResaleGiftsContext", "market collection offset=\(offset.isEmpty ? "-" : "next") sorting=\(sorting) hash=\(attributesHash != 0 ? "stored" : "0") -> count=\(data.count) gifts=\(data.gifts.count) attributes=\(data.attributes.flatMap { "\($0.count)" } ?? "-") counters=\(data.counters != nil) unlisted=\(data.unlistedCount.flatMap { "\($0)" } ?? "-")")
                    }
                }
            case .market:
                // `for_craft` (flag 4 of the old method) is not sent here: flag 4 is `sort_desc`.
                if query != nil {
                    flags |= (1 << 7)
                }
                let offset = initialNextOffset ?? ""
                request = network.request(Api.functions.payments.getResaleStarGiftsMerged(flags: flags, attributesHash: attributesHash, giftIds: giftIds, attributes: apiAttributes, query: query, offset: offset, limit: 36))
                |> afterNext { result in
                    if case let .resaleStarGifts(data) = result {
                        Logger.shared.log("ResaleGiftsContext", "market giftIds=\(giftIds.count) query=\(query != nil) offset=\(offset.isEmpty ? "-" : "next") sorting=\(sorting) hash=\(attributesHash != 0 ? "stored" : "0") -> count=\(data.count) gifts=\(data.gifts.count) attributes=\(data.attributes.flatMap { "\($0.count)" } ?? "-") counters=\(data.counters != nil) unlisted=\(data.unlistedCount.flatMap { "\($0)" } ?? "-")")
                    }
                }
                |> `catch` { error -> Signal<Api.payments.ResaleStarGifts, MTRpcError> in
                    Logger.shared.log("ResaleGiftsContext", "market giftIds=\(giftIds.count) query=\(query != nil) -> error=\(error.errorDescription ?? "")")
                    return .fail(error)
                }
            }
            return request
            |> map(Optional.init)
            |> `catch` { _ -> Signal<Api.payments.ResaleStarGifts?, NoError> in
                return .single(nil)
            }
            |> mapToSignal { result -> Signal<([StarGift], ResaleGiftsCatalog?, [ResaleGiftsContext.Attribute: Int32]?, Int32, String?, Int32?, Bool), NoError> in
                guard let result else {
                    return .single(([], storedCatalog, nil, 0, nil, nil, true))
                }
                return postbox.transaction { transaction -> ([StarGift], ResaleGiftsCatalog?, [ResaleGiftsContext.Attribute: Int32]?, Int32, String?, Int32?, Bool) in
                    switch result {
                    case let .resaleStarGifts(resaleStarGiftsData):
                        let (_, count, gifts, nextOffset, attributes, attributesHash, chats, counters, users) = (resaleStarGiftsData.flags, resaleStarGiftsData.count, resaleStarGiftsData.gifts, resaleStarGiftsData.nextOffset, resaleStarGiftsData.attributes, resaleStarGiftsData.attributesHash, resaleStarGiftsData.chats, resaleStarGiftsData.counters, resaleStarGiftsData.users)
                        // Attributes come only when the catalog changed (flags.1, with its hash): they replace the
                        // stored catalog whole. Absent or empty, the stored one stands.
                        var catalog = storedCatalog
                        if let attributes, let attributesHash, !(attributes.isEmpty && storedCatalog != nil) {
                            let updatedCatalog = ResaleGiftsCatalog(attributes: attributes.compactMap { StarGift.UniqueGift.Attribute(apiAttribute: $0) }, hash: attributesHash)
                            catalog = updatedCatalog
                            if let entry = CodableEntry(updatedCatalog) {
                                transaction.putItemCacheEntry(id: resaleGiftsCatalogEntryId(catalogKey), entry: entry)
                            }
                        }
                        
                        var attributeCount: [ResaleGiftsContext.Attribute: Int32]?
                        if let counters {
                            var attributeCountValue: [ResaleGiftsContext.Attribute: Int32] = [:]
                            for counter in counters {
                                switch counter {
                                case let .starGiftAttributeCounter(starGiftAttributeCounterData):
                                    let (attribute, count) = (starGiftAttributeCounterData.attribute, starGiftAttributeCounterData.count)
                                    switch attribute {
                                    case let .starGiftAttributeIdModel(starGiftAttributeIdModelData):
                                        let documentId = starGiftAttributeIdModelData.documentId
                                        attributeCountValue[.model(documentId)] = count
                                    case let .starGiftAttributeIdPattern(starGiftAttributeIdPatternData):
                                        let documentId = starGiftAttributeIdPatternData.documentId
                                        attributeCountValue[.pattern(documentId)] = count
                                    case let .starGiftAttributeIdBackdrop(starGiftAttributeIdBackdropData):
                                        let backdropId = starGiftAttributeIdBackdropData.backdropId
                                        attributeCountValue[.backdrop(backdropId)] = count
                                    }
                                }
                            }
                            attributeCount = attributeCountValue
                        }
                        
                        let parsedPeers = AccumulatedPeers(transaction: transaction, chats: chats, users: users)
                        updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: parsedPeers)
                        
                        var mappedGifts: [StarGift] = []
                        for gift in gifts {
                            guard let mappedGift = StarGift(apiStarGift: gift), case let .unique(uniqueGift) = mappedGift else {
                                continue
                            }
                            if ownListingsExcluded {
                                // The user's own lots: listed from their profile (`owner`), from their wallet or
                                // from custody (`my_sale`), or an on-chain gift their profile shows.
                                var isOwnListing = uniqueGift.isMySale || uniqueGift.hostPeerId == accountPeerId
                                if case let .peerId(ownerPeerId) = uniqueGift.owner, ownerPeerId == accountPeerId {
                                    isOwnListing = true
                                }
                                if isOwnListing {
                                    continue
                                }
                            }
                            if uniqueGift.flags.contains(.isOnchainSale) {
                                // On-chain lots sell for TON only; fixed sales come with `ton_only`, Fragment
                                // listings with `fragment_only`. A request without currency flags is not Stars and
                                // TON: it leaves out the fixed sales held in wallets (measured 2026-11-18).
                                guard currencyFilter.isEmpty || !currencyFilter.intersection([.ton, .fragment]).isEmpty,
                                      uniqueGift.resellAmounts?.contains(where: { $0.currency == .ton && $0.amount.value > 0 }) == true else {
                                    continue
                                }
                                if onchainFixedSalesOnly && !uniqueGift.flags.contains(.isFixedSale) {
                                    continue
                                }
                            } else {
                                guard currencyFilter.isEmpty || !currencyFilter.intersection([.stars, .ton]).isEmpty,
                                      uniqueGift.resellAmounts?.first?.amount.value ?? 0 > 0 else {
                                    continue
                                }
                            }
                            mappedGifts.append(mappedGift)
                        }

                        return (mappedGifts, catalog, attributeCount, count, nextOffset, resaleStarGiftsData.unlistedCount, false)
                    }
                }
            }
            }
        
            self.disposable.set((signal
            |> deliverOn(self.queue)).start(next: { [weak self] (gifts, catalog, attributeCount, count, nextOffset, unlistedCount, failed) in
                guard let self else {
                    return 
                }
                if failed, filterAttributes.contains(where: { if case .model = $0 { return true } else { return false } }), self.filterAttributes == filterAttributes {
                    self.filterAttributes.removeAll(where: { if case .model = $0 { return true } else { return false } })
                    self.dataState = .ready(canLoadMore: true, nextOffset: nil)
                    self.gifts = []
                    self.loadMore(skipLoadingUpdate: true)
                    return
                }
                var gifts = gifts
                if !self.removedSlugs.isEmpty {
                    gifts.removeAll(where: { gift in
                        if case let .unique(uniqueGift) = gift {
                            return self.removedSlugs.contains(uniqueGift.slug)
                        }
                        return false
                    })
                }
                let addedCount: Int
                if initialNextOffset == nil {
                    var firstPage: [StarGift] = []
                    addedCount = mergeResaleGiftsPage(gifts, into: &firstPage)
                    self.gifts = firstPage
                    self.unlistedCount = unlistedCount
                } else {
                    addedCount = mergeResaleGiftsPage(gifts, into: &self.gifts)
                    if let unlistedCount {
                        self.unlistedCount = unlistedCount
                    }
                }
                let updatedCount = max(Int32(self.gifts.count), count)
                self.count = updatedCount
                
                // Counters are the current selection's (currencies, filters), sent apart from the catalog.
                if let attributeCount {
                    self.attributeCount = attributeCount
                }
                if let catalog {
                    let catalogChanged = self.catalogs[catalogKey] != catalog
                    self.catalogs[catalogKey] = catalog
                    self.attributes = catalog.attributes
                    if catalogChanged, case .market = self.source, self.reconcileFilterAttributes() {
                        // A reload under the reconciled filters is in flight: this answer's paging and empty
                        // state are stale, and writing them would show "no results" or page past its first page.
                        return
                    }
                }
                
                let canLoadMore = count > self.gifts.count && nextOffset.map { !$0.isEmpty && !self.consumedOffsets.contains($0) } == true
                self.dataState = .ready(canLoadMore: canLoadMore, nextOffset: nextOffset)

                if addedCount == 0 && canLoadMore {
                    self.loadMore(skipLoadingUpdate: true)
                } else {
                    self.pushState()
                }
            }))
        }
    }
    
    /// After the market's collections change, drops the filters the server no longer offers, and reloads if any
    /// were dropped. The attribute set for several collections is not documented, so it is read from the answer.
    /// Returns whether it reloaded.
    private func reconcileFilterAttributes() -> Bool {
        var available = Set<ResaleGiftsContext.Attribute>()
        for attribute in self.attributes {
            switch attribute {
            case let .model(_, file, _, _):
                available.insert(.model(file.fileId.id))
            case let .pattern(_, file, _):
                available.insert(.pattern(file.fileId.id))
            case let .backdrop(_, id, _, _, _, _, _):
                available.insert(.backdrop(id))
            default:
                break
            }
        }
        let reconciled = self.filterAttributes.filter { available.contains($0) }
        if reconciled != self.filterAttributes {
            self.filterAttributes = reconciled
            self.dataState = .ready(canLoadMore: true, nextOffset: nil)
            self.gifts = []
            self.loadMore(skipLoadingUpdate: true)
            return true
        }
        return false
    }
    
    func updateFilterAttributes(_ filterAttributes: [ResaleGiftsContext.Attribute]) {
        guard self.filterAttributes != filterAttributes else {
            return
        }
        self.filterAttributes = filterAttributes
        self.dataState = .ready(canLoadMore: true, nextOffset: nil)
        self.pushState()
        
        self.loadMore()
    }
    
    func removeStarGift(gift: TelegramCore.StarGift) {
        // A unique gift is found by its slug: the caller's copy may differ from the list's (a changed price).
        let previousCount = self.gifts.count
        if case let .unique(uniqueGift) = gift {
            self.removedSlugs.insert(uniqueGift.slug)
            self.gifts.removeAll(where: { listedGift in
                if case let .unique(listedUniqueGift) = listedGift {
                    return listedUniqueGift.slug == uniqueGift.slug
                }
                return false
            })
        } else {
            self.gifts.removeAll(where: { $0 == gift })
        }
        if let count = self.count {
            self.count = max(0, count - Int32(previousCount - self.gifts.count))
        }
        self.pushState()
    }
    
    func updateSorting(_ sorting: ResaleGiftsContext.Sorting) {
        guard self.sorting != sorting else {
            return
        }
        self.sorting = sorting
        self.dataState = .ready(canLoadMore: true, nextOffset: nil)
        self.pushState()
        
        self.loadMore()
    }
    
    func updateCurrencyFilter(_ filter: ResaleGiftsContext.CurrencyFilter) {
        let filter = filter.intersection(ResaleGiftsContext.CurrencyFilter.supported(source: self.source, forCrafting: self.forCrafting, onchainFixedSalesOnly: self.onchainFixedSalesOnly))
        guard self.currencyFilter != filter else {
            return
        }
        self.currencyFilter = filter
        self.attributeCount = [:]
        self.gifts = []
        self.count = nil
        self.dataState = .ready(canLoadMore: true, nextOffset: nil)
        self.loadMore()
    }
    
    func updateGiftIds(_ giftIds: [Int64]) {
        guard case .market = self.source, self.giftIds != giftIds else {
            return
        }
        self.giftIds = giftIds
        self.filterAttributes.removeAll(where: { if case .model = $0 { return true } else { return false } })
        self.resetForMarketRequestChange()
    }
    
    func updateQuery(_ query: String?) {
        let query = query.flatMap { $0.isEmpty ? nil : $0 }
        guard case .market = self.source, self.query != query else {
            return
        }
        self.query = query
        self.resetForMarketRequestChange()
    }
    
    private func resetForMarketRequestChange() {
        // The catalog stays (the merged one is every request's); the counters are the old selection's.
        self.attributes = self.catalogs[ResaleGiftsCatalogKey(source: self.source, giftIds: self.giftIds, query: self.query, sorting: self.sorting)]?.attributes ?? []
        self.attributeCount = [:]
        self.gifts = []
        self.count = nil
        self.dataState = .ready(canLoadMore: true, nextOffset: nil)
        self.pushState()
        self.loadMore()
    }
    
    func buyStarGift(slug: String, peerId: EnginePeer.Id, price: CurrencyAmount?, hideName: Bool, text: String?, entities: [MessageTextEntity]?) -> Signal<Never, BuyStarGiftError> {
        var listingPrice: CurrencyAmount?
        if let gift = self.gifts.first(where: { gift in
            if case let .unique(uniqueGift) = gift, uniqueGift.slug == slug {
                return true
            }
            return false
        }), case let .unique(uniqueGift) = gift {
            if uniqueGift.flags.contains(.isOnchainSale) {
                return .fail(.generic)
            }
            listingPrice = uniqueGift.resellAmounts?.first(where: { $0.currency == .stars })
        }
        
        return _internal_buyStarGift(account: self.account, slug: slug, peerId: peerId, price: price ?? listingPrice, hideName: hideName, text: text, entities: entities)
        |> afterCompleted { [weak self] in
            guard let self else {
                return
            }
            self.queue.async {
                self.removedSlugs.insert(slug)
                if let count = self.count {
                    self.count = max(0, count - 1)
                }
                self.gifts.removeAll(where: { gift in
                    if case let .unique(uniqueGift) = gift, uniqueGift.slug == slug {
                        return true
                    }
                    return false
                })
                self.pushState()
            }
        }
    }
    
    func updateStarGiftResellPrice(slug: String, price: CurrencyAmount?) -> Signal<Never, UpdateStarGiftPriceError> {
        return Signal { [weak self] subscriber in
            guard let self else {
                return EmptyDisposable
            }
            let disposable = MetaDisposable()
            disposable.set(
                (_internal_updateStarGiftResalePrice(
                    account: self.account,
                    reference: .slug(slug: slug),
                    price: price
                )
                |> deliverOn(self.queue)).startStrict(error: { error in
                    subscriber.putError(error)
                }, completed: {
                    if let index = self.gifts.firstIndex(where: { gift in
                        if case let .unique(uniqueGift) = gift, uniqueGift.slug == slug {
                            return true
                        }
                        return false
                    }) {
                        if let price {
                            if case let .unique(uniqueGift) = self.gifts[index] {
                                self.gifts[index] = .unique(uniqueGift.withResellAmounts([price]).withResellForTonOnly(price.currency == .ton))
                            }
                        } else {
                            self.gifts.remove(at: index)
                        }
                    }
                    
                    self.pushState()
                    
                    subscriber.putCompletion()
                })
            )
            return disposable
        }
    }
        
    private func pushState() {
        let state = ResaleGiftsContext.State(
            sorting: self.sorting,
            filterAttributes: self.filterAttributes,
            currencyFilter: self.currencyFilter,
            gifts: self.gifts,
            attributes: self.attributes,
            attributeCount: self.attributeCount,
            count: self.count,
            unlistedCount: self.unlistedCount,
            dataState: self.dataState,
            giftIds: self.giftIds,
            query: self.query
        )
        self._state = state
        self.stateValue.set(.single(state))
    }
}

public final class ResaleGiftsContext {
    public struct CurrencyFilter: OptionSet, Sendable {
        public let rawValue: Int32

        public init(rawValue: Int32) {
            self.rawValue = rawValue
        }

        public static let stars = CurrencyFilter(rawValue: 1 << 5)
        public static let ton = CurrencyFilter(rawValue: 1 << 6)
        public static let fragment = CurrencyFilter(rawValue: 1 << 7)

        static func supported(forCrafting: Bool, onchainFixedSalesOnly: Bool = false) -> CurrencyFilter {
            return forCrafting || onchainFixedSalesOnly ? [.stars, .ton] : [.stars, .ton, .fragment]
        }

        /// The market's merged method has no `fragment_only`.
        static func supported(source: Source, forCrafting: Bool, onchainFixedSalesOnly: Bool) -> CurrencyFilter {
            switch source {
            case .collection:
                return self.supported(forCrafting: forCrafting, onchainFixedSalesOnly: onchainFixedSalesOnly)
            case .market:
                return [.stars, .ton]
            }
        }

        func requestFlags(forCrafting: Bool) -> Int32 {
            return self.intersection(CurrencyFilter.supported(forCrafting: forCrafting)).rawValue
        }
    }

    /// Where the lots come from: one collection (`payments.getResaleStarGifts`), or the Gift Market across
    /// collections (`payments.getResaleStarGiftsMerged`, with `updateGiftIds` and `updateQuery`).
    public enum Source: Equatable {
        case collection(giftId: Int64)
        case market
    }

    public enum Sorting: Equatable {
        case date
        case value
        /// Price, high to low: the market only (`sort_desc`).
        case valueDescending
        case number
    }
    
    public enum Attribute: Equatable, Hashable {
        case model(Int64)
        case pattern(Int64)
        case backdrop(Int32)
    }
    
    public struct State: Equatable {
        public enum DataState: Equatable {
            case loading
            case ready(canLoadMore: Bool, nextOffset: String?)
        }
        
        public var sorting: Sorting
        public var filterAttributes: [Attribute]
        public var currencyFilter: CurrencyFilter
        public var starsOnly: Bool {
            return self.currencyFilter == .stars
        }
        public var gifts: [StarGift]
        public var attributes: [StarGift.UniqueGift.Attribute]
        public var attributeCount: [Attribute: Int32]
        public var count: Int32?
        /// How many gifts under the same filters are off the market, once the last page has loaded.
        public var unlistedCount: Int32?
        public var dataState: ResaleGiftsContext.State.DataState
        public var giftIds: [Int64]
        public var query: String?
    }
    
    private let queue: Queue = .mainQueue()
    private let impl: QueueLocalObject<ResaleGiftsContextImpl>
    
    public var state: Signal<ResaleGiftsContext.State, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            
            self.impl.with { impl in
                disposable.set(impl.state.start(next: { value in
                    subscriber.putNext(value)
                }))
            }
            
            return disposable
        }
    }
    
    public let forCrafting: Bool
    public let source: Source
    
    /// `initialSorting` is the order the first page loads with (`.valueDescending` only for `.market`).
    /// `currencyFilter` is the filter the first page loads with. `onchainFixedSalesOnly` leaves out the on-chain lots
    /// that are not fixed sales (Fragment listings), which can only be bought into the user's own wallet: a catalog
    /// of gifts for someone else sets it. `ownListingsExcluded` leaves out the user's own lots, which they cannot buy:
    /// that catalog sets it too, while the user's own catalog keeps them to be unlisted from there.
    public init(
        account: Account,
        source: Source,
        forCrafting: Bool,
        initialSorting: Sorting = .value,
        currencyFilter: ResaleGiftsContext.CurrencyFilter = [],
        onchainFixedSalesOnly: Bool = false,
        ownListingsExcluded: Bool = false
    ) {
        self.forCrafting = forCrafting
        self.source = source
        
        let queue = self.queue
        self.impl = QueueLocalObject(queue: queue, generate: {
            return ResaleGiftsContextImpl(queue: queue, account: account, source: source, forCrafting: forCrafting, initialSorting: initialSorting, currencyFilter: currencyFilter, onchainFixedSalesOnly: onchainFixedSalesOnly, ownListingsExcluded: ownListingsExcluded)
        })
    }
    
    public func loadMore() {
        self.impl.with { impl in
            impl.loadMore()
        }
    }
    
    public func updateSorting(_ sorting: ResaleGiftsContext.Sorting) {
        self.impl.with { impl in
            impl.updateSorting(sorting)
        }
    }
    
    public func updateFilterAttributes(_ attributes: [ResaleGiftsContext.Attribute]) {
        self.impl.with { impl in
            impl.updateFilterAttributes(attributes)
        }
    }
    
    public func updateCurrencyFilter(_ filter: CurrencyFilter) {
        self.impl.with { impl in
            impl.updateCurrencyFilter(filter)
        }
    }

    /// The market's collections; empty is every collection. Any change drops the model filters (a model is one collection's).
    public func updateGiftIds(_ giftIds: [Int64]) {
        self.impl.with { impl in
            impl.updateGiftIds(giftIds)
        }
    }

    /// The market's text query (collection and attribute names); nil or empty is none.
    public func updateQuery(_ query: String?) {
        self.impl.with { impl in
            impl.updateQuery(query)
        }
    }

    public func reload() {
        self.impl.with { impl in
            impl.reload()
        }
    }
    
    public func buyStarGift(slug: String, peerId: EnginePeer.Id, price: CurrencyAmount? = nil, hideName: Bool = true, text: String? = nil, entities: [MessageTextEntity]? = nil) -> Signal<Never, BuyStarGiftError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.buyStarGift(slug: slug, peerId: peerId, price: price, hideName: hideName, text: text, entities: entities).start(error: { error in
                    subscriber.putError(error)
                }, completed: {
                    subscriber.putCompletion()
                }))
            }
            return disposable
        }
    }
    
    public func updateStarGiftResellPrice(slug: String, price: CurrencyAmount?) -> Signal<Never, UpdateStarGiftPriceError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.updateStarGiftResellPrice(slug: slug, price: price).start(error: { error in
                    subscriber.putError(error)
                }, completed: {
                    subscriber.putCompletion()
                }))
            }
            return disposable
        }
    }
    
    public func removeStarGift(gift: TelegramCore.StarGift) {
        self.impl.with { impl in
            impl.removeStarGift(gift: gift)
        }
    }
  

    public var currentState: ResaleGiftsContext.State? {
        var state: ResaleGiftsContext.State?
        self.impl.syncWith { impl in
            state = impl._state
        }
        return state
    }
}

/// Which attribute catalog a resale request reads: `getResaleStarGiftsMerged` has one for every request,
/// `getResaleStarGifts` one per collection. The key follows the method `ResaleGiftsContextImpl.loadMore` calls.
private enum ResaleGiftsCatalogKey: Hashable {
    case merged
    case collection(Int64)

    init(source: ResaleGiftsContext.Source, giftIds: [Int64], query: String?, sorting: ResaleGiftsContext.Sorting) {
        switch source {
        case let .collection(giftId):
            self = .collection(giftId)
        case .market:
            if giftIds.count == 1 && query == nil && sorting != .valueDescending {
                self = .collection(giftIds[0])
            } else {
                self = .merged
            }
        }
    }
}

private func resaleGiftsCatalogEntryId(_ key: ResaleGiftsCatalogKey) -> ItemCacheEntryId {
    let cacheKey = ValueBoxKey(length: 9)
    switch key {
    case .merged:
        cacheKey.setUInt8(0, value: 0)
        cacheKey.setInt64(1, value: 0)
    case let .collection(giftId):
        cacheKey.setUInt8(0, value: 1)
        cacheKey.setInt64(1, value: giftId)
    }
    return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedResaleGiftsCatalogs, key: cacheKey)
}

/// A resale request's attribute catalog with the hash the server sent for it.
private final class ResaleGiftsCatalog: Codable, Equatable {
    let attributes: [StarGift.UniqueGift.Attribute]
    let hash: Int64

    init(attributes: [StarGift.UniqueGift.Attribute], hash: Int64) {
        self.attributes = attributes
        self.hash = hash
    }

    static func ==(lhs: ResaleGiftsCatalog, rhs: ResaleGiftsCatalog) -> Bool {
        return lhs.hash == rhs.hash && lhs.attributes == rhs.attributes
    }
}

func giftUpgradesId(giftId: Int64) -> ItemCacheEntryId {
    let cacheKey = ValueBoxKey(length: 8)
    cacheKey.setInt64(0, value: giftId)
    return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedGiftUpgradesAttributes, key: cacheKey)
}

final class CachedStartGiftUpgradeAttributes: Codable {
    enum CodingKeys: String, CodingKey {
        case attributes
    }
    
    var attributes: [StarGift.UniqueGift.Attribute]
    
    init(attributes: [StarGift.UniqueGift.Attribute]) {
        self.attributes = attributes
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        self.attributes = try container.decode([StarGift.UniqueGift.Attribute].self, forKey: .attributes)
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        try container.encode(self.attributes, forKey: .attributes)
    }
}

func _internal_getStarGiftUpgradeAttributes(account: Account, giftId: Int64) -> Signal<[StarGift.UniqueGift.Attribute]?, NoError> {
    return account.postbox.transaction { transaction in
        let remote = account.network.request(Api.functions.payments.getStarGiftUpgradeAttributes(giftId: giftId))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Api.payments.StarGiftUpgradeAttributes?, NoError> in
            return .single(nil)
        }
        |> mapToSignal { result -> Signal<[StarGift.UniqueGift.Attribute]?, NoError> in
            guard let result else {
                return .single(nil)
            }
            switch result {
            case let .starGiftUpgradeAttributes(starGiftUpgradeAttributesData):
                let apiAttributes = starGiftUpgradeAttributesData.attributes
                let attributes = apiAttributes.compactMap { StarGift.UniqueGift.Attribute(apiAttribute: $0) }
                return account.postbox.transaction { transaction in
                    if !attributes.isEmpty {
                        if let entry = CodableEntry(CachedStartGiftUpgradeAttributes(attributes: attributes)) {
                            transaction.putItemCacheEntry(id: giftUpgradesId(giftId: giftId), entry: entry)
                        }
                    }
                    return attributes
                }
            }
        }
        if let cachedGifts = transaction.retrieveItemCacheEntry(id: giftUpgradesId(giftId: giftId))?.get(CachedStartGiftUpgradeAttributes.self) {
            return .single(cachedGifts.attributes)
            |> then(remote)
        } else {
            return remote
        }
    }
    |> switchToLatest
}
