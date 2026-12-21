import XCTest
import UIKit
import Display
@testable import VideoMessageCameraScreen

final class VideoMessageCameraLayoutTests: XCTestCase {
    // iPhone Duo, folded portrait (466x678): right strip of 84pt, the status corner 84x170 at its top.
    private let foldedSafeInsets = UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: 84.0)
    private let foldedCorners = ContainerViewLayoutCorners(topLeft: nil, topRight: CGSize(width: 84.0, height: 170.0), bottomLeft: nil, bottomRight: nil)
    // A round preview away from the leading buttons' rows.
    private let distantCircle = CGRect(x: 500.0, y: 20.0, width: 100.0, height: 100.0)

    // The phone placement above a bot keyboard (the report's screenshot): a 358pt circle from y 92 reaches 178pt below
    // the panel's top at 272. It shrinks to end 20pt above the panel, from the top margin, centred on the band.
    func testFoldedCircleAboveBotKeyboardFitsAbovePanel() {
        let phoneFrame = CGRect(x: 12.0, y: 92.0, width: 358.0, height: 358.0)
        let frame = videoMessageCameraPreviewFrameAbovePanel(frame: phoneFrame, bandMinX: 0.0, bandMaxX: 382.0, topY: 12.0, panelTop: 272.0)
        XCTAssertEqual(frame, CGRect(x: 71.0, y: 12.0, width: 240.0, height: 240.0))
        XCTAssertLessThanOrEqual(frame.maxY, 272.0 - 20.0)
        XCTAssertEqual(frame.midX, 191.0)
        // The flash button beside the circle's lower-left corner (40pt, 28pt above the panel, after the flip button)
        // stays clear of the circle with either side inset the screen uses (26 without input, 8 with the keyboard).
        for flashCenter in [CGPoint(x: 97.0, y: 244.0), CGPoint(x: 79.0, y: 244.0)] {
            let distance = hypot(flashCenter.x - frame.midX, flashCenter.y - frame.midY)
            XCTAssertGreaterThanOrEqual(distance, frame.width / 2.0 + 20.0)
        }
    }

    // c/68104, the folded Duo with the keyboard up and its Siri bar (top 333): the recording bar is at 289..333, its
    // Cancel in the middle. On the device the layout came without the status corner's block, so the fit never ran and
    // the phone placement (a 358pt circle from the top) covered Cancel and the flash button. The fit now follows the
    // device: the circle ends 20pt above the bar, clear of Cancel, whatever the corners report.
    func testFoldedCircleClearsCancelWithoutReportedCorners() {
        XCTAssertTrue(videoMessageCameraPreviewFitsAbovePanel(deviceMetrics: .iPhoneDuo, reservedCorners: .none))
        XCTAssertTrue(videoMessageCameraPreviewFitsAbovePanel(deviceMetrics: .iPhoneDuo, reservedCorners: self.foldedCorners))
        let panelTop: CGFloat = 289.0
        let frame = videoMessageCameraPhonePreviewFrame(size: CGSize(width: 466.0, height: 678.0), safeInsets: self.foldedSafeInsets, statusBarHeight: 0.0, inputHeight: 345.0, panelTop: panelTop, fitsAbovePanel: true)
        XCTAssertEqual(frame, CGRect(x: floorToScreenPixels(62.5), y: 12.0, width: 257.0, height: 257.0))
        let cancelArea = CGRect(x: 8.0, y: panelTop, width: 374.0, height: 44.0)
        XCTAssertFalse(frame.intersects(cancelArea))
        XCTAssertLessThanOrEqual(frame.maxY, panelTop - 20.0)
        // Before: the phone placement alone, as the report's photo shows it.
        let unfitted = videoMessageCameraPhonePreviewFrame(size: CGSize(width: 466.0, height: 678.0), safeInsets: self.foldedSafeInsets, statusBarHeight: 0.0, inputHeight: 345.0, panelTop: panelTop, fitsAbovePanel: false)
        XCTAssertEqual(unfitted, CGRect(x: 12.0, y: 0.0, width: 358.0, height: 358.0))
        XCTAssertTrue(unfitted.intersects(cancelArea))
    }

    // Every other phone keeps the phone placement, unfitted, as before (iPhone 18 Pro with the keyboard up).
    func testPhonePlacementUnchangedOnOtherPhones() {
        XCTAssertFalse(videoMessageCameraPreviewFitsAbovePanel(deviceMetrics: .iPhone18Pro, reservedCorners: .none))
        let frame = videoMessageCameraPhonePreviewFrame(size: CGSize(width: 402.0, height: 874.0), safeInsets: UIEdgeInsets(top: 62.0, left: 0.0, bottom: 34.0, right: 0.0), statusBarHeight: 62.0, inputHeight: 336.0, panelTop: 486.0, fitsAbovePanel: false)
        XCTAssertEqual(frame, CGRect(x: floorToScreenPixels(16.5), y: 62.0, width: 369.0, height: 369.0))
        let noStatusBar = videoMessageCameraPhonePreviewFrame(size: CGSize(width: 402.0, height: 874.0), safeInsets: .zero, statusBarHeight: nil, inputHeight: 0.0, panelTop: 798.0, fitsAbovePanel: false)
        XCTAssertEqual(noStatusBar, CGRect(x: floorToScreenPixels(16.5), y: 874.0 * 0.4 - 184.5, width: 369.0, height: 369.0))
    }

    // A circle that only slightly reaches the panel keeps its size and moves up just enough.
    func testCircleMovesUpBeforeShrinking() {
        let phoneFrame = CGRect(x: 12.0, y: 92.0, width: 358.0, height: 358.0)
        let frame = videoMessageCameraPreviewFrameAbovePanel(frame: phoneFrame, bandMinX: 0.0, bandMaxX: 382.0, topY: 12.0, panelTop: 430.0)
        XCTAssertEqual(frame, CGRect(x: 12.0, y: 52.0, width: 358.0, height: 358.0))
    }

    // Above the panel at the bottom of the screen (no keyboard) the phone placement stays.
    func testCircleAbovePanelIsUnchanged() {
        let phoneFrame = CGRect(x: 12.0, y: 92.0, width: 358.0, height: 358.0)
        let frame = videoMessageCameraPreviewFrameAbovePanel(frame: phoneFrame, bandMinX: 0.0, bandMaxX: 382.0, topY: 12.0, panelTop: 610.0)
        XCTAssertEqual(frame, phoneFrame)
    }

    // Above a bot keyboard's panel (top 272) the view-once button while recording (rows 122..162), and the column of
    // view-once and record-more in the preview (rows 157..250), reach the status corner: the column keeps clear of the
    // strip, both buttons together. Lower down, below the corner (rows 450..540, no keyboard), it stays in the strip.
    func testTrailingControlsKeepClearOfStatusCorner() {
        XCTAssertEqual(videoMessageCameraTrailingControlInset(minY: 122.0, maxY: 162.0, containerHeight: 678.0, safeInsets: self.foldedSafeInsets, reservedCorners: self.foldedCorners), 84.0)
        XCTAssertEqual(videoMessageCameraTrailingControlInset(minY: 157.0, maxY: 250.0, containerHeight: 678.0, safeInsets: self.foldedSafeInsets, reservedCorners: self.foldedCorners), 84.0)
        XCTAssertEqual(videoMessageCameraTrailingControlInset(minY: 450.0, maxY: 540.0, containerHeight: 678.0, safeInsets: self.foldedSafeInsets, reservedCorners: self.foldedCorners), 0.0)
    }

    // Every other device keeps the controls where they were, whatever its side insets.
    func testTrailingControlsUnchangedWithoutReservedCorners() {
        let insets = UIEdgeInsets(top: 0.0, left: 59.0, bottom: 21.0, right: 59.0)
        XCTAssertEqual(videoMessageCameraTrailingControlInset(minY: 122.0, maxY: 162.0, containerHeight: 402.0, safeInsets: insets, reservedCorners: .none), 0.0)
    }

    // Above a bot keyboard the panel's rows take touches (Cancel, trash, send); the keyboard below stays covered.
    func testTouchesReachPanelAboveInputNode() {
        let panelFrame = CGRect(x: 0.0, y: 272.0, width: 466.0, height: 40.0)
        XCTAssertTrue(videoMessageCameraPassesTouchToInputPanel(y: 290.0, layoutHeight: 678.0, bottomInset: 0.0, inputPanelFrame: panelFrame, hasInputNode: true))
        XCTAssertFalse(videoMessageCameraPassesTouchToInputPanel(y: 400.0, layoutHeight: 678.0, bottomInset: 0.0, inputPanelFrame: panelFrame, hasInputNode: true))
        XCTAssertFalse(videoMessageCameraPassesTouchToInputPanel(y: 200.0, layoutHeight: 678.0, bottomInset: 0.0, inputPanelFrame: panelFrame, hasInputNode: true))
    }

    // Without an input node the area from the panel's height above the reported input down passes, as before.
    func testTouchesWithoutInputNodeUnchanged() {
        let panelFrame = CGRect(x: 0.0, y: 798.0, width: 402.0, height: 42.0)
        XCTAssertTrue(videoMessageCameraPassesTouchToInputPanel(y: 810.0, layoutHeight: 874.0, bottomInset: 34.0, inputPanelFrame: panelFrame, hasInputNode: false))
        XCTAssertFalse(videoMessageCameraPassesTouchToInputPanel(y: 790.0, layoutHeight: 874.0, bottomInset: 34.0, inputPanelFrame: panelFrame, hasInputNode: false))
        XCTAssertFalse(videoMessageCameraPassesTouchToInputPanel(y: 290.0, layoutHeight: 678.0, bottomInset: 0.0, inputPanelFrame: CGRect(x: 0.0, y: 272.0, width: 466.0, height: 40.0), hasInputNode: false))
    }

    // iPhone 17 Pro above a tall bot keyboard: the preview's 369pt square (y 165..534) reaches into the panel's rows
    // (y 497..549). There a corner of the square, over the panel's trash, is not the preview's; the circle is.
    func testPreviewClaimsOnlyItsCircleOverTheInputPanel() {
        let bounds = CGRect(x: 0.0, y: 0.0, width: 369.0, height: 369.0)
        let lowerLeftCorner = CGPoint(x: 10.0, y: 360.0)
        let circleBottom = CGPoint(x: 184.5, y: 360.0)
        XCTAssertFalse(videoMessageCameraPreviewClaimsTouch(point: lowerLeftCorner, bounds: bounds, overInputPanel: true))
        XCTAssertTrue(videoMessageCameraPreviewClaimsTouch(point: circleBottom, bounds: bounds, overInputPanel: true))
        XCTAssertFalse(videoMessageCameraPreviewClaimsTouch(point: CGPoint(x: 184.5, y: 380.0), bounds: bounds, overInputPanel: true))
    }

    // Away from the input panel the preview keeps its whole square, as before.
    func testPreviewClaimsItsSquareElsewhere() {
        let bounds = CGRect(x: 0.0, y: 0.0, width: 369.0, height: 369.0)
        XCTAssertTrue(videoMessageCameraPreviewClaimsTouch(point: CGPoint(x: 10.0, y: 360.0), bounds: bounds, overInputPanel: false))
        XCTAssertTrue(videoMessageCameraPreviewClaimsTouch(point: CGPoint(x: 184.5, y: 184.5), bounds: bounds, overInputPanel: false))
        XCTAssertFalse(videoMessageCameraPreviewClaimsTouch(point: CGPoint(x: 400.0, y: 10.0), bounds: bounds, overInputPanel: false))
    }

    // iPhone Duo unfolded in landscape (951x669, the right strip 84pt with its 84x120 block at the top): the chat sits
    // beside the chat list, in a pane from x 320. The flip and flash buttons keep to that pane, as far in from its left
    // edge as from the window's on a phone, just above the input panel (top 610); at the window's edge they were in the
    // list's pane (c/68104).
    func testUnfoldedLeadingButtonsKeepToTheChatPane() {
        let safeInsets = UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: 84.0)
        let corners = ContainerViewLayoutCorners(topLeft: nil, topRight: CGSize(width: 84.0, height: 120.0), bottomLeft: nil, bottomRight: nil)
        let chatPane = CGRect(x: 320.0, y: 0.0, width: 631.0, height: 669.0)
        let panelTop: CGFloat = 610.0
        // The circle, centred on the pane left of the strip, vertically centred.
        let circle = videoMessageCameraRegularWidthPreviewFrame(size: CGSize(width: 951.0, height: 669.0), chatPane: chatPane, safeInsets: safeInsets, statusBarHeight: nil, isLandscape: true, inputHeight: 0.0, panelTop: panelTop)
        XCTAssertTrue(videoMessageCameraLeadingButtonsKeepToChatPane(deviceMetrics: .iPhoneDuo, isRegularWidth: true))
        let inset = videoMessageCameraLeadingControlInset(deviceMetrics: .iPhoneDuo, isRegularWidth: true, chatPaneMinX: chatPane.minX, minY: panelTop - 48.0, maxY: panelTop - 8.0, containerWidth: 951.0, containerHeight: 669.0, safeInsets: safeInsets, reservedCorners: corners, previewFrame: circle, controlsWidth: 26.0 + 40.0 + 11.0 + 40.0)
        XCTAssertEqual(inset, 320.0)
        let size = CGSize(width: 40.0, height: 40.0)
        let frames = videoMessageCameraLeadingControlFrames(containerHeight: panelTop, leadingInset: inset, sideInset: 26.0, flipSize: size, flashSize: size)
        XCTAssertEqual(frames.flip, CGRect(x: 346.0, y: 562.0, width: 40.0, height: 40.0))
        XCTAssertEqual(frames.flash, CGRect(x: 397.0, y: 562.0, width: 40.0, height: 40.0))
        for frame in [frames.flip, frames.flash] {
            XCTAssertTrue(chatPane.contains(frame))
            XCTAssertLessThanOrEqual(frame.maxY, panelTop)
            XCTAssertFalse(frame.intersects(circle))
        }
    }

    // iPhone Duo unfolded in landscape-right (951x669; both of the unfolded screen's landscapes keep the strip on the
    // right), the chat beside a 320pt list, the keyboard up (the panel's top at 330 here), and a circle across the
    // buttons' rows at the pane's edge, as the circle at the window's left (x 44..413, vertically centred) was before
    // #379 centred it on the pane: this guards the buttons' rule for a circle off the pane's centre. They start after
    // it, still in the band and above the panel. Without the keyboard (panel top 610) they keep to the pane's edge,
    // below the circle. The circle centred on the pane crosses their rows too, above a bot keyboard (the next test).
    func testUnfoldedLeadingButtonsKeepClearOfTheCircle() {
        let safeInsets = UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: 84.0)
        let corners = ContainerViewLayoutCorners(topLeft: nil, topRight: CGSize(width: 84.0, height: 120.0), bottomLeft: nil, bottomRight: nil)
        let chatPane = CGRect(x: 320.0, y: 0.0, width: 631.0, height: 669.0)
        let circle = CGRect(x: 44.0, y: 150.0, width: 369.0, height: 369.0)
        let size = CGSize(width: 40.0, height: 40.0)
        let keyboardInset = videoMessageCameraLeadingControlInset(deviceMetrics: .iPhoneDuo, isRegularWidth: true, chatPaneMinX: chatPane.minX, minY: 282.0, maxY: 322.0, containerWidth: 951.0, containerHeight: 669.0, safeInsets: safeInsets, reservedCorners: corners, previewFrame: circle, controlsWidth: 8.0 + 40.0 + 11.0 + 40.0)
        XCTAssertEqual(keyboardInset, 413.0)
        let keyboardFrames = videoMessageCameraLeadingControlFrames(containerHeight: 330.0, leadingInset: keyboardInset, sideInset: 8.0, flipSize: size, flashSize: size)
        XCTAssertEqual(keyboardFrames.flip, CGRect(x: 421.0, y: 282.0, width: 40.0, height: 40.0))
        XCTAssertEqual(keyboardFrames.flash, CGRect(x: 472.0, y: 282.0, width: 40.0, height: 40.0))
        for frame in [keyboardFrames.flip, keyboardFrames.flash] {
            XCTAssertFalse(frame.intersects(circle))
            XCTAssertTrue(chatPane.contains(frame))
            XCTAssertLessThanOrEqual(frame.maxY, 330.0)
        }
        XCTAssertEqual(videoMessageCameraLeadingControlInset(deviceMetrics: .iPhoneDuo, isRegularWidth: true, chatPaneMinX: chatPane.minX, minY: 562.0, maxY: 602.0, containerWidth: 951.0, containerHeight: 669.0, safeInsets: safeInsets, reservedCorners: corners, previewFrame: circle, controlsWidth: 26.0 + 40.0 + 11.0 + 40.0), 320.0)
    }

    // iPhone Duo unfolded in landscape, the chat beside a 320pt list, the panel's top at 470 (a bot keyboard: higher than
    // without the keyboard, lower than with the system keyboard). The circle, centred on the pane's band (x 320..867),
    // moves up to end 20pt above the panel (x 409..778, y 81..450), its square across the buttons' rows at the pane's
    // edge. After the circle the buttons would reach x 877 (895 without input), past the band into the strip, so they
    // stay at the pane's edge, where the disc itself does not reach them.
    func testUnfoldedLeadingButtonsStayInTheBandBesideTheCentredCircle() {
        let size = CGSize(width: 951.0, height: 669.0)
        let safeInsets = UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: 84.0)
        let corners = ContainerViewLayoutCorners(topLeft: nil, topRight: CGSize(width: 84.0, height: 120.0), bottomLeft: nil, bottomRight: nil)
        let chatPane = CGRect(x: 320.0, y: 0.0, width: 631.0, height: 669.0)
        let panelTop: CGFloat = 470.0
        let circle = videoMessageCameraRegularWidthPreviewFrame(size: size, chatPane: chatPane, safeInsets: safeInsets, statusBarHeight: nil, isLandscape: true, inputHeight: 0.0, panelTop: panelTop)
        XCTAssertEqual(circle, CGRect(x: 409.0, y: 81.0, width: 369.0, height: 369.0))
        let buttonSize = CGSize(width: 40.0, height: 40.0)
        for sideInset in [8.0, 26.0] as [CGFloat] {
            let controlsWidth = sideInset + 40.0 + 11.0 + 40.0
            XCTAssertTrue(CGRect(x: 320.0, y: panelTop - 48.0, width: controlsWidth, height: 40.0).intersects(circle))
            let inset = videoMessageCameraLeadingControlInset(deviceMetrics: .iPhoneDuo, isRegularWidth: true, chatPaneMinX: chatPane.minX, minY: panelTop - 48.0, maxY: panelTop - 8.0, containerWidth: size.width, containerHeight: size.height, safeInsets: safeInsets, reservedCorners: corners, previewFrame: circle, controlsWidth: controlsWidth)
            XCTAssertEqual(inset, 320.0)
            let frames = videoMessageCameraLeadingControlFrames(containerHeight: panelTop, leadingInset: inset, sideInset: sideInset, flipSize: buttonSize, flashSize: buttonSize)
            for frame in [frames.flip, frames.flash] {
                XCTAssertTrue(chatPane.contains(frame))
                XCTAssertLessThanOrEqual(frame.maxX, size.width - safeInsets.right)
                XCTAssertLessThanOrEqual(frame.maxY, panelTop)
                // Clear of the disc: its nearest point is farther than the button's half diagonal.
                let distance = hypot(frame.midX - circle.midX, frame.midY - circle.midY)
                XCTAssertGreaterThan(distance, circle.width / 2.0 + hypot(20.0, 20.0))
            }
        }
    }

    // The buttons never pass the circle off the window: where passing it leaves them no room they stay at the pane's
    // edge, over the circle but on screen. Here a window 683pt wide with a circle across the buttons' rows 44pt from its
    // right edge (x 270..639), the keyboard up.
    func testLeadingButtonsStayOnScreenBesideACircleOnTheRight() {
        let circle = CGRect(x: 270.0, y: 199.0, width: 369.0, height: 369.0)
        let inset = videoMessageCameraLeadingControlInset(deviceMetrics: .iPhoneDuo, isRegularWidth: true, chatPaneMinX: 320.0, minY: 272.0, maxY: 312.0, containerWidth: 683.0, containerHeight: 768.0, safeInsets: .zero, reservedCorners: .none, previewFrame: circle, controlsWidth: 8.0 + 40.0)
        XCTAssertEqual(inset, 320.0)
        let flip = videoMessageCameraLeadingControlFrames(containerHeight: 320.0, leadingInset: inset, sideInset: 8.0, flipSize: CGSize(width: 40.0, height: 40.0), flashSize: CGSize(width: 40.0, height: 40.0)).flip
        XCTAssertLessThanOrEqual(flip.maxX, 683.0)
    }

    // Only the Duo's regular-width layout (unfolded, in landscape) keeps the buttons to the chat's pane: its compact ones
    // (folded, unfolded portrait, a Split View pane up to 690pt) keep the window's edge, as other phones do.
    func testOnlyTheUnfoldedDuoKeepsTheButtonsToTheChatPane() {
        XCTAssertTrue(videoMessageCameraLeadingButtonsKeepToChatPane(deviceMetrics: .iPhoneDuo, isRegularWidth: true))
        XCTAssertFalse(videoMessageCameraLeadingButtonsKeepToChatPane(deviceMetrics: .iPhoneDuo, isRegularWidth: false))
        XCTAssertFalse(videoMessageCameraLeadingButtonsKeepToChatPane(deviceMetrics: .iPhone18Pro, isRegularWidth: false))
        XCTAssertFalse(videoMessageCameraLeadingButtonsKeepToChatPane(deviceMetrics: .iPad, isRegularWidth: true))
        XCTAssertFalse(videoMessageCameraLeadingButtonsKeepToChatPane(deviceMetrics: .iPadPro11Inch, isRegularWidth: true))
        XCTAssertFalse(videoMessageCameraLeadingButtonsKeepToChatPane(deviceMetrics: .iPad, isRegularWidth: false))
    }

    // An iPad keeps its layout from before c/68104, at the window's left edge, beside the chat list too: iPad (1024x768)
    // in landscape-right, the chat beside a 320pt list, the keyboard up (panel top 320), the circle at the window's left
    // across the buttons' rows (x 44..413). The flip button stays where it was (the iPad shows no flash button).
    func testIPadLeadingButtonsUnchangedBesideTheChatList() {
        let circle = CGRect(x: 44.0, y: 199.0, width: 369.0, height: 369.0)
        let inset = videoMessageCameraLeadingControlInset(deviceMetrics: .iPad, isRegularWidth: true, chatPaneMinX: 320.0, minY: 272.0, maxY: 312.0, containerWidth: 1024.0, containerHeight: 768.0, safeInsets: .zero, reservedCorners: .none, previewFrame: circle, controlsWidth: 8.0 + 40.0)
        XCTAssertEqual(inset, 0.0)
        let flip = videoMessageCameraLeadingControlFrames(containerHeight: 320.0, leadingInset: inset, sideInset: 8.0, flipSize: CGSize(width: 40.0, height: 40.0), flashSize: CGSize(width: 40.0, height: 40.0)).flip
        // The old position: `(flipButton.size.width / 2.0 + sideInset, availableSize.height - flipButton.size.height / 2.0 - 8.0)`.
        XCTAssertEqual(flip.midX, 40.0 / 2.0 + 8.0)
        XCTAssertEqual(flip.midY, 320.0 - 40.0 / 2.0 - 8.0)
        // Also with a left inset (an iPad's safe area): the buttons never took it.
        XCTAssertEqual(videoMessageCameraLeadingControlInset(deviceMetrics: .iPadPro11Inch, isRegularWidth: true, chatPaneMinX: 320.0, minY: 652.0, maxY: 692.0, containerWidth: 1024.0, containerHeight: 768.0, safeInsets: UIEdgeInsets(top: 0.0, left: 20.0, bottom: 0.0, right: 20.0), reservedCorners: .none, previewFrame: circle, controlsWidth: 26.0 + 40.0), 0.0)
    }

    // #379's screenshot (an 11" iPad, 1180x820, in landscape-right, the list 393pt wide, the keyboard up and the
    // panel's top at 390): the circle now sits in the chat's pane, and the flip button keeps the window's left edge, as
    // before (#276 left the iPad's buttons there), clear of the circle (the iPad shows no flash button).
    func testIPadFlipButtonKeepsTheWindowsEdgeBesideTheCircleInThePane() {
        let size = CGSize(width: 1180.0, height: 820.0)
        let chatPane = CGRect(x: 393.0, y: 0.0, width: 787.0, height: 820.0)
        let panelTop: CGFloat = 390.0
        let circle = videoMessageCameraRegularWidthPreviewFrame(size: size, chatPane: chatPane, safeInsets: UIEdgeInsets(top: 24.0, left: 0.0, bottom: 20.0, right: 0.0), statusBarHeight: 24.0, isLandscape: true, inputHeight: 375.0, panelTop: panelTop)
        let inset = videoMessageCameraLeadingControlInset(deviceMetrics: .iPadPro11Inch, isRegularWidth: true, chatPaneMinX: chatPane.minX, minY: panelTop - 48.0, maxY: panelTop - 8.0, containerWidth: size.width, containerHeight: size.height, safeInsets: .zero, reservedCorners: .none, previewFrame: circle, controlsWidth: 8.0 + 40.0)
        XCTAssertEqual(inset, 0.0)
        let flip = videoMessageCameraLeadingControlFrames(containerHeight: panelTop, leadingInset: inset, sideInset: 8.0, flipSize: CGSize(width: 40.0, height: 40.0), flashSize: CGSize(width: 40.0, height: 40.0)).flip
        XCTAssertEqual(flip, CGRect(x: 8.0, y: 342.0, width: 40.0, height: 40.0))
        XCTAssertFalse(flip.intersects(circle))
    }

    // The chat's pane as the screen reads it: the chat's node beside a 320pt chat list, inside the split container, read
    // from the screen's view over the whole window (`root` stands in for the window, which this test process cannot
    // create), also before that view is added, as on its first layout.
    func testChatPaneFrameInTheScreensCoordinates() {
        let root = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 951.0, height: 669.0))
        let splitView = UIView(frame: root.bounds)
        root.addSubview(splitView)
        let chatView = UIView(frame: CGRect(x: 320.0, y: 0.0, width: 631.0, height: 669.0))
        splitView.addSubview(chatView)
        let screenView = UIView(frame: root.bounds)
        let expected = CGRect(x: 320.0, y: 0.0, width: 631.0, height: 669.0)
        XCTAssertEqual(videoMessageCameraChatPaneFrame(chatView: chatView, screenView: screenView), expected)
        root.addSubview(screenView)
        XCTAssertEqual(videoMessageCameraChatPaneFrame(chatView: chatView, screenView: screenView), expected)
        XCTAssertNil(videoMessageCameraChatPaneFrame(chatView: nil, screenView: screenView))
    }

    // #379's screenshot: an 11" iPad (1180x820) in landscape-right, the chat beside a 393pt chat list, the keyboard up
    // (375pt, the panel's top at 390). The circle sat at the window's left (x 44), over the list, vertically centred on
    // the window (y 225..594), its lower half under the keyboard. It now sits in the chat's pane, centred on it, and
    // ends 20pt above the panel, shrinking from the top margin as the folded Duo's does.
    func testIPadCircleKeepsToTheChatPaneAboveTheKeyboard() {
        let size = CGSize(width: 1180.0, height: 820.0)
        let chatPane = CGRect(x: 393.0, y: 0.0, width: 787.0, height: 820.0)
        let safeInsets = UIEdgeInsets(top: 24.0, left: 0.0, bottom: 20.0, right: 0.0)
        let frame = videoMessageCameraRegularWidthPreviewFrame(size: size, chatPane: chatPane, safeInsets: safeInsets, statusBarHeight: 24.0, isLandscape: true, inputHeight: 375.0, panelTop: 390.0)
        XCTAssertGreaterThanOrEqual(frame.minX, chatPane.minX)
        XCTAssertLessThanOrEqual(frame.maxX, chatPane.maxX)
        XCTAssertEqual(frame.midX, chatPane.midX, accuracy: 1.0)
        XCTAssertEqual(frame.maxY, 390.0 - 20.0)
        XCTAssertEqual(frame.minY, 24.0 + 12.0)
        XCTAssertEqual(frame.width, 334.0)
        XCTAssertEqual(frame.width, frame.height)
    }

    // The same iPad without the keyboard (the panel's top at 744): the circle keeps its size (369) and its vertical
    // place, centred on the window's height, and moves from the window's side into the chat's pane, centred on it. Both
    // landscapes place it alike: landscape-left put it 44pt from the window's right edge.
    func testIPadCircleWithoutKeyboardCentresOnTheChatPane() {
        let size = CGSize(width: 1180.0, height: 820.0)
        let chatPane = CGRect(x: 393.0, y: 0.0, width: 787.0, height: 820.0)
        let frame = videoMessageCameraRegularWidthPreviewFrame(size: size, chatPane: chatPane, safeInsets: UIEdgeInsets(top: 24.0, left: 0.0, bottom: 20.0, right: 0.0), statusBarHeight: 24.0, isLandscape: true, inputHeight: 0.0, panelTop: 744.0)
        XCTAssertEqual(frame, CGRect(x: 393.0 + floorToScreenPixels((787.0 - 369.0) / 2.0), y: floorToScreenPixels((820.0 - 369.0) / 2.0), width: 369.0, height: 369.0))
    }

    // An iPad in portrait beside the chat list (820x1180, the list 320pt): the circle keeps its height, 20% down the
    // space above the keyboard (here none), and is centred on the chat's pane rather than on the window, whose middle
    // (x 225..594) crossed the list.
    func testIPadPortraitCircleCentresOnTheChatPane() {
        let size = CGSize(width: 820.0, height: 1180.0)
        let chatPane = CGRect(x: 320.0, y: 0.0, width: 500.0, height: 1180.0)
        let frame = videoMessageCameraRegularWidthPreviewFrame(size: size, chatPane: chatPane, safeInsets: UIEdgeInsets(top: 24.0, left: 0.0, bottom: 20.0, right: 0.0), statusBarHeight: 24.0, isLandscape: false, inputHeight: 0.0, panelTop: 1104.0)
        XCTAssertEqual(frame, CGRect(x: 320.0 + floorToScreenPixels((500.0 - 369.0) / 2.0), y: max(24.0, 1180.0 * 0.2 - 184.5), width: 369.0, height: 369.0))
    }

    // The unfolded iPhone Duo in landscape (951x669, the right strip 84pt), the chat beside a 320pt list, the keyboard up
    // (the panel's top at 330): the circle keeps to the band of the chat's pane left of the strip (x 320..867), centred
    // on it, above the panel.
    func testUnfoldedDuoCircleKeepsToTheChatPaneAndTheBand() {
        let size = CGSize(width: 951.0, height: 669.0)
        let chatPane = CGRect(x: 320.0, y: 0.0, width: 631.0, height: 669.0)
        let frame = videoMessageCameraRegularWidthPreviewFrame(size: size, chatPane: chatPane, safeInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: 84.0), statusBarHeight: nil, isLandscape: true, inputHeight: 339.0, panelTop: 330.0)
        XCTAssertGreaterThanOrEqual(frame.minX, 320.0)
        XCTAssertLessThanOrEqual(frame.maxX, 867.0)
        XCTAssertEqual(frame.midX, (320.0 + 867.0) / 2.0, accuracy: 1.0)
        XCTAssertEqual(frame.maxY, 310.0)
        XCTAssertEqual(frame.minY, 12.0)
    }

    // Where the chat's pane is unknown (its node not loaded) or not on screen, the circle is centred on the window's
    // band, still above the panel.
    func testCircleWithoutAChatPaneCentresOnTheWindow() {
        let size = CGSize(width: 1180.0, height: 820.0)
        let safeInsets = UIEdgeInsets(top: 24.0, left: 0.0, bottom: 20.0, right: 0.0)
        let expected = CGRect(x: floorToScreenPixels((1180.0 - 369.0) / 2.0), y: floorToScreenPixels((820.0 - 369.0) / 2.0), width: 369.0, height: 369.0)
        XCTAssertEqual(videoMessageCameraRegularWidthPreviewFrame(size: size, chatPane: nil, safeInsets: safeInsets, statusBarHeight: 24.0, isLandscape: true, inputHeight: 0.0, panelTop: 744.0), expected)
        XCTAssertEqual(videoMessageCameraRegularWidthPreviewFrame(size: size, chatPane: CGRect(x: 1180.0, y: 0.0, width: 787.0, height: 820.0), safeInsets: safeInsets, statusBarHeight: 24.0, isLandscape: true, inputHeight: 0.0, panelTop: 744.0), expected)
        XCTAssertEqual(videoMessageCameraRegularWidthPreviewFrame(size: size, chatPane: .zero, safeInsets: safeInsets, statusBarHeight: 24.0, isLandscape: true, inputHeight: 0.0, panelTop: 744.0), expected)
    }

    // The unfolded Duo's layout with the chat at the window's left edge (no chat list beside it), or with its pane
    // unknown, keeps the buttons there. A left strip keeps them clear where its corner block reaches their rows, and lets
    // them in elsewhere; no regular-width Duo layout has one today (both unfolded landscapes keep the strip on the
    // right), so this pins the rule with folded landscape-right's strip and block.
    func testUnfoldedLeadingButtonsKeepClearOfALeftStrip() {
        XCTAssertEqual(videoMessageCameraLeadingControlInset(deviceMetrics: .iPhoneDuo, isRegularWidth: true, chatPaneMinX: 0.0, minY: 600.0, maxY: 640.0, containerWidth: 951.0, containerHeight: 669.0, safeInsets: .zero, reservedCorners: .none, previewFrame: self.distantCircle, controlsWidth: 117.0), 0.0)
        XCTAssertEqual(videoMessageCameraLeadingControlInset(deviceMetrics: .iPhoneDuo, isRegularWidth: true, chatPaneMinX: nil, minY: 600.0, maxY: 640.0, containerWidth: 951.0, containerHeight: 669.0, safeInsets: .zero, reservedCorners: .none, previewFrame: self.distantCircle, controlsWidth: 117.0), 0.0)
        XCTAssertEqual(videoMessageCameraLeadingControlInset(deviceMetrics: .iPhoneDuo, isRegularWidth: true, chatPaneMinX: -40.0, minY: 600.0, maxY: 640.0, containerWidth: 951.0, containerHeight: 669.0, safeInsets: .zero, reservedCorners: .none, previewFrame: self.distantCircle, controlsWidth: 117.0), 0.0)
        let insets = UIEdgeInsets(top: 0.0, left: 84.0, bottom: 0.0, right: 0.0)
        let bottomLeftBlock = ContainerViewLayoutCorners(topLeft: nil, topRight: nil, bottomLeft: CGSize(width: 84.0, height: 82.0), bottomRight: nil)
        XCTAssertEqual(videoMessageCameraLeadingControlInset(deviceMetrics: .iPhoneDuo, isRegularWidth: true, chatPaneMinX: 0.0, minY: 380.0, maxY: 420.0, containerWidth: 678.0, containerHeight: 466.0, safeInsets: insets, reservedCorners: bottomLeftBlock, previewFrame: self.distantCircle, controlsWidth: 117.0), 84.0)
        XCTAssertEqual(videoMessageCameraLeadingControlInset(deviceMetrics: .iPhoneDuo, isRegularWidth: true, chatPaneMinX: 0.0, minY: 200.0, maxY: 240.0, containerWidth: 678.0, containerHeight: 466.0, safeInsets: insets, reservedCorners: bottomLeftBlock, previewFrame: self.distantCircle, controlsWidth: 117.0), 0.0)
    }

    // A compact screen keeps the buttons at the window's left edge, as before, wherever the chat's node reports itself:
    // a phone's, and the Duo's folded ones (here folded portrait, its strip on the right).
    func testCompactLeadingButtonsUnchanged() {
        XCTAssertEqual(videoMessageCameraLeadingControlInset(deviceMetrics: .iPhone18Pro, isRegularWidth: false, chatPaneMinX: 120.0, minY: 750.0, maxY: 790.0, containerWidth: 402.0, containerHeight: 874.0, safeInsets: UIEdgeInsets(top: 62.0, left: 0.0, bottom: 34.0, right: 0.0), reservedCorners: .none, previewFrame: self.distantCircle, controlsWidth: 117.0), 0.0)
        XCTAssertEqual(videoMessageCameraLeadingControlInset(deviceMetrics: .iPhoneDuo, isRegularWidth: false, chatPaneMinX: 120.0, minY: 590.0, maxY: 630.0, containerWidth: 466.0, containerHeight: 678.0, safeInsets: self.foldedSafeInsets, reservedCorners: self.foldedCorners, previewFrame: self.distantCircle, controlsWidth: 117.0), 0.0)
        let size = CGSize(width: 40.0, height: 40.0)
        let frames = videoMessageCameraLeadingControlFrames(containerHeight: 798.0, leadingInset: 0.0, sideInset: 8.0, flipSize: size, flashSize: size)
        XCTAssertEqual(frames.flip, CGRect(x: 8.0, y: 750.0, width: 40.0, height: 40.0))
        XCTAssertEqual(frames.flash, CGRect(x: 59.0, y: 750.0, width: 40.0, height: 40.0))
    }

    // iPhone Duo unfolded in portrait (669x951, compact, no chat list beside the chat; the status island 134x82 at the
    // top right): the flip and flash buttons keep the window's left edge, which is the chat's, just above the input
    // panel and clear of the circle, without the keyboard (panel top 871) and with it (panel top 563).
    func testUnfoldedPortraitLeadingButtonsBesideTheCircle() {
        let size = CGSize(width: 669.0, height: 951.0)
        let safeInsets = UIEdgeInsets(top: 82.0, left: 0.0, bottom: 0.0, right: 0.0)
        let corners = ContainerViewLayoutCorners(topLeft: nil, topRight: CGSize(width: 134.0, height: 82.0), bottomLeft: nil, bottomRight: nil)
        XCTAssertTrue(videoMessageCameraShowsFlashButton(deviceMetrics: .iPhoneDuo, isRegularWidth: false))
        XCTAssertFalse(videoMessageCameraLeadingButtonsKeepToChatPane(deviceMetrics: .iPhoneDuo, isRegularWidth: false))
        let buttonSize = CGSize(width: 40.0, height: 40.0)
        for (inputHeight, panelTop, sideInset) in [(0.0, 871.0, 26.0), (336.0, 563.0, 8.0)] as [(CGFloat, CGFloat, CGFloat)] {
            let circle = videoMessageCameraPhonePreviewFrame(size: size, safeInsets: safeInsets, statusBarHeight: 82.0, inputHeight: inputHeight, panelTop: panelTop, fitsAbovePanel: videoMessageCameraPreviewFitsAbovePanel(deviceMetrics: .iPhoneDuo, reservedCorners: corners))
            XCTAssertEqual(circle.width, 369.0)
            XCTAssertEqual(circle.midX, size.width / 2.0, accuracy: 1.0)
            let inset = videoMessageCameraLeadingControlInset(deviceMetrics: .iPhoneDuo, isRegularWidth: false, chatPaneMinX: 0.0, minY: panelTop - 48.0, maxY: panelTop - 8.0, containerWidth: size.width, containerHeight: size.height, safeInsets: safeInsets, reservedCorners: corners, previewFrame: circle, controlsWidth: sideInset + 40.0 + 11.0 + 40.0)
            XCTAssertEqual(inset, 0.0)
            let frames = videoMessageCameraLeadingControlFrames(containerHeight: panelTop, leadingInset: inset, sideInset: sideInset, flipSize: buttonSize, flashSize: buttonSize)
            XCTAssertEqual(frames.flip, CGRect(x: sideInset, y: panelTop - 48.0, width: 40.0, height: 40.0))
            for frame in [frames.flip, frames.flash] {
                XCTAssertTrue(CGRect(origin: .zero, size: size).contains(frame))
                XCTAssertFalse(frame.intersects(circle))
            }
        }
    }

    // The flash button shows on every phone screen, the Duo's unfolded landscape (regular-width) included, and stays
    // hidden on an iPad, as before.
    func testFlashButtonOnEveryDuoScreenNotOnIPad() {
        XCTAssertTrue(videoMessageCameraShowsFlashButton(deviceMetrics: .iPhoneDuo, isRegularWidth: true))
        XCTAssertTrue(videoMessageCameraShowsFlashButton(deviceMetrics: .iPhoneDuo, isRegularWidth: false))
        XCTAssertTrue(videoMessageCameraShowsFlashButton(deviceMetrics: .iPhone18Pro, isRegularWidth: false))
        XCTAssertFalse(videoMessageCameraShowsFlashButton(deviceMetrics: .iPad, isRegularWidth: true))
        XCTAssertFalse(videoMessageCameraShowsFlashButton(deviceMetrics: .iPadPro11Inch, isRegularWidth: true))
        // A regular-width device without a known profile keeps the iPad's rules: no flash, the window's edge. That is
        // inferred (c/68104's photos, not measured) to have been the Duo's window launched on the inner screen until
        // its profile was keyed on the model (DeviceMetricsDuoTests), so the buttons were in the chat list's pane.
        let unmatched = DeviceMetrics.unknown(screenSize: CGSize(width: 669.0, height: 951.0), statusBarHeight: 0.0, onScreenNavigationHeight: 20.0, screenCornerRadius: 39.0)
        XCTAssertFalse(videoMessageCameraShowsFlashButton(deviceMetrics: unmatched, isRegularWidth: true))
        XCTAssertFalse(videoMessageCameraLeadingButtonsKeepToChatPane(deviceMetrics: unmatched, isRegularWidth: true))
    }

    // The first layout comes before the view is in a window: the layout's landscape decides, not a portrait default.
    func testOrientationBeforeTheViewIsInAWindowIsTheLayouts() {
        XCTAssertEqual(videoMessageCameraInterfaceOrientation(windowScene: nil, layout: .landscapeLeft), .landscapeLeft)
        XCTAssertEqual(videoMessageCameraInterfaceOrientation(windowScene: nil, layout: .landscapeRight), .landscapeRight)
        XCTAssertEqual(videoMessageCameraInterfaceOrientation(windowScene: nil, layout: nil), .portrait)
    }

    // In a window the scene's orientation decides, as before.
    func testOrientationInAWindowIsTheScenes() {
        XCTAssertEqual(videoMessageCameraInterfaceOrientation(windowScene: .landscapeRight, layout: .landscapeLeft), .landscapeRight)
        XCTAssertEqual(videoMessageCameraInterfaceOrientation(windowScene: .portrait, layout: nil), .portrait)
    }
}
