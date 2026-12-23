import XCTest

final class CameraVideoOrientationTests: XCTestCase {
    private let all: [CameraVideoOrientation] = [.portrait, .landscapeRight, .portraitUpsideDown, .landscapeLeft]

    /// Every screen but iPhone Duo's inner one: the screen's portrait is the body's, so the connection takes the
    /// window's interface orientation as it is (what every iPhone and iPad did before).
    func testScreenWithTheDevicesPortraitKeepsTheInterfaceOrientation() {
        for orientation in self.all {
            XCTAssertEqual(CameraVideoOrientation(interfaceOrientation: orientation, screenPortrait: .portrait), orientation)
        }
    }

    /// iPhone Duo's inner screen: its portrait is the body in landscape (`UIDeviceOrientation.landscapeLeft`, the Home
    /// side on the right, which `AVCaptureVideoOrientation` names `.landscapeRight`), and its landscape-right the body
    /// upside down (measured on the device with `AVCaptureDevice.RotationCoordinator`, iOS 27.1). The camera is fixed
    /// in the body, so the connection takes the body position, a quarter turn on from the window's orientation.
    func testIPhoneDuoInnerScreenIsAQuarterTurnFromTheBody() {
        let innerScreenPortrait: CameraVideoOrientation = .landscapeRight
        XCTAssertEqual(CameraVideoOrientation(interfaceOrientation: .portrait, screenPortrait: innerScreenPortrait), .landscapeRight)
        XCTAssertEqual(CameraVideoOrientation(interfaceOrientation: .landscapeRight, screenPortrait: innerScreenPortrait), .portraitUpsideDown)
        XCTAssertEqual(CameraVideoOrientation(interfaceOrientation: .portraitUpsideDown, screenPortrait: innerScreenPortrait), .landscapeLeft)
        XCTAssertEqual(CameraVideoOrientation(interfaceOrientation: .landscapeLeft, screenPortrait: innerScreenPortrait), .portrait)
    }

    /// The quarter turns compose: a screen turned the other way round, or upside down, from the body.
    func testQuarterTurnsCompose() {
        XCTAssertEqual(CameraVideoOrientation(interfaceOrientation: .portrait, screenPortrait: .landscapeLeft), .landscapeLeft)
        XCTAssertEqual(CameraVideoOrientation(interfaceOrientation: .landscapeLeft, screenPortrait: .landscapeLeft), .portraitUpsideDown)
        XCTAssertEqual(CameraVideoOrientation(interfaceOrientation: .landscapeRight, screenPortrait: .portraitUpsideDown), .landscapeLeft)
        for orientation in self.all {
            let twice = CameraVideoOrientation(interfaceOrientation: CameraVideoOrientation(interfaceOrientation: orientation, screenPortrait: .landscapeRight), screenPortrait: .landscapeRight)
            XCTAssertEqual(CameraVideoOrientation(interfaceOrientation: orientation, screenPortrait: .portraitUpsideDown), twice)
        }
    }

    func testGravityAlongABodyAxisNamesThatBodyPosition() {
        XCTAssertEqual(CameraVideoOrientation(gravityX: 0.0, gravityY: -1.0, gravityZ: 0.0, previous: .landscapeLeft), .portrait)
        XCTAssertEqual(CameraVideoOrientation(gravityX: 0.0, gravityY: 1.0, gravityZ: 0.0, previous: .portrait), .portraitUpsideDown)
        XCTAssertEqual(CameraVideoOrientation(gravityX: -1.0, gravityY: 0.0, gravityZ: 0.0, previous: .portrait), .landscapeRight)
        XCTAssertEqual(CameraVideoOrientation(gravityX: 1.0, gravityY: 0.0, gravityZ: 0.0, previous: .portrait), .landscapeLeft)
    }

    func testTiltedBodyStillReadsItsPosition() {
        XCTAssertEqual(CameraVideoOrientation(gravityX: -0.6, gravityY: -0.1, gravityZ: -0.6, previous: .portrait), .landscapeRight)
        XCTAssertEqual(CameraVideoOrientation(gravityX: 0.1, gravityY: -0.6, gravityZ: -0.7, previous: .landscapeLeft), .portrait)
    }

    func testBodyNearTheDiagonalKeepsThePreviousPosition() {
        XCTAssertEqual(CameraVideoOrientation(gravityX: -0.7, gravityY: -0.65, gravityZ: 0.0, previous: .portrait), .portrait)
        XCTAssertEqual(CameraVideoOrientation(gravityX: -0.65, gravityY: -0.7, gravityZ: 0.0, previous: .landscapeRight), .landscapeRight)
    }

    func testFlatBodyKeepsThePreviousPosition() {
        XCTAssertEqual(CameraVideoOrientation(gravityX: -0.2, gravityY: 0.0, gravityZ: -0.98, previous: .portrait), .portrait)
        XCTAssertEqual(CameraVideoOrientation(gravityX: 0.0, gravityY: -0.2, gravityZ: 0.98, previous: .landscapeLeft), .landscapeLeft)
    }
}
