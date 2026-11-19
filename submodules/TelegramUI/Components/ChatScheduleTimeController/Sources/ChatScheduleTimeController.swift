import Foundation
import UIKit
import Display
import TelegramCore
import SwiftSignalKit
import AccountContext
import TelegramPresentationData
import TelegramStringFormatting
import TextFormat
import ComponentFlow
import ViewControllerComponent
import ResizableSheetComponent
import GlassBarButtonComponent
import BundleIconComponent
import ButtonComponent
import MultilineTextComponent
import LottieComponent
import ToastComponent
import Markdown
import UIKitRuntimeUtils

public enum ChatScheduleTimeControllerMode {
    case scheduledMessages(sendWhenOnlineAvailable: Bool)
    case reminders
    case suggestPost(needsTime: Bool, isAdmin: Bool, funds: (amount: CurrencyAmount, commissionPermille: Int)?)
}

public enum ChatScheduleTimeControllerStyle {
    case `default`
    case media
}

private let calendar = Calendar(identifier: .gregorian)

private func scheduleTimeTitle(mode: ChatScheduleTimeControllerMode, strings: PresentationStrings) -> String {
    switch mode {
    case .scheduledMessages:
        return strings.Conversation_ScheduleMessage_Title
    case .reminders:
        return strings.Conversation_SetReminder_Title
    case let .suggestPost(needsTime, _, _):
        if needsTime {
            return strings.Chat_PostSuggestion_ApproveTime_Title
        } else {
            return strings.Chat_PostSuggestion_SetTime_Title
        }
    }
}

private final class ChatScheduleTimeContentComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let mode: ChatScheduleTimeControllerMode
    let currentTime: Int32?
    let minimalTime: Int32?
    let completion: (Int32) -> Void

    init(
        mode: ChatScheduleTimeControllerMode,
        currentTime: Int32?,
        minimalTime: Int32?,
        completion: @escaping (Int32) -> Void
    ) {
        self.mode = mode
        self.currentTime = currentTime
        self.minimalTime = minimalTime
        self.completion = completion
    }

    static func ==(lhs: ChatScheduleTimeContentComponent, rhs: ChatScheduleTimeContentComponent) -> Bool {
        return lhs.currentTime == rhs.currentTime && lhs.minimalTime == rhs.minimalTime
    }

    final class View: UIView {
        private let subtitle = ComponentView<Empty>()
        private let text = ComponentView<Empty>()
        private let button = ComponentView<Empty>()
        private let secondaryButton = ComponentView<Empty>()

        private var pickerView: UIDatePicker?
        private var pickerTheme: PresentationTheme?

        private var component: ChatScheduleTimeContentComponent?
        private weak var state: EmptyComponentState?
        private var isUpdating = false
        private var isCompleted = false

        private let dateFormatter: DateFormatter

        override init(frame: CGRect) {
            self.dateFormatter = DateFormatter()
            self.dateFormatter.timeStyle = .none
            self.dateFormatter.dateStyle = .short
            self.dateFormatter.timeZone = TimeZone.current

            super.init(frame: frame)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        private var hasSecondaryButton: Bool {
            guard let component = self.component else {
                return false
            }
            switch component.mode {
            case .scheduledMessages(true), .suggestPost:
                return true
            default:
                return false
            }
        }

        private func setupPickerView(theme: PresentationTheme, currentTime: Int32?) {
            var currentDate: Date?
            if let pickerView = self.pickerView {
                currentDate = pickerView.date
                pickerView.removeFromSuperview()
            }

            let textColor = theme.list.itemPrimaryTextColor
            UILabel.setDateLabel(textColor)

            let pickerView = UIDatePicker()
            pickerView.timeZone = TimeZone(secondsFromGMT: 0)
            pickerView.datePickerMode = .countDownTimer
            pickerView.datePickerMode = .dateAndTime
            pickerView.locale = Locale.current
            pickerView.timeZone = TimeZone.current
            pickerView.minuteInterval = 1
            pickerView.preferredDatePickerStyle = .wheels
            pickerView.setValue(textColor, forKey: "textColor")
            pickerView.addTarget(self, action: #selector(self.datePickerUpdated), for: .valueChanged)
            self.addSubview(pickerView)
            self.pickerView = pickerView
            self.pickerTheme = theme

            self.updateMinimumDate(currentTime: currentTime)
            if let currentDate {
                pickerView.date = currentDate
            }
        }

        private func updateMinimumDate(currentTime: Int32? = nil) {
            let timeZone = TimeZone(secondsFromGMT: 0)!
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let currentDate = Date()
            var components = calendar.dateComponents(Set([.era, .year, .month, .day, .hour, .minute, .second]), from: currentDate)
            components.second = 0
            let minute = (components.minute ?? 0) % 5

            let next1MinDate = calendar.date(byAdding: .minute, value: 1, to: calendar.date(from: components)!)
            let next5MinDate = calendar.date(byAdding: .minute, value: 5 - minute, to: calendar.date(from: components)!)

            if let date = calendar.date(byAdding: .day, value: 365, to: currentDate) {
                self.pickerView?.maximumDate = date
            }

            if let next1MinDate, let next5MinDate {
                let minimalTime = self.component?.minimalTime.flatMap(Double.init) ?? 0.0
                self.pickerView?.minimumDate = max(next1MinDate, Date(timeIntervalSince1970: minimalTime))
                if let currentTime, Double(currentTime) > max(currentDate.timeIntervalSince1970, minimalTime) {
                    self.pickerView?.date = Date(timeIntervalSince1970: Double(currentTime))
                } else {
                    self.pickerView?.date = next5MinDate
                }
            }
        }

        @objc private func datePickerUpdated() {
            if !self.isUpdating {
                self.state?.updated(transition: .immediate)
            }
        }

        private func buttonTitle(strings: PresentationStrings, dateTimeFormat: PresentationDateTimeFormat) -> String {
            guard let component = self.component, let date = self.pickerView?.date else {
                return ""
            }
            let time = stringForMessageTimestamp(timestamp: Int32(date.timeIntervalSince1970), dateTimeFormat: dateTimeFormat)
            let dateString = self.dateFormatter.string(from: date)
            let isToday = calendar.isDateInToday(date)
            let isTomorrow = calendar.isDateInTomorrow(date)
            switch component.mode {
            case .scheduledMessages:
                if isToday {
                    return strings.Conversation_ScheduleMessage_SendToday(time).string
                } else if isTomorrow {
                    return strings.Conversation_ScheduleMessage_SendTomorrow(time).string
                } else {
                    return strings.Conversation_ScheduleMessage_SendOn(dateString, time).string
                }
            case .reminders:
                if isToday {
                    return strings.Conversation_SetReminder_RemindToday(time).string
                } else if isTomorrow {
                    return strings.Conversation_SetReminder_RemindTomorrow(time).string
                } else {
                    return strings.Conversation_SetReminder_RemindOn(dateString, time).string
                }
            case let .suggestPost(needsTime, _, _):
                if needsTime {
                    if isToday {
                        return strings.SuggestPost_Time_SendToday(time).string
                    } else if isTomorrow {
                        return strings.SuggestPost_Time_SendTomorrow(time).string
                    } else {
                        return strings.SuggestPost_Time_SendOn(dateString, time).string
                    }
                } else {
                    if isToday {
                        return strings.SuggestPost_Time_ProposeToday(time).string
                    } else if isTomorrow {
                        return strings.SuggestPost_Time_ProposeTomorrow(time).string
                    } else {
                        return strings.SuggestPost_Time_ProposeOn(dateString, time).string
                    }
                }
            }
        }

        private func donePressed() {
            guard let component = self.component, let pickerView = self.pickerView, !self.isCompleted else {
                return
            }
            if pickerView.date < Date() {
                self.updateMinimumDate()
                self.state?.updated(transition: .immediate)
                pickerView.layer.addShakeAnimation()
            } else {
                self.isCompleted = true
                component.completion(Int32(pickerView.date.timeIntervalSince1970))
            }
        }

        private func secondaryPressed() {
            guard let component = self.component, !self.isCompleted else {
                return
            }
            self.isCompleted = true
            switch component.mode {
            case .suggestPost:
                component.completion(0)
            default:
                component.completion(scheduleWhenOnlineTimestamp)
            }
        }

        func update(component: ChatScheduleTimeContentComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<ViewControllerComponentContainer.Environment>, transition: ComponentTransition) -> CGSize {
            self.isUpdating = true
            defer {
                self.isUpdating = false
            }

            let environment = environment[ViewControllerComponentContainer.Environment.self].value
            let theme = environment.theme
            let strings = environment.strings

            let isFirstTime = self.component == nil
            self.component = component
            self.state = state

            if isFirstTime || self.pickerTheme !== theme {
                self.setupPickerView(theme: theme, currentTime: isFirstTime ? component.currentTime : nil)
            }

            // iPhone Duo: content keeps to the band between the side insets; with equal insets these are the old values.
            let bandMinX = environment.safeInsets.left
            let bandWidth = availableSize.width - environment.safeInsets.left - environment.safeInsets.right
            let textSideInset: CGFloat = 32.0

            var subtitleString: String?
            var textString: String?
            if case let .suggestPost(needsTime, isAdmin, funds) = component.mode {
                if needsTime {
                    textString = strings.Chat_PostSuggestion_ApproveTime_Text
                } else {
                    textString = strings.Chat_PostSuggestion_SetTime_Text
                }
                if let funds, isAdmin {
                    var commissionValue = "\(Double(funds.commissionPermille) * 0.1)"
                    if commissionValue.hasSuffix(".0") {
                        commissionValue = String(commissionValue.dropLast(2))
                    } else if commissionValue.hasSuffix(".00") {
                        commissionValue = String(commissionValue.dropLast(3))
                    }
                    switch funds.amount.currency {
                    case .stars:
                        let displayAmount = funds.amount.amount.totalValue * Double(funds.commissionPermille) / 1000.0
                        subtitleString = strings.Chat_PostSuggestion_ApproveTime_AdminConfirmationPriceStars("\(displayAmount)", "\(commissionValue)").string
                    case .ton:
                        let displayAmount = Double(funds.amount.amount.value) / 1000000000.0 * Double(funds.commissionPermille) / 1000.0
                        subtitleString = strings.Chat_PostSuggestion_ApproveTime_AdminConfirmationPriceTon("\(displayAmount)", "\(commissionValue)").string
                    }
                }
            }

            var contentHeight: CGFloat = 56.0

            if let subtitleString {
                contentHeight += 4.0
                let subtitleSize = self.subtitle.update(
                    transition: .immediate,
                    component: AnyComponent(MultilineTextComponent(
                        text: .plain(NSAttributedString(string: subtitleString, font: Font.regular(15.0), textColor: theme.list.itemPrimaryTextColor)),
                        horizontalAlignment: .center,
                        maximumNumberOfLines: 0,
                        lineSpacing: 0.2
                    )),
                    environment: {},
                    containerSize: CGSize(width: bandWidth - textSideInset * 2.0, height: 1000.0)
                )
                if let subtitleView = self.subtitle.view {
                    if subtitleView.superview == nil {
                        self.addSubview(subtitleView)
                    }
                    transition.setFrame(view: subtitleView, frame: CGRect(origin: CGPoint(x: bandMinX + floorToScreenPixels((bandWidth - subtitleSize.width) / 2.0), y: contentHeight), size: subtitleSize))
                }
                contentHeight += subtitleSize.height + 8.0
            }

            let pickerHeight: CGFloat = 216.0
            if let pickerView = self.pickerView {
                transition.setFrame(view: pickerView, frame: CGRect(origin: CGPoint(x: bandMinX, y: contentHeight), size: CGSize(width: bandWidth, height: pickerHeight)))
            }
            contentHeight += pickerHeight

            if let textString {
                contentHeight += 12.0
                let textSize = self.text.update(
                    transition: .immediate,
                    component: AnyComponent(MultilineTextComponent(
                        text: .plain(NSAttributedString(string: textString, font: Font.regular(15.0), textColor: theme.list.itemPrimaryTextColor)),
                        horizontalAlignment: .center,
                        maximumNumberOfLines: 0,
                        lineSpacing: 0.2
                    )),
                    environment: {},
                    containerSize: CGSize(width: bandWidth - textSideInset * 2.0, height: 1000.0)
                )
                if let textView = self.text.view {
                    if textView.superview == nil {
                        self.addSubview(textView)
                    }
                    transition.setFrame(view: textView, frame: CGRect(origin: CGPoint(x: bandMinX + floorToScreenPixels((bandWidth - textSize.width) / 2.0), y: contentHeight), size: textSize))
                }
                contentHeight += textSize.height + 21.0
            } else {
                contentHeight += 16.0
            }

            let buttonInsets = ContainerViewLayout.concentricInsets(bottomInset: environment.safeInsets.bottom, innerDiameter: 52.0, sideInset: 30.0)
            let buttonsSideInsets = environment.bottomEdgeSideInsets()
            let buttonsBandWidth = max(0.0, availableSize.width - buttonsSideInsets.left - buttonsSideInsets.right)
            let buttonWidth = max(2.0, buttonsBandWidth - buttonInsets.left - buttonInsets.right)
            let buttonX = buttonsSideInsets.left + buttonInsets.left

            var isDateValid = true
            if let date = self.pickerView?.date, date < Date() {
                isDateValid = false
            }

            let buttonSize = self.button.update(
                transition: transition,
                component: AnyComponent(ButtonComponent(
                    background: ButtonComponent.Background(
                        style: .glass,
                        color: theme.list.itemCheckColors.fillColor,
                        foreground: theme.list.itemCheckColors.foregroundColor,
                        pressedColor: theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.9)
                    ),
                    content: AnyComponentWithIdentity(
                        id: AnyHashable(0),
                        component: AnyComponent(ButtonTextContentComponent(
                            text: self.buttonTitle(strings: strings, dateTimeFormat: environment.dateTimeFormat),
                            badge: 0,
                            textColor: theme.list.itemCheckColors.foregroundColor,
                            badgeBackground: theme.list.itemCheckColors.foregroundColor,
                            badgeForeground: theme.list.itemCheckColors.fillColor
                        ))
                    ),
                    isEnabled: isDateValid,
                    action: { [weak self] in
                        self?.donePressed()
                    }
                )),
                environment: {},
                containerSize: CGSize(width: buttonWidth, height: 52.0)
            )
            if let buttonView = self.button.view {
                if buttonView.superview == nil {
                    self.addSubview(buttonView)
                }
                transition.setFrame(view: buttonView, frame: CGRect(origin: CGPoint(x: buttonX, y: contentHeight), size: buttonSize))
            }
            contentHeight += buttonSize.height

            if self.hasSecondaryButton {
                let secondaryTitle: String
                switch component.mode {
                case let .suggestPost(needsTime, _, _):
                    secondaryTitle = needsTime ? strings.Chat_PostSuggestion_ApproveTime_NoTimeAction : strings.Chat_PostSuggestion_SetTime_NoTimeAction
                default:
                    secondaryTitle = strings.Conversation_ScheduleMessage_SendWhenOnline
                }
                contentHeight += 10.0
                let secondaryButtonSize = self.secondaryButton.update(
                    transition: transition,
                    component: AnyComponent(ButtonComponent(
                        background: ButtonComponent.Background(
                            style: .glass,
                            color: theme.list.itemPrimaryTextColor.withMultipliedAlpha(0.1),
                            foreground: theme.list.itemPrimaryTextColor,
                            pressedColor: theme.list.itemPrimaryTextColor.withMultipliedAlpha(0.16)
                        ),
                        content: AnyComponentWithIdentity(
                            id: AnyHashable(0),
                            component: AnyComponent(ButtonTextContentComponent(
                                text: secondaryTitle,
                                badge: 0,
                                textColor: theme.list.itemPrimaryTextColor,
                                badgeBackground: theme.list.itemPrimaryTextColor,
                                badgeForeground: theme.list.plainBackgroundColor
                            ))
                        ),
                        action: { [weak self] in
                            self?.secondaryPressed()
                        }
                    )),
                    environment: {},
                    containerSize: CGSize(width: buttonWidth, height: 52.0)
                )
                if let secondaryButtonView = self.secondaryButton.view {
                    if secondaryButtonView.superview == nil {
                        self.addSubview(secondaryButtonView)
                    }
                    transition.setFrame(view: secondaryButtonView, frame: CGRect(origin: CGPoint(x: buttonX, y: contentHeight), size: secondaryButtonSize))
                }
                contentHeight += secondaryButtonSize.height
            }

            contentHeight += buttonInsets.bottom

            return CGSize(width: availableSize.width, height: contentHeight)
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<ViewControllerComponentContainer.Environment>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

private final class ChatScheduleTimeSheetComponent: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let mode: ChatScheduleTimeControllerMode
    let currentTime: Int32?
    let minimalTime: Int32?
    let completion: (Int32) -> Void

    init(
        mode: ChatScheduleTimeControllerMode,
        currentTime: Int32?,
        minimalTime: Int32?,
        completion: @escaping (Int32) -> Void
    ) {
        self.mode = mode
        self.currentTime = currentTime
        self.minimalTime = minimalTime
        self.completion = completion
    }

    static func ==(lhs: ChatScheduleTimeSheetComponent, rhs: ChatScheduleTimeSheetComponent) -> Bool {
        return lhs.currentTime == rhs.currentTime && lhs.minimalTime == rhs.minimalTime
    }

    final class State: ComponentState {
        var isDismissing = false
        let playToastAnimation = ActionSlot<Void>()
        var didPlayToastAnimation = false
    }

    func makeState() -> State {
        return State()
    }

    static var body: Body {
        let sheet = Child(ResizableSheetComponent<EnvironmentType>.self)
        let toast = Child(ToastContentComponent.self)
        let animateOut = StoredActionSlot(Action<Void>.self)

        return { context in
            let component = context.component
            let state = context.state
            let environment = context.environment[EnvironmentType.self]
            let theme = environment.theme
            let controller = environment.controller

            let dismiss: (Bool) -> Void = { [weak state] animated in
                if let state, !state.isDismissing {
                    state.isDismissing = true
                    state.updated(transition: .easeInOut(duration: 0.25))
                }
                if animated {
                    animateOut.invoke(Action { _ in
                        controller()?.dismiss(completion: nil)
                    })
                } else {
                    controller()?.dismiss(completion: nil)
                }
            }

            let sheet = sheet.update(
                component: ResizableSheetComponent<EnvironmentType>(
                    content: AnyComponent<EnvironmentType>(ChatScheduleTimeContentComponent(
                        mode: component.mode,
                        currentTime: component.currentTime,
                        minimalTime: component.minimalTime,
                        completion: { time in
                            component.completion(time)
                            dismiss(true)
                        }
                    )),
                    titleItem: AnyComponent(MultilineTextComponent(
                        text: .plain(NSAttributedString(string: scheduleTimeTitle(mode: component.mode, strings: environment.strings), font: Font.semibold(17.0), textColor: theme.list.itemPrimaryTextColor))
                    )),
                    leftItem: AnyComponent(GlassBarButtonComponent(
                        size: CGSize(width: 44.0, height: 44.0),
                        backgroundColor: nil,
                        isDark: theme.overallDarkAppearance,
                        state: .glass,
                        component: AnyComponentWithIdentity(id: "close", component: AnyComponent(BundleIconComponent(
                            name: "Navigation/Close",
                            tintColor: theme.chat.inputPanel.panelControlColor
                        ))),
                        action: { _ in
                            dismiss(true)
                        }
                    )),
                    backgroundColor: .color(theme.list.modalPlainBackgroundColor),
                    animateOut: animateOut
                ),
                environment: {
                    environment
                    ResizableSheetComponentEnvironment(
                        theme: theme,
                        statusBarHeight: environment.statusBarHeight,
                        safeInsets: environment.safeInsets,
                        inputHeight: environment.inputHeight,
                        metrics: environment.metrics,
                        deviceMetrics: environment.deviceMetrics,
                        isDisplaying: environment.value.isVisible,
                        isCentered: environment.presentsFloatingPanels,
                        screenSize: context.availableSize,
                        regularMetricsSize: CGSize(width: 430.0, height: 900.0),
                        dismiss: { animated in
                            dismiss(animated)
                        }
                    )
                },
                availableSize: context.availableSize,
                transition: context.transition
            )
            context.add(sheet
                .position(CGPoint(x: context.availableSize.width / 2.0, y: context.availableSize.height / 2.0))
            )

            if case let .suggestPost(_, isAdmin, funds) = component.mode, isAdmin, let funds, funds.amount.currency == .stars {
                let body = MarkdownAttributeSet(font: Font.regular(14.0), textColor: .white)
                let bold = MarkdownAttributeSet(font: Font.semibold(14.0), textColor: .white)
                // Narrower on a regular-width layout, centred.
                let toastBand = Display.toastFrame(CGRect(x: environment.safeInsets.left + 12.0, y: 0.0, width: context.availableSize.width - environment.safeInsets.left - environment.safeInsets.right - 12.0 * 2.0, height: 0.0), metrics: environment.metrics)
                let toast = toast.update(
                    component: ToastContentComponent(
                        icon: AnyComponent(LottieComponent(
                            content: LottieComponent.AppBundleContent(name: "anim_infotip"),
                            startingPosition: .begin,
                            size: CGSize(width: 32.0, height: 32.0),
                            playOnce: state.playToastAnimation
                        )),
                        content: AnyComponent(MultilineTextComponent(
                            text: .markdown(text: environment.strings.Chat_PostSuggestion_StarsDisclaimer, attributes: MarkdownAttributes(body: body, bold: bold, link: body, linkAttribute: { _ in nil })),
                            maximumNumberOfLines: 0
                        )),
                        insets: UIEdgeInsets(top: 10.0, left: 12.0, bottom: 10.0, right: 10.0),
                        iconSpacing: 12.0
                    ),
                    availableSize: CGSize(width: toastBand.width, height: 1000.0),
                    transition: context.transition
                )
                context.add(toast
                    .position(CGPoint(x: toastBand.minX + toast.size.width / 2.0, y: environment.statusBarHeight + 4.0 + toast.size.height / 2.0))
                    .opacity(state.isDismissing ? 0.0 : 1.0)
                    .appear(.default(alpha: true))
                    .disappear(.default(alpha: true))
                )
                if !state.didPlayToastAnimation {
                    state.didPlayToastAnimation = true
                    let playToastAnimation = state.playToastAnimation
                    DispatchQueue.main.async {
                        playToastAnimation.invoke(())
                    }
                }
            }

            return context.availableSize
        }
    }
}

public final class ChatScheduleTimeController: ViewControllerComponentContainer {
    public var dismissed: () -> Void = {}
    private var didCallDismissed = false

    public init(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)? = nil, mode: ChatScheduleTimeControllerMode, style: ChatScheduleTimeControllerStyle, currentTime: Int32? = nil, minimalTime: Int32? = nil, dismissByTapOutside: Bool = true, completion: @escaping (Int32) -> Void) {
        let effectiveCurrentTime = currentTime != scheduleWhenOnlineTimestamp ? currentTime : nil

        let theme: ViewControllerComponentContainer.Theme
        switch style {
        case .default:
            theme = .default
        case .media:
            theme = .dark
        }

        super.init(context: context, component: ChatScheduleTimeSheetComponent(
            mode: mode,
            currentTime: effectiveCurrentTime,
            minimalTime: minimalTime,
            completion: { time in
                if time == 0 {
                    completion(time)
                } else {
                    completion(time == scheduleWhenOnlineTimestamp ? time : time + 5)
                }
            }
        ), navigationBarAppearance: .none, theme: theme, updatedPresentationData: updatedPresentationData)

        self.statusBar.statusBarStyle = .Ignore
        self.navigationPresentation = .flatModal
        self.blocksBackgroundWhenInOverlay = true
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override public func dismiss(completion: (() -> Void)? = nil) {
        if !self.didCallDismissed {
            self.didCallDismissed = true
            self.dismissed()
        }
        super.dismiss(completion: completion)
    }
}
