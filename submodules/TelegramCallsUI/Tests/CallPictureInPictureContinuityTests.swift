import Foundation
import XCTest
import TelegramCore
@testable import TelegramCallsUI

// A 1:1 call upgraded to a conference is the same call in a new form (spec "Ownership"): the window stays through
// 1:1 → conference source → conference group call, and closes for any other call.
final class CallPictureInPictureContinuityTests: XCTestCase {
    private let a = UUID()
    private let b = UUID()
    private let g = UUID()

    func testPrivateToItsConferenceSourceContinues() {
        XCTAssertTrue(CallPictureInPictureCallIdentity.isContinuation(from: .privateCall(self.a), to: .conferenceSource(self.a)))
    }

    func testConferenceSourceToItsGroupContinues() {
        XCTAssertTrue(CallPictureInPictureCallIdentity.isContinuation(from: .conferenceSource(self.a), to: .group(self.g, conferenceSource: self.a)))
    }

    func testPrivateStraightToItsGroupContinues() {
        XCTAssertTrue(CallPictureInPictureCallIdentity.isContinuation(from: .privateCall(self.a), to: .group(self.g, conferenceSource: self.a)))
    }

    func testUnrelatedCallsAreNotContinuations() {
        XCTAssertFalse(CallPictureInPictureCallIdentity.isContinuation(from: .privateCall(self.a), to: .privateCall(self.b)))
        XCTAssertFalse(CallPictureInPictureCallIdentity.isContinuation(from: .privateCall(self.a), to: .group(self.g, conferenceSource: nil)))
        XCTAssertFalse(CallPictureInPictureCallIdentity.isContinuation(from: .group(self.g, conferenceSource: self.a), to: .group(self.b, conferenceSource: nil)))
        XCTAssertFalse(CallPictureInPictureCallIdentity.isContinuation(from: .privateCall(self.a), to: .conferenceSource(self.b)))
        XCTAssertFalse(CallPictureInPictureCallIdentity.isContinuation(from: .conferenceSource(self.a), to: .group(self.g, conferenceSource: self.b)))
        XCTAssertFalse(CallPictureInPictureCallIdentity.isContinuation(from: .privateCall(self.a), to: .privateCall(self.a)))
    }
}
