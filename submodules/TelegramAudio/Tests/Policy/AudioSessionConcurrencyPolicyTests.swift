import XCTest

/// Host tests for `AudioSessionConcurrencyPolicy.swift`, compiled together with it (and the value
/// types it uses) into one test module, so no simulator is involved.
final class AudioSessionConcurrencyPolicyTests: XCTestCase {
    private let allOutputModes: [AudioSessionOutputMode] = [
        .system,
        .speakerIfNoHeadphones,
        .custom(.builtin),
        .custom(.speaker),
        .custom(.headphones)
    ]

    private let allTypes: [ManagedAudioSessionType] = [
        .ambient,
        .play(mixWithOthers: false),
        .play(mixWithOthers: true),
        .playWithPossiblePortOverride,
        .record(speaker: false, video: false, withOthers: false),
        .record(speaker: true, video: false, withOthers: true),
        .record(speaker: false, video: true, withOthers: true),
        .record(speaker: false, video: true, withOthers: false),
        .voiceCall,
        .videoCall
    ]

    // MARK: - The single-holder table (what ManagedAudioSessionImpl applies)

    func testSingleHolderConfigurationTable() {
        func check(_ type: ManagedAudioSessionType, outputMode: AudioSessionOutputMode = .system, headphones: Bool = false, category: AudioSessionCategory, mode: AudioSessionMode, options: AudioSessionCategoryOptions, line: UInt = #line) {
            let configuration = audioSessionConfiguration(for: type, outputMode: outputMode, headphones: headphones)
            XCTAssertEqual(configuration, AudioSessionConfiguration(category: category, mode: mode, options: options), "\(type) \(outputMode) headphones=\(headphones)", line: line)
        }
        check(.ambient, category: .ambient, mode: .default, options: [.mixWithOthers])
        check(.play(mixWithOthers: false), category: .playback, mode: .default, options: [])
        check(.play(mixWithOthers: true), category: .playback, mode: .default, options: [.mixWithOthers])
        // The voice player needs playAndRecord only to reach the receiver.
        check(.playWithPossiblePortOverride, outputMode: .system, category: .playAndRecord, mode: .default, options: [.allowBluetoothA2DP])
        check(.playWithPossiblePortOverride, outputMode: .custom(.speaker), category: .playAndRecord, mode: .default, options: [.allowBluetoothA2DP])
        check(.playWithPossiblePortOverride, outputMode: .speakerIfNoHeadphones, category: .playback, mode: .default, options: [])
        check(.playWithPossiblePortOverride, outputMode: .custom(.builtin), category: .playback, mode: .default, options: [])
        check(.playWithPossiblePortOverride, outputMode: .system, headphones: true, category: .playback, mode: .default, options: [])
        check(.record(speaker: false, video: false, withOthers: false), category: .playAndRecord, mode: .default, options: [.allowBluetoothHFP])
        check(.record(speaker: true, video: false, withOthers: true), category: .playAndRecord, mode: .default, options: [.allowBluetoothHFP, .mixWithOthers])
        check(.record(speaker: false, video: true, withOthers: true), category: .playAndRecord, mode: .videoRecording, options: [.allowBluetoothHFP, .allowBluetoothA2DP, .mixWithOthers])
        check(.voiceCall, category: .playAndRecord, mode: .voiceChat, options: [.allowBluetoothHFP, .allowBluetoothA2DP, .mixWithOthers])
        check(.videoCall, category: .playAndRecord, mode: .videoChat, options: [.allowBluetoothHFP, .allowBluetoothA2DP, .mixWithOthers])
    }

    func testOnlyMixableOutputOnlySessionsBounce() {
        for type in self.allTypes {
            let configuration = audioSessionConfiguration(for: type, outputMode: .system, headphones: false)
            let expected: Bool
            switch type {
            case .ambient, .play(mixWithOthers: true):
                expected = true
            default:
                expected = false
            }
            XCTAssertEqual(configuration.bouncesBeforeApplying, expected, "\(type)")
        }
    }

    // MARK: - Union

    func testUnionOfOneHolderIsThatHoldersConfiguration() {
        for type in self.allTypes {
            for outputMode in self.allOutputModes {
                for headphones in [false, true] {
                    XCTAssertEqual(
                        mergedAudioSessionConfiguration([(type: type, outputMode: outputMode)], headphones: headphones),
                        audioSessionConfiguration(for: type, outputMode: outputMode, headphones: headphones),
                        "\(type) \(outputMode) headphones=\(headphones)"
                    )
                }
            }
        }
    }

    func testUnionWithACallIsExactlyTheCallsConfiguration() {
        let call = audioSessionConfiguration(for: .voiceCall, outputMode: .system, headphones: false)
        for type in self.allTypes where AudioSessionHolderClass(type) != .call {
            for outputMode in self.allOutputModes {
                XCTAssertEqual(mergedAudioSessionConfiguration([(type: type, outputMode: outputMode), (type: .voiceCall, outputMode: .custom(.speaker))], headphones: false), call, "\(type) \(outputMode)")
                XCTAssertEqual(mergedAudioSessionConfiguration([(type: .voiceCall, outputMode: .system), (type: type, outputMode: outputMode)], headphones: false), call, "\(type) \(outputMode)")
            }
        }
    }

    func testUnionNeverDropsAnythingAHolderNeeds() {
        for first in self.allTypes where AudioSessionHolderClass(first) != .call {
            for second in self.allTypes where AudioSessionHolderClass(second) != .call {
                for outputMode in self.allOutputModes {
                    guard let merged = mergedAudioSessionConfiguration([(type: first, outputMode: outputMode), (type: second, outputMode: .system)], headphones: false) else {
                        XCTFail("no configuration")
                        continue
                    }
                    for (type, mode) in [(first, outputMode), (second, AudioSessionOutputMode.system)] {
                        let single = audioSessionConfiguration(for: type, outputMode: mode, headphones: false)
                        if single.category == .playAndRecord {
                            XCTAssertEqual(merged.category, .playAndRecord, "\(first) + \(second)")
                            XCTAssertTrue(merged.options.isSuperset(of: single.options.subtracting(.mixWithOthers)), "\(first) + \(second): \(merged.options.rawValue) lacks \(single.options.rawValue)")
                        }
                        if single.category == .playback {
                            XCTAssertNotEqual(merged.category, .ambient, "\(first) + \(second): a player must not end up obeying the silent switch")
                        }
                        if single.mode == .videoRecording {
                            XCTAssertEqual(merged.mode, .videoRecording, "\(first) + \(second)")
                        }
                        if !single.isMixable {
                            XCTAssertFalse(merged.isMixable, "\(first) + \(second): a holder that interrupts other apps must keep doing so")
                        }
                    }
                }
            }
        }
    }

    func testUnionMixesOnlyIfEveryoneMixes() {
        let recording: ManagedAudioSessionType = .record(speaker: false, video: false, withOthers: true)
        XCTAssertEqual(
            mergedAudioSessionConfiguration([(type: recording, outputMode: .system), (type: .ambient, outputMode: .system)], headphones: false),
            AudioSessionConfiguration(category: .playAndRecord, mode: .default, options: [.allowBluetoothHFP, .mixWithOthers])
        )
        XCTAssertEqual(
            mergedAudioSessionConfiguration([(type: recording, outputMode: .system), (type: .play(mixWithOthers: false), outputMode: .system)], headphones: false),
            AudioSessionConfiguration(category: .playAndRecord, mode: .default, options: [.allowBluetoothHFP])
        )
        XCTAssertEqual(
            mergedAudioSessionConfiguration([(type: .ambient, outputMode: .system), (type: .play(mixWithOthers: true), outputMode: .system)], headphones: false),
            AudioSessionConfiguration(category: .playback, mode: .default, options: [.mixWithOthers])
        )
    }

    func testOutputOnlyUnionCarriesNoBluetoothInputOptions() {
        let merged = mergedAudioSessionConfiguration([(type: .playWithPossiblePortOverride, outputMode: .speakerIfNoHeadphones), (type: .play(mixWithOthers: false), outputMode: .system)], headphones: false)
        XCTAssertEqual(merged, AudioSessionConfiguration(category: .playback, mode: .default, options: []))
    }

    // MARK: - The compatibility matrix

    func testCompatibilityMatrix() {
        let call: ManagedAudioSessionType = .voiceCall
        let mixingRecorder: ManagedAudioSessionType = .record(speaker: false, video: false, withOthers: true)
        let recorder: ManagedAudioSessionType = .record(speaker: false, video: false, withOthers: false)
        let player: ManagedAudioSessionType = .play(mixWithOthers: false)
        let mixable: ManagedAudioSessionType = .ambient

        let expected: [(ManagedAudioSessionType, [AudioSessionHolderRelation])] = [
            // newer:            older: call,              recorder,            player,              mixable
            (call, [.newerWaitsForOlder, .newerSuspendsOlder, .newerSuspendsOlder, .newerSuspendsOlder]),
            (mixingRecorder, [.newerWaitsForOlder, .newerSuspendsOlder, .coexist, .coexist]),
            (recorder, [.newerWaitsForOlder, .newerSuspendsOlder, .newerSuspendsOlder, .newerSuspendsOlder]),
            (player, [.coexist, .coexist, .newerSuspendsOlder, .coexist]),
            (mixable, [.coexist, .coexist, .coexist, .coexist])
        ]
        for (newer, relations) in expected {
            for (older, relation) in zip([call, recorder, player, mixable], relations) {
                XCTAssertEqual(audioSessionHolderRelation(newer: newer, older: older), relation, "\(newer) over \(older)")
            }
        }
        // The other members of each class behave like the representative.
        XCTAssertEqual(audioSessionHolderRelation(newer: .videoCall, older: .voiceCall), .newerWaitsForOlder)
        XCTAssertEqual(audioSessionHolderRelation(newer: .playWithPossiblePortOverride, older: .play(mixWithOthers: false)), .newerSuspendsOlder)
        XCTAssertEqual(audioSessionHolderRelation(newer: .play(mixWithOthers: true), older: .voiceCall), .coexist)
        XCTAssertEqual(audioSessionHolderRelation(newer: mixingRecorder, older: mixingRecorder), .newerSuspendsOlder)
    }

    // MARK: - Admission

    func testPlayersAreAdmittedUnderACall() {
        XCTAssertEqual(audioSessionAdmission([.voiceCall, .play(mixWithOthers: false), .ambient]), [.admitted, .admitted, .admitted])
    }

    func testNothingJoinsACallBeforeItsSessionIsLive() {
        // Ringing, or dialing before CallKit's didActivate: media tapped now waits, as with the stack.
        XCTAssertEqual(audioSessionAdmission([.voiceCall, .play(mixWithOthers: false), .ambient], callSessionIsLive: false), [.admitted, .waiting, .waiting])
        // What was there before the call is suspended by it either way.
        XCTAssertEqual(audioSessionAdmission([.play(mixWithOthers: false), .voiceCall], callSessionIsLive: false), [.suspended, .admitted])
        // Without a call the flag means nothing.
        XCTAssertEqual(audioSessionAdmission([.play(mixWithOthers: false), .ambient], callSessionIsLive: false), [.admitted, .admitted])
    }

    func testARecorderWaitsBehindACallAndTakesNothingWhileWaiting() {
        // The recorder would suspend the player if it were admitted; while it waits it must not.
        let recorder: ManagedAudioSessionType = .record(speaker: false, video: false, withOthers: false)
        XCTAssertEqual(audioSessionAdmission([.voiceCall, .play(mixWithOthers: false), recorder]), [.admitted, .admitted, .waiting])
    }

    // MARK: - Recording during calls

    private let voiceMessage = AudioSessionPolicyHolder(type: .voiceMessageRecording(beginWithTone: false, pauseMusicOnRecording: false), recordsDuringCalls: true)

    func testARecorderThatRecordsDuringCallsCoexistsWithACall() {
        XCTAssertEqual(audioSessionAdmission([AudioSessionPolicyHolder(type: .voiceCall), self.voiceMessage]), [.admitted, .admitted])
    }

    func testARecorderThatRecordsDuringCallsWaitsUntilTheCallsSessionIsLive() {
        XCTAssertEqual(audioSessionAdmission([AudioSessionPolicyHolder(type: .voiceCall), self.voiceMessage], callSessionIsLive: false), [.admitted, .waiting])
    }

    func testACallStillSuspendsARecorderThatRecordsDuringCalls() {
        XCTAssertEqual(audioSessionAdmission([self.voiceMessage, AudioSessionPolicyHolder(type: .voiceCall)]), [.suspended, .admitted])
    }

    func testASecondCallWaitsForTheFirst() {
        XCTAssertEqual(audioSessionAdmission([.voiceCall, .voiceCall]), [.admitted, .waiting])
    }

    func testACallSuspendsWhatWasThereBefore() {
        XCTAssertEqual(audioSessionAdmission([.play(mixWithOthers: false), .ambient, .voiceCall]), [.suspended, .suspended, .admitted])
    }

    func testOnlyTheNewestForegroundPlayerPlays() {
        XCTAssertEqual(audioSessionAdmission([.play(mixWithOthers: false), .playWithPossiblePortOverride, .play(mixWithOthers: false)]), [.suspended, .suspended, .admitted])
    }

    func testASuspendedHolderSuspendsNoOne() {
        // The non-mixing recorder would pause the ambient sound, but a newer (mixing) recorder has
        // replaced it, and the mixing one lets the sound play.
        let recorder: ManagedAudioSessionType = .record(speaker: false, video: false, withOthers: false)
        let mixingRecorder: ManagedAudioSessionType = .record(speaker: false, video: false, withOthers: true)
        XCTAssertEqual(audioSessionAdmission([.ambient, recorder, mixingRecorder]), [.admitted, .suspended, .admitted])
        XCTAssertEqual(audioSessionAdmission([.ambient, recorder, .voiceCall, .play(mixWithOthers: false)]), [.suspended, .suspended, .admitted, .admitted])
    }

    func testMixingRecordingPlaysAlongsidePlayback() {
        XCTAssertEqual(audioSessionAdmission([.play(mixWithOthers: false), .record(speaker: false, video: true, withOthers: true)]), [.admitted, .admitted])
        XCTAssertEqual(audioSessionAdmission([.play(mixWithOthers: false), .record(speaker: false, video: true, withOthers: false)]), [.suspended, .admitted])
    }

    func testPlaybackDoesNotStopARecording() {
        XCTAssertEqual(audioSessionAdmission([.record(speaker: false, video: false, withOthers: false), .play(mixWithOthers: false)]), [.admitted, .admitted])
    }

    // MARK: - Route owner

    func testRouteOwnerIsTheHighestClassThenTheNewest() {
        XCTAssertEqual(audioSessionRouteOwner([]), nil)
        XCTAssertEqual(audioSessionRouteOwner([.voiceCall, .play(mixWithOthers: false)]), 0)
        XCTAssertEqual(audioSessionRouteOwner([.play(mixWithOthers: false), .record(speaker: false, video: false, withOthers: true), .ambient]), 1)
        XCTAssertEqual(audioSessionRouteOwner([.ambient, .play(mixWithOthers: false)]), 1)
        XCTAssertEqual(audioSessionRouteOwner([.ambient, .play(mixWithOthers: true)]), 1)
    }
}
