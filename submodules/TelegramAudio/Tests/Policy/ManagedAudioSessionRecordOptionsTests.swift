import XCTest

/// The configuration of a recording session (voice messages, video messages, the story camera) with Debug Settings ▸
/// "Recording: respect system microphone" (`respectsSystemRecordingInput`). With the option on the session must not
/// allow Bluetooth HFP, which offers a connected headset's hands-free microphone as an input (it replaced the
/// microphone selected system-wide, "AirPods replaced Wireless Mic Rx", bug #307), and reaches the speaker through
/// `.defaultToSpeaker` rather than the speaker port override. Both sessions get it from the same policy: the stack
/// through `audioSessionConfiguration`, the concurrent session (the default) through `mergedAudioSessionConfiguration`.
final class ManagedAudioSessionRecordOptionsTests: XCTestCase {
    private typealias Holder = (type: ManagedAudioSessionType, outputMode: AudioSessionOutputMode)

    private let allOutputModes: [AudioSessionOutputMode] = [
        .system,
        .speakerIfNoHeadphones,
        .custom(.builtin),
        .custom(.speaker),
        .custom(.headphones)
    ]

    private let recordTypes: [ManagedAudioSessionType] = [
        .record(speaker: false, video: false, withOthers: false),
        .record(speaker: false, video: false, withOthers: true),
        .record(speaker: false, video: true, withOthers: false),
        .record(speaker: false, video: true, withOthers: true),
        .record(speaker: true, video: false, withOthers: false),
        .record(speaker: true, video: false, withOthers: true),
        .record(speaker: true, video: true, withOthers: false),
        .record(speaker: true, video: true, withOthers: true)
    ]

    private let otherTypes: [ManagedAudioSessionType] = [
        .ambient,
        .play(mixWithOthers: false),
        .play(mixWithOthers: true),
        .playWithPossiblePortOverride,
        .voiceCall,
        .videoCall
    ]

    /// A single holder's options with the option on or off, for `.system` and no headphones.
    private func options(_ type: ManagedAudioSessionType, optionOn: Bool) -> AudioSessionCategoryOptions {
        return audioSessionConfiguration(
            for: type,
            outputMode: .system,
            headphones: false,
            respectsSystemRecordingInput: optionOn
        ).options
    }

    // MARK: - The option off: what every session had before

    func testOptionOffIsTheDefaultAndKeepsTheRecordOptions() {
        for type in self.recordTypes + self.otherTypes {
            for outputMode in self.allOutputModes {
                for headphones in [false, true] {
                    XCTAssertEqual(
                        audioSessionConfiguration(for: type, outputMode: outputMode, headphones: headphones),
                        audioSessionConfiguration(
                            for: type,
                            outputMode: outputMode,
                            headphones: headphones,
                            respectsSystemRecordingInput: false
                        ),
                        "\(type) \(outputMode) headphones=\(headphones)"
                    )
                }
            }
        }
        let voice: ManagedAudioSessionType = .record(speaker: false, video: false, withOthers: false)
        XCTAssertEqual(self.options(voice, optionOn: false), [.allowBluetoothHFP])
        let video: ManagedAudioSessionType = .record(speaker: false, video: true, withOthers: false)
        XCTAssertEqual(self.options(video, optionOn: false), [.allowBluetoothHFP, .allowBluetoothA2DP])
        let camera: ManagedAudioSessionType = .record(speaker: false, video: true, withOthers: true)
        XCTAssertEqual(
            self.options(camera, optionOn: false),
            [.allowBluetoothHFP, .allowBluetoothA2DP, .mixWithOthers]
        )
    }

    // MARK: - The option on

    /// Without HFP, A2DP keeps a Bluetooth headset as the output (the start tone, the camera's monitoring) while the
    /// input stays the system's choice. The category and the mode do not change.
    func testOptionOnNeverAllowsBluetoothHFPForARecording() {
        for type in self.recordTypes {
            for outputMode in self.allOutputModes {
                for headphones in [false, true] {
                    let on = audioSessionConfiguration(
                        for: type,
                        outputMode: outputMode,
                        headphones: headphones,
                        respectsSystemRecordingInput: true
                    )
                    let off = audioSessionConfiguration(for: type, outputMode: outputMode, headphones: headphones)
                    let label = "\(type) \(outputMode) headphones=\(headphones)"
                    XCTAssertFalse(on.options.contains(.allowBluetoothHFP), label)
                    XCTAssertTrue(on.options.contains(.allowBluetoothA2DP), label)
                    XCTAssertEqual(on.category, off.category, label)
                    XCTAssertEqual(on.mode, off.mode, label)
                    XCTAssertEqual(on.options.contains(.mixWithOthers), off.options.contains(.mixWithOthers), label)
                }
            }
        }
    }

    /// `speaker: false` plays out of the speaker unless headphones are connected. By default the speaker port override
    /// does that; with the option on the session asks for the speaker as its default output instead.
    func testOptionOnReachesTheSpeakerThroughTheCategory() {
        let voice: ManagedAudioSessionType = .record(speaker: false, video: false, withOthers: false)
        XCTAssertEqual(self.options(voice, optionOn: true), [.allowBluetoothA2DP, .defaultToSpeaker])
        let voiceWithTone: ManagedAudioSessionType = .record(speaker: true, video: false, withOthers: false)
        XCTAssertEqual(self.options(voiceWithTone, optionOn: true), [.allowBluetoothA2DP])
        let mixingVoiceWithTone: ManagedAudioSessionType = .record(speaker: true, video: false, withOthers: true)
        XCTAssertEqual(
            self.options(mixingVoiceWithTone, optionOn: true),
            [.allowBluetoothA2DP, .mixWithOthers]
        )
    }

    /// The story camera's session, `.record(speaker: false, video: true, withOthers: true)` (`CameraScreen`).
    func testOptionOnGivesTheStoryCameraItsOptionsWithoutHFP() {
        let camera: ManagedAudioSessionType = .record(speaker: false, video: true, withOthers: true)
        XCTAssertEqual(
            audioSessionConfiguration(
                for: camera,
                outputMode: .system,
                headphones: false,
                respectsSystemRecordingInput: true
            ),
            AudioSessionConfiguration(
                category: .playAndRecord,
                mode: .videoRecording,
                options: [.allowBluetoothA2DP, .mixWithOthers, .defaultToSpeaker]
            )
        )
    }

    func testOptionOnLeavesEverySessionButARecordingAlone() {
        for type in self.otherTypes {
            for outputMode in self.allOutputModes {
                for headphones in [false, true] {
                    XCTAssertEqual(
                        audioSessionConfiguration(
                            for: type,
                            outputMode: outputMode,
                            headphones: headphones,
                            respectsSystemRecordingInput: true
                        ),
                        audioSessionConfiguration(for: type, outputMode: outputMode, headphones: headphones),
                        "\(type) \(outputMode) headphones=\(headphones)"
                    )
                }
            }
        }
    }

    // MARK: - The concurrent session's union

    func testOptionOnUnionOfOneHolderIsThatHoldersConfiguration() {
        for type in self.recordTypes + self.otherTypes {
            for outputMode in self.allOutputModes {
                for headphones in [false, true] {
                    XCTAssertEqual(
                        mergedAudioSessionConfiguration(
                            [(type: type, outputMode: outputMode)],
                            headphones: headphones,
                            respectsSystemRecordingInput: true
                        ),
                        audioSessionConfiguration(
                            for: type,
                            outputMode: outputMode,
                            headphones: headphones,
                            respectsSystemRecordingInput: true
                        ),
                        "\(type) \(outputMode) headphones=\(headphones)"
                    )
                }
            }
        }
    }

    /// Next to any holder but a call, no one brings HFP back into a recording's session, and the speaker as the default
    /// output comes only from a `speaker: false` recorder.
    func testOptionOnRecordingNextToAPlayerNeverAllowsBluetoothHFP() {
        for recorder in self.recordTypes {
            guard case let .record(speaker, _, _) = recorder else {
                continue
            }
            for other in self.otherTypes where AudioSessionHolderClass(other) != .call {
                for outputMode in self.allOutputModes {
                    let recorderHolder: Holder = (type: recorder, outputMode: .system)
                    let otherHolder: Holder = (type: other, outputMode: outputMode)
                    for holders in [[recorderHolder, otherHolder], [otherHolder, recorderHolder]] {
                        let label = "\(recorder) + \(other) \(outputMode)"
                        guard let merged = mergedAudioSessionConfiguration(
                            holders,
                            headphones: false,
                            respectsSystemRecordingInput: true
                        ) else {
                            XCTFail("no configuration: \(label)")
                            continue
                        }
                        XCTAssertEqual(merged.category, .playAndRecord, label)
                        XCTAssertFalse(merged.options.contains(.allowBluetoothHFP), label)
                        XCTAssertTrue(merged.options.contains(.allowBluetoothA2DP), label)
                        XCTAssertEqual(merged.options.contains(.defaultToSpeaker), !speaker, label)
                    }
                }
            }
        }
    }

    /// A call's configuration is a fixed point: a voice message recorded during a call joins the call's session, HFP
    /// included, whatever the option says.
    func testOptionOnDoesNotChangeACallsSession() {
        let call = audioSessionConfiguration(for: .voiceCall, outputMode: .system, headphones: false)
        for recorder in self.recordTypes {
            let recorderHolder: Holder = (type: recorder, outputMode: .system)
            let callHolder: Holder = (type: .voiceCall, outputMode: .system)
            for holders in [[recorderHolder, callHolder], [callHolder, recorderHolder]] {
                XCTAssertEqual(
                    mergedAudioSessionConfiguration(holders, headphones: false, respectsSystemRecordingInput: true),
                    call,
                    "\(recorder)"
                )
            }
        }
        XCTAssertTrue(call.options.contains(.allowBluetoothHFP))
    }
}
