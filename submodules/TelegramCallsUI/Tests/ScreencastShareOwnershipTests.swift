import Foundation
import XCTest
@testable import TelegramCallsUI

/// Pins `ScreencastShareOwnership`: the in-app capture is process-wide, but a share belongs to the call
/// that presented the picker. Another call's stop or detach must not end it (a call that only rings
/// while another one shares), the owner leaving ends it, and it moves to another call only when handed
/// over explicitly (a private call moving to the conference it was upgraded to).
final class ScreencastShareOwnershipTests: XCTestCase {
    private final class Client {
        let name: String

        init(_ name: String) {
            self.name = name
        }
    }

    private func startedOwner(_ outcome: ScreencastShareOwnership<Client>.PickOutcome) -> (owner: Client, previousOwner: Client?)? {
        if case let .start(owner, previousOwner) = outcome {
            return (owner, previousOwner)
        }
        return nil
    }

    private func ownership(sharedBy owner: Client) -> ScreencastShareOwnership<Client> {
        var ownership = ScreencastShareOwnership<Client>()
        ownership.presentedPicker(owner)
        let _ = ownership.picked()
        return ownership
    }

    func testPickBelongsToThePresenter() {
        var ownership = ScreencastShareOwnership<Client>()
        let group = Client("group")
        let ringing = Client("ringing")
        ownership.presentedPicker(group)

        let started = startedOwner(ownership.picked())
        XCTAssertTrue(started?.owner === group)
        XCTAssertNil(started?.previousOwner)
        XCTAssertTrue(ownership.isOwner(group))
        XCTAssertFalse(ownership.isOwner(ringing))
    }

    func testPickWithNoPresenterAndNoShareIsIgnored() {
        var ownership = ScreencastShareOwnership<Client>()

        if case .ignored = ownership.picked() {
        } else {
            XCTFail("a pick nobody asked for must not start a share")
        }
        XCTAssertNil(ownership.owner)
    }

    func testRepickWithoutPresenterStaysWithTheOwner() {
        let a = Client("a")
        var ownership = self.ownership(sharedBy: a)

        let started = startedOwner(ownership.picked())
        XCTAssertTrue(started?.owner === a)
        XCTAssertTrue(started?.previousOwner === a)
    }

    func testPickFromAnotherCallMovesTheShare() {
        let a = Client("a")
        let b = Client("b")
        var ownership = self.ownership(sharedBy: a)
        ownership.presentedPicker(b)

        let started = startedOwner(ownership.picked())
        XCTAssertTrue(started?.owner === b)
        XCTAssertTrue(started?.previousOwner === a)
        XCTAssertFalse(ownership.isOwner(a))
    }

    func testCancelledPickerDoesNotClaimTheNextPick() {
        var ownership = ScreencastShareOwnership<Client>()
        let a = Client("a")
        ownership.presentedPicker(a)
        ownership.cancelledPick()

        if case .ignored = ownership.picked() {
        } else {
            XCTFail("a cancelled picker must not own a later pick")
        }
    }

    func testDetachOfAnotherCallLeavesTheShare() {
        let group = Client("group")
        let ringing = Client("ringing")
        var ownership = self.ownership(sharedBy: group)

        if case .none = ownership.detached(ringing) {
        } else {
            XCTFail("a call that does not own the share must not end it")
        }
        XCTAssertTrue(ownership.isOwner(group))
    }

    func testOwnerLeavingStopsTheShareWhateverOtherCallsExist() {
        let ringing = Client("ringing")
        let owner = Client("owner")
        var ownership = self.ownership(sharedBy: owner)
        let _ = ownership.detached(ringing)

        if case .stop = ownership.detached(owner) {
        } else {
            XCTFail("without an explicit hand-over, the owner leaving must stop the capture")
        }
        // The end of the stream still tells the call that had the share.
        XCTAssertTrue(ownership.ended() === owner)
        XCTAssertNil(ownership.owner)
    }

    func testHandOverMovesTheShare() {
        let privateCall = Client("private")
        let conference = Client("conference")
        var ownership = self.ownership(sharedBy: privateCall)

        XCTAssertTrue(ownership.handOver(from: privateCall, to: conference))
        XCTAssertTrue(ownership.isOwner(conference))
        if case .none = ownership.detached(privateCall) {
        } else {
            XCTFail("the call that handed the share over no longer owns it")
        }
        XCTAssertTrue(ownership.isOwner(conference))
    }

    func testHandOverFromACallThatDoesNotOwnTheShareDoesNothing() {
        let owner = Client("owner")
        let other = Client("other")
        let target = Client("target")
        var ownership = self.ownership(sharedBy: owner)

        XCTAssertFalse(ownership.handOver(from: other, to: target))
        XCTAssertTrue(ownership.isOwner(owner))
    }

    func testPresenterLeavingBeforeThePickClaimsNothing() {
        var ownership = ScreencastShareOwnership<Client>()
        let a = Client("a")
        ownership.presentedPicker(a)
        let _ = ownership.detached(a)

        if case .ignored = ownership.picked() {
        } else {
            XCTFail("a call that left must not own a later pick")
        }
    }

    func testEndingClearsTheOwnerAndReturnsIt() {
        let a = Client("a")
        var ownership = self.ownership(sharedBy: a)

        XCTAssertTrue(ownership.ended() === a)
        XCTAssertNil(ownership.owner)
        XCTAssertFalse(ownership.isOwner(a))
        if case .stop = ownership.detached(a) {
            XCTFail("detaching after the share ended has nothing to stop")
        }
    }
}
