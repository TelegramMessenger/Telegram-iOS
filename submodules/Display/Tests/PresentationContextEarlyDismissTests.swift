import XCTest
import UIKit
@testable import Display

/// A controller presented before its presentation context has a view and a layout (the SIM-binding block, presented as
/// the account's context starts, possibly before the window's first layout) can still dismiss itself, as one presented
/// later can.
final class PresentationContextEarlyDismissTests: XCTestCase {
    func testAControllerPresentedBeforeTheLayoutDismissesItself() {
        let context = PresentationContext()
        let controller = ViewController(navigationBarPresentationData: nil)
        context.present(controller, on: PresentationSurfaceLevel(rawValue: 4), completion: {})
        XCTAssertEqual(context.controllers.count, 1)

        controller.dismiss(animated: false)

        XCTAssertTrue(context.controllers.isEmpty)
    }
}
