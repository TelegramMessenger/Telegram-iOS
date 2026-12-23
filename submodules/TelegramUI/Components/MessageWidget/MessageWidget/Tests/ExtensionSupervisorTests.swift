import XCTest
@testable import MessageWidget

/// The runtime extension's one memory budget (M6), as the supervisor decides it on the footprints the replies report.
final class ExtensionSupervisorTests: XCTestCase {
    private let s = MessageWidgetExtensionSupervisor()
    private let mb: UInt64 = 1 << 20

    /// The widgets' extension widgets run (each has reported): only those can be evicted.
    private func run(_ widgets: [UInt64]) {
        for widget in widgets {
            _ = self.s.reported(widget, footprint: 0)
        }
    }

    func testABootThatFitsIsAdmittedAndOneThatDoesNotIsHeld() {
        self.s.register(1, visible: true, now: 0)
        self.s.register(2, visible: true, now: 0)
        XCTAssertNil(self.s.reported(1, footprint: 20 * self.mb))
        XCTAssertTrue(self.s.admitBoot(1).admitted, "20 MB and a boot's 8 MB fit 28 MB")
        XCTAssertNil(self.s.reported(1, footprint: 25 * self.mb))
        let held = self.s.admitBoot(2)
        XCTAssertFalse(held.admitted, "25 MB and 8 MB do not")
        XCTAssertNil(held.evict, "no widget is off screen")
    }

    func testAHeldBootMayTryOnceAWidgetCloses() {
        self.s.register(1, visible: true, now: 0)
        self.s.register(2, visible: true, now: 0)
        _ = self.s.reported(1, footprint: 26 * self.mb)
        XCTAssertFalse(self.s.admitBoot(2).admitted)
        self.s.unregister(1)
        XCTAssertEqual(self.s.closed(1, footprint: 12 * self.mb), [2])
        XCTAssertTrue(self.s.admitBoot(2).admitted)
        XCTAssertEqual(self.s.closed(3, footprint: 12 * self.mb), [], "admitted: no longer held")
    }

    func testPastTheBudgetTheOffScreenWidgetSeenLongestAgoIsEvictedOneAtATime() {
        self.s.register(1, visible: true, now: 0)
        self.s.register(2, visible: true, now: 0)
        self.s.register(3, visible: true, now: 0)
        self.run([1, 2, 3])
        self.s.setVisible(2, false, now: 5)
        self.s.setVisible(1, false, now: 9)
        XCTAssertEqual(self.s.reported(3, footprint: 30 * self.mb), 2, "off screen since 5")
        XCTAssertTrue(self.s.isEvicted(2))
        XCTAssertNil(self.s.reported(3, footprint: 30 * self.mb), "one eviction at a time: 2's is pending")
        _ = self.s.closed(2, footprint: 30 * self.mb)
        XCTAssertEqual(self.s.reported(3, footprint: 30 * self.mb), 1, "then the next")
        _ = self.s.closed(1, footprint: 30 * self.mb)
        XCTAssertNil(self.s.reported(3, footprint: 30 * self.mb), "an on-screen widget is never evicted")
    }

    func testAHeldBootEvictsAnOffScreenWidgetButNeverAnOnScreenOne() {
        self.s.register(1, visible: true, now: 0)
        self.s.register(2, visible: false, now: 3)
        self.s.register(3, visible: true, now: 4)
        self.run([1, 2])
        _ = self.s.reported(1, footprint: 26 * self.mb)
        let held = self.s.admitBoot(3)
        XCTAssertFalse(held.admitted)
        XCTAssertEqual(held.evict, 2)
        XCTAssertEqual(self.s.admitBoot(3).evict, nil, "its eviction is pending")
        XCTAssertEqual(self.s.closed(2, footprint: 18 * self.mb), [3])
        XCTAssertTrue(self.s.admitBoot(3).admitted)
    }

    func testAnEvictedWidgetBackOnScreenBootsAgain() {
        self.s.register(1, visible: false, now: 0)
        self.s.register(2, visible: true, now: 0)
        self.run([1, 2])
        XCTAssertEqual(self.s.reported(2, footprint: 29 * self.mb), 1)
        _ = self.s.closed(1, footprint: 14 * self.mb)
        self.s.setVisible(1, true, now: 20)
        XCTAssertTrue(self.s.admitBoot(1).admitted)
        XCTAssertFalse(self.s.isEvicted(1))
    }

    func testAnAdmittedBootReservesRoomUntilItsWidgetReports() {
        self.s.register(1, visible: true, now: 0)
        self.s.register(2, visible: true, now: 0)
        self.s.register(3, visible: true, now: 0)
        self.s.register(4, visible: true, now: 0)
        self.s.register(5, visible: true, now: 0)
        _ = self.s.reported(1, footprint: 4 * self.mb)
        XCTAssertTrue(self.s.admitBoot(2).admitted, "4 + 8")
        XCTAssertTrue(self.s.admitBoot(3).admitted, "4 + 8 + 8")
        XCTAssertTrue(self.s.admitBoot(4).admitted, "4 + 8 + 8 + 8: the budget's edge")
        XCTAssertFalse(self.s.admitBoot(5).admitted, "past it")
        // A widget's reserve lasts until its own first report: one widget's report is measured while the others' boots
        // may still be on their way.
        XCTAssertNil(self.s.reported(2, footprint: 5 * self.mb))
        XCTAssertFalse(self.s.admitBoot(5).admitted, "5 + 3's and 4's reserves + 8")
        XCTAssertNil(self.s.reported(3, footprint: 6 * self.mb))
        XCTAssertNil(self.s.reported(4, footprint: 7 * self.mb))
        XCTAssertTrue(self.s.admitBoot(5).admitted)
    }

    // MARK: deaths (M6 Task 3)

    private func three() {
        for widget: UInt64 in [1, 2, 3] {
            self.s.register(widget, visible: true, now: 0)
        }
    }

    func testAnInnocentRebootsAtOnceAndWakesTheOthers() {
        self.three()
        let first = self.s.died(1, pid: 100, suspect: false, now: 0, active: true)
        XCTAssertEqual(first.verdict, .reboot)
        XCTAssertEqual(Set(first.wake), [2, 3], "the others learn of the death at once")
        XCTAssertTrue(self.s.isDead(100))
        let second = self.s.died(2, pid: 100, suspect: false, now: 0, active: true)
        XCTAssertEqual(second.verdict, .reboot)
        XCTAssertEqual(second.wake, [], "the same death, seen again")
    }

    func testSuspectsRebootOneAtATime() {
        self.three()
        XCTAssertEqual(self.s.died(1, pid: 100, suspect: true, now: 0, active: true).verdict, .reboot, "the first suspect, alone")
        XCTAssertEqual(self.s.died(2, pid: 100, suspect: true, now: 0, active: true).verdict, .wait, "behind it")
        XCTAssertEqual(self.s.mayReboot(2, active: true), .wait)
        XCTAssertEqual(self.s.settled(1), [2], "its turn")
        XCTAssertEqual(self.s.mayReboot(2, active: true), .reboot)
        XCTAssertEqual(self.s.mayReboot(3, active: true), .reboot, "an innocent never waits")
    }

    func testASuspectAtASecondDeathStopsAndTheOthersRunOn() {
        self.three()
        XCTAssertEqual(self.s.died(1, pid: 100, suspect: true, now: 0, active: true).verdict, .reboot)
        _ = self.s.settled(1)
        XCTAssertEqual(self.s.died(1, pid: 101, suspect: true, now: 30, active: true).verdict, .stop)
        XCTAssertEqual(self.s.died(2, pid: 101, suspect: false, now: 30, active: true).verdict, .reboot)
    }

    func testADeathOnProbationIsTheSuspectsAlone() {
        self.three()
        XCTAssertEqual(self.s.died(1, pid: 100, suspect: true, now: 0, active: true).verdict, .reboot)
        // It dies again while rebooting: the innocents booting beside it were in flight too, and are not blamed.
        XCTAssertEqual(self.s.died(2, pid: 101, suspect: true, now: 1, active: true).verdict, .reboot)
        XCTAssertEqual(self.s.died(1, pid: 101, suspect: true, now: 1, active: true).verdict, .stop)
        XCTAssertEqual(self.s.died(2, pid: 102, suspect: true, now: 70, active: true).verdict, .reboot, "2 was never a suspect: this is its first")
    }

    func testThreeDeathsInSixtySecondsOfActivityStopEverything() {
        self.three()
        XCTAssertEqual(self.s.died(1, pid: 100, suspect: false, now: 0, active: true).verdict, .reboot)
        XCTAssertEqual(self.s.died(1, pid: 101, suspect: false, now: 20, active: true).verdict, .reboot)
        let third = self.s.died(1, pid: 102, suspect: false, now: 40, active: true)
        XCTAssertEqual(third.verdict, .stopAll)
        XCTAssertEqual(Set(third.wake), [2, 3], "every widget shows it")
        XCTAssertEqual(self.s.mayReboot(2, active: true), .stopAll, "for the session")
        XCTAssertTrue(self.s.stoppedForSession)
    }

    func testDeathsFarApartDoNotAddUp() {
        self.three()
        XCTAssertEqual(self.s.died(1, pid: 100, suspect: false, now: 0, active: true).verdict, .reboot)
        XCTAssertEqual(self.s.died(1, pid: 101, suspect: false, now: 70, active: true).verdict, .reboot)
        XCTAssertEqual(self.s.died(1, pid: 102, suspect: false, now: 140, active: true).verdict, .reboot)
    }

    /// The advisor's finding on the draft: a widget whose death came while the app was inactive is blamed for nothing,
    /// so once the app is active it reboots at once, not through a suspect's turn (a second death then would stop it).
    func testADeathWhileInactiveBlamesNoOneAndBootsNothingUntilActive() {
        self.three()
        XCTAssertEqual(self.s.died(1, pid: 100, suspect: true, now: 0, active: false).verdict, .later)
        XCTAssertEqual(self.s.died(2, pid: 101, suspect: true, now: 1, active: false).verdict, .later)
        XCTAssertEqual(self.s.died(3, pid: 102, suspect: true, now: 2, active: false).verdict, .later)
        XCTAssertFalse(self.s.stoppedForSession, "not counted")
        XCTAssertEqual(self.s.mayReboot(1, active: false), .later)
        XCTAssertEqual(self.s.mayReboot(1, active: true), .reboot)
        XCTAssertEqual(self.s.mayReboot(2, active: true), .reboot, "no probation: 1 is not holding a turn")
        XCTAssertEqual(self.s.died(1, pid: 103, suspect: true, now: 10, active: true).verdict, .reboot, "its first suspicion")
        XCTAssertEqual(self.s.died(2, pid: 102, suspect: false, now: 10, active: true).verdict, .reboot, "102 died while inactive: not counted now")
    }

    func testAnUnusableExtensionStopsEverything() {
        self.three()
        XCTAssertEqual(Set(self.s.extensionUnusable()), [1, 2, 3])
        XCTAssertEqual(self.s.died(1, pid: 100, suspect: false, now: 0, active: true).verdict, .stopAll)
        XCTAssertEqual(self.s.mayReboot(2, active: true), .stopAll)
    }

    /// A death empties the budget: the dead process's footprint held every reboot for room the new one has.
    func testADeathStartsTheBudgetOver() {
        self.three()
        _ = self.s.reported(1, footprint: 27 * self.mb)
        XCTAssertFalse(self.s.admitBoot(2).admitted)
        _ = self.s.died(1, pid: 100, suspect: false, now: 0, active: true)
        XCTAssertTrue(self.s.admitBoot(1).admitted)
        XCTAssertTrue(self.s.admitBoot(2).admitted)
    }

    // MARK: M6's review

    /// C2: a footprint the extension forges cannot overflow the budget's arithmetic (it trapped).
    func testAForgedFootprintDoesNotOverflow() {
        self.three()
        self.s.register(4, visible: true, now: 0)
        XCTAssertTrue(self.s.admitBoot(1).admitted)
        _ = self.s.reported(2, footprint: .max)
        XCTAssertFalse(self.s.admitBoot(3).admitted)
        _ = self.s.closed(4, footprint: .max)
        XCTAssertFalse(self.s.admitBoot(4).admitted)
    }

    /// C1: a launch that fails counts as a death toward the stop: an extension that cannot start ends in the pill.
    func testLaunchesThatFailStopEverythingAtTheThird() {
        self.three()
        XCTAssertEqual(self.s.launchFailed(1, now: 0, active: true), .reboot)
        XCTAssertEqual(self.s.launchFailed(1, now: 1, active: true), .reboot)
        XCTAssertEqual(self.s.launchFailed(2, now: 2, active: true), .stopAll)
        XCTAssertEqual(self.s.launchFailed(3, now: 0, active: false), .stopAll, "for the session")
    }

    func testALaunchThatFailsWhileInactiveIsNotCounted() {
        self.three()
        for second in 0 ..< 5 {
            XCTAssertEqual(self.s.launchFailed(1, now: Double(second), active: false), .later)
        }
        XCTAssertFalse(self.s.stoppedForSession)
    }

    /// I2: an eviction whose widget goes (or cannot close: parked by a death) does not stay pending, and a widget whose
    /// extension widget is not running is never the one chosen.
    func testAPendingEvictionClearsWhenItsWidgetGoes() {
        self.s.register(1, visible: false, now: 0)
        self.s.register(2, visible: false, now: 5)
        self.s.register(3, visible: true, now: 0)
        for widget: UInt64 in [1, 2, 3] {
            XCTAssertTrue(self.s.admitBoot(widget).admitted)
        }
        XCTAssertEqual(self.s.reported(3, footprint: 30 * self.mb), 1)
        self.s.unregister(1)
        XCTAssertEqual(self.s.reported(3, footprint: 30 * self.mb), 2, "not stuck on the widget that went")
    }

    func testAWidgetNotRunningIsNeverEvicted() {
        self.s.register(1, visible: false, now: 0)
        self.s.register(2, visible: true, now: 0)
        XCTAssertTrue(self.s.admitBoot(2).admitted)
        XCTAssertNil(self.s.reported(2, footprint: 30 * self.mb), "1 never booted: nothing of it to free")
        XCTAssertTrue(self.s.admitBoot(1).admitted == false)
        _ = self.s.died(2, pid: 100, suspect: false, now: 0, active: true)
        XCTAssertNil(self.s.reported(2, footprint: 30 * self.mb), "no widget runs after the death")
    }

    /// M3: a suspect on probation that goes hands its turn to the next.
    func testASuspectThatGoesOnProbationHandsOnItsTurn() {
        self.three()
        XCTAssertEqual(self.s.died(1, pid: 100, suspect: true, now: 0, active: true).verdict, .reboot)
        XCTAssertEqual(self.s.died(2, pid: 100, suspect: true, now: 0, active: true).verdict, .wait)
        XCTAssertEqual(self.s.unregister(1), [2])
        XCTAssertEqual(self.s.mayReboot(2, active: true), .reboot)
    }

    /// M5: a held boot may try once a report shows the room, not only after a close.
    func testAHeldBootMayTryWhenTheFootprintFalls() {
        self.s.register(1, visible: true, now: 0)
        self.s.register(2, visible: true, now: 0)
        XCTAssertTrue(self.s.admitBoot(1).admitted)
        _ = self.s.reported(1, footprint: 26 * self.mb)
        XCTAssertFalse(self.s.admitBoot(2).admitted)
        XCTAssertEqual(self.s.heldThatFit(), [])
        _ = self.s.reported(1, footprint: 12 * self.mb)
        XCTAssertEqual(self.s.heldThatFit(), [2])
    }

    /// I4: a process last heard from before the app became active may have died while it was not: its death, found
    /// after, is counted for nothing and blames no one.
    func testADeathFoundAfterResumeOfAProcessQuietSinceIsNotBlamed() {
        self.three()
        self.s.heard(pid: 100, now: 10)
        self.s.noteActivated(now: 20)
        XCTAssertEqual(self.s.died(1, pid: 100, suspect: true, now: 21, active: true).verdict, .reboot)
        self.s.heard(pid: 101, now: 22)
        self.s.noteActivated(now: 30)
        XCTAssertEqual(self.s.died(1, pid: 101, suspect: true, now: 31, active: true).verdict, .reboot, "not a suspect before")
        self.s.heard(pid: 102, now: 32)
        self.s.noteActivated(now: 40)
        XCTAssertEqual(self.s.died(1, pid: 102, suspect: false, now: 41, active: true).verdict, .reboot, "three, none counted")
        self.s.heard(pid: 103, now: 42)
        XCTAssertEqual(self.s.died(1, pid: 103, suspect: true, now: 43, active: true).verdict, .reboot, "heard since: counted, a first suspicion")
        XCTAssertFalse(self.s.stoppedForSession)
    }

    /// A boot is never held when no other widget runs in the extension: nothing could be evicted or closed to make room,
    /// so it would wait forever (a footprint left high by widgets that have gone held a new widget's boot for good).
    func testABootIsNotHeldWhenNoOtherWidgetRuns() {
        self.s.register(1, visible: true, now: 0)
        self.s.register(2, visible: true, now: 0)
        XCTAssertTrue(self.s.admitBoot(1).admitted)
        _ = self.s.reported(1, footprint: 27 * self.mb)
        self.s.unregister(1)
        _ = self.s.closed(1, footprint: 27 * self.mb)
        XCTAssertTrue(self.s.admitBoot(2).admitted, "27 MB is the baseline now: holding cannot lower it")
    }
}
