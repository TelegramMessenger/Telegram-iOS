import XCTest
import ChatListV2Model

/// Chat list v2's switch (spec section 5): v2 is the default since 2026-11-25; the server's killswitch closes it, and so
/// does Debug Settings ▸ "Chat list: legacy screen". A fresh store uses the last killswitch value the server sent, and
/// the decision is made once per process.
final class ChatListV2SwitchTests: XCTestCase {
    func test_key() {
        XCTAssertEqual(ChatListV2Switch.appConfigurationKey, "ios_killswitch_disable_chat_list_v2")
    }

    func test_serverKillswitch_withoutServerConfiguration_isUnknown() {
        XCTAssertNil(ChatListV2Switch.serverKillswitch(hasServerConfiguration: false, appConfigurationValue: { _ in true }))
    }

    func test_serverKillswitch_anyValue_isPresent() {
        for value: Any in [true, false, 1.0, 0.0, "", "1"] {
            XCTAssertEqual(ChatListV2Switch.serverKillswitch(hasServerConfiguration: true, appConfigurationValue: { key in
                return key == "ios_killswitch_disable_chat_list_v2" ? value : nil
            }), true, "\(value)")
        }
    }

    func test_serverKillswitch_otherKeys_isAbsent() {
        XCTAssertEqual(ChatListV2Switch.serverKillswitch(hasServerConfiguration: true, appConfigurationValue: { key in
            return key == "ios_killswitch_disable_chat_list_v2" ? nil : true
        }), false)
    }

    func test_opensV2_byDefault() {
        XCTAssertTrue(ChatListV2Switch.opensV2(debugOptOut: false, serverKillswitch: false, rememberedKillswitch: nil))
    }

    func test_opensV2_theServerKillswitchKeepsTheOldScreen() {
        XCTAssertFalse(ChatListV2Switch.opensV2(debugOptOut: false, serverKillswitch: true, rememberedKillswitch: nil))
    }

    func test_opensV2_theDebugOptOutKeepsTheOldScreen() {
        XCTAssertFalse(ChatListV2Switch.opensV2(debugOptOut: true, serverKillswitch: false, rememberedKillswitch: nil))
        XCTAssertFalse(ChatListV2Switch.opensV2(debugOptOut: true, serverKillswitch: nil, rememberedKillswitch: nil))
    }

    func test_opensV2_serverValueWinsOverRemembered() {
        XCTAssertTrue(ChatListV2Switch.opensV2(debugOptOut: false, serverKillswitch: false, rememberedKillswitch: true))
        XCTAssertFalse(ChatListV2Switch.opensV2(debugOptOut: false, serverKillswitch: true, rememberedKillswitch: false))
    }

    /// A login or Clear Database: the configuration is the default until the server's arrives, so the last value the
    /// server sent decides; with none seen yet (a first login on the device) v2 opens.
    func test_opensV2_freshStoreUsesRememberedKillswitch() {
        XCTAssertFalse(ChatListV2Switch.opensV2(debugOptOut: false, serverKillswitch: nil, rememberedKillswitch: true))
        XCTAssertTrue(ChatListV2Switch.opensV2(debugOptOut: false, serverKillswitch: nil, rememberedKillswitch: false))
        XCTAssertTrue(ChatListV2Switch.opensV2(debugOptOut: false, serverKillswitch: nil, rememberedKillswitch: nil))
    }

    private func withDefaults(_ body: (UserDefaults) -> Void) {
        let suite = "ChatListV2SwitchTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
        }
        body(defaults)
    }

    func test_memory_isEmptyUntilRemembered() {
        self.withDefaults { defaults in
            XCTAssertNil(ChatListV2SwitchMemory(defaults: defaults).remembered(accountId: 1))
        }
    }

    /// Every logged-in account writes its stored configuration at launch, the primary first: a second account's value
    /// must not replace the primary's.
    func test_memory_accountReadsItsOwnValue() {
        self.withDefaults { defaults in
            let memory = ChatListV2SwitchMemory(defaults: defaults)
            memory.remember(true, accountId: 1)
            memory.remember(false, accountId: 2)
            XCTAssertEqual(ChatListV2SwitchMemory(defaults: defaults).remembered(accountId: 1), true)
            XCTAssertEqual(ChatListV2SwitchMemory(defaults: defaults).remembered(accountId: 2), false)
        }
    }

    /// An account with no value of its own (a new login's record) reads the newest value any account stated.
    func test_memory_accountWithoutValueReadsNewest() {
        self.withDefaults { defaults in
            let memory = ChatListV2SwitchMemory(defaults: defaults)
            memory.remember(true, accountId: 1)
            memory.remember(false, accountId: 2)
            XCTAssertEqual(memory.remembered(accountId: 3), false)
            memory.remember(true, accountId: 2)
            XCTAssertEqual(ChatListV2SwitchMemory(defaults: defaults).remembered(accountId: 3), true)
        }
    }

    func test_latch_isUndecidedUntilDecided() {
        XCTAssertNil(ChatListV2Latch().decision)
    }

    func test_latch_keepsFirstDecision() {
        let latch = ChatListV2Latch()
        XCTAssertTrue(latch.decide { true })
        var computedAgain = false
        XCTAssertTrue(latch.decide {
            computedAgain = true
            return false
        })
        XCTAssertFalse(computedAgain)
        XCTAssertEqual(latch.decision, true)
    }
}
