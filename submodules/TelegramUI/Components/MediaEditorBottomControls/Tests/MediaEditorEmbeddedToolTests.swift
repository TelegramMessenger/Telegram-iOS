import Foundation
import UIKit
import XCTest
@testable import MediaEditorBottomControls

final class MediaEditorEmbeddedToolTests: XCTestCase {
    // The sticker editor with Adjust open: the editor's view holds the canvas, the embedded tool's full-screen view
    // (the hold-to-compare surface over the image, its sliders panel at the bottom) and the bottom bar above both.
    private final class Hierarchy {
        let editorView = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 402.0, height: 874.0))
        let canvasView = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 402.0, height: 874.0))
        let toolView = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 402.0, height: 874.0))
        let comparePreviewView = UIView(frame: CGRect(x: 0.0, y: 180.0, width: 402.0, height: 410.0))
        let panelView = UIView(frame: CGRect(x: 0.0, y: 590.0, width: 402.0, height: 284.0))
        let sliderView = UIView(frame: CGRect(x: 28.0, y: 40.0, width: 346.0, height: 30.0))
        let bottomBarView = UIView(frame: CGRect(x: 0.0, y: 780.0, width: 402.0, height: 64.0))
        let tabButtonView = UIView(frame: CGRect(x: 100.0, y: 10.0, width: 44.0, height: 44.0))

        init() {
            self.editorView.addSubview(self.canvasView)
            self.editorView.addSubview(self.toolView)
            self.toolView.addSubview(self.comparePreviewView)
            self.toolView.addSubview(self.panelView)
            self.panelView.addSubview(self.sliderView)
            self.editorView.addSubview(self.bottomBarView)
            self.bottomBarView.addSubview(self.tabButtonView)
        }

        func canvasGestureReceivesTouch(at point: CGPoint) -> Bool {
            let touchView = self.editorView.hitTest(point, with: nil)
            var excludedViews: [UIView] = [self.bottomBarView]
            if self.toolView.superview != nil {
                excludedViews.append(self.toolView)
            }
            return mediaEditorCanvasGestureShouldReceiveTouch(on: touchView, excludedViews: excludedViews)
        }
    }

    func testTouchesOnTheToolPanelNeverReachTheCanvasGesture() {
        let hierarchy = Hierarchy()
        // A slider's title row, and a slider.
        XCTAssertFalse(hierarchy.canvasGestureReceivesTouch(at: CGPoint(x: 60.0, y: 610.0)))
        XCTAssertFalse(hierarchy.canvasGestureReceivesTouch(at: CGPoint(x: 200.0, y: 645.0)))
    }

    func testAnOpenToolOwnsTheTouchesOnTheImageToo() {
        let hierarchy = Hierarchy()
        XCTAssertFalse(hierarchy.canvasGestureReceivesTouch(at: CGPoint(x: 200.0, y: 400.0)))
        // Above the image the tool's own clear view takes the touch.
        XCTAssertFalse(hierarchy.canvasGestureReceivesTouch(at: CGPoint(x: 200.0, y: 100.0)))
    }

    func testTouchesOnTheBottomBarNeverReachTheCanvasGesture() {
        let hierarchy = Hierarchy()
        XCTAssertFalse(hierarchy.canvasGestureReceivesTouch(at: CGPoint(x: 120.0, y: 810.0)))
        XCTAssertFalse(hierarchy.canvasGestureReceivesTouch(at: CGPoint(x: 20.0, y: 790.0)))
    }

    func testWithTheToolClosedTheCanvasGestureGetsTheTouches() {
        let hierarchy = Hierarchy()
        hierarchy.toolView.removeFromSuperview()
        XCTAssertTrue(hierarchy.canvasGestureReceivesTouch(at: CGPoint(x: 200.0, y: 400.0)))
        XCTAssertTrue(hierarchy.canvasGestureReceivesTouch(at: CGPoint(x: 200.0, y: 645.0)))
        XCTAssertFalse(hierarchy.canvasGestureReceivesTouch(at: CGPoint(x: 120.0, y: 810.0)))
    }

    func testTouchWithoutAViewReachesTheCanvasGesture() {
        XCTAssertTrue(mediaEditorCanvasGestureShouldReceiveTouch(on: nil, excludedViews: [UIView()]))
    }
}
