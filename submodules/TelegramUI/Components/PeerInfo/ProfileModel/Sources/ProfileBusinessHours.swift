import CoreGraphics
import Foundation

/// A span of a business's week, in minutes from Monday 00:00 (`TelegramBusinessHours.WorkingTimeInterval`), `end`
/// exclusive. A span may run past the week's end (Sunday night into Monday).
public struct ProfileWeekInterval: Equatable {
    public var start: Int
    public var end: Int

    public init(start: Int, end: Int) {
        self.start = start
        self.end = end
    }
}

public enum ProfileBusinessHoursState: Equatable {
    case open
    /// Minutes until the next opening; nil when it never opens.
    case closed(minutesUntilOpen: Int?)
}

public let profileMinutesInWeek = 7 * 24 * 60

/// Open or closed at `nowWeekMinute` (computed in the business's time zone, as today's), and when it opens next: the
/// search wraps past the week's end, so Sunday night finds Monday (today's does not, a bug not ported).
public func profileBusinessHoursState(intervals: [ProfileWeekInterval], nowWeekMinute: Int) -> ProfileBusinessHoursState {
    let week = profileMinutesInWeek
    let now = ((nowWeekMinute % week) + week) % week
    for interval in intervals {
        // A span past the week's end also covers the week's start.
        if (interval.start <= now && now < interval.end) || (interval.start <= now + week && now + week < interval.end) {
            return .open
        }
    }
    var next: Int?
    for interval in intervals {
        let start = ((interval.start % week) + week) % week
        var distance = (start - now + week) % week
        if distance == 0 {
            distance = week
        }
        if next == nil || distance < next! {
            next = distance
        }
    }
    return .closed(minutesUntilOpen: next)
}

/// The six other days, from tomorrow (Monday = 0), as today's expanded list.
public func profileBusinessDaysAfterToday(todayIndex: Int) -> [Int] {
    return (1 ..< 7).map { (todayIndex + $0) % 7 }
}

/// The location row's map side (today's `ItemListAddressItem`): it follows the address's height, between 66 and 90.
public func profileLocationMapSide(textHeight: CGFloat) -> CGFloat {
    return min(90.0, max(66.0, textHeight + 39.0 - 18.0))
}

/// The business's week now, in its own zone: the day (Monday = 0) and the minute from Monday 00:00.
public func profileBusinessWeekNow(zone: TimeZone, date: Date) -> (dayIndex: Int, weekMinute: Int) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    let weekday = calendar.component(.weekday, from: date)
    let dayIndex = weekday == 1 ? 6 : weekday - 2
    let weekMinute = dayIndex * 24 * 60 + calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
    return (dayIndex, weekMinute)
}

/// How far the phone's clock is ahead of the business's at `date`, in minutes (today's `displayLocalTimezone` shift).
public func profileTimezoneOffsetMinutes(businessZone: TimeZone, deviceZone: TimeZone, date: Date) -> Int {
    return (deviceZone.secondsFromGMT(for: date) - businessZone.secondsFromGMT(for: date)) / 60
}

/// A minute of the day shifted by `offset`, wrapped into the day (today's `clipMinutes`).
public func profileDayMinute(_ minute: Int, shiftedBy offset: Int) -> Int {
    let day = 24 * 60
    return ((minute + offset) % day + day) % day
}
