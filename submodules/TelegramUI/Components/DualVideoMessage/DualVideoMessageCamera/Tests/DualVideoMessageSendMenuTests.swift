import XCTest
import UIKit
import AccountContext
import AsyncDisplayKit
import TelegramCore
@testable import DualVideoMessageCamera

/// A long press on the preview's Send opens the chat's send menu (Send Without Sound, Schedule or Set a Reminder, Send When
/// Online, effects), as the old video message recorder had it: what it sends with, when it opens, and the circle the
/// menu shows, lent by the screen and given back.
@available(iOS 17.0, *)
final class DualVideoMessageSendMenuTests: XCTestCase {
    // MARK: What the menu's choices send with

    func testSendIsAsATapSends() {
        let options = DualVideoMessageSendOptions(menuMode: .generic)
        XCTAssertNil(options.silentPosting, "the chat's own setting, as a tap on Send")
        XCTAssertNil(options.scheduleTime)
        XCTAssertNil(options.repeatPeriod)
        XCTAssertEqual(options, DualVideoMessageSendOptions())
    }

    func testSendWithoutSound() {
        let options = DualVideoMessageSendOptions(menuMode: .silently)
        XCTAssertEqual(options.silentPosting, true)
        XCTAssertNil(options.scheduleTime)
    }

    func testSendWhenOnline() {
        let options = DualVideoMessageSendOptions(menuMode: .whenOnline)
        XCTAssertNil(options.silentPosting)
        XCTAssertEqual(options.scheduleTime, scheduleWhenOnlineTimestamp)
        XCTAssertNil(options.repeatPeriod)
    }

    // MARK: When the menu opens

    private func opens(isPreview: Bool = true, hasPaywall: Bool = false, isPlayerShown: Bool = true, hasResult: Bool = true, isTrimming: Bool = false, isCircleLent: Bool = false, distanceToSend: CGFloat = 0.0) -> Bool {
        return DualVideoMessageCameraController.opensSendMenu(isPreview: isPreview, hasPaywall: hasPaywall, isPlayerShown: isPlayerShown, hasResult: hasResult, isTrimming: isTrimming, isCircleLent: isCircleLent, distanceToSend: distanceToSend)
    }

    func testOpensOnThePreviewsSend() {
        XCTAssertTrue(self.opens())
        XCTAssertTrue(self.opens(distanceToSend: 23.0))
    }

    func testOnlyOnTheSendButton() {
        // (A tap sends within the same 24 pt.)
        XCTAssertFalse(self.opens(distanceToSend: 24.0))
        XCTAssertFalse(self.opens(distanceToSend: 80.0))
    }

    func testNotWhileRecordingOrUnderThePaywall() {
        // Locked, the button there is the stop.
        XCTAssertFalse(self.opens(isPreview: false))
        XCTAssertFalse(self.opens(hasPaywall: true))
    }

    func testOnlyOnceTheMessagePlaysAndIsThere() {
        // The menu shows the message playing: not the frozen live preview, nor a take still being joined.
        XCTAssertFalse(self.opens(isPlayerShown: false))
        XCTAssertFalse(self.opens(hasResult: false))
    }

    func testNotUnderAHandleNorTwice() {
        XCTAssertFalse(self.opens(isTrimming: true))
        XCTAssertFalse(self.opens(isCircleLent: true))
    }

    // MARK: The circle lent to the menu

    private struct Views {
        let root = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 400.0, height: 800.0))
        let home = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 400.0, height: 800.0))
        let frozen = UIView()
        let circle = UIView()
        let above = UIView()
        let menu = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 400.0, height: 800.0))
        let borrower = UIView(frame: CGRect(x: 50.0, y: 300.0, width: 300.0, height: 300.0))

        init() {
            self.root.addSubview(self.home)
            self.root.addSubview(self.menu)
            self.menu.addSubview(self.borrower)
            self.frozen.bounds = CGRect(x: 0.0, y: 0.0, width: 360.0, height: 360.0)
            self.frozen.center = CGPoint(x: 200.0, y: 250.0)
            self.circle.bounds = self.frozen.bounds
            self.circle.center = self.frozen.center
            self.home.addSubview(self.frozen)
            self.home.addSubview(self.circle)
            self.home.addSubview(self.above)
        }
    }

    func testLentTheCircleIsTheMenus() {
        let views = Views()
        let loan = DualVideoMessageCircleLoan(circle: views.circle, home: views.home, below: views.frozen)
        XCTAssertTrue(loan.lend(to: views.borrower, at: CGPoint(x: 150.0, y: 150.0)))
        XCTAssertTrue(views.circle.superview === views.borrower)
        XCTAssertEqual(views.circle.center, CGPoint(x: 150.0, y: 150.0))
        XCTAssertEqual(views.circle.bounds.size, CGSize(width: 360.0, height: 360.0), "the whole canvas, shapes' room and all")
        XCTAssertTrue(loan.isOut)
        XCTAssertFalse(loan.lend(to: views.borrower, at: .zero), "lent once")
    }

    func testGivenBackItStandsWhereItDid() {
        let views = Views()
        let loan = DualVideoMessageCircleLoan(circle: views.circle, home: views.home, below: views.frozen)
        XCTAssertTrue(loan.lend(to: views.borrower, at: CGPoint(x: 150.0, y: 150.0)))
        XCTAssertTrue(loan.giveBack(holding: false, restingCenter: CGPoint(x: 200.0, y: 250.0)))
        XCTAssertTrue(views.circle.superview === views.home)
        XCTAssertEqual(views.home.subviews.firstIndex(of: views.circle), views.home.subviews.firstIndex(of: views.frozen).map { $0 + 1 }, "just above the frozen preview, under what was over it")
        XCTAssertTrue(views.home.subviews.last === views.above)
        XCTAssertEqual(views.circle.center, CGPoint(x: 200.0, y: 250.0))
        XCTAssertFalse(loan.isOut)
        XCTAssertFalse(loan.giveBack(holding: false, restingCenter: .zero), "given back once")
    }

    func testSentFromTheMenuItGoesFromWhereItIsOnScreen() {
        let views = Views()
        let loan = DualVideoMessageCircleLoan(circle: views.circle, home: views.home, below: views.frozen)
        XCTAssertTrue(loan.lend(to: views.borrower, at: CGPoint(x: 150.0, y: 150.0)))
        XCTAssertTrue(loan.giveBack(holding: true, restingCenter: CGPoint(x: 200.0, y: 250.0)))
        XCTAssertTrue(views.circle.superview === views.home)
        // The borrower's (150, 150) is the screen's (200, 450).
        XCTAssertEqual(views.circle.center, CGPoint(x: 200.0, y: 450.0))
    }

    func testTakenElsewhereMeanwhileItIsNotTheLoansAnyMore() {
        let views = Views()
        let loan = DualVideoMessageCircleLoan(circle: views.circle, home: views.home, below: views.frozen)
        XCTAssertTrue(loan.lend(to: views.borrower, at: CGPoint(x: 150.0, y: 150.0)))
        views.circle.removeFromSuperview()
        XCTAssertFalse(loan.isOut)
        XCTAssertFalse(loan.giveBack(holding: false, restingCenter: .zero))
        XCTAssertNil(views.circle.superview)
    }

    func testNotLentWhenNotAtHome() {
        let views = Views()
        views.circle.removeFromSuperview()
        let loan = DualVideoMessageCircleLoan(circle: views.circle, home: views.home, below: views.frozen)
        XCTAssertFalse(loan.lend(to: views.borrower, at: .zero))
        XCTAssertNil(views.circle.superview)
    }

    // MARK: The Send the menu takes

    func testTheMenuFindsItsSourceThroughTheView() {
        let source = DualVideoMessageSendButtonSource(button: UIView())
        let node = source.view.asyncdisplaykit_node as? ChatSendMessageActionSheetControllerSourceSendButtonNode
        XCTAssertNotNil(node, "the menu asks the view's node how the button is drawn")
        // Not pressed in: the menu's copy starts at the button's size (a plain view's starts at 0.75).
        XCTAssertEqual(node?.sendButtonDisplayScale, 1.0)
        XCTAssertNil(node?.makeCustomContents())
        XCTAssertFalse(source.view.isUserInteractionEnabled, "the preview's touches go on to what is under it")
    }

    func testItStandsOnTheButtonAsTheMenusRoundSend() {
        // 40 points high: the menu draws its copy as a 34-point circle, the size of the bar's capsule, and keeps it so.
        let frame = DualVideoMessageSendButtonSource.frame(centeredOn: CGPoint(x: 351.0, y: 827.0))
        XCTAssertEqual(frame, CGRect(x: 331.0, y: 807.0, width: 40.0, height: 40.0))
    }

    func testUnderTheFingerItStandsWhereTheButtonIsDrawn() {
        // The bar's glass swells under a finger (the capsule drawn 39.6×35.4 at (361.3, 826.3) instead of 37×33 at
        // (354, 826)): the menu's copy starts there, at that size, and not where the capsule stands at rest.
        let placement = DualVideoMessageSendButtonSource.placement(
            drawnButtonFrame: CGRect(x: 341.5, y: 808.6, width: 39.6, height: 35.4),
            buttonSize: CGSize(width: 37.0, height: 33.0)
        )
        XCTAssertEqual(placement.frame.midX, 361.3, accuracy: 0.001)
        XCTAssertEqual(placement.frame.midY, 826.3, accuracy: 0.001)
        XCTAssertEqual(placement.frame.size, CGSize(width: 40.0, height: 40.0))
        XCTAssertEqual(placement.scale, 35.4 / 33.0, accuracy: 0.001)
    }

    func testAtRestItIsTheButtonsOwnSize() {
        let placement = DualVideoMessageSendButtonSource.placement(
            drawnButtonFrame: CGRect(x: 335.5, y: 809.5, width: 37.0, height: 33.0),
            buttonSize: CGSize(width: 37.0, height: 33.0)
        )
        XCTAssertEqual(placement.frame, CGRect(x: 334.0, y: 806.0, width: 40.0, height: 40.0))
        XCTAssertEqual(placement.scale, 1.0)
    }

    func testNoSizeIsNoScale() {
        // A button not laid out yet: drawn at its size.
        let placement = DualVideoMessageSendButtonSource.placement(drawnButtonFrame: .zero, buttonSize: .zero)
        XCTAssertEqual(placement.scale, 1.0)
    }

    func testHidingItHidesTheButton() {
        let button = UIView()
        let source = DualVideoMessageSendButtonSource(button: button)
        source.view.isHidden = true
        XCTAssertTrue(button.isHidden, "while the menu's copy is up")
        source.view.isHidden = false
        XCTAssertFalse(button.isHidden)
    }
}
