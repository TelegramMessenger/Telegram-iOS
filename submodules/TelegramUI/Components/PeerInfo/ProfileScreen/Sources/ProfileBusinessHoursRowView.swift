import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramCore
import TelegramPresentationData
import AppBundle
import ProfileModel

/// The business hours row's content (today's `PeerInfoScreenBusinessHoursItem`, in the card's metrics): the label;
/// Open or Closed with today's hours (or when it opens next) on the right and an arrow; expanded, the other six days
/// from tomorrow; and the time-zone switch when the business's zone changes some day's text. The row's tap expands it
/// (the page keeps the state); the switch takes its own tap.
final class ProfileBusinessHoursRowContent: ProfileInfoRowCustomContent {
    struct State {
        var businessHours: TelegramBusinessHours
        var presentationData: PresentationData
        var label: UIColor
        var value: UIColor
        var openColor: UIColor
        var closedColor: UIColor
        var accent: UIColor
        var isExpanded: Bool
        var displayLocalTimezone: Bool
    }

    var state: State?
    /// The time-zone switch was tapped.
    var onToggleTimezone: (() -> Void)?

    private let labelView = ProfileTintText()
    private let statusView = ProfileTintText()
    private let todayView = ProfileTintText()
    private let arrowView = ProfileTintImageView()
    private let switchView = UIView()
    private let switchLabel = ProfileTintText()
    private var switchTitle = ""
    private var dayViews: [(title: ProfileTintText, value: ProfileTintText)] = []
    /// The expand arrow, white, to tint.
    private static let arrowImage: UIImage? = UIImage(bundleImageName: "Item List/DownArrow").flatMap { generateTintedImage(image: $0, color: .white) }
    private var accessibilityText: String?

    override init() {
        super.init()
        self.switchView.layer.cornerRadius = 6.0
        self.switchView.addSubview(self.switchLabel)
        for view in [self.labelView, self.statusView, self.todayView, self.arrowView, self.switchView] {
            self.view.addSubview(view)
        }
        for _ in 0 ..< 6 {
            let title = ProfileTintText()
            let value = ProfileTintText()
            self.view.addSubview(title)
            self.view.addSubview(value)
            self.dayViews.append((title, value))
        }
    }

    override var accessibilityValue: String? {
        return self.accessibilityText
    }

    override var accessibilityActions: [UIAccessibilityCustomAction] {
        guard !self.switchView.isHidden else {
            return []
        }
        return [UIAccessibilityCustomAction(name: self.switchTitle, actionHandler: { [weak self] _ in
            self?.onToggleTimezone?()
            return true
        })]
    }

    override func control(at point: CGPoint) -> (() -> Void)? {
        guard !self.switchView.isHidden, self.switchView.frame.insetBy(dx: -8.0, dy: -8.0).contains(point) else {
            return nil
        }
        return { [weak self] in
            self?.onToggleTimezone?()
        }
    }

    override func measure(width: CGFloat, transition: ComponentTransition) -> CGFloat {
        guard let state = self.state else {
            return 0.0
        }
        let strings = state.presentationData.strings
        let inset = ProfileInfoCardView.horizontalInset
        let hours = state.businessHours
        let days = hours.splitIntoWeekDays()
        let now = profileBusinessNow(hours)
        let offset = state.displayLocalTimezone ? profileBusinessTimezoneOffsetMinutes(hours) : 0

        // The label.
        let labelWidth = width - inset * 2.0
        self.labelView.update(text: NSAttributedString(string: strings.PeerInfo_BusinessHours_Label, attributes: ProfileInfoCardView.labelAttributes(color: state.label)), color: state.label, transition: transition, maxWidth: labelWidth)
        self.labelView.frame = CGRect(x: inset, y: ProfileInfoCardView.topPadding, width: labelWidth, height: ProfileInfoCardView.labelLineHeight)

        // Open or Closed, and today's text or the next opening.
        let status = profileBusinessHoursState(intervals: profileWeekIntervals(hours), nowWeekMinute: now.weekMinute)
        let isOpen = status == .open
        var todayText = now.dayIndex < days.count ? profileBusinessDayText(presentationData: state.presentationData, day: days[now.dayIndex], offsetMinutes: offset) : " "
        if case let .closed(minutesUntilOpen) = status, let minutesUntilOpen {
            todayText = profileBusinessOpensText(minutesUntilOpen: minutesUntilOpen, calendar: now.calendar, presentationData: state.presentationData)
        }
        let statusText = isOpen ? strings.PeerInfo_BusinessHours_StatusOpen : strings.PeerInfo_BusinessHours_StatusClosed
        let valueFont = Font.regular(17.0)
        let dayFont = Font.regular(15.0)
        let statusColor = isOpen ? state.openColor : state.closedColor
        let statusAttributed = NSAttributedString(string: statusText, attributes: [.font: valueFont, .foregroundColor: statusColor])
        self.statusView.update(text: statusAttributed, color: statusColor, transition: transition)
        let statusSize = ProfileTintText.labelSize(statusAttributed, width: width)
        let statusY = ProfileInfoCardView.topPadding + ProfileInfoCardView.labelLineHeight + ProfileInfoCardView.labelValueSpacing
        self.statusView.frame = CGRect(x: inset, y: statusY, width: ceil(statusSize.width), height: ProfileInfoCardView.valueLineHeight)

        let arrow = ProfileBusinessHoursRowContent.arrowImage
        if let arrow {
            self.arrowView.update(image: arrow, color: state.label, overlay: nil, transition: transition)
        }
        let arrowSize = arrow?.size ?? CGSize()
        self.arrowView.bounds = CGRect(origin: CGPoint(), size: arrowSize)
        self.arrowView.center = CGPoint(x: width - inset - arrowSize.width / 2.0, y: statusY + ProfileInfoCardView.valueLineHeight / 2.0)
        self.arrowView.transform = state.isExpanded ? CGAffineTransform(rotationAngle: .pi) : .identity

        let rightLimit = width - inset - arrowSize.width - 6.0
        let todayAttributed = NSAttributedString(string: todayText, attributes: [.font: dayFont, .foregroundColor: state.label])
        let todayWidth = max(1.0, rightLimit - inset - ceil(statusSize.width) - 8.0)
        self.todayView.update(text: todayAttributed, color: state.label, transition: transition, maxWidth: todayWidth, maximumNumberOfLines: 0, alignment: .right)
        let todaySize = self.todayView.drawnLabelSize
        self.todayView.frame = CGRect(x: rightLimit - ceil(todaySize.width), y: statusY + 2.0, width: ceil(todaySize.width), height: ceil(todaySize.height))
        var y = max(statusY + ProfileInfoCardView.valueLineHeight, self.todayView.frame.maxY)

        // The time-zone switch, when the business's zone changes some day's text.
        var hasTimezoneDependentEntries = false
        if hours.timezoneId != TimeZone.current.identifier {
            let localOffset = profileBusinessTimezoneOffsetMinutes(hours)
            hasTimezoneDependentEntries = days.contains { profileBusinessDayText(presentationData: state.presentationData, day: $0, offsetMinutes: 0) != profileBusinessDayText(presentationData: state.presentationData, day: $0, offsetMinutes: localOffset) }
        }
        self.switchView.isHidden = !hasTimezoneDependentEntries
        if hasTimezoneDependentEntries {
            let title = state.displayLocalTimezone ? strings.PeerInfo_BusinessHours_TimezoneSwitchMy : strings.PeerInfo_BusinessHours_TimezoneSwitchBusiness
            self.switchTitle = title
            let switchAttributed = NSAttributedString(string: title, attributes: [.font: Font.regular(12.0), .foregroundColor: state.accent])
            self.switchLabel.update(text: switchAttributed, color: state.accent, transition: transition)
            let size = ProfileTintText.labelSize(switchAttributed, width: width)
            let switchSize = CGSize(width: ceil(size.width) + 14.0, height: ceil(size.height) + 3.0)
            self.switchLabel.frame = CGRect(x: 7.0, y: 1.0, width: ceil(size.width), height: ceil(size.height))
            (self.switchView.backgroundColor == nil ? .immediate : transition).setBackgroundColor(view: self.switchView, color: state.accent.withAlphaComponent(0.1))
            self.switchView.frame = CGRect(x: rightLimit - switchSize.width, y: y + 4.0, width: switchSize.width, height: switchSize.height)
            y = self.switchView.frame.maxY
        }

        // The other days, from tomorrow, when expanded.
        let order = profileBusinessDaysAfterToday(todayIndex: now.dayIndex)
        var accessibilityLines = ["\(statusText), \(todayText)"]
        for (index, views) in self.dayViews.enumerated() {
            let dayIndex = order[index]
            views.title.isHidden = !state.isExpanded
            views.value.isHidden = !state.isExpanded
            guard state.isExpanded, dayIndex < days.count else {
                continue
            }
            let title = profileWeekdayTitle(dayIndex, strings: strings)
            let value = profileBusinessDayText(presentationData: state.presentationData, day: days[dayIndex], offsetMinutes: offset)
            let titleAttributed = NSAttributedString(string: title, attributes: [.font: dayFont, .foregroundColor: state.value])
            let valueAttributed = NSAttributedString(string: value, attributes: [.font: dayFont, .foregroundColor: state.label])
            views.title.update(text: titleAttributed, color: state.value, transition: transition)
            let titleSize = ProfileTintText.labelSize(titleAttributed, width: width)
            let valueWidth = max(1.0, rightLimit - inset - ceil(titleSize.width) - 8.0)
            views.value.update(text: valueAttributed, color: state.label, transition: transition, maxWidth: valueWidth, maximumNumberOfLines: 0, alignment: .right)
            let valueSize = views.value.drawnLabelSize
            y += 8.0
            views.title.frame = CGRect(x: inset, y: y, width: ceil(titleSize.width), height: ceil(titleSize.height))
            views.value.frame = CGRect(x: rightLimit - ceil(valueSize.width), y: y, width: ceil(valueSize.width), height: ceil(valueSize.height))
            y += max(ceil(titleSize.height), ceil(valueSize.height))
            accessibilityLines.append("\(title): \(value)")
        }
        self.accessibilityText = accessibilityLines.joined(separator: "\n")
        return y + ProfileInfoCardView.bottomPadding
    }
}
