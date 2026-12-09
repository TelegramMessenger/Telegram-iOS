import Foundation
import XCTest
import SwiftSignalKit
@testable import TelegramCore

final class AyuGramPrivacyGateTests: XCTestCase {
    private var previous: [AyuGramFeature: Bool] = [:]

    override func setUp() {
        super.setUp()
        for feature in AyuGramFeature.allCases {
            previous[feature] = AyuGramFeatures.isEnabled(feature)
            AyuGramFeatures.setEnabled(false, for: feature)
        }
    }

    override func tearDown() {
        for (feature, value) in previous { AyuGramFeatures.setEnabled(value, for: feature) }
        super.tearDown()
    }

    func testBlockedRequestIsNotStartedAndResumesAfterDisabling() {
        AyuGramFeatures.setEnabled(true, for: .antiRead)
        var starts = 0
        var values: [Int] = []
        var finished = false
        let source = Signal<Int, NoError> { subscriber in
            starts += 1
            subscriber.putNext(42)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        let disposable = ayuGramPrivacyGated(source, feature: .antiRead).start(next: { values.append($0) }, completed: { finished = true })
        XCTAssertEqual(starts, 0)
        XCTAssertFalse(finished)
        AyuGramFeatures.setEnabled(false, for: .antiRead)
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(values, [42])
        XCTAssertTrue(finished, "finite sync work must still settle")
        disposable.dispose()
    }

    func testEnablingGhostDisposesAnActiveRequestAndUnrelatedTogglesDoNotRestartIt() {
        var starts = 0
        var cancellations = 0
        let source = Signal<Int, NoError> { _ in
            starts += 1
            return ActionDisposable { cancellations += 1 }
        }
        let disposable = ayuGramPrivacyGated(source, feature: .antiRead).start()
        XCTAssertEqual(starts, 1)
        AyuGramFeatures.setEnabled(true, for: .antiEdit)
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(cancellations, 0)
        AyuGramFeatures.setEnabled(true, for: .ghostMode)
        XCTAssertEqual(cancellations, 1)
        AyuGramFeatures.setEnabled(false, for: .ghostMode)
        XCTAssertEqual(starts, 2)
        disposable.dispose()
        XCTAssertEqual(cancellations, 2)
    }

    func testEnablingPrivacyInsideSynchronousNextStillCancelsTheRequest() {
        var cancellations = 0
        let source = Signal<Int, NoError> { subscriber in
            subscriber.putNext(1)
            return ActionDisposable { cancellations += 1 }
        }
        let disposable = ayuGramPrivacyGated(source, feature: .antiRead).start(next: { _ in
            AyuGramFeatures.setEnabled(true, for: .ghostMode)
        })
        XCTAssertEqual(cancellations, 1)
        disposable.dispose()
        XCTAssertEqual(cancellations, 1)
    }

    func testReadActionResumesOnlyTheAuthorizedAccountChatAndMaximum() {
        AyuGramFeatures.setEnabled(true, for: .antiRead)
        AyuGramFeatures.setEnabled(true, for: .readOnAction)
        var authorizedStarts = 0
        var otherAccountStarts = 0
        var futureStarts = 0
        func permission(_ scope: String, _ maxId: Int32) -> () -> Bool {
            return { AyuGramReadActionPermissions.allows(scope: scope, peerId: 10, maxId: maxId) }
        }
        let source = Signal<Int, NoError> { subscriber in
            authorizedStarts += 1
            subscriber.putNext(1)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        let other = Signal<Int, NoError> { _ in otherAccountStarts += 1; return EmptyDisposable }
        let future = Signal<Int, NoError> { _ in futureStarts += 1; return EmptyDisposable }
        var completed = false
        let a = ayuGramPrivacyGated(source, feature: .antiRead, allowWhileEnabled: permission("A", 12)).start(completed: { completed = true })
        let b = ayuGramPrivacyGated(other, feature: .antiRead, allowWhileEnabled: permission("B", 12)).start()
        let c = ayuGramPrivacyGated(future, feature: .antiRead, allowWhileEnabled: permission("A", 13)).start()
        XCTAssertEqual(authorizedStarts, 0)
        AyuGramReadActionPermissions.authorize(scope: "A", peerId: 10, maxId: 12)
        XCTAssertEqual(authorizedStarts, 1)
        XCTAssertTrue(completed)
        XCTAssertEqual(otherAccountStarts, 0)
        XCTAssertEqual(futureStarts, 0)
        XCTAssertTrue(AyuGramFeatures.isEffective(.antiRead), "an action must never disable global Anti-Read")
        a.dispose(); b.dispose(); c.dispose()
    }

}
