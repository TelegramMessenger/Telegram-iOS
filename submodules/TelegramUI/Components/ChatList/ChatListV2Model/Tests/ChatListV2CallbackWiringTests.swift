import XCTest
import ChatListV2Model

/// A page's interaction host forwards every row and notice action to a callback the screen assigns; one left unassigned
/// is a tap that does nothing (#328: the mini app's OPEN button, and five header notices).
final class ChatListV2CallbackWiringTests: XCTestCase {
    private final class Host {
        var open: (() -> Void)?
        var select: ((Int, Bool) -> Void)?
        var exempted: ((String) -> Void)?
        var label: String?
        var count: Int = 0
        let required: () -> Void = {}
    }

    func test_everyCallbackAssigned_isWired() {
        let host = Host()
        host.open = {}
        host.select = { _, _ in }
        host.exempted = { _ in }
        XCTAssertEqual(chatListV2UnassignedCallbacks(of: host), [])
    }

    func test_unassignedCallbacks_areNamedInDeclarationOrder() {
        let host = Host()
        host.select = { _, _ in }
        XCTAssertEqual(chatListV2UnassignedCallbacks(of: host), ["open", "exempted"])
    }

    /// Only optional closures count: an unset optional value is not a callback.
    func test_unsetOptionalValues_areNotCallbacks() {
        let host = Host()
        host.open = {}
        host.select = { _, _ in }
        host.exempted = { _ in }
        host.label = nil
        XCTAssertEqual(chatListV2UnassignedCallbacks(of: host), [])
    }

    /// The callbacks the screen leaves unset on purpose (the old screen does too) are not reported.
    func test_exemptCallbacks_areNotReported() {
        let host = Host()
        host.select = { _, _ in }
        XCTAssertEqual(chatListV2UnassignedCallbacks(of: host, exempt: ["exempted"]), ["open"])
    }
}
