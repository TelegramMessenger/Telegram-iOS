#if DEBUG
import Foundation
import SwiftSignalKit

/// Telegram Premium's speed limit, simulated (Debug Settings ▸ "Simulate Speed Limit"). While on, the network gate
/// answers every media part request (`mediaPartFunctions`) once with `420 FLOOD_PREMIUM_WAIT_0` before it sends it: the
/// request's own error policy (`networkRequestErrorPolicy`) gets the answer as an engine hands over the server's, and the
/// request goes out at once, so a transfer keeps its speed and each of its parts reports the speed limit. What the
/// engines do with the server's answer is not simulated: both read FLOOD_PREMIUM_WAIT_<seconds> into the error context.
public enum NetworkSpeedLimitDebug {
    private static let current = Atomic<Bool>(value: false)
    private static let promise = ValuePromise<Bool>(false, ignoreRepeated: true)

    public static var simulatesPremiumWait: Bool {
        get {
            return NetworkSpeedLimitDebug.current.with { $0 }
        }
        set {
            let _ = NetworkSpeedLimitDebug.current.swap(newValue)
            NetworkSpeedLimitDebug.promise.set(newValue)
        }
    }

    /// `simulatesPremiumWait` as it changes, for the switch.
    public static var simulatesPremiumWaitSignal: Signal<Bool, NoError> {
        return NetworkSpeedLimitDebug.promise.get()
    }

    /// The calls the server throttles for an account without Premium, by constructor id: `upload.saveFilePart`,
    /// `upload.saveBigFilePart`, `upload.getFile`, `upload.getCdnFile`. A part sent compressed (`gzip_packed`, history
    /// import only) is not recognized.
    static let mediaPartFunctions: Set<UInt32> = [
        0xb304a621,
        0xde7b673d,
        0xbe5335be,
        0x395f69da
    ]

    /// Whether a call (its serialized function, the constructor id first, little-endian) is a media part.
    static func isMediaPart(payload: Data) -> Bool {
        if payload.count < 4 {
            return false
        }
        let constructorId = payload.withUnsafeBytes { bytes in
            return UInt32(littleEndian: bytes.loadUnaligned(as: UInt32.self))
        }
        return NetworkSpeedLimitDebug.mediaPartFunctions.contains(constructorId)
    }

    /// Hands `request`'s error policy the server's FLOOD_PREMIUM_WAIT_0, as an engine does. Its answer is not followed:
    /// the request is sent at once either way, as an engine sends it again after a wait of no seconds.
    static func answerPremiumWait(_ request: NetworkEngineRequest) {
        let _ = request.shouldContinueAfterError(NetworkEngineErrorContext(floodWaitSeconds: 0, floodWaitErrorText: "FLOOD_PREMIUM_WAIT_0", internalServerErrorCount: 0))
    }
}
#endif
