import Foundation
import TgVoipWebrtc
import TelegramCore
import HLSPlayback

// A video or unified part's media slice: the bytes its header points at (BroadcastPartHeaderParse; the spec's "Wire
// formats"). Nil when the header cannot be read.
public func broadcastPartSlice(_ data: Data) -> Data? {
    var info = BroadcastPartHeaderInfo()
    let parsed = data.withUnsafeBytes { raw -> Bool in
        guard let base = raw.bindMemory(to: UInt8.self).baseAddress else {
            return false
        }
        return BroadcastPartHeaderParse(base, raw.count, &info)
    }
    guard parsed, info.sliceOffset <= data.count, info.sliceOffset + info.sliceSize <= data.count else {
        return nil
    }
    let start = data.startIndex + info.sliceOffset
    return data.subdata(in: start ..< start + info.sliceSize)
}

// The bandwidth estimate's network class (HLSBandwidthStore), as the native HLS player keys it: cellular is one class,
// since the radio technology changes under a playing stream.
public func broadcastNetworkClass(_ networkType: NetworkType) -> HLSNetworkClass {
    switch networkType {
    case .none:
        return HLSNetworkClass("none")
    case .wifi:
        return HLSNetworkClass("wifi")
    case .cellular:
        return HLSNetworkClass("cellular")
    }
}
