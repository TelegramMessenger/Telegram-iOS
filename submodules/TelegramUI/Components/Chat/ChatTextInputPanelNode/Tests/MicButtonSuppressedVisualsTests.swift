import XCTest
import UIKit
import LegacyComponents

/// While the dual round video's screen draws a recording, the chat's mic button shows none of its own: its display
/// link, which only moves those views, must not run every refresh of the take.
final class MicButtonSuppressedVisualsTests: XCTestCase {
    /// Where the button shows its recording: a plain view, as the app's presenter gives (the button's own overlay window
    /// needs the app's legacy context).
    private final class Presentation: NSObject, TGModernConversationInputMicButtonPresentation {
        private let host = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 390.0, height: 844.0))

        func view() -> UIView! {
            return self.host
        }

        func setUserInteractionEnabled(_ enabled: Bool) {
        }

        func present() {
        }

        func dismiss() {
        }
    }

    /// The lock and the blob, plain views, as the app gives its own (the button's would draw from the legacy bundle).
    private final class Lock: UIView, TGModernConversationInputMicButtonLock {
        func updateLockness(_ lockness: CGFloat) {
        }
    }

    private final class Decoration: UIView, TGModernConversationInputMicButtonDecoration {
        func updateLevel(_ level: CGFloat) {
        }

        func setColor(_ color: UIColor) {
        }

        func stopAnimating() {
        }

        func startAnimating() {
        }
    }

    private final class Delegate: NSObject, TGModernConversationInputMicButtonDelegate {
        let presentation = Presentation()

        func micButtonPresenter() -> TGModernConversationInputMicButtonPresentation! {
            return self.presentation
        }

        func micButtonLock() -> (UIView & TGModernConversationInputMicButtonLock)! {
            return Lock(frame: CGRect(x: 0.0, y: 0.0, width: 40.0, height: 60.0))
        }

        func micButtonDecoration() -> (UIView & TGModernConversationInputMicButtonDecoration)! {
            return Decoration(frame: CGRect(x: 0.0, y: 0.0, width: 110.0, height: 110.0))
        }
    }

    // (A plain view, not a window: a window shown in a test process traps when its scene goes, as BackBoard isn't there.)
    private var container: UIView?
    private var delegate: Delegate?

    override func tearDown() {
        self.container = nil
        self.delegate = nil
        super.tearDown()
    }

    private func makeButton() -> TGModernConversationInputMicButton {
        let container = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 390.0, height: 844.0))
        self.container = container
        let delegate = Delegate()
        self.delegate = delegate
        let button = TGModernConversationInputMicButton(frame: CGRect(x: 340.0, y: 790.0, width: 40.0, height: 40.0))
        button.delegate = delegate
        container.addSubview(button)
        return button
    }

    func testARecordingShownByTheButtonRunsItsDisplayLink() {
        let button = self.makeButton()
        button.animateIn()
        XCTAssertTrue(button.isDisplayLinkRunning)
        button.animateOut(false)
        XCTAssertFalse(button.isDisplayLinkRunning)
    }

    func testARecordingAnotherScreenDrawsLeavesTheDisplayLinkPaused() {
        let button = self.makeButton()
        button.visualsSuppressed = true
        button.animateIn()
        XCTAssertFalse(button.isDisplayLinkRunning)
    }

    func testSuppressedDuringARecordingItPausesAndShownAgainItRuns() {
        let button = self.makeButton()
        button.animateIn()
        button.visualsSuppressed = true
        XCTAssertFalse(button.isDisplayLinkRunning)
        button.visualsSuppressed = false
        XCTAssertTrue(button.isDisplayLinkRunning)
        button.animateOut(false)
        XCTAssertFalse(button.isDisplayLinkRunning)
    }

    func testShownAgainAfterTheRecordingItStaysPaused() {
        let button = self.makeButton()
        button.visualsSuppressed = true
        button.animateIn()
        button.animateOut(false)
        button.visualsSuppressed = false
        XCTAssertFalse(button.isDisplayLinkRunning)
    }
}
