import XCTest

final class CameraAudioWriterFormatTests: XCTestCase {
    /// The built-in microphone and a Bluetooth headset's (HFP 8/16/24 kHz, mono) are written as they come, with their
    /// own channel layout, as before (#288).
    func testBuiltInAndBluetoothFormatsAreWrittenAsTheyCome() {
        for sampleRate in [8000.0, 16000.0, 24000.0, 44100.0, 48000.0] {
            for channelCount in [1, 2] {
                let format = CameraAudioWriterFormat(inputSampleRate: sampleRate, inputChannelCount: channelCount)
                XCTAssertEqual(format, CameraAudioWriterFormat(sampleRate: sampleRate, channelCount: channelCount, isInputFormat: true))
            }
        }
    }

    /// A USB microphone or interface can run above 48 kHz, which the AAC encoder does not take: the track is written at
    /// 48 kHz, or 44.1 kHz for that family's multiples.
    func testSampleRatesAboveWhatAACTakesAreLowered() {
        XCTAssertEqual(CameraAudioWriterFormat(inputSampleRate: 96000.0, inputChannelCount: 1), CameraAudioWriterFormat(sampleRate: 48000.0, channelCount: 1, isInputFormat: false))
        XCTAssertEqual(CameraAudioWriterFormat(inputSampleRate: 192000.0, inputChannelCount: 2), CameraAudioWriterFormat(sampleRate: 48000.0, channelCount: 2, isInputFormat: false))
        XCTAssertEqual(CameraAudioWriterFormat(inputSampleRate: 88200.0, inputChannelCount: 2), CameraAudioWriterFormat(sampleRate: 44100.0, channelCount: 2, isInputFormat: false))
        XCTAssertEqual(CameraAudioWriterFormat(inputSampleRate: 176400.0, inputChannelCount: 1), CameraAudioWriterFormat(sampleRate: 44100.0, channelCount: 1, isInputFormat: false))
    }

    /// A rate AAC has no table for is written at the nearest one it has.
    func testOtherUnsupportedSampleRatesTakeTheNearestSupportedOne() {
        XCTAssertEqual(CameraAudioWriterFormat(inputSampleRate: 47999.0, inputChannelCount: 1).sampleRate, 48000.0)
        XCTAssertEqual(CameraAudioWriterFormat(inputSampleRate: 37800.0, inputChannelCount: 1).sampleRate, 32000.0)
        XCTAssertEqual(CameraAudioWriterFormat(inputSampleRate: 4000.0, inputChannelCount: 1).sampleRate, 8000.0)
    }

    /// An interface with more than two inputs is written mono: a 64 kbps AAC track takes one or two channels, and a
    /// discrete layout has no stereo pair to keep.
    func testMoreThanTwoChannelsAreWrittenMono() {
        XCTAssertEqual(CameraAudioWriterFormat(inputSampleRate: 48000.0, inputChannelCount: 4), CameraAudioWriterFormat(sampleRate: 48000.0, channelCount: 1, isInputFormat: false))
        XCTAssertEqual(CameraAudioWriterFormat(inputSampleRate: 96000.0, inputChannelCount: 18), CameraAudioWriterFormat(sampleRate: 48000.0, channelCount: 1, isInputFormat: false))
    }

    /// A format the stream description does not give is not guessed at: the fallback.
    func testMissingOrInvalidFormatsTakeTheFallback() {
        XCTAssertEqual(CameraAudioWriterFormat(inputSampleRate: 0.0, inputChannelCount: 1), .fallback)
        XCTAssertEqual(CameraAudioWriterFormat(inputSampleRate: .nan, inputChannelCount: 1), .fallback)
        XCTAssertEqual(CameraAudioWriterFormat(inputSampleRate: .infinity, inputChannelCount: 2), .fallback)
        XCTAssertEqual(CameraAudioWriterFormat(inputSampleRate: 48000.0, inputChannelCount: 0), .fallback)
    }

    func testFallbackIsMono48kHz() {
        XCTAssertEqual(CameraAudioWriterFormat.fallback, CameraAudioWriterFormat(sampleRate: 48000.0, channelCount: 1, isInputFormat: false))
    }

    /// The formats a writer tries, in order: the input's format with its own layout, the same rate and channels with a
    /// plain mono or stereo layout (a USB device's discrete layout is one AAC rejects at any rate, which USB-C EarPods
    /// on the legacy recorder hit for every buffer), then the fallback; none twice.
    func testCandidatesTryAPlainLayoutBeforeTheFallback() {
        let builtIn = CameraAudioWriterFormat(inputSampleRate: 48000.0, inputChannelCount: 1)
        XCTAssertEqual(builtIn.candidates, [builtIn, .fallback])
        let stereo = CameraAudioWriterFormat(inputSampleRate: 48000.0, inputChannelCount: 2)
        XCTAssertEqual(stereo.candidates, [stereo, CameraAudioWriterFormat(sampleRate: 48000.0, channelCount: 2, isInputFormat: false), .fallback])
        let headset = CameraAudioWriterFormat(inputSampleRate: 44100.0, inputChannelCount: 1)
        XCTAssertEqual(headset.candidates, [headset, CameraAudioWriterFormat(sampleRate: 44100.0, channelCount: 1, isInputFormat: false), .fallback])
        let usb = CameraAudioWriterFormat(inputSampleRate: 96000.0, inputChannelCount: 1)
        XCTAssertEqual(usb.candidates, [.fallback])
        let usbStereo = CameraAudioWriterFormat(inputSampleRate: 96000.0, inputChannelCount: 2)
        XCTAssertEqual(usbStereo.candidates, [usbStereo, .fallback])
        let invalid = CameraAudioWriterFormat(inputSampleRate: 0.0, inputChannelCount: 0)
        XCTAssertEqual(invalid.candidates, [.fallback])
    }
}
