import Foundation

/// The format a round video's AAC track is written in, decided from the microphone's.
///
/// The recorders used to copy the microphone's sample rate, channel count and channel layout into the AAC writer's
/// settings. The built-in microphone and a Bluetooth headset's give formats the encoder takes, but a USB audio device
/// (USB-C EarPods, which the route names a wired headset microphone, a USB microphone or interface) can report a
/// discrete channel layout, which AAC rejects at any rate, run at 96 kHz and up, or have more than two inputs. The writer
/// then rejects the settings and the recording fails, or never starts (#288: CameraLegacy's recorder retried the
/// rejected settings for every buffer while the timer stayed at 0:00). Such a format is now written with a plain mono or
/// stereo layout, at a rate and channel count the encoder takes. A format the encoder takes is first tried as it comes,
/// with its own layout, as before. Kept free of AVFoundation so the decision runs in the host tests.
public struct CameraAudioWriterFormat: Equatable {
    /// The rates the AAC encoder has tables for.
    public static let aacSampleRates: [Double] = [8000.0, 11025.0, 12000.0, 16000.0, 22050.0, 24000.0, 32000.0, 44100.0, 48000.0]
    public static let maximumChannelCount = 2

    /// What a writer tries when the chosen format is not accepted.
    public static let fallback = CameraAudioWriterFormat(sampleRate: 48000.0, channelCount: 1, isInputFormat: false)

    public let sampleRate: Double
    public let channelCount: Int
    /// The microphone's own format: written with its channel layout. Otherwise the layout is plain mono or stereo, and
    /// the writer converts.
    public let isInputFormat: Bool

    public init(sampleRate: Double, channelCount: Int, isInputFormat: Bool) {
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.isInputFormat = isInputFormat
    }

    public init(inputSampleRate: Double, inputChannelCount: Int) {
        guard inputSampleRate.isFinite, inputSampleRate > 0.0, inputChannelCount > 0 else {
            self = .fallback
            return
        }
        let sampleRate: Double
        if Self.aacSampleRates.contains(inputSampleRate) {
            sampleRate = inputSampleRate
        } else if inputSampleRate > 48000.0 {
            sampleRate = inputSampleRate.truncatingRemainder(dividingBy: 44100.0) == 0.0 ? 44100.0 : 48000.0
        } else {
            sampleRate = Self.aacSampleRates.min(by: { abs($0 - inputSampleRate) < abs($1 - inputSampleRate) }) ?? 48000.0
        }
        let channelCount = inputChannelCount <= Self.maximumChannelCount ? inputChannelCount : 1
        self.init(
            sampleRate: sampleRate,
            channelCount: channelCount,
            isInputFormat: sampleRate == inputSampleRate && channelCount == inputChannelCount
        )
    }

    /// The formats to try in order: this one; for the input's own format, the same rate and channels with a plain
    /// layout; then the fallback. None twice.
    public var candidates: [CameraAudioWriterFormat] {
        var result: [CameraAudioWriterFormat] = [self]
        if self.isInputFormat {
            result.append(CameraAudioWriterFormat(sampleRate: self.sampleRate, channelCount: self.channelCount, isInputFormat: false))
        }
        result.append(.fallback)
        var unique: [CameraAudioWriterFormat] = []
        for format in result where !unique.contains(format) {
            unique.append(format)
        }
        return unique
    }

    public var logDescription: String {
        return "\(Int(self.sampleRate)) Hz, \(self.channelCount) ch\(self.isInputFormat ? " (the input's layout)" : " (plain layout)")"
    }
}
