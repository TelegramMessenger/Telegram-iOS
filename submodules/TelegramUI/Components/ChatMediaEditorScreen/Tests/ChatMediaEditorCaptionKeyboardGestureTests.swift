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

    // What `Window1` does: hit-test from the root, then ask whether the hit view's tree opts out. The container spans
    // the screen above the photo and is transparent to touches, so only a touch on the caption panel opts out.
    func testOnlyTouchesOnCaptionPanelOptOutOfKeyboardDrag() {
        let screenView = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 400.0, height: 800.0))
        let photoView = UIView(frame: screenView.bounds)
        screenView.addSubview(photoView)
        let captionContainerView = ChatMediaEditorCaptionContainerView(frame: screenView.bounds)
        screenView.addSubview(captionContainerView)
        let captionPanelView = UIView(frame: CGRect(x: 0.0, y: 400.0, width: 400.0, height: 100.0))
        captionContainerView.addSubview(captionPanelView)
        let textView = UITextView(frame: captionPanelView.bounds.insetBy(dx: 16.0, dy: 8.0))
        captionPanelView.addSubview(textView)

        guard let photoHit = screenView.hitTest(CGPoint(x: 200.0, y: 200.0), with: nil), let captionHit = screenView.hitTest(CGPoint(x: 200.0, y: 450.0), with: nil) else {
            XCTFail("no hit view")
            return
        }
        XCTAssertTrue(photoHit === photoView)
        XCTAssertFalse(doesViewTreeDisableInteractiveTransitionGestureRecognizer(photoHit, keyboardOnly: true))
        XCTAssertTrue(captionHit.isDescendant(of: captionPanelView))
        XCTAssertTrue(doesViewTreeDisableInteractiveTransitionGestureRecognizer(captionHit, keyboardOnly: true))
    }
}
