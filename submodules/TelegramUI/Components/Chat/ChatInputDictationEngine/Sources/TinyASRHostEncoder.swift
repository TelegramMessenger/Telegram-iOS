import Foundation
import TinyASR

/// An encoder for tinyasr's full-context passes of one file (`tinyasr_file_set_encoder`, our patch
/// `third-party/tinyasr/patches/0001-host-encoder.patch`): the app's GPU encoder. tinyasr hands it fbank features and
/// uses its output, or encodes them itself when it answers 0. A live session never calls it.
public protocol TinyASRHostEncoder: AnyObject {
    /// A pass begins whose calls are at most `maxFrames` fbank frames (the scratch is sized for it).
    func beginPass(maxFrames: Int)
    /// tinyasr's hook: te written into `output` (te x 512), or 0 for tinyasr's own encoder. Any thread, one call at a
    /// time per encoder.
    func encode(features: UnsafePointer<Float>, frames: Int, language: Int, output: UnsafeMutablePointer<Float>, capacity: Int) -> Int
    /// The pass ended (or was dropped); returns a line for the log.
    func endPass() -> String
}

/// Which encoder a whole-file pass (a message, a dictation's stop) asks for: the store's host encoder for the pack (the
/// GPU's), or tinyasr's own, with why (the app's: the killswitch, Debug Settings, a phone without the GPU path), for
/// the pass's log line.
public enum FilePassEncoder: Equatable {
    case host
    case own(reason: String)

    /// The log line of a pass on tinyasr's own encoder.
    static func ownLine(_ reason: String) -> String {
        return "file pass: tinyasr's encoder (\(reason))"
    }
}

/// What tinyasr's hook gets as `user`: the encoder, kept alive by the file for as long as tinyasr may call it.
final class TinyASRHostEncoderBox {
    let encoder: TinyASRHostEncoder

    init(_ encoder: TinyASRHostEncoder) {
        self.encoder = encoder
    }

    /// tinyasr's C hook: the box from `user`, then its encoder.
    static let hook: tinyasr_host_encoder = { user, features, frames, language, output, capacity in
        guard let user, let features, let output else {
            return 0
        }
        let box = Unmanaged<TinyASRHostEncoderBox>.fromOpaque(user).takeUnretainedValue()
        return box.encoder.encode(features: features, frames: frames, language: Int(language), output: output, capacity: capacity)
    }
}
