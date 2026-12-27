import XCTest
@testable import TelegramCore

final class AdminErrorsTests: XCTestCase {
    func testChannelAdminRightsErrorClassification() throws {
        try replay("admin-errors", evaluate: observeChannelAdminRightsErrorClassification)
    }

    func observeChannelAdminRightsErrorClassification(_ input: [String: Any]) throws -> Any {
        let description = try XCTUnwrap(input["errorDescription"] as? String)
        return observation(updateChannelAdminRightsError(errorDescription: description))
    }
}

private func observation(_ error: UpdateChannelAdminRightsError) -> Any {
    switch error {
    case .generic:
        return ["kind": "generic"]
    case .adminsTooMuch:
        return ["kind": "adminsTooMuch"]
    case .notMemberCannotInvite:
        return ["kind": "notMemberCannotInvite"]
    case .userBlocked:
        return ["kind": "userBlocked"]
    case let .addMemberError(cause):
        if case let .restricted(peer) = cause {
            return ["kind": "addMemberError", "cause": "restricted", "hasForbiddenPeer": peer != nil]
        }
        return ["kind": "addMemberError", "cause": String(describing: cause)]
    }
}
