import XCTest
@testable import ProfileModel

/// Open or closed now, and when it opens next, in week minutes from Monday 00:00 (today's
/// `PeerInfoScreenBusinessHoursItem`, computed in the business's time zone by the screen).
final class ProfileBusinessHoursTests: XCTestCase {
    /// Monday 9:00–18:00.
    private let weekdays = [ProfileWeekInterval(start: 540, end: 1080)]

    func test_hours_open() {
        XCTAssertEqual(profileBusinessHoursState(intervals: self.weekdays, nowWeekMinute: 600), .open)
    }

    func test_hours_closed_beforeOpening() {
        XCTAssertEqual(profileBusinessHoursState(intervals: self.weekdays, nowWeekMinute: 480), .closed(minutesUntilOpen: 60))
    }

    func test_hours_endIsExclusive() {
        // At 18:00 it has closed; it opens next Monday.
        XCTAssertEqual(profileBusinessHoursState(intervals: self.weekdays, nowWeekMinute: 1080), .closed(minutesUntilOpen: 10080 - 1080 + 540))
    }

    func test_hours_sundayNight_findsMonday() {
        // Today's search never wraps past the week's end (not ported): Sunday 23:00 → Monday 9:00 is 600 minutes.
        XCTAssertEqual(profileBusinessHoursState(intervals: self.weekdays, nowWeekMinute: 6 * 1440 + 23 * 60), .closed(minutesUntilOpen: 600))
    }

    func test_hours_intervalAcrossTheWeekEnd() {
        // Sunday 22:00 to Monday 02:00, as week minutes past the week's end.
        let overnight = [ProfileWeekInterval(start: 6 * 1440 + 22 * 60, end: 7 * 1440 + 120)]
        XCTAssertEqual(profileBusinessHoursState(intervals: overnight, nowWeekMinute: 60), .open)
        XCTAssertEqual(profileBusinessHoursState(intervals: overnight, nowWeekMinute: 6 * 1440 + 23 * 60), .open)
        XCTAssertEqual(profileBusinessHoursState(intervals: overnight, nowWeekMinute: 120), .closed(minutesUntilOpen: 6 * 1440 + 22 * 60 - 120))
    }

    func test_hours_noIntervals() {
        XCTAssertEqual(profileBusinessHoursState(intervals: [], nowWeekMinute: 0), .closed(minutesUntilOpen: nil))
    }

    func test_daysAfterToday() {
        XCTAssertEqual(profileBusinessDaysAfterToday(todayIndex: 5), [6, 0, 1, 2, 3, 4])
        XCTAssertEqual(profileBusinessDaysAfterToday(todayIndex: 0), [1, 2, 3, 4, 5, 6])
    }

    private func date(_ text: String) -> Date {
        let formatter = ISO8601DateFormatter()
        return formatter.date(from: text)!
    }

    func test_businessNow_sundayNight_inTheBusinessZone() {
        // Sunday 15 Nov 2026, 23:30 in Berlin (UTC+1): day 6, minute 6 × 1440 + 1410.
        let now = profileBusinessWeekNow(zone: TimeZone(identifier: "Europe/Berlin")!, date: date("2026-11-15T22:30:00Z"))
        XCTAssertEqual(now.dayIndex, 6)
        XCTAssertEqual(now.weekMinute, 8640 + 1410)
    }

    func test_businessNow_followsTheBusinessZone_notThePhones() {
        // Monday 00:30 in Berlin is still Sunday 18:30 in New York (UTC−5).
        let instant = date("2026-11-15T23:30:00Z")
        let berlin = profileBusinessWeekNow(zone: TimeZone(identifier: "Europe/Berlin")!, date: instant)
        XCTAssertEqual(berlin.dayIndex, 0)
        XCTAssertEqual(berlin.weekMinute, 30)
        let newYork = profileBusinessWeekNow(zone: TimeZone(identifier: "America/New_York")!, date: instant)
        XCTAssertEqual(newYork.dayIndex, 6)
        XCTAssertEqual(newYork.weekMinute, 8640 + 1110)
    }

    func test_timezoneOffset_businessToPhone() {
        // November: Berlin UTC+1, New York UTC−5. A New York business seen from a Berlin phone shows 6 h later.
        let instant = date("2026-11-15T12:00:00Z")
        let newYork = TimeZone(identifier: "America/New_York")!
        let berlin = TimeZone(identifier: "Europe/Berlin")!
        XCTAssertEqual(profileTimezoneOffsetMinutes(businessZone: newYork, deviceZone: berlin, date: instant), 360)
        XCTAssertEqual(profileTimezoneOffsetMinutes(businessZone: berlin, deviceZone: newYork, date: instant), -360)
        XCTAssertEqual(profileTimezoneOffsetMinutes(businessZone: berlin, deviceZone: berlin, date: instant), 0)
    }

    func test_dayMinute_shiftWrapsAroundTheDay() {
        // The toggle's day texts: 01:00 shifted back 2 h reads 23:00, 23:00 forward 2 h reads 01:00.
        XCTAssertEqual(profileDayMinute(60, shiftedBy: -120), 1380)
        XCTAssertEqual(profileDayMinute(1380, shiftedBy: 120), 60)
        XCTAssertEqual(profileDayMinute(600, shiftedBy: 0), 600)
        XCTAssertEqual(profileDayMinute(1440, shiftedBy: 0), 0)
    }

    func test_mapSide_clamps() {
        // Today's `ItemListAddressItem`: min(90, max(66, textHeight + 39 - 18)).
        XCTAssertEqual(profileLocationMapSide(textHeight: 20), 66)
        XCTAssertEqual(profileLocationMapSide(textHeight: 50), 71)
        XCTAssertEqual(profileLocationMapSide(textHeight: 80), 90)
    }
}
