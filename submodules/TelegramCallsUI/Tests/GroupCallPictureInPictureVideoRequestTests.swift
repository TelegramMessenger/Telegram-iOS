import Foundation
import XCTest
import TelegramVoip
@testable import TelegramCallsUI

// The video channels a group call sends (spec "Keeping one group video coming"): the screen's list, nothing while the
// screen suspends it, plus the Picture in Picture subject's channel whenever the window has set one, even when the
// group screen never mounted and so never set a list at all.
final class GroupCallPictureInPictureVideoRequestTests: XCTestCase {
    private func ch(_ endpointId: String, max: OngoingGroupCallContext.VideoChannel.Quality = .medium) -> OngoingGroupCallContext.VideoChannel {
        return OngoingGroupCallContext.VideoChannel(audioSsrc: 1, peerId: 1, endpointId: endpointId, ssrcGroups: [], minQuality: .thumbnail, maxQuality: max)
    }

    func testSuspendedWithoutPictureInPictureSendsNothing() {
        let result = PresentationGroupCallImpl.effectiveRequestedVideoChannels(requested: [ch("a"), ch("b")], isSuspended: true, pictureInPicture: nil)
        XCTAssertEqual(result, [])
    }

    func testSuspendedWithPictureInPictureSendsItAlone() {
        let result = PresentationGroupCallImpl.effectiveRequestedVideoChannels(requested: [ch("a"), ch("b")], isSuspended: true, pictureInPicture: ch("c"))
        XCTAssertEqual(result, [ch("c")])
    }

    func testPictureInPictureChannelWithNoScreenList() {
        let result = PresentationGroupCallImpl.effectiveRequestedVideoChannels(requested: [], isSuspended: false, pictureInPicture: ch("c"))
        XCTAssertEqual(result, [ch("c")])
    }

    func testScreenListKeepsItsOwnQualityForTheSameEndpoint() {
        let result = PresentationGroupCallImpl.effectiveRequestedVideoChannels(requested: [ch("a", max: .full)], isSuspended: false, pictureInPicture: ch("a", max: .medium))
        XCTAssertEqual(result, [ch("a", max: .full)])
    }

    func testPictureInPictureChannelIsAdded() {
        let result = PresentationGroupCallImpl.effectiveRequestedVideoChannels(requested: [ch("a")], isSuspended: false, pictureInPicture: ch("c"))
        XCTAssertEqual(result, [ch("a"), ch("c")])
    }
}
