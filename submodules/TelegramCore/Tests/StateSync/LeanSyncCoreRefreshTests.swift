import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// Part 4a's five entries, which these tests and the truth server script: the executors answer every other entry at once
/// with no request (an unscripted request is never answered).
let refreshPartFourAEntries: Set<SyncCoreRefreshEntry> = [.availableReactions, .attachMenuBots, .appConfiguration, .transcriptionModels, .recentInlineBots]

/// The refresh machine on the core path (launch sync time, Part 4a): five pull syncs held while a catch-up runs, sent at
/// its release, fetched again on their triggers, retried on a failure. The account hands the executors their environment
/// (`setRefreshEnvironment`, as `AccountTaskManager` does for the main app); without it the core runs no refresh.
final class LeanSyncCoreRefreshTests: StateSyncTestCase {
    private static let reactions = "messages.getAvailableReactions"
    private static let bots = "messages.getAttachMenuBots"
    private static let config = "help.getAppConfig"
    private static let topPeers = "contacts.getTopPeers"
    private static let all = [reactions, bots, config, topPeers]

    private let foreground = ValuePromise<Bool>(true, ignoreRepeated: true)

    private func count(_ name: String) -> Int {
        return self.server.requestNames.filter { $0 == name }.count
    }

    private func refreshRequests() -> [String] {
        return self.server.requestNames.filter { LeanSyncCoreRefreshTests.all.contains($0) }
    }

    /// Answers every refresh request "not modified" (`on` registrations made later answer first).
    private func scriptRefreshAnswers() {
        self.server.always(LeanSyncCoreRefreshTests.reactions, { _ in .result(Api.messages.AvailableReactions.availableReactionsNotModified) })
        self.server.always(LeanSyncCoreRefreshTests.bots, { _ in .result(Api.AttachMenuBots.attachMenuBotsNotModified) })
        self.server.always(LeanSyncCoreRefreshTests.config, { _ in .result(Api.help.AppConfig.appConfigNotModified) })
        self.server.always(LeanSyncCoreRefreshTests.topPeers, { _ in .result(Api.contacts.TopPeers.topPeersNotModified) })
    }

    /// A launch with the refresh machine enabled, its catch-up answered, every refresh sent once.
    private func launchRefreshed() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager(applicationInForeground: self.foreground.get())
        self.stateManager.setRefreshEnvironment(SyncCoreRefreshEnvironment(appConfigurationConfirmed: nil, transcriptionModelsEnabled: false, entries: refreshPartFourAEntries))
        self.scriptRefreshAnswers()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.fixture.resetStateManager()
        self.isUpdating.wait { $0.last == false }
        for name in LeanSyncCoreRefreshTests.all {
            XCTAssertTrue(self.server.waitForRequest(name), name)
        }
        self.drainOperationQueue()
    }

    func testNothingGoesOutBeforeTheRelease() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.stateManager.setRefreshEnvironment(SyncCoreRefreshEnvironment(appConfigurationConfirmed: nil, transcriptionModelsEnabled: false, entries: refreshPartFourAEntries))
        self.scriptRefreshAnswers()
        self.server.on(Name.getDifference, .hold)
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference))
        self.managerQueueRoundTrip()
        self.server.flush()
        XCTAssertEqual(self.refreshRequests(), [], "nothing while the launch's catch-up runs")

        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10))))

        for name in LeanSyncCoreRefreshTests.all {
            XCTAssertTrue(self.server.waitForRequest(name), name)
        }
        self.drainOperationQueue()
        XCTAssertEqual(Set(self.refreshRequests()), Set(LeanSyncCoreRefreshTests.all))
        XCTAssertEqual(self.refreshRequests().count, 4, "each once")
    }

    func testWithoutTheEnvironmentNothingIsRefreshed() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        self.launchIdle()
        self.server.flush()
        XCTAssertEqual(self.refreshRequests(), [])
    }

    func testAPushDuringTheFetchFetchesAgain() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.stateManager.setRefreshEnvironment(SyncCoreRefreshEnvironment(appConfigurationConfirmed: nil, transcriptionModelsEnabled: false, entries: refreshPartFourAEntries))
        self.scriptRefreshAnswers()
        self.server.on(LeanSyncCoreRefreshTests.bots, .hold)
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(LeanSyncCoreRefreshTests.bots))

        self.server.push(StateSyncApi.updates([.updateAttachMenuBots], date: self.baseDate + 5, seq: 0))
        self.drainOperationQueue()
        XCTAssertEqual(self.count(LeanSyncCoreRefreshTests.bots), 1, "in flight: not sent twice at once")
        XCTAssertTrue(self.server.release(LeanSyncCoreRefreshTests.bots, with: .result(Api.AttachMenuBots.attachMenuBotsNotModified)))

        XCTAssertTrue(self.server.waitForRequest(LeanSyncCoreRefreshTests.bots, count: 2), "the push during the fetch fetches again")
    }

    func testATriggerDuringALaterCatchUpWaitsForItsRelease() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        self.launchRefreshed()
        let before = self.count(LeanSyncCoreRefreshTests.config)
        // A later catch-up: a session reset polls, the poll held.
        self.server.on(Name.getDifference, .hold)
        self.server.pushSessionReset()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2))
        self.stateManager.refreshDue(.appConfiguration)
        self.managerQueueRoundTrip()
        self.server.flush()
        XCTAssertEqual(self.count(LeanSyncCoreRefreshTests.config), before, "held while the catch-up runs")

        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 2, seq: 10))))
        XCTAssertTrue(self.server.waitForRequest(LeanSyncCoreRefreshTests.config, count: before + 1), "sent at the release")
    }

    func testAFailureIsRetriedAndOthersGoOut() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.stateManager.setRefreshEnvironment(SyncCoreRefreshEnvironment(appConfigurationConfirmed: nil, transcriptionModelsEnabled: false, entries: refreshPartFourAEntries))
        self.scriptRefreshAnswers()
        self.server.on(LeanSyncCoreRefreshTests.reactions, .error(code: 500, text: "INTERNAL"))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(LeanSyncCoreRefreshTests.reactions, count: 2), "retried after the backoff")
        for name in [LeanSyncCoreRefreshTests.bots, LeanSyncCoreRefreshTests.config, LeanSyncCoreRefreshTests.topPeers] {
            XCTAssertTrue(self.server.waitForRequest(name), name)
        }
    }

    func testASessionResetFetchesAttachMenuBotsOnly() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        self.launchRefreshed()
        let before = self.server.requestNames
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 2, seq: 10)))
        self.server.pushSessionReset()
        XCTAssertTrue(self.server.waitForRequest(LeanSyncCoreRefreshTests.bots, count: 2))
        self.drainOperationQueue()

        let added = Array(self.server.requestNames.dropFirst(before.count)).filter { LeanSyncCoreRefreshTests.all.contains($0) }
        XCTAssertEqual(added, [LeanSyncCoreRefreshTests.bots], "only the push-signalled entry")
    }

    func testUpdateConfigFetchesTheAppConfiguration() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        self.launchRefreshed()
        // Taken where the host receives the push (`syncCoreRefreshTriggers`): nothing else is wired.
        self.server.push(StateSyncApi.updates([.updateConfig], date: self.baseDate + 5, seq: 0))

        XCTAssertTrue(self.server.waitForRequest(LeanSyncCoreRefreshTests.config, count: 2))
    }

    /// A change push that arrives while the account waits out a gap is dropped with its group (Q5), and the difference
    /// after the wait carries no pts-less update: the refresh machine takes its trigger where the host receives the push,
    /// before the account machine can drop it (the truth server's finding, 2026-11-24).
    func testAChangePushDuringAGapWaitStillFetches() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        let user = self.seedUserChat(200)
        self.launchRefreshed()
        let bots = self.count(LeanSyncCoreRefreshTests.bots)
        let config = self.count(LeanSyncCoreRefreshTests.config)
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 3, seq: 10)))

        // Pushed from the prefix's notification, which runs once the gap wait is queued behind it (as
        // `testGroupsArrivingDuringGapWaitAreDropped` stages it): the group joins the wait and is dropped.
        let prefixId = self.messageId(user, 101)
        let pushedIntoGap = Atomic<Bool>(value: false)
        let server: ScriptedServer = self.server
        let changes = StateSyncApi.updates([.updateAttachMenuBots, .updateConfig], date: self.baseDate + 2, seq: 0)
        let trigger = self.stateManager.notificationMessages.start(next: { batch in
            let isPrefix = batch.contains(where: { entry in entry.0.contains(where: { $0.id == prefixId }) })
            if isPrefix && !pushedIntoGap.swap(true) {
                server.pushInline(changes)
            }
        })
        defer {
            trigger.dispose()
        }
        self.server.push(StateSyncApi.updates([
            StateSyncApi.updateNewMessage(self.incomingMessage(101, from: 200), pts: 101),
            StateSyncApi.updateNewMessage(self.incomingMessage(103, from: 200), pts: 103)
        ], date: self.baseDate + 2, seq: 0))

        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2))
        self.drainOperationQueue()
        XCTAssertTrue(pushedIntoGap.with { $0 })
        XCTAssertTrue(self.server.waitForRequest(LeanSyncCoreRefreshTests.bots, count: bots + 1), "updateAttachMenuBots in the gap wait")
        XCTAssertTrue(self.server.waitForRequest(LeanSyncCoreRefreshTests.config, count: config + 1), "updateConfig in the gap wait")
    }

    /// A change carried in a getDifference answer's other updates triggers its entry as a push does.
    func testAChangeInADifferenceFetches() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        self.launchRefreshed()
        let config = self.count(LeanSyncCoreRefreshTests.config)
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [.updateConfig],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 2, seq: 10)
        )))
        self.server.pushSessionReset()

        XCTAssertTrue(self.server.waitForRequest(LeanSyncCoreRefreshTests.config, count: config + 1), "updateConfig in the difference")
    }

    /// Released and idle, a trigger goes out at once. (The host holds from the main app's first launch until a
    /// priority release; every launch starts a chain, so there is no host that never holds.)
    func testReleasedAndIdleATriggerGoesOutAtOnce() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        self.launchRefreshed()
        // Released, idle: a trigger goes out at once.
        self.stateManager.refreshDue(.appConfiguration)
        XCTAssertTrue(self.server.waitForRequest(LeanSyncCoreRefreshTests.config, count: 2))
    }

    /// What came due while the app was away waits for the resume's catch-up (a session reset's poll here), as the
    /// launch's does: it goes out at the catch-up's release.
    func testAnExpiredTimerWaitsForTheResumesCatchUp() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        let savedClock = SyncCoreHost.refreshClock
        var now = CFAbsoluteTimeGetCurrent()
        SyncCoreHost.refreshClock = { now }
        self.addTeardownBlock {
            SyncCoreHost.refreshClock = savedClock
        }
        self.launchRefreshed()
        let before = self.count(LeanSyncCoreRefreshTests.reactions)

        self.foreground.set(false)
        self.managerQueueRoundTrip()
        now += 2 * 60 * 60
        self.server.on(Name.getDifference, .hold)
        self.foreground.set(true)
        self.server.pushSessionReset()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2))
        self.managerQueueRoundTrip()
        self.server.flush()
        XCTAssertEqual(self.count(LeanSyncCoreRefreshTests.reactions), before, "held while the resume's catch-up runs")

        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 2, seq: 10))))
        XCTAssertTrue(self.server.waitForRequest(LeanSyncCoreRefreshTests.reactions, count: before + 1), "sent at its release")
    }

    /// With no catch-up on the resume, what came due while away goes out once the cap passes.
    func testAnExpiredTimerFiresAtTheForeground() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        let savedClock = SyncCoreHost.refreshClock
        let savedCap = SyncCoreHost.priorityCapMillis
        var now = CFAbsoluteTimeGetCurrent()
        SyncCoreHost.refreshClock = { now }
        SyncCoreHost.priorityCapMillis = 400
        self.addTeardownBlock {
            SyncCoreHost.refreshClock = savedClock
            SyncCoreHost.priorityCapMillis = savedCap
        }
        self.launchRefreshed()
        let before = self.count(LeanSyncCoreRefreshTests.reactions)

        // Away for two hours of wall-clock time: the hourly timer's deadline passed, its uptime timer has not fired.
        self.foreground.set(false)
        self.managerQueueRoundTrip()
        now += 2 * 60 * 60
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 2, seq: 10)))
        self.foreground.set(true)

        XCTAssertTrue(self.server.waitForRequest(LeanSyncCoreRefreshTests.reactions, count: before + 1), "due at the foreground")
        XCTAssertTrue(self.server.waitForRequest(LeanSyncCoreRefreshTests.config, count: 2))
        XCTAssertEqual(self.count(LeanSyncCoreRefreshTests.topPeers), 1, "a launch-only entry has no timer")
    }

    /// A timer not yet due at the foreground runs on to its wall-clock deadline, not its uptime one: time asleep does not
    /// count for an uptime timer, which would stretch a period toward twice its length.
    func testATimerNotYetDueIsReArmedByItsDeadlineAtTheForeground() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        let savedClock = SyncCoreHost.refreshClock
        let savedCap = SyncCoreHost.priorityCapMillis
        let savedScale = SyncCoreHost.refreshTimeScale
        var now = CFAbsoluteTimeGetCurrent()
        SyncCoreHost.refreshClock = { now }
        SyncCoreHost.priorityCapMillis = 400
        SyncCoreHost.refreshTimeScale = 0.002
        self.addTeardownBlock {
            SyncCoreHost.refreshClock = savedClock
            SyncCoreHost.priorityCapMillis = savedCap
            SyncCoreHost.refreshTimeScale = savedScale
        }
        self.launchRefreshed()
        let before = self.count(LeanSyncCoreRefreshTests.reactions)

        // The hourly timer is 7.2 s here. Away for 6.5 s of wall-clock time and almost no uptime: 0.7 s are left.
        self.foreground.set(false)
        self.managerQueueRoundTrip()
        now += 6.5
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 2, seq: 10)))
        self.foreground.set(true)

        XCTAssertTrue(self.server.waitForRequest(LeanSyncCoreRefreshTests.reactions, count: before + 1, timeout: 3.0), "the timer waited its whole uptime length")
    }

    /// M3 (the owner, 2026-12-01: "we need to fix it"): a wall clock set forward when a period started and back since
    /// does not park it. Its wall-clock deadline lies ten days ahead at the foreground; the re-arm takes the earlier of
    /// that and its uptime deadline, so the period (7.2 s here) still comes within its length.
    func testAWallClockSetBackParksNoPeriod() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        let savedClock = SyncCoreHost.refreshClock
        let savedCap = SyncCoreHost.priorityCapMillis
        let savedScale = SyncCoreHost.refreshTimeScale
        let real = CFAbsoluteTimeGetCurrent()
        var now = real + 10 * 24 * 60 * 60
        SyncCoreHost.refreshClock = { now }
        SyncCoreHost.priorityCapMillis = 400
        SyncCoreHost.refreshTimeScale = 0.002
        self.addTeardownBlock {
            SyncCoreHost.refreshClock = savedClock
            SyncCoreHost.priorityCapMillis = savedCap
            SyncCoreHost.refreshTimeScale = savedScale
        }
        self.launchRefreshed()
        let before = self.count(LeanSyncCoreRefreshTests.reactions)

        // The clock goes back to the real time while the app is away; the hourly timer (7.2 s) has its whole length left.
        self.foreground.set(false)
        self.managerQueueRoundTrip()
        now = real
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 2, seq: 10)))
        self.foreground.set(true)

        XCTAssertTrue(self.server.waitForRequest(LeanSyncCoreRefreshTests.reactions, count: before + 1, timeout: 12.0), "a wall clock set back parked the period")
    }

    // MARK: - Part 4b: every pull sync

    /// A launch with `entries` refreshed (each of `methods` refused, an answer: the entry's period runs on), its catch-up
    /// answered, each of `methods` sent once.
    private func launchRefreshing(_ entries: Set<SyncCoreRefreshEntry>?, methods: [String]) {
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager(applicationInForeground: self.foreground.get())
        self.stateManager.setRefreshEnvironment(SyncCoreRefreshEnvironment(appConfigurationConfirmed: nil, transcriptionModelsEnabled: false, chatThemesEnabled: true, accountManager: self.fixture.accountManager, entries: entries))
        for name in methods {
            self.server.always(name, { _ in .error(code: 400, text: "TEST_REFUSED") })
        }
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.fixture.resetStateManager()
        self.isUpdating.wait { $0.last == false }
        for name in methods {
            XCTAssertTrue(self.server.waitForRequest(name), name)
        }
        self.drainOperationQueue()
    }

    /// Each entry's method that every pass of it sends (the global settings' five go out at once).
    private static func primaryMethod(_ entry: SyncCoreRefreshEntry) -> String? {
        let methods = RefreshExecutorTests.refreshMethods(entry)
        if methods.contains("account.getNotifySettings") {
            return "account.getNotifySettings"
        }
        return methods.first
    }

    private static var everyMethod: Set<String> {
        return RefreshExecutorTests.everyEntry.reduce(into: Set<String>()) { $0.formUnion(RefreshExecutorTests.refreshMethods($1)) }
    }

    /// Every entry held while the launch's catch-up runs, then each sent after its release (Review Focus 1's entries with
    /// nothing to do send nothing).
    func testEveryEntryIsHeldUntilTheReleaseThenGoesOut() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.stateManager.setRefreshEnvironment(SyncCoreRefreshEnvironment(appConfigurationConfirmed: nil, transcriptionModelsEnabled: false, chatThemesEnabled: true, accountManager: self.fixture.accountManager))
        for name in LeanSyncCoreRefreshTests.everyMethod {
            self.server.always(name, { _ in .error(code: 400, text: "TEST_REFUSED") })
        }
        self.server.on(Name.getDifference, .hold)
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference))
        self.managerQueueRoundTrip()
        self.server.flush()
        XCTAssertEqual(self.server.requestNames.filter { LeanSyncCoreRefreshTests.everyMethod.contains($0) }, [], "nothing while the launch's catch-up runs")

        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10))))

        var counts: [String: Int] = [:]
        for entry in RefreshExecutorTests.everyEntry {
            if let name = LeanSyncCoreRefreshTests.primaryMethod(entry) {
                counts[name, default: 0] += 1
            }
        }
        for (name, count) in counts {
            XCTAssertTrue(self.server.waitForRequest(name, count: count), "\(name) × \(count)")
        }
    }

    /// The release sends four entries at once (`cap`): the first four held, nothing else goes out.
    func testTheReleaseSendsFourAtOnce() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        let first = ["help.getAppConfig", "help.getTermsOfServiceUpdate", "help.getAppUpdate", "help.getPromoData"]
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.stateManager.setRefreshEnvironment(SyncCoreRefreshEnvironment(appConfigurationConfirmed: nil, transcriptionModelsEnabled: false, chatThemesEnabled: true, accountManager: self.fixture.accountManager))
        for name in LeanSyncCoreRefreshTests.everyMethod where !first.contains(name) {
            self.server.always(name, { _ in .error(code: 400, text: "TEST_REFUSED") })
        }
        for name in first {
            self.server.on(name, .hold)
        }
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.fixture.resetStateManager()
        for name in first {
            XCTAssertTrue(self.server.waitForRequest(name), name)
        }
        self.drainOperationQueue()
        self.server.flush()

        XCTAssertEqual(self.server.requestNames.filter { LeanSyncCoreRefreshTests.everyMethod.contains($0) }.sorted(), first.sorted(), "four in flight, the rest waiting for a slot")
        for name in first {
            XCTAssertTrue(self.server.release(name, with: .error(code: 400, text: "TEST_REFUSED")), name)
        }
        XCTAssertTrue(self.server.waitForRequest("contacts.getBirthdays"), "a freed slot takes the next entry")
    }

    func testAPushDuringItsFetchFetchesAgain() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        let sounds = "account.getSavedRingtones"
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.stateManager.setRefreshEnvironment(SyncCoreRefreshEnvironment(appConfigurationConfirmed: nil, transcriptionModelsEnabled: false, entries: [.notificationSounds]))
        self.server.always(sounds, { _ in .result(Api.account.SavedRingtones.savedRingtonesNotModified) })
        self.server.on(sounds, .hold)
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(sounds))

        self.server.push(StateSyncApi.updates([.updateSavedRingtones], date: self.baseDate + 5, seq: 0))
        self.drainOperationQueue()
        XCTAssertEqual(self.count(sounds), 1, "in flight: not sent twice at once")
        XCTAssertTrue(self.server.release(sounds, with: .result(Api.account.SavedRingtones.savedRingtonesNotModified)))

        XCTAssertTrue(self.server.waitForRequest(sounds, count: 2), "the push during the fetch fetches again")
    }

    /// The pts-less pushes that carry nothing but the change: each fetches its entry.
    func testEachChangePushFetchesItsEntry() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        let pushes: [(Api.Update, String)] = [
            (.updateSavedRingtones, "account.getSavedRingtones"),
            (.updateRecentEmojiStatuses, "account.getRecentEmojiStatuses"),
            (.updateRecentReactions, "messages.getRecentReactions"),
            (.updateAiComposeTones, "aicompose.getTones")
        ]
        self.launchRefreshing([.notificationSounds, .recentStatusEmoji, .recentReactions, .cloudAITextStyles], methods: pushes.map { $0.1 })
        for (update, method) in pushes {
            let before = self.count(method)
            self.server.push(StateSyncApi.updates([update], date: self.baseDate + 5, seq: 0))
            XCTAssertTrue(self.server.waitForRequest(method, count: before + 1), method)
        }
    }

    /// A session reset makes the eight push-signalled entries due, once each (a cloud theme is not selected here, so
    /// that one sends nothing); an entry no push signals is not fetched.
    func testASessionResetFetchesThePushSignalledEntries() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        let signalled = ["messages.getAttachMenuBots", "messages.getRecentReactions", "account.getRecentEmojiStatuses", "account.getSavedRingtones", "messages.getEmojiGameInfo", "aicompose.getTones", "account.getWebBrowserSettings"]
        let unsignalled = "messages.getAvailableEffects"
        self.launchRefreshing([.attachMenuBots, .recentReactions, .recentStatusEmoji, .notificationSounds, .emojiGame, .cloudAITextStyles, .webBrowserSettings, .cloudTheme, .messageEffects], methods: signalled + [unsignalled])
        let before = self.server.requestNames.count
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 2, seq: 10)))
        self.server.pushSessionReset()
        for name in signalled {
            XCTAssertTrue(self.server.waitForRequest(name, count: 2), name)
        }
        self.drainOperationQueue()
        self.server.flush()

        let added = Array(self.server.requestNames.dropFirst(before)).filter { signalled.contains($0) || $0 == unsignalled }
        XCTAssertEqual(added.sorted(), signalled.sorted(), "each push-signalled entry once, nothing else")
    }

    /// A trigger during a later catch-up (a premium change makes top reactions due) waits for its release.
    func testATopReactionsTriggerWaitsForTheRelease() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        let top = "messages.getTopReactions"
        self.launchRefreshing([.topReactions], methods: [top])
        self.server.on(Name.getDifference, .hold)
        self.server.pushSessionReset()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2))
        self.stateManager.refreshDue(.topReactions)
        self.managerQueueRoundTrip()
        self.server.flush()
        XCTAssertEqual(self.count(top), 1, "held while the catch-up runs")

        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 2, seq: 10))))
        XCTAssertTrue(self.server.waitForRequest(top, count: 2), "sent at the release")
    }

    func testUpdateConfigFetchesPromoData() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        let promo = "help.getPromoData"
        self.launchRefreshing([.promoData, .appConfiguration], methods: [promo, "help.getAppConfig"])
        self.server.push(StateSyncApi.updates([.updateConfig], date: self.baseDate + 5, seq: 0))

        XCTAssertTrue(self.server.waitForRequest(promo, count: 2))
    }

    /// A chat-list group flagged for its stats makes the archive stats due on the core path, held while a catch-up runs
    /// (the old path asked at once), and its holes ask the server at the release.
    func testAFlaggedGroupFetchesArchiveStats() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        let dialogs = "messages.getPeerDialogs"
        self.launchRefreshing([.archiveStats], methods: [])
        self.server.always(dialogs, { _ in .error(code: 400, text: "TEST_REFUSED") })
        let disposable = managedSynchronizeGroupMessageStats(network: self.network, postbox: self.fixture.postbox, stateManager: self.stateManager).start()
        defer {
            disposable.dispose()
        }
        let before = self.count(dialogs)
        self.server.on(Name.getDifference, .hold)
        self.server.pushSessionReset()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2))
        let hole = ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)), namespace: Namespaces.Message.Cloud, id: 1), timestamp: Int32.max - 1))
        let _ = self.fixture.transaction { transaction -> Void in
            transaction.addChatListHole(groupId: Namespaces.PeerGroup.archive, hole: hole)
            transaction.setNeedsPeerGroupMessageStatsSynchronization(groupId: Namespaces.PeerGroup.archive, namespace: Namespaces.Message.Cloud)
        }
        // The flag reaches the view, its transaction and the network asynchronously: wait for the request that must
        // not come.
        XCTAssertFalse(self.server.waitForRequest(dialogs, count: before + 1, timeout: 1.0), "held while the catch-up runs")

        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 2, seq: 10))))
        XCTAssertTrue(self.server.waitForRequest(dialogs, count: before + 1), "sent at the release")
    }

    /// A refused request (a definite answer) is an answer for the machine (`syncCoreRefreshInput`): the entry's period
    /// runs on and it is not asked again before it, where a transient failure would be retried after the backoff.
    func testARefusedEntryIsAnsweredNotRetried() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        let reactions = LeanSyncCoreRefreshTests.reactions
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.stateManager.setRefreshEnvironment(SyncCoreRefreshEnvironment(appConfigurationConfirmed: nil, transcriptionModelsEnabled: false, entries: [.availableReactions]))
        self.server.always(reactions, { _ in .error(code: 400, text: "TEST_REFUSED") })
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(reactions))

        // Account.retryDelay's first backoff is 200 ms: a failure would have gone again by now.
        Thread.sleep(forTimeInterval: 1.0)
        XCTAssertEqual(self.count(reactions), 1, "a refused entry was retried")
    }

    // MARK: - Part 4e: the slot lease

    /// Requests that never end (the network layer retries a 500 or waits out a flood wait by itself) free their slots
    /// once in flight for the lease (30 s, scaled here): the fifth entry goes out, the four stay in flight, and none is
    /// sent again.
    func testRequestsThatNeverEndFreeTheirSlots() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        let savedScale = SyncCoreHost.refreshTimeScale
        SyncCoreHost.refreshTimeScale = 0.01
        self.addTeardownBlock {
            SyncCoreHost.refreshTimeScale = savedScale
        }
        let stuck = ["help.getAppConfig", "help.getTermsOfServiceUpdate", "help.getAppUpdate", "help.getPromoData"]
        for name in stuck {
            self.server.on(name, .hold)
        }
        self.server.always("contacts.getBirthdays", { _ in .error(code: 400, text: "TEST_REFUSED") })
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.stateManager.setRefreshEnvironment(SyncCoreRefreshEnvironment(appConfigurationConfirmed: nil, transcriptionModelsEnabled: false, entries: [.appConfiguration, .termsOfService, .appUpdate, .promoData, .contactBirthdays]))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.fixture.resetStateManager()
        for name in stuck {
            XCTAssertTrue(self.server.waitForRequest(name), name)
        }

        XCTAssertTrue(self.server.waitForRequest("contacts.getBirthdays", timeout: 3.0), "the fifth entry waits for a slot: \(self.server.requestNames)")
        Thread.sleep(forTimeInterval: 0.5)
        for name in stuck {
            XCTAssertEqual(self.count(name), 1, "\(name) sent again")
        }
        XCTAssertEqual(self.server.cancelled, [], "an expired request was cancelled: it runs on")
    }

    /// Part 4e's review: a lease counts only connected time. Offline, the requests out cannot end and what an expiry
    /// would send could not go either (it would only queue behind the reconnect's poll): a lease that passes offline waits
    /// for the connection and runs its whole length from it.
    func testALeaseCountsOnlyConnectedTime() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        let savedScale = SyncCoreHost.refreshTimeScale
        SyncCoreHost.refreshTimeScale = 0.05
        self.addTeardownBlock {
            SyncCoreHost.refreshTimeScale = savedScale
        }
        let stuck = ["help.getAppConfig", "help.getTermsOfServiceUpdate", "help.getAppUpdate", "help.getPromoData"]
        for name in stuck {
            self.server.on(name, .hold)
        }
        self.server.always("contacts.getBirthdays", { _ in .error(code: 400, text: "TEST_REFUSED") })
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.stateManager.setRefreshEnvironment(SyncCoreRefreshEnvironment(appConfigurationConfirmed: nil, transcriptionModelsEnabled: false, entries: [.appConfiguration, .termsOfService, .appUpdate, .promoData, .contactBirthdays]))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.fixture.resetStateManager()
        for name in stuck {
            XCTAssertTrue(self.server.waitForRequest(name), name)
        }
        // The leases (1.5 s here) started with the four; the connection drops well before they pass.
        self.server.setConnected(false)

        XCTAssertFalse(self.server.waitForRequest("contacts.getBirthdays", timeout: 3.0), "a lease passed offline: \(self.server.requestNames)")
        self.server.setConnected(true)
        XCTAssertTrue(self.server.waitForRequest("contacts.getBirthdays", timeout: 5.0), "the lease did not run again from the connection")
        for name in stuck {
            XCTAssertEqual(self.count(name), 1, "\(name) sent again")
        }
    }

    // MARK: - Part 4d: archive stats

    private func flaggedGroups() -> Set<PeerGroupAndNamespace> {
        return self.fixture.wait(self.fixture.postbox.combinedView(keys: [.synchronizeGroupMessageStats]) |> take(1) |> map { views -> Set<PeerGroupAndNamespace> in
            return (views.views[.synchronizeGroupMessageStats] as? SynchronizeGroupMessageStatsView)?.groupsAndNamespaces ?? Set()
        }) ?? Set()
    }

    /// A core-path manager the main app's environment was never handed to runs no refresh: its flagged groups are
    /// synchronized as the old path does them, not made due on a machine that never runs.
    func testFlaggedGroupsSyncWithoutTheRefreshEnvironment() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the core path's branch")
        let dialogs = "messages.getPeerDialogs"
        self.launchIdle()
        self.server.always(dialogs, { _ in .error(code: 400, text: "TEST_REFUSED") })
        let disposable = managedSynchronizeGroupMessageStats(network: self.network, postbox: self.fixture.postbox, stateManager: self.stateManager).start()
        defer {
            disposable.dispose()
        }
        let hole = ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)), namespace: Namespaces.Message.Cloud, id: 1), timestamp: Int32.max - 1))
        let _ = self.fixture.transaction { transaction -> Void in
            transaction.addChatListHole(groupId: Namespaces.PeerGroup.archive, hole: hole)
            transaction.setNeedsPeerGroupMessageStatsSynchronization(groupId: Namespaces.PeerGroup.archive, namespace: Namespaces.Message.Cloud)
        }
        XCTAssertTrue(self.server.waitForRequest(dialogs), "the flagged group was never asked: \(self.server.requestNames)")
    }

    /// A flagged group that needs no request (the root here, confirmed locally) is settled at once on the core path,
    /// not held with the request while a catch-up runs.
    func testARootGroupIsConfirmedDuringACatchUp() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        self.launchRefreshing([.archiveStats], methods: [])
        let disposable = managedSynchronizeGroupMessageStats(network: self.network, postbox: self.fixture.postbox, stateManager: self.stateManager).start()
        defer {
            disposable.dispose()
        }
        self.server.on(Name.getDifference, .hold)
        self.server.pushSessionReset()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2))
        let root = PeerGroupAndNamespace(groupId: .root, namespace: Namespaces.Message.Cloud)
        let _ = self.fixture.transaction { transaction -> Void in
            transaction.setNeedsPeerGroupMessageStatsSynchronization(groupId: .root, namespace: Namespaces.Message.Cloud)
        }

        // Well before the priority cap (10 s), which would release the machine's request anyway.
        self.fixture.eventually(timeout: 3.0) { !self.flaggedGroups().contains(root) }
        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 2, seq: 10))))
    }

    // MARK: - Part 4d: the teardown

    /// What a refresh starts after its outcome (the notification sounds' downloads here) ends with the host: a released
    /// manager (logout) does not leave it running, keeping the store and the network alive.
    func testTearDownCancelsAnAnswersDownloads() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        let started = Atomic<Bool>(value: false)
        let disposed = Atomic<Bool>(value: false)
        self.fixture.postbox.mediaBox.fetchResource = { _, _, _ in
            return Signal { _ in
                let _ = started.swap(true)
                return ActionDisposable {
                    let _ = disposed.swap(true)
                }
            }
        }
        self.fixture.seedAccount(state: self.state(pts: 100))
        let resource = CloudDocumentMediaResource(datacenterId: 2, fileId: 31, accessHash: 77, size: 1000, fileReference: Data([1]), fileName: "tone.mp3")
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 31), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/mpeg", size: 1000, attributes: [.FileName(fileName: "tone.mp3")], alternativeRepresentations: [])
        self.fixture.transaction { transaction -> Void in
            _internal_setCachedNotificationSoundList(transaction: transaction, notificationSoundList: NotificationSoundList(hash: 5, sounds: [NotificationSoundList.NotificationSound(file: file)]))
        }
        self.server.always("account.getSavedRingtones", { _ in .result(Api.account.SavedRingtones.savedRingtonesNotModified) })
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        // Built here, not with `makeStateManager`: the fixture keeps the manager it makes, and this test must hold the
        // only reference.
        var manager: AccountStateManager? = AccountStateManager(
            accountPeerId: StateSyncFixture.accountPeerId,
            accountManager: self.fixture.accountManager,
            postbox: self.fixture.postbox,
            network: self.network,
            callSessionManager: nil,
            shouldKeepOnlinePresence: .single(false),
            peerInputActivityManager: nil,
            auxiliaryMethods: StateSyncFixture.makeAuxiliaryMethods(),
            ignoresShortSentMessages: false,
            gapWaitTimeout: StateSyncFixture.gapWaitTimeout,
            useLeanSyncCore: true,
            syncCoreVariant: StateSyncFixture.coreVariant
        )
        manager?.setRefreshEnvironment(SyncCoreRefreshEnvironment(appConfigurationConfirmed: nil, transcriptionModelsEnabled: false, entries: [.notificationSounds]))
        manager?.reset()
        XCTAssertTrue(self.server.waitForRequest("account.getSavedRingtones"))
        self.fixture.eventually { started.with { $0 } }

        weak let releasedManager = manager
        manager = nil
        self.fixture.eventually { releasedManager == nil }
        self.fixture.eventually { disposed.with { $0 } }
    }
}
