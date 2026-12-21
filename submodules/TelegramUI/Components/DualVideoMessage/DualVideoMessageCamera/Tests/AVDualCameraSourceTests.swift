import XCTest
import AVFoundation
import CoreMedia
import DualRoundVideoModel
@testable import DualVideoMessageCamera

private final class HeldAudioSessionHost: DualCameraAudioSessionHost {
    var completions: [() -> Void] = []
    func activate(allowsOtherAudio: Bool, completion: @escaping () -> Void) {
        self.completions.append(completion)
    }
    func deactivate() {}
}

private final class CountingDelegate: DualCameraSourceDelegate {
    var interruptions = 0
    var descriptions: [String] = []
    func cameraSource(_ source: DualCameraSource, didOutputVideo sampleBuffer: CMSampleBuffer, camera: DualCameraPosition) {}
    func cameraSource(_ source: DualCameraSource, didOutputAudio sampleBuffer: CMSampleBuffer) {}
    func cameraSourceWasInterrupted(_ source: DualCameraSource, description: String) {
        self.interruptions += 1
        self.descriptions.append(description)
    }
}

/// Counts its starts (the simulator has no cameras, so a real session's state says nothing).
private final class CountingSession: AVCaptureSession {
    private(set) var startCount = 0
    private var didStart = false
    override var isRunning: Bool {
        return self.didStart
    }
    override func startRunning() {
        self.startCount += 1
        self.didStart = true
    }
    override func stopRunning() {
        self.didStart = false
    }
}

@available(iOS 17.0, *)
final class AVDualCameraSourceTests: XCTestCase {
    func testFormatWithOnlyFasterRatesIsNotUsable() {
        XCTAssertFalse(AVDualCameraSource.supportsFixed30([(min: 60.0, max: 60.0)]))
        XCTAssertFalse(AVDualCameraSource.supportsFixed30([(min: 120.0, max: 120.0), (min: 60.0, max: 60.0)]))
    }

    func testFormatWithARangeAroundThirtyIsUsable() {
        XCTAssertTrue(AVDualCameraSource.supportsFixed30([(min: 1.0, max: 30.0)]))
        XCTAssertTrue(AVDualCameraSource.supportsFixed30([(min: 30.0, max: 30.0)]))
        XCTAssertTrue(AVDualCameraSource.supportsFixed30([(min: 1.0, max: 120.0)]))
        XCTAssertTrue(AVDualCameraSource.supportsFixed30([(min: 60.0, max: 60.0), (min: 15.0, max: 30.0)]))
    }

    func testFormatWithOnlySlowerRatesIsNotUsable() {
        XCTAssertFalse(AVDualCameraSource.supportsFixed30([(min: 1.0, max: 24.0)]))
    }

    func testOwnSessionInterruptionIsForwardedOncePerNotification() {
        let source = AVDualCameraSource(audio: false, audioSessionHost: HeldAudioSessionHost(), session: CountingSession(), microphoneSession: CountingSession())
        let delegate = CountingDelegate()
        source.delegate = delegate
        NotificationCenter.default.post(name: AVCaptureSession.wasInterruptedNotification, object: source.session)
        XCTAssertEqual(delegate.interruptions, 1)
    }

    func testOwnSessionRuntimeErrorIsForwardedOncePerNotification() {
        let source = AVDualCameraSource(audio: false, audioSessionHost: HeldAudioSessionHost(), session: CountingSession(), microphoneSession: CountingSession())
        let delegate = CountingDelegate()
        source.delegate = delegate
        NotificationCenter.default.post(name: AVCaptureSession.runtimeErrorNotification, object: source.session)
        XCTAssertEqual(delegate.interruptions, 1)
    }

    /// A camera that never shows (#86) leaves no trace in the log unless the interruption says why: the session, the
    /// system's reason and how warm the phone is.
    func testAnInterruptionOfTheCamerasSaysWhyAndHowWarmThePhoneIs() {
        let source = AVDualCameraSource(audio: false, audioSessionHost: HeldAudioSessionHost(), session: CountingSession(), microphoneSession: CountingSession())
        let delegate = CountingDelegate()
        source.delegate = delegate
        NotificationCenter.default.post(name: AVCaptureSession.wasInterruptedNotification, object: source.session, userInfo: [AVCaptureSessionInterruptionReasonKey: NSNumber(value: AVCaptureSession.InterruptionReason.videoDeviceNotAvailableDueToSystemPressure.rawValue)])
        XCTAssertEqual(delegate.descriptions.count, 1)
        let description = delegate.descriptions.first ?? ""
        XCTAssertTrue(description.contains("cameras' session interrupted"), description)
        XCTAssertTrue(description.contains("system pressure"), description)
        XCTAssertTrue(description.contains("thermal state"), description)
    }

    func testAnInterruptionOfTheMicrophoneSaysItIsTheMicrophones() {
        let source = AVDualCameraSource(audio: false, audioSessionHost: HeldAudioSessionHost(), session: CountingSession(), microphoneSession: CountingSession())
        let delegate = CountingDelegate()
        source.delegate = delegate
        NotificationCenter.default.post(name: AVCaptureSession.wasInterruptedNotification, object: source.microphoneSession, userInfo: [AVCaptureSessionInterruptionReasonKey: NSNumber(value: AVCaptureSession.InterruptionReason.audioDeviceInUseByAnotherClient.rawValue)])
        let description = delegate.descriptions.first ?? ""
        XCTAssertTrue(description.contains("microphone's session interrupted"), description)
        XCTAssertTrue(description.contains("audio device in use by another client"), description)
    }

    func testARuntimeErrorSaysItsError() {
        let source = AVDualCameraSource(audio: false, audioSessionHost: HeldAudioSessionHost(), session: CountingSession(), microphoneSession: CountingSession())
        let delegate = CountingDelegate()
        source.delegate = delegate
        NotificationCenter.default.post(name: AVCaptureSession.runtimeErrorNotification, object: source.session, userInfo: [AVCaptureSessionErrorKey: NSError(domain: AVFoundationErrorDomain, code: -11819)])
        let description = delegate.descriptions.first ?? ""
        XCTAssertTrue(description.contains("cameras' session failed"), description)
        XCTAssertTrue(description.contains("AVFoundationErrorDomain -11819"), description)
    }

    func testTheLoadSaysWhetherEachSessionRuns() {
        let session = CountingSession()
        let microphoneSession = CountingSession()
        let source = AVDualCameraSource(audio: false, audioSessionHost: HeldAudioSessionHost(), session: session, microphoneSession: microphoneSession)
        session.startRunning()
        let description = source.loadDescription
        XCTAssertTrue(description.contains("cameras' session running true, interrupted false"), description)
        XCTAssertTrue(description.contains("microphone's session running false, interrupted false"), description)
    }

    func testForeignSessionInterruptionIsNotForwarded() {
        let source = AVDualCameraSource(audio: false, audioSessionHost: HeldAudioSessionHost(), session: CountingSession(), microphoneSession: CountingSession())
        let delegate = CountingDelegate()
        source.delegate = delegate
        let foreign = AVCaptureSession()
        NotificationCenter.default.post(name: AVCaptureSession.wasInterruptedNotification, object: foreign)
        NotificationCenter.default.post(name: AVCaptureSession.runtimeErrorNotification, object: foreign)
        XCTAssertEqual(delegate.interruptions, 0)
    }

    func testOwnMicrophoneInterruptionIsForwarded() {
        let source = AVDualCameraSource(audio: false, audioSessionHost: HeldAudioSessionHost(), session: CountingSession(), microphoneSession: CountingSession())
        let delegate = CountingDelegate()
        source.delegate = delegate
        NotificationCenter.default.post(name: AVCaptureSession.wasInterruptedNotification, object: source.microphoneSession)
        XCTAssertEqual(delegate.interruptions, 1)
    }

    private func makeSource() -> (source: AVDualCameraSource, host: HeldAudioSessionHost, cameras: CountingSession, microphone: CountingSession) {
        let host = HeldAudioSessionHost()
        let cameras = CountingSession()
        let microphone = CountingSession()
        return (AVDualCameraSource(audio: true, audioSessionHost: host, session: cameras, microphoneSession: microphone), host, cameras, microphone)
    }

    func testCamerasStartBeforeTheAudioSessionIsActiveAndTheMicrophoneAfter() {
        let (source, host, cameras, microphone) = self.makeSource()
        source.startRunning()
        source.sessionQueue.sync {}
        XCTAssertEqual(host.completions.count, 1)
        XCTAssertEqual(cameras.startCount, 1, "the cameras wait for the audio session")
        XCTAssertEqual(microphone.startCount, 0, "the microphone doesn't")
        host.completions[0]()
        source.sessionQueue.sync {}
        XCTAssertEqual(microphone.startCount, 1)
        XCTAssertEqual(cameras.startCount, 1)
    }

    func testStopStopsBoth() {
        let (source, host, cameras, microphone) = self.makeSource()
        source.startRunning()
        source.sessionQueue.sync {}
        host.completions[0]()
        source.stopRunning()
        source.sessionQueue.sync {}
        XCTAssertFalse(cameras.isRunning)
        XCTAssertFalse(microphone.isRunning)
    }

    func testActivationAfterAStopStartsNoMicrophone() {
        let (source, host, cameras, microphone) = self.makeSource()
        source.startRunning()
        source.stopRunning()
        source.sessionQueue.sync {}
        host.completions[0]()
        source.sessionQueue.sync {}
        XCTAssertFalse(cameras.isRunning)
        XCTAssertEqual(microphone.startCount, 0)
    }

    func testOnlyTheLastActivationStartsTheMicrophone() {
        let (source, host, cameras, microphone) = self.makeSource()
        source.startRunning()
        source.stopRunning()
        source.startRunning()
        source.sessionQueue.sync {}
        XCTAssertEqual(host.completions.count, 2)
        XCTAssertTrue(cameras.isRunning)
        host.completions[0]()
        source.sessionQueue.sync {}
        XCTAssertEqual(microphone.startCount, 0, "a stale activation started the microphone")
        host.completions[1]()
        source.sessionQueue.sync {}
        XCTAssertEqual(microphone.startCount, 1)
    }

    func testOtherAudioChangedWhileStoppedAsksForNothing() {
        let (source, host, _, _) = self.makeSource()
        source.startRunning()
        source.stopRunning()
        source.setAllowsOtherAudio(true)
        source.sessionQueue.sync {}
        XCTAssertEqual(host.completions.count, 1, "the audio session was taken with the capture stopped")
    }

    func testOtherAudioChangedWhileRunningRestartsTheMicrophoneOnly() {
        let (source, host, cameras, microphone) = self.makeSource()
        source.startRunning()
        source.sessionQueue.sync {}
        host.completions[0]()
        source.setAllowsOtherAudio(true)
        source.sessionQueue.sync {}
        XCTAssertEqual(host.completions.count, 2)
        XCTAssertFalse(microphone.isRunning)
        host.completions[1]()
        source.sessionQueue.sync {}
        XCTAssertEqual(microphone.startCount, 2)
        XCTAssertEqual(cameras.startCount, 1)
    }
}
