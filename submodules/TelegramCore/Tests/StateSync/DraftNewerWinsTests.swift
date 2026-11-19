import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// M6b task 8 (owner, 2026-11-01: "Newer wins"): a server draft that arrives after a newer local draft
/// (`updateDraftMessage` dated before the local draft's timestamp) is skipped, and the local draft reaches the server; a
/// newer one is applied. Both paths. Found by the outbox truth sessions (old small seed 8): the replay applied any
/// incoming draft, so an older draft from another device overwrote the user's newer local one before it was sent.
final class DraftNewerWinsTests: XCTestCase {
    private let baseDate: Int32 = 1_700_000_000

    private func appDraft(_ driver: TruthSessionDriver, _ chat: TruthPeer) -> String {
        let peerId = chat.peerId
        return (driver.fixture.transaction { transaction -> String in
            guard let data = transaction.getPeerChatInterfaceState(peerId)?.data else {
                return ""
            }
            return (try? AdaptedPostboxDecoder().decode(InternalChatInterfaceState.self, from: data))?.synchronizeableInputState?.text ?? ""
        }) ?? ""
    }

    func testAnOlderServerDraftNeverOverwritesANewerLocalOne() throws {
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: TruthShape.small.withOutbox)
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: 1, chatList: false)
        // Another device's draft, its push still on its way; then the user's draft; then the older push arrives.
        driver.run([.draftElsewhere(.user(201), lost: false), .draftLocally(.user(201))])
        let local = self.appDraft(driver, .user(201))
        XCTAssertTrue(local.hasPrefix("local"), "no local draft: \(local)")
        driver.run([.deliverPushes])
        XCTAssertEqual(self.appDraft(driver, .user(201)), local, "the older server draft overwrote the newer local one")
        driver.converge()
        XCTAssertEqual(world.drafts[.user(201)], local, "the local draft did not reach the server")
        XCTAssertEqual(self.appDraft(driver, .user(201)), local)

        // A newer draft from another device (or its clearing the draft) is applied.
        driver.run([.draftElsewhere(.user(201), lost: false), .deliverPushes])
        let elsewhere = world.drafts[.user(201)] ?? ""
        XCTAssertNotEqual(elsewhere, local, "no draft made elsewhere")
        XCTAssertEqual(self.appDraft(driver, .user(201)), elsewhere, "a newer server draft was not applied")
        driver.converge()
        XCTAssertEqual(driver.compare(), [])
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }
}
