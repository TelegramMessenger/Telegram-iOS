import Foundation

/// The format a round video's AAC track is written in, decided from the microphone's.
///
/// The recorders used to copy the microphone's sample rate and channel count into the AAC writer's settings. The
/// built-in microphone and a Bluetooth headset's give formats the encoder takes, but a USB-C microphone or audio
/// interface can run at 96 kHz and up, or with more than two inputs, and the writer rejects the settings: the recording
/// then fails, or never starts (#288). Such a format is now written at a rate and channel count the encoder takes, and
/// every format the encoder takes is written as it comes, with its own channel layout, as before. Kept free of
/// AVFoundation so the decision runs in the host tests.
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

    /// The formats to try in order: this one, then the fallback.
    public var candidates: [CameraAudioWriterFormat] {
        return self == .fallback ? [self] : [self, .fallback]
    }

    public var logDescription: String {
        return "\(Int(self.sampleRate)) Hz, \(self.channelCount) ch\(self.isInputFormat ? " (as the input)" : " (converted)")"
    }
}
