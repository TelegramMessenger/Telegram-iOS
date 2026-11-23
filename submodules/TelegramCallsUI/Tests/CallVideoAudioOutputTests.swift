import Foundation
import XCTest
import AVFoundation
import TelegramAudio
@testable import TelegramCallsUI

/// What a 1:1 call does to its audio output while video is on (bug #302: with wired EarPods connected, the other side
/// turning on her camera moved the sound to the loudspeaker, and choosing "EarPods Microphone" in the audio menu was
/// undone within a second). The outputs come from `audioSessionOutputs`, as the call screen gets them.
final class CallVideoAudioOutputTests: XCTestCase {
    private let iPhoneMic = AudioSessionRoutePort(portType: .builtInMic, uid: "Built-In Microphone", name: "iPhone Microphone")
    private let receiver = AudioSessionRoutePort(portType: .builtInReceiver, uid: "Built-In Receiver", name: "Receiver")
    private let speaker = AudioSessionRoutePort(portType: .builtInSpeaker, uid: "Speaker", name: "Speaker")
    private let wiredHeadphones = AudioSessionRoutePort(portType: .headphones, uid: "Wired Headphones", name: "Headphones")
    /// EarPods name their microphone by the USB audio engine, not "Wired Microphone", so its port is not `.wired`.
    private let earPodsMic = AudioSessionRoutePort(portType: .headsetMic, uid: "AppleUSBAudioEngine:Apple Inc.:EarPods:1", name: "EarPods Microphone")
    /// USB-C EarPods can show up as a USB audio device on both sides of the route.
    private let earPodsUSBOutput = AudioSessionRoutePort(portType: .usbAudio, uid: "AppleUSBAudioEngine:Apple Inc.:EarPods:2", name: "EarPods")
    private let earPodsUSBMic = AudioSessionRoutePort(portType: .usbAudio, uid: "AppleUSBAudioEngine:Apple Inc.:EarPods:2", name: "EarPods Microphone")
    private let iPhoneHeadsetMic = AudioSessionRoutePort(portType: .headsetMic, uid: "Wired Microphone", name: "Headset Microphone")
    private let airPodsHFP = AudioSessionRoutePort(portType: .bluetoothHFP, uid: "AA:BB:CC:DD:EE:FF-tsco", name: "AirPods Pro")
    private let carPlay = AudioSessionRoutePort(portType: .carAudio, uid: "CarPlay", name: "CarPlay")

    private func decide(hasVideo: Bool = true, outputs: [AudioSessionRoutePort], inputs: [AudioSessionRoutePort], available: [AudioSessionRoutePort]?) -> CallVideoAudioOutputDecision {
        let route = audioSessionOutputs(route: AudioSessionRoute(outputs: outputs, inputs: inputs, availableInputs: available), hasLoudspeaker: true)
        return CallVideoAudioOutputDecision(hasVideo: hasVideo, currentOutput: route.current, availableOutputs: route.available)
    }

    // MARK: - The receiver moves to the loudspeaker

    func testVideoMovesTheReceiverToTheSpeaker() {
        let decision = self.decide(outputs: [self.receiver], inputs: [self.iPhoneMic], available: [self.iPhoneMic])
        XCTAssertEqual(decision, .switchToSpeaker)
        XCTAssertEqual(decision.output, .speaker)
    }

    func testWithoutVideoTheReceiverStays() {
        let decision = self.decide(hasVideo: false, outputs: [self.receiver], inputs: [self.iPhoneMic], available: [self.iPhoneMic])
        XCTAssertEqual(decision, .noVideo)
        XCTAssertNil(decision.output)
    }

    func testTheSpeakerStays() {
        let decision = self.decide(outputs: [self.speaker], inputs: [self.iPhoneMic], available: [self.iPhoneMic])
        XCTAssertEqual(decision, .alreadySpeaker)
        XCTAssertNil(decision.output)
    }

    /// Without `availableInputs` (the session not yet under the call's category) the route reads `.builtin` whatever
    /// is connected, wired headphones included: that placeholder must not force the speaker.
    func testAnUnreportedRouteIsLeftAlone() {
        let decision = self.decide(outputs: [self.wiredHeadphones], inputs: [self.earPodsMic], available: nil)
        XCTAssertEqual(decision, .routeUnknown)
        XCTAssertNil(decision.output)
    }

    // MARK: - Headsets and other external routes stay

    func testWiredEarPodsStay() {
        let decision = self.decide(outputs: [self.wiredHeadphones], inputs: [self.earPodsMic], available: [self.iPhoneMic, self.earPodsMic])
        XCTAssertEqual(decision, .externalRoute)
        XCTAssertNil(decision.output)
    }

    func testWiredHeadsetStays() {
        let decision = self.decide(outputs: [self.wiredHeadphones], inputs: [self.iPhoneHeadsetMic], available: [self.iPhoneMic, self.iPhoneHeadsetMic])
        XCTAssertEqual(decision, .externalRoute)
    }

    /// USB-C EarPods reported as a USB device: their microphone is a port of the generic type, which the call screen
    /// used to take for "no headset" and force the speaker over, again every second.
    func testUSBCEarPodsStay() {
        let decision = self.decide(outputs: [self.earPodsUSBOutput], inputs: [self.earPodsUSBMic], available: [self.iPhoneMic, self.earPodsUSBMic])
        XCTAssertEqual(decision, .externalRoute)
        XCTAssertNil(decision.output)
    }

    /// USB-C headphones or a DAC without a microphone, the built-in microphone in use.
    func testUSBHeadphonesWithoutMicrophoneStay() {
        let decision = self.decide(outputs: [self.earPodsUSBOutput], inputs: [self.iPhoneMic], available: [self.iPhoneMic])
        XCTAssertEqual(decision, .externalRoute)
        XCTAssertNil(decision.output)
    }

    /// The menu of the report: on the speaker with EarPods connected, "EarPods Microphone" is chosen. It must stay
    /// chosen, whichever way the route then reports it.
    func testChoosingEarPodsFromTheSpeakerStays() {
        let menu = audioSessionOutputs(route: AudioSessionRoute(outputs: [self.speaker], inputs: [self.iPhoneMic], availableInputs: [self.iPhoneMic, self.earPodsUSBMic]), hasLoudspeaker: true)
        guard let earPods = menu.available.first(where: { if case .port = $0 { return true } else { return false } }) else {
            XCTFail("EarPods are not offered: \(menu.available)")
            return
        }
        XCTAssertEqual(CallVideoAudioOutputDecision(hasVideo: true, currentOutput: earPods, availableOutputs: menu.available), .externalRoute)
        XCTAssertEqual(self.decide(outputs: [self.wiredHeadphones], inputs: [self.earPodsUSBMic], available: [self.iPhoneMic, self.earPodsUSBMic]), .externalRoute)
        XCTAssertEqual(self.decide(outputs: [self.earPodsUSBOutput], inputs: [self.earPodsUSBMic], available: [self.iPhoneMic, self.earPodsUSBMic]), .externalRoute)
    }

    func testAirPodsStay() {
        let decision = self.decide(outputs: [self.airPodsHFP], inputs: [self.airPodsHFP], available: [self.iPhoneMic, self.airPodsHFP])
        XCTAssertEqual(decision, .externalRoute)
    }

    func testCarPlayStays() {
        let decision = self.decide(outputs: [self.carPlay], inputs: [self.carPlay], available: [self.iPhoneMic, self.carPlay])
        XCTAssertEqual(decision, .externalRoute)
    }
}
