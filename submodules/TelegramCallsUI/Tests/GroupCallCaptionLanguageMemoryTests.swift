import Foundation
import XCTest
import TelegramCore
import TelegramUIPreferences
@testable import TelegramCallsUI

/// Each speaker's caption language, by who they are, across sessions and calls (the user, 2026-12-10: "not remembered
/// per user"): the engine reads it on its queue, who a key is is known on the main queue only.
final class GroupCallCaptionLanguageMemoryTests: XCTestCase {
    private final class Fixture {
        var speakers: [UInt32: EnginePeer.Id] = [:]
        var asked: [UInt32] = []
        var persisted: [(EnginePeer.Id, String)] = []
        var now = 0.0
        /// Main-queue work runs when the test says (`runMain`), as the real main queue would later.
        var mainQueue: [() -> Void] = []

        func environment() -> GroupCallCaptionLanguageMemory.Environment {
            return GroupCallCaptionLanguageMemory.Environment(speaker: { [unowned self] key in
                self.asked.append(key)
                return self.speakers[key]
            }, persist: { [unowned self] peerId, language in
                self.persisted.append((peerId, language))
            }, onMain: { [unowned self] f in
                self.mainQueue.append(f)
            }, now: { [unowned self] in
                return self.now
            })
        }

        func runMain() {
            let work = self.mainQueue
            self.mainQueue = []
            for f in work {
                f()
            }
        }
    }

    private static let alice = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(101))
    private static let bob = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(202))

    func testAStoredLanguageIsFoundOnceWhoTheKeyIsIsKnown() {
        let fixture = Fixture()
        fixture.speakers[5] = GroupCallCaptionLanguageMemoryTests.alice
        let stored = CallCaptionLanguages.default.remembering("ru", of: GroupCallCaptionLanguageMemoryTests.alice.toInt64())
        let memory = GroupCallCaptionLanguageMemory(stored: stored, environment: fixture.environment())
        // Who key 5 is is asked on the main queue: nothing yet.
        XCTAssertNil(memory.language(of: 5))
        XCTAssertTrue(fixture.asked.isEmpty)
        fixture.runMain()
        XCTAssertEqual(fixture.asked, [5])
        XCTAssertEqual(memory.language(of: 5), "ru")
        XCTAssertEqual(fixture.asked, [5])
    }

    func testAKeyNotKnownYetIsAskedAgainNoSoonerThanASecondLater() {
        let fixture = Fixture()
        let stored = CallCaptionLanguages.default.remembering("ru", of: GroupCallCaptionLanguageMemoryTests.alice.toInt64())
        let memory = GroupCallCaptionLanguageMemory(stored: stored, environment: fixture.environment())
        XCTAssertNil(memory.language(of: 5))
        fixture.runMain()
        fixture.now = 0.5
        XCTAssertNil(memory.language(of: 5))
        fixture.runMain()
        XCTAssertEqual(fixture.asked, [5])
        // The call learns who key 5 is.
        fixture.speakers[5] = GroupCallCaptionLanguageMemoryTests.alice
        fixture.now = 1.0
        XCTAssertNil(memory.language(of: 5))
        fixture.runMain()
        XCTAssertEqual(fixture.asked, [5, 5])
        XCTAssertEqual(memory.language(of: 5), "ru")
    }

    func testAFoundLanguageIsKeptAndPersistedWhenItChanges() {
        let fixture = Fixture()
        fixture.speakers[5] = GroupCallCaptionLanguageMemoryTests.alice
        let memory = GroupCallCaptionLanguageMemory(stored: .default, environment: fixture.environment())
        memory.found("uk", key: 5)
        memory.found("uk", key: 5)
        fixture.runMain()
        XCTAssertEqual(fixture.persisted.map(\.1), ["uk"])
        XCTAssertEqual(fixture.persisted.first?.0, GroupCallCaptionLanguageMemoryTests.alice)
        XCTAssertEqual(memory.language(of: 5), "uk")
        memory.found("ru", key: 5)
        fixture.runMain()
        XCTAssertEqual(fixture.persisted.map(\.1), ["uk", "ru"])
    }

    /// Nobody to keep it for (a key the call doesn't know, a screen share): nothing is written.
    func testALanguageFoundForAKeyNobodyIsIsNotKept() {
        let fixture = Fixture()
        let memory = GroupCallCaptionLanguageMemory(stored: .default, environment: fixture.environment())
        memory.found("ru", key: 7)
        fixture.runMain()
        XCTAssertTrue(fixture.persisted.isEmpty)
    }

    /// Two keys, two people: each their own.
    func testEachPersonHasTheirOwnLanguage() {
        let fixture = Fixture()
        fixture.speakers[5] = GroupCallCaptionLanguageMemoryTests.alice
        fixture.speakers[6] = GroupCallCaptionLanguageMemoryTests.bob
        let stored = CallCaptionLanguages.default.remembering("ru", of: GroupCallCaptionLanguageMemoryTests.alice.toInt64()).remembering("en", of: GroupCallCaptionLanguageMemoryTests.bob.toInt64())
        let memory = GroupCallCaptionLanguageMemory(stored: stored, environment: fixture.environment())
        _ = memory.language(of: 5)
        _ = memory.language(of: 6)
        fixture.runMain()
        XCTAssertEqual(memory.language(of: 5), "ru")
        XCTAssertEqual(memory.language(of: 6), "en")
    }

    // MARK: - What is stored

    func testTheNewestIsLastAndAPersonIsOnce() {
        let languages = CallCaptionLanguages.default.remembering("ru", of: 1).remembering("en", of: 2).remembering("uk", of: 1)
        XCTAssertEqual(languages.entries, [CallCaptionLanguages.Entry(peerId: 2, language: "en"), CallCaptionLanguages.Entry(peerId: 1, language: "uk")])
        XCTAssertEqual(languages.language(of: 1), "uk")
        XCTAssertNil(languages.language(of: 3))
    }

    /// Through the account preferences' own encoder, as the next session and call read it (an entry it can't encode
    /// would trap or come back nil, and nothing would be remembered).
    func testTheLanguagesSurviveThePreferencesEncoder() throws {
        let languages = CallCaptionLanguages.default.remembering("ru", of: GroupCallCaptionLanguageMemoryTests.alice.toInt64()).remembering("uz", of: GroupCallCaptionLanguageMemoryTests.bob.toInt64())
        let decoded = try XCTUnwrap(SharedPreferencesEntry(languages)?.get(CallCaptionLanguages.self))
        XCTAssertEqual(decoded, languages)
        XCTAssertEqual(decoded.language(of: GroupCallCaptionLanguageMemoryTests.bob.toInt64()), "uz")
        XCTAssertEqual(try XCTUnwrap(SharedPreferencesEntry(CallCaptionLanguages.default)?.get(CallCaptionLanguages.self)), .default)
    }

    func testTheOldestGoPastTheCap() {
        XCTAssertEqual(CallCaptionLanguages.maximumEntries, 500)
        var languages = CallCaptionLanguages.default
        for peerId in 1 ... Int64(CallCaptionLanguages.maximumEntries + 2) {
            languages = languages.remembering("ru", of: peerId)
        }
        XCTAssertEqual(languages.entries.count, CallCaptionLanguages.maximumEntries)
        XCTAssertNil(languages.language(of: 1))
        XCTAssertNil(languages.language(of: 2))
        XCTAssertEqual(languages.language(of: 3), "ru")
    }
}
