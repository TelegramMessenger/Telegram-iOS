import Foundation
import XCTest
import Postbox
import TelegramApi
import SimBindRules
@testable import TelegramCore

/// SIM binding (India): the account's state as the server sends it. Layer 239 was revised on 2026-12-19
/// (`account.simBindState#61636c5`: `limited`, `prompt`, `next_check` and `last_seq` beside the first fields); a client
/// on the earlier definition reads nothing of it, so a frozen session never learns that it was released.
final class SimBindStateWireTests: XCTestCase {
    func testTheRevisedStateDecodes() throws {
        let bound: Int32 = 1 << 0
        let primary: Int32 = 1 << 1
        let hasUntilDate: Int32 = 1 << 3
        let required: Int32 = 1 << 4
        let limited: Int32 = 1 << 6
        let hasPrompt: Int32 = 1 << 7
        let hasNextCheck: Int32 = 1 << 8
        let hasLastSeq: Int32 = 1 << 9

        let wire = Buffer()
        wire.appendInt32(0x061636c5)
        wire.appendInt32(bound | primary | hasUntilDate | required | limited | hasPrompt | hasNextCheck | hasLastSeq)
        wire.appendInt32(1_800_000_000)
        wire.appendInt32(0x6c329f87) // simBindPromptBind
        wire.appendInt32(1_700_000_100)
        wire.appendInt64(1_766_000_000_123)

        let apiState = try XCTUnwrap(Api.parse(wire) as? Api.account.SimBindState, "the revised state does not decode")
        let roundTripWire = Buffer()
        apiState.serialize(roundTripWire, true)
        XCTAssertEqual(roundTripWire.makeData(), wire.makeData())

        let state = SimBindState(apiState: apiState)
        XCTAssertTrue(state.bound)
        XCTAssertTrue(state.primary)
        XCTAssertFalse(state.weak)
        XCTAssertEqual(state.untilDate, 1_800_000_000)
        XCTAssertTrue(state.required)
        XCTAssertFalse(state.restricted)
        XCTAssertTrue(state.limited)
        XCTAssertEqual(state.prompt, .bind)
        XCTAssertEqual(state.nextCheck, 1_700_000_100)
        XCTAssertEqual(state.lastSeq, 1_766_000_000_123)
    }

    func testEveryPromptIsRead() {
        let prompts: [(Api.SimBindPrompt, SimBindPromptKind)] = [
            (.simBindPromptPermission, .permission),
            (.simBindPromptWarning, .warning),
            (.simBindPromptBind, .bind)
        ]
        for (apiPrompt, prompt) in prompts {
            let state = SimBindState(apiState: .simBindState(.init(flags: 1 << 7, untilDate: nil, prompt: apiPrompt, nextCheck: nil, lastSeq: nil)))
            XCTAssertEqual(state.prompt, prompt)
        }
        let empty = SimBindState(apiState: .simBindState(.init(flags: 0, untilDate: nil, prompt: nil, nextCheck: nil, lastSeq: nil)))
        XCTAssertEqual(empty, SimBindState(bound: false, primary: false, weak: false, untilDate: nil, required: false, restricted: false))
        XCTAssertFalse(empty.limited)
        XCTAssertNil(empty.prompt)
    }
}

/// The saved state (`PreferencesKeys.simBindState`) keeps the fields of the revision, and still reads a state saved
/// before it.
final class SavedSimBindStateTests: XCTestCase {
    /// `SavedSimBindState` as Part 2 first saved it, before the revision of 2026-12-19.
    private struct SavedBeforeTheRevision: Codable {
        var bound: Bool
        var primary: Bool
        var weak: Bool
        var untilDate: Int32?
        var required: Bool
        var restricted: Bool
        var receivedAt: Int32
    }

    func testAStateSavedBeforeTheRevisionStillReads() throws {
        let old = SavedBeforeTheRevision(bound: true, primary: false, weak: true, untilDate: 5, required: true, restricted: true, receivedAt: 7)
        let entry = try XCTUnwrap(PreferencesEntry(old))
        let saved = try XCTUnwrap(entry.get(SavedSimBindState.self), "a state saved before the revision no longer reads")
        XCTAssertEqual(saved.state, SimBindState(bound: true, primary: false, weak: true, untilDate: 5, required: true, restricted: true))
        XCTAssertEqual(saved.receivedAt, 7)
    }

    func testTheRevisionsFieldsAreSaved() throws {
        var state = SimBindState(bound: true, primary: true, weak: false, untilDate: nil, required: true, restricted: false)
        state.limited = true
        state.prompt = .warning
        state.nextCheck = 1_700_000_100
        state.lastSeq = 1_766_000_000_123
        let entry = try XCTUnwrap(PreferencesEntry(SavedSimBindState(state: state, receivedAt: 9)))
        let saved = try XCTUnwrap(entry.get(SavedSimBindState.self))
        XCTAssertEqual(saved.state, state)
        XCTAssertEqual(saved.receivedAt, 9)
    }
}
