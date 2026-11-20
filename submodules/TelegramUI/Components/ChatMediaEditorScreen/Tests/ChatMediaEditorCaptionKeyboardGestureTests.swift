import Foundation
import UIKit
import XCTest
import Display
@testable import ChatMediaEditorScreen

// The window's interactive keyboard drag (`Window1.panGestureBegan`) arms unless the view under the touch, or one of
// its ancestors, opts out (`doesViewTreeDisableInteractiveTransitionGestureRecognizer(_:keyboardOnly: true)`).
final class ChatMediaEditorCaptionKeyboardGestureTests: XCTestCase {
    // #287: dragging a caption selection handle down also dragged the keyboard, and with it the caption panel and
    // the photo centred above it.
    func testTouchOnCaptionPanelDoesNotArmKeyboardDrag() {
        let screenView = UIView()
        let captionContainerView = ChatMediaEditorCaptionContainerView()
        screenView.addSubview(captionContainerView)
        let captionPanelView = UIView()
        captionContainerView.addSubview(captionPanelView)
        let textView = UITextView()
        captionPanelView.addSubview(textView)
        let selectionHandleView = UIView()
        textView.addSubview(selectionHandleView)

        XCTAssertTrue(doesViewTreeDisableInteractiveTransitionGestureRecognizer(textView, keyboardOnly: true))
        XCTAssertTrue(doesViewTreeDisableInteractiveTransitionGestureRecognizer(selectionHandleView, keyboardOnly: true))
        XCTAssertTrue(doesViewTreeDisableInteractiveTransitionGestureRecognizer(captionPanelView, keyboardOnly: true))
    }

    func testTouchOutsideCaptionPanelStillArmsKeyboardDrag() {
        let screenView = UIView()
        let captionContainerView = ChatMediaEditorCaptionContainerView()
        screenView.addSubview(captionContainerView)
        let captionDimView = UIView()
        screenView.addSubview(captionDimView)

        XCTAssertFalse(doesViewTreeDisableInteractiveTransitionGestureRecognizer(captionDimView, keyboardOnly: true))
    }

    func testCaptionContainerStaysTransparentToTouches() {
        let captionContainerView = ChatMediaEditorCaptionContainerView(frame: CGRect(x: 0.0, y: 0.0, width: 100.0, height: 100.0))
        let captionPanelView = UIView(frame: CGRect(x: 0.0, y: 50.0, width: 100.0, height: 50.0))
        captionContainerView.addSubview(captionPanelView)

        XCTAssertNil(captionContainerView.hitTest(CGPoint(x: 50.0, y: 20.0), with: nil))
        XCTAssertTrue(captionContainerView.hitTest(CGPoint(x: 50.0, y: 70.0), with: nil) === captionPanelView)
    }
}
