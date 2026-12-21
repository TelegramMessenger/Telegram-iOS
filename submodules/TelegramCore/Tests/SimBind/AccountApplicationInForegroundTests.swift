import Foundation
import XCTest
import SwiftSignalKit
@testable import TelegramCore

/// SIM binding Part 4: the account's foreground reads false until the app first sets it (as the `Promise` it replaced),
/// and `reported` says nothing until then, so that diagnostics never take the placeholder for the app's state.
final class AccountApplicationInForegroundTests: XCTestCase {
    func testItReadsFalseUntilTheAppSaysAndReportsOnlyWhatTheAppSaid() {
        let foreground = AccountApplicationInForeground()
        var values: [Bool] = []
        var reported: [Bool?] = []
        let valuesDisposable = foreground.get().start(next: { values.append($0) })
        let reportedDisposable = foreground.reported.start(next: { reported.append($0) })

        foreground.set(.single(true))
        foreground.set(.single(false))

        XCTAssertEqual(values, [false, true, false])
        XCTAssertEqual(reported, [nil, true, false])
        valuesDisposable.dispose()
        reportedDisposable.dispose()
    }
}
