import Foundation
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import TextFormat
import ProfileModel

/// Today's day text (`dayBusinessHoursText`, private in PeerInfoScreen): "open 24 hours", "closed", or the day's
/// intervals shifted by `offsetMinutes`, one per line (", " as plain text).
func profileBusinessDayText(presentationData: PresentationData, day: TelegramBusinessHours.WeekDay, offsetMinutes: Int, formatAsPlainText: Bool = false) -> String {
    switch day {
    case .open:
        return presentationData.strings.PeerInfo_BusinessHours_DayOpen24h
    case .closed:
        return presentationData.strings.PeerInfo_BusinessHours_DayClosed
    case let .intervals(intervals):
        var result = ""
        for range in intervals {
            let start = profileDayMinute(range.startMinute, shiftedBy: offsetMinutes)
            let end = profileDayMinute(range.endMinute, shiftedBy: offsetMinutes)
            if !result.isEmpty {
                result.append(formatAsPlainText ? ", " : "\n")
            }
            let startText = stringForShortTimestamp(hours: Int32(start / 60), minutes: Int32(start % 60), dateTimeFormat: presentationData.dateTimeFormat, formatAsPlainText: formatAsPlainText)
            let endText = stringForShortTimestamp(hours: Int32(end / 60), minutes: Int32(end % 60), dateTimeFormat: presentationData.dateTimeFormat, formatAsPlainText: formatAsPlainText)
            result.append("\(startText) - \(endText)")
        }
        return result
    }
}

func profileWeekdayTitle(_ index: Int, strings: PresentationStrings) -> String {
    switch index {
    case 0:
        return strings.Weekday_Monday
    case 1:
        return strings.Weekday_Tuesday
    case 2:
        return strings.Weekday_Wednesday
    case 3:
        return strings.Weekday_Thursday
    case 4:
        return strings.Weekday_Friday
    case 5:
        return strings.Weekday_Saturday
    default:
        return strings.Weekday_Sunday
    }
}

/// The offset from the business's time zone to the device's, in minutes (today's `displayLocalTimezone` shift).
func profileBusinessTimezoneOffsetMinutes(_ businessHours: TelegramBusinessHours) -> Int {
    let business = TimeZone(identifier: businessHours.timezoneId) ?? TimeZone.current
    return profileTimezoneOffsetMinutes(businessZone: business, deviceZone: TimeZone.current, date: Date())
}

/// What Copy puts on the pasteboard: every day's text, in the zone the row shows (today's Copy always uses the
/// business's zone, whatever the row shows: not ported).
func profileBusinessHoursTextToCopy(businessHours: TelegramBusinessHours, presentationData: PresentationData, displayLocalTimezone: Bool) -> String {
    let offset = displayLocalTimezone ? profileBusinessTimezoneOffsetMinutes(businessHours) : 0
    return businessHours.splitIntoWeekDays().enumerated().map { index, day in
        "\(profileWeekdayTitle(index, strings: presentationData.strings)): \(profileBusinessDayText(presentationData: presentationData, day: day, offsetMinutes: offset, formatAsPlainText: true))"
    }.joined(separator: "\n")
}

/// The business's week, now, in its own time zone: today's index (Monday = 0) and the minute of the week.
func profileBusinessNow(_ businessHours: TelegramBusinessHours, date: Date = Date()) -> (dayIndex: Int, weekMinute: Int, calendar: Calendar) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: businessHours.timezoneId) ?? TimeZone.current
    let now = profileBusinessWeekNow(zone: calendar.timeZone, date: date)
    return (now.dayIndex, now.weekMinute, calendar)
}

/// The right-hand status text when closed: when it opens next, as today's thresholds (minutes under an hour, hours
/// under six, then a date).
func profileBusinessOpensText(minutesUntilOpen: Int, calendar: Calendar, presentationData: PresentationData, date: Date = Date()) -> String {
    let strings = presentationData.strings
    if minutesUntilOpen < 60 {
        return strings.PeerInfo_BusinessHours_StatusOpensInMinutes(Int32(minutesUntilOpen))
    } else if minutesUntilOpen < 6 * 60 {
        return strings.PeerInfo_BusinessHours_StatusOpensInHours(Int32(minutesUntilOpen / 60))
    }
    let openDate = date.addingTimeInterval(Double(minutesUntilOpen * 60))
    let openTimestamp = Int32(openDate.timeIntervalSince1970) + Int32(calendar.timeZone.secondsFromGMT() - TimeZone.current.secondsFromGMT())
    return humanReadableStringForTimestamp(strings: strings, dateTimeFormat: presentationData.dateTimeFormat, timestamp: openTimestamp, alwaysShowTime: true, allowYesterday: false, format: HumanReadableStringFormat(
        dateFormatString: { value in
            let text = PresentationStrings.FormattedString(string: strings.Chat_MessageSeenTimestamp_Date(value).string, ranges: [])
            return strings.PeerInfo_BusinessHours_StatusOpensOnDate(text.string)
        },
        tomorrowFormatString: { value in
            return PresentationStrings.FormattedString(string: strings.PeerInfo_BusinessHours_StatusOpensTomorrowAt(value).string, ranges: [])
        },
        todayFormatString: { value in
            return PresentationStrings.FormattedString(string: strings.PeerInfo_BusinessHours_StatusOpensTodayAt(value).string, ranges: [])
        },
        yesterdayFormatString: { value in
            return PresentationStrings.FormattedString(string: strings.PeerInfo_BusinessHours_StatusOpensTodayAt(value).string, ranges: [])
        },
        daysFormatString: { value in
            return PresentationStrings.FormattedString(string: strings.PeerInfo_BusinessHours_StatusOpensInDays(Int32(value)), ranges: [])
        }
    )).string
}

/// The business's intervals as the model's week spans.
func profileWeekIntervals(_ businessHours: TelegramBusinessHours) -> [ProfileWeekInterval] {
    return businessHours.weeklyTimeIntervals.map { ProfileWeekInterval(start: $0.startMinute, end: $0.endMinute) }
}
