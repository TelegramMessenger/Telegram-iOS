import Foundation
import XCTest
@testable import TelegramCore

/// The launch sync timeline's record (`LaunchSyncTimeline.swift`): the `[LaunchSync]` lines it writes and what it counts.
final class LaunchSyncTimelineTests: XCTestCase {
    func testAMilestoneIsLoggedAtItsFirstOccurrenceOnly() {
        var record = LaunchSyncTimelineRecord(label: "7156", processStart: 1000.0)
        XCTAssertEqual(record.mark(.connectionResumed, at: 1001.44), "7156 connectionResumed +1440 p=1000000")
        XCTAssertNil(record.mark(.connectionResumed, at: 1003.0))
        XCTAssertEqual(record.marks[.connectionResumed], 1001.44)
    }

    func testEveryPollIsLoggedWithItsIndex() {
        var record = LaunchSyncTimelineRecord(label: "7156", processStart: 1000.0)
        XCTAssertEqual(record.notePollQueued(at: 1001.04), "7156 poll 1 queued +1040 p=1000000")
        XCTAssertEqual(record.notePollAnswered(at: 1002.17), "7156 poll 1 answered +2170 p=1000000")
        XCTAssertNil(record.notePollAnswered(at: 1002.2))
        XCTAssertEqual(record.notePollQueued(at: 1002.33), "7156 poll 2 queued +2330 p=1000000")
        XCTAssertEqual(record.polls, [LaunchSyncPoll(queued: 1001.04, answered: 1002.17), LaunchSyncPoll(queued: 1002.33, answered: nil)])
    }

    func testTitleStateChangesAreLoggedEachTime() {
        var record = LaunchSyncTimelineRecord(label: "7156", processStart: 1000.0)
        XCTAssertEqual(record.noteNetworkState("updating", at: 1000.5), "7156 state updating +500 p=1000000")
        XCTAssertNil(record.noteNetworkState("updating", at: 1000.6))
        XCTAssertEqual(record.noteNetworkState("online", at: 1002.19), "7156 state online +2190 p=1000000")
        XCTAssertEqual(record.noteNetworkState("updating", at: 1002.33), "7156 state updating +2330 p=1000000")
        XCTAssertEqual(record.noteChatListUpdating(true, at: 1000.5), "7156 chatListUpdating on +500 p=1000000")
        XCTAssertNil(record.noteChatListUpdating(true, at: 1000.7))
        XCTAssertEqual(record.networkStates, ["updating", "online", "updating"])
    }

    func testAChainStartIsLoggedEveryTimeWithItsCause() {
        var record = LaunchSyncTimelineRecord(label: "7156", processStart: 1000.0)
        XCTAssertEqual(record.noteChainStart(.launch, at: 1000.84), "7156 chainStart launch +840 p=1000000")
        XCTAssertEqual(record.noteChainStart(.sessionReset, at: 1002.33), "7156 chainStart sessionReset +2330 p=1000000")
        XCTAssertEqual(record.chainStarts, [.launch, .sessionReset])
    }

    func testTheSummaryCountsUntilTheTitleClearsAndRepeatsTheMilestones() {
        var record = LaunchSyncTimelineRecord(label: "7156", processStart: 1000.0)
        record.setPath("core")
        record.startCountingRequests()
        _ = record.mark(.postboxOpened, at: 1000.23)
        _ = record.mark(.connectionResumed, at: 1001.44)
        record.noteRequest(method: "help.getConfig")
        record.noteRequest(method: "updates.getDifference")
        record.noteRequest(method: "help.getConfig")
        _ = record.notePollQueued(at: 1001.04)
        _ = record.mark(.titleCleared, at: 1002.19)
        record.noteRequest(method: "messages.getStickers")
        _ = record.notePollQueued(at: 1002.33)
        XCTAssertEqual(record.summaryLine(), "7156 summary path=core polls=1 requestsBeforeTitle=3 methods=help.getConfig:2,updates.getDifference:1 marks=postboxOpened:+230,connectionResumed:+1440,titleCleared:+2190 p=1000000")
    }

    func testTheSummaryWithoutTheCounterSaysSo() {
        var record = LaunchSyncTimelineRecord(label: "7156", processStart: 1000.0)
        record.noteRequest(method: "help.getConfig")
        _ = record.mark(.titleCleared, at: 1002.0)
        XCTAssertEqual(record.summaryLine(), "7156 summary path=- polls=0 requestsBeforeTitle=- methods= marks=titleCleared:+2000 p=1000000")
    }

    /// Only an input that queues a poll names the chain it may start (`syncCoreChainCause`): the foreground's
    /// `storeChanged` and a custom operation start none, so a later chain must not carry them.
    func testOnlyInputsThatQueueAPollNameAChainsCause() {
        XCTAssertEqual(syncCoreChainCause(.launched), .launch)
        XCTAssertEqual(syncCoreChainCause(.pushed(groups: [.reset], source: NSObject())), .sessionReset)
        XCTAssertNil(syncCoreChainCause(.pushed(groups: [.coveredReset], source: NSObject())), "a covered reset queues no poll")
        XCTAssertEqual(syncCoreChainCause(.pushed(groups: [.coveredReset, .reset], source: NSObject())), .sessionReset)
        XCTAssertEqual(syncCoreChainCause(.pushed(groups: [], source: NSObject())), .pushGap)
        XCTAssertNil(syncCoreChainCause(.storeChanged(stored: nil)))
        XCTAssertNil(syncCoreChainCause(.customAdded(id: 1)))
    }

    func testTheAppsMilestonesAreInTheSummaryInTheirOrder() {
        var record = LaunchSyncTimelineRecord(label: "7156", processStart: 1000.0)
        _ = record.mark(.masterAlways, at: 1002.134)
        _ = record.mark(.accountsPublished, at: 1002.130)
        _ = record.mark(.primaryReady, at: 1001.805)
        _ = record.mark(.networkCreated, at: 1001.772)
        _ = record.mark(.titleCleared, at: 1002.852)
        XCTAssertEqual(record.summaryLine(), "7156 summary path=- polls=0 requestsBeforeTitle=- methods= marks=networkCreated:+1772,primaryReady:+1805,accountsPublished:+2130,masterAlways:+2134,titleCleared:+2852 p=1000000")
    }

    func testTheProcessStartIsThisProcesss() {
        let now = Date().timeIntervalSince1970
        let start = launchSyncProcessStartTime()
        XCTAssertNotNil(start)
        XCTAssertLessThanOrEqual(start!, now)
        XCTAssertGreaterThan(start!, now - 3600.0)
    }
}
