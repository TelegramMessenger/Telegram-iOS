import Foundation
import UIKit
import XCTest
@testable import ChatMediaEditorScreen

// #310: the gallery's zoom-in used to switch the editor's view's interaction off, so a tap during it fell through to
// the attachment menu beneath: with a selection, its Send sent the selection while the editor stayed open over it.
final class ChatMediaEditorTouchShieldTests: XCTestCase {
    private final class EditorLikeView: UIView {
        var isTransitioningIn = false

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            return chatMediaEditorHitTest(view: self, point: point, isTransitioningIn: self.isTransitioningIn, hitTestContent: {
                return super.hitTest(point, with: event)
            })
        }
    }

    private final class Hierarchy {
        let container = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 400.0, height: 800.0))
        let menuSendButton = UIView(frame: CGRect(x: 340.0, y: 740.0, width: 44.0, height: 44.0))
        let editor = EditorLikeView(frame: CGRect(x: 0.0, y: 0.0, width: 400.0, height: 800.0))
        let editorSendButton = UIView(frame: CGRect(x: 336.0, y: 736.0, width: 52.0, height: 52.0))

        init() {
            self.container.addSubview(self.menuSendButton)
            self.container.addSubview(self.editor)
            self.editor.addSubview(self.editorSendButton)
        }
    }

    func testTouchDuringZoomInStopsAtTheEditor() {
        let hierarchy = Hierarchy()
        hierarchy.editor.isTransitioningIn = true

        let sendPoint = CGPoint(x: 360.0, y: 760.0)
        XCTAssertTrue(hierarchy.container.hitTest(sendPoint, with: nil) === hierarchy.editor)
        XCTAssertTrue(hierarchy.container.hitTest(CGPoint(x: 200.0, y: 400.0), with: nil) === hierarchy.editor)
    }

    func testRestingEditorHitTestsItsControls() {
        let hierarchy = Hierarchy()

        XCTAssertTrue(hierarchy.container.hitTest(CGPoint(x: 360.0, y: 760.0), with: nil) === hierarchy.editorSendButton)
        XCTAssertTrue(hierarchy.container.hitTest(CGPoint(x: 200.0, y: 400.0), with: nil) === hierarchy.editor)
    }

    func testTouchOutsideTheEditorIsNotTaken() {
        let hierarchy = Hierarchy()
        hierarchy.editor.frame = CGRect(x: 0.0, y: 0.0, width: 400.0, height: 600.0)
        hierarchy.editor.isTransitioningIn = true

        XCTAssertTrue(hierarchy.container.hitTest(CGPoint(x: 360.0, y: 760.0), with: nil) === hierarchy.menuSendButton)
    }
}
