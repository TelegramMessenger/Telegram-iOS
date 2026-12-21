import Foundation
import OpusBinding

/// A voice message's audio as the models hear it (16 kHz mono floats), from its Ogg Opus decoded by libopus straight at
/// 16 kHz (`OggOpusDecoder`): no 48 kHz step and no resampler, where FFmpeg's decode and a 48 to 16 kHz conversion took
/// ~105 ms of a 95 s message on the iPhone Duo (2026-12-03). Nil when the data isn't Ogg Opus libopus can decode (the
/// caller falls back to FFmpeg).
public enum VoiceMessageAudio {
    public static func decode(oggOpus data: Data) -> [Float]? {
        guard let pcm = OggOpusDecoder.decodeMonoFloat(from: data, sampleRate: 16000), pcm.count >= MemoryLayout<Float>.size else {
            return nil
        }
        return pcm.withUnsafeBytes { raw in
            Array(raw.bindMemory(to: Float.self))
        }
    }
}
