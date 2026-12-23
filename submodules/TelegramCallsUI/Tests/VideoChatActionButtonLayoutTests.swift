import Foundation
import CoreGraphics
import XCTest
@testable import TelegramCallsUI

// The video chat screen's bottom controls on a 402 pt wide phone. With only the speaker, microphone and leave buttons
// (a listener who cannot unmute, with no message button: a stream's or a large chat's listener), speaker and leave
// used the slots two buttons away from the microphone and were cut off by the screen's edges.
final class VideoChatActionButtonLayoutTests: XCTestCase {
    private let diameter: CGFloat = 56.0
    private let portrait = CGSize(width: 402.0, height: 874.0)
    private let landscape = CGSize(width: 874.0, height: 402.0)

    private func row(spacing: CGFloat, video: Bool, message: Bool) -> VideoChatActionButtonLayout {
        return VideoChatActionButtonLayout.layout(microphone: CGRect(x: 173.0, y: 700.0, width: 56.0, height: 56.0), availableSize: self.portrait, actionButtonDiameter: self.diameter, actionMicrophoneButtonSpacing: spacing, landscapeControlsSpacing: 20.0, buttonsOnTheSide: false, hasVideoButton: video, hasMessageButton: message)
    }

    private func column(video: Bool, message: Bool) -> VideoChatActionButtonLayout {
        return VideoChatActionButtonLayout.layout(microphone: CGRect(x: 790.0, y: 173.0, width: 56.0, height: 56.0), availableSize: self.landscape, actionButtonDiameter: self.diameter, actionMicrophoneButtonSpacing: 33.0, landscapeControlsSpacing: 20.0, buttonsOnTheSide: true, hasVideoButton: video, hasMessageButton: message)
    }

    func testThreeButtonsSitNextToTheMicrophone() {
        let layout = self.row(spacing: 33.0, video: false, message: false)
        XCTAssertEqual(layout.microphone.minX, 173.0)
        XCTAssertEqual(layout.first.minX, 84.0)
        XCTAssertEqual(layout.fourth.minX, 262.0)
        XCTAssertGreaterThanOrEqual(layout.first.minX, 16.0)
        XCTAssertLessThanOrEqual(layout.fourth.maxX, self.portrait.width - 16.0)
    }

    func testThreeButtonsInAColumnSitNextToTheMicrophone() {
        let layout = self.column(video: false, message: false)
        XCTAssertEqual(layout.first.minX, 790.0)
        XCTAssertEqual(layout.fourth.minX, 790.0)
        XCTAssertEqual(layout.first.minY, 97.0)
        XCTAssertEqual(layout.fourth.minY, 249.0)
    }

    // Unchanged: five buttons, and four with video or with message.
    func testFiveButtonsAreUnchanged() {
        let layout = self.row(spacing: 22.0, video: true, message: true)
        XCTAssertEqual([layout.first.minX, layout.second.minX, layout.microphone.minX, layout.third.minX, layout.fourth.minX], [17.0, 95.0, 173.0, 251.0, 329.0])
        let column = self.column(video: true, message: true)
        XCTAssertEqual([column.first.minY, column.second.minY, column.microphone.minY, column.third.minY, column.fourth.minY], [21.0, 97.0, 173.0, 249.0, 325.0])
    }

    // The screen sizes the gaps between buttons from the same count the layout places them by.
    func testTheButtonCount() {
        XCTAssertEqual(VideoChatActionButtonLayout.buttonsCount(hasVideoButton: false, hasMessageButton: false), 3)
        XCTAssertEqual(VideoChatActionButtonLayout.buttonsCount(hasVideoButton: true, hasMessageButton: false), 4)
        XCTAssertEqual(VideoChatActionButtonLayout.buttonsCount(hasVideoButton: false, hasMessageButton: true), 4)
        XCTAssertEqual(VideoChatActionButtonLayout.buttonsCount(hasVideoButton: true, hasMessageButton: true), 5)
    }

    func testFourButtonsAreUnchanged() {
        let withMessage = self.row(spacing: 33.0, video: false, message: true)
        XCTAssertEqual([withMessage.first.minX, withMessage.microphone.minX, withMessage.third.minX, withMessage.fourth.minX], [39.5, 128.5, 217.5, 306.5])
        let withVideo = self.row(spacing: 33.0, video: true, message: false)
        XCTAssertEqual([withVideo.first.minX, withVideo.second.minX, withVideo.microphone.minX, withVideo.fourth.minX], [39.5, 128.5, 217.5, 306.5])
    }
}
