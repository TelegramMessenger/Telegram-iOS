import Foundation
import UIKit
import XCTest
import Display
@testable import AttachmentUI

// The window's interactive keyboard drag (`Window1.panGestureBegan`) arms unless the view under the touch, or one of
// its ancestors, opts out (`doesViewTreeDisableInteractiveTransitionGestureRecognizer(_:keyboardOnly: true)`).
final class AttachmentCaptionKeyboardGestureTests: XCTestCase {
    // #287: dragging a selection handle in the attach sheet's caption down into the keyboard also dragged the keyboard
    // and the caption panel on it. What `Window1` does: hit-test from the root, then ask whether the hit view's tree
    // opts out. Only a touch on the caption panel does; one on the media grid above it still arms the keyboard drag.
    // The sheet is modelled with plain views (a real `AttachmentPanel` needs an `AccountContext`): this pins the helper,
    // and its call in `AttachmentPanel.loadTextNodeIfNeeded` is checked on the simulator.
    func testOnlyTouchesOnCaptionPanelOptOutOfKeyboardDrag() {
        let sheetView = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 400.0, height: 800.0))
        let gridView = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 400.0, height: 400.0))
        sheetView.addSubview(gridView)
        let panelView = UIView(frame: CGRect(x: 0.0, y: 400.0, width: 400.0, height: 400.0))
        sheetView.addSubview(panelView)
        let captionPanelView = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 400.0, height: 100.0))
        attachmentPanelConfigureCaptionPanelView(captionPanelView)
        panelView.addSubview(captionPanelView)
        let textView = UITextView(frame: captionPanelView.bounds.insetBy(dx: 16.0, dy: 8.0))
        captionPanelView.addSubview(textView)
        let selectionHandleView = UIView(frame: CGRect(x: 10.0, y: 10.0, width: 20.0, height: 20.0))
        textView.addSubview(selectionHandleView)

        guard let gridHit = sheetView.hitTest(CGPoint(x: 200.0, y: 200.0), with: nil), let captionHit = sheetView.hitTest(CGPoint(x: 200.0, y: 450.0), with: nil) else {
            XCTFail("no hit view")
            return
        }
        XCTAssertTrue(gridHit === gridView)
        XCTAssertFalse(doesViewTreeDisableInteractiveTransitionGestureRecognizer(gridHit, keyboardOnly: true))
        XCTAssertTrue(captionHit.isDescendant(of: captionPanelView))
        XCTAssertTrue(doesViewTreeDisableInteractiveTransitionGestureRecognizer(captionHit, keyboardOnly: true))
        XCTAssertTrue(doesViewTreeDisableInteractiveTransitionGestureRecognizer(selectionHandleView, keyboardOnly: true))
        XCTAssertFalse(doesViewTreeDisableInteractiveTransitionGestureRecognizer(panelView, keyboardOnly: true))
    }
}
