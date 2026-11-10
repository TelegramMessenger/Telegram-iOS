import Foundation
import Postbox

public struct TypingDraftBlockGroup: Equatable, PostboxCoding {
    public let id: String?
    public let noAnimate: Bool
    public let blockRange: Range<Int>

    init(id: String?, noAnimate: Bool, blockRange: Range<Int>) {
        self.id = id
        self.noAnimate = noAnimate
        self.blockRange = blockRange
    }

    public init(decoder: PostboxDecoder) {
        self.id = decoder.decodeOptionalStringForKey("id")
        self.noAnimate = decoder.decodeBoolForKey("na", orElse: false)
        let start = Int(decoder.decodeInt64ForKey("s", orElse: 0))
        let end = Int(decoder.decodeInt64ForKey("e", orElse: 0))
        self.blockRange = start ..< max(start, end)
    }

    public func encode(_ encoder: PostboxEncoder) {
        if let id = self.id {
            encoder.encodeString(id, forKey: "id")
        }
        encoder.encodeBool(self.noAnimate, forKey: "na")
        encoder.encodeInt64(Int64(self.blockRange.lowerBound), forKey: "s")
        encoder.encodeInt64(Int64(self.blockRange.upperBound), forKey: "e")
    }
}

public final class TypingDraftMessageAttribute: MessageAttribute {
    public let randomId: Int64
    public let canStop: Bool
    public let keepOnStop: Bool
    public let isStopped: Bool

    public let blockGroups: [TypingDraftBlockGroup]

    public init(randomId: Int64, canStop: Bool, keepOnStop: Bool, isStopped: Bool, blockGroups: [TypingDraftBlockGroup] = []) {
        self.randomId = randomId
        self.canStop = canStop
        self.keepOnStop = keepOnStop
        self.isStopped = isStopped
        self.blockGroups = blockGroups
    }

    // Typing drafts are never persisted, so these were preconditionFailure(). They are
    // implemented because PostboxImpl.TypingDraft's == compares attributes by encoding
    // them, and only avoids that crash today because stableVersion is bumped on every
    // write and short-circuits the comparison first.
    public init(decoder: PostboxDecoder) {
        self.randomId = decoder.decodeInt64ForKey("id", orElse: 0)
        self.canStop = decoder.decodeBoolForKey("cs", orElse: false)
        self.keepOnStop = decoder.decodeBoolForKey("ks", orElse: false)
        self.isStopped = decoder.decodeBoolForKey("st", orElse: false)
        self.blockGroups = decoder.decodeObjectArrayWithDecoderForKey("bg")
    }

    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64(self.randomId, forKey: "id")
        encoder.encodeBool(self.canStop, forKey: "cs")
        encoder.encodeBool(self.keepOnStop, forKey: "ks")
        encoder.encodeBool(self.isStopped, forKey: "st")
        if !self.blockGroups.isEmpty {
            encoder.encodeObjectArray(self.blockGroups, forKey: "bg")
        }
    }
}
