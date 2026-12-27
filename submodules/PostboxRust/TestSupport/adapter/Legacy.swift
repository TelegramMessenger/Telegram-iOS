import Foundation
import Postbox

private final class LegacyProbeMedia: Media {
    static let register: Void = declareEncodable(LegacyProbeMedia.self, f: { LegacyProbeMedia(decoder: $0) })

    let id: MediaId?
    let peerIds: [PeerId] = []

    init(decoder: PostboxDecoder) {
        self.id = decoder.decodeOptionalInt64ForKey("i").map { MediaId(namespace: 1, id: $0) }
    }

    func encode(_ encoder: PostboxEncoder) {
        if let id {
            encoder.encodeInt64(id.id, forKey: "i")
        }
    }

    func isEqual(to other: Media) -> Bool {
        guard let other = other as? LegacyProbeMedia else { return false }
        return self.id == other.id
    }

    func isSemanticallyEqual(to other: Media) -> Bool {
        return self.isEqual(to: other)
    }
}

func legacyProbe(_ op: [Any]) -> [Any] {
    _ = LegacyProbeMedia.register
    return upgradesProbe(op)
}
