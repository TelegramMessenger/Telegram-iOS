import Foundation
import UIKit
import ComponentFlow
import TelegramPresentationData
import FormLayout

/// What a form screen shows: its bar and its sections. A screen builds one from its state on every change, as an
/// ItemList screen built its entries; the form screen diffs it.
public struct FormScreenContent {
    /// The theme, strings and text size the content was built with.
    public var presentationData: PresentationData
    public var title: String
    public var backTitle: String?
    public var leftButton: FormBarButton?
    public var rightButton: FormBarButton?
    /// Whether a change from the previous content animates (rows fade in and out, the rows below slide), as ItemList's
    /// `ItemListNodeState.animateChanges`; each screen passes what it passed there. The first content, and a theme or
    /// text size change, always apply at once.
    public var animateChanges: Bool
    public var sections: [FormSection]

    public init(presentationData: PresentationData, title: String, backTitle: String?, leftButton: FormBarButton? = nil, rightButton: FormBarButton?, animateChanges: Bool, sections: [FormSection]) {
        self.presentationData = presentationData
        self.title = title
        self.backTitle = backTitle
        self.leftButton = leftButton
        self.rightButton = rightButton
        self.animateChanges = animateChanges
        self.sections = sections
    }
}

/// A button in the bar, as ItemList's `ItemListNavigationButton`: Close or Done as the bar's icons, or a text.
public struct FormBarButton: Equatable {
    public enum Content: Equatable {
        case text(String)
        /// The bar's close icon.
        case close
        /// The bar's done icon.
        case done
    }

    public enum Style: Equatable {
        case regular
        case bold
        /// A spinner in place of the button, while the screen saves something.
        case activity
    }

    public var content: Content
    public var style: Style
    public var action: () -> Void

    public init(content: Content, style: Style, action: @escaping () -> Void) {
        self.content = content
        self.style = style
        self.action = action
    }

    /// The bar's spinner.
    public static var activity: FormBarButton {
        return FormBarButton(content: .text(""), style: .activity, action: {})
    }

    /// Ignores `action`: the bar keeps a button's item while its look stays, and a tap runs the latest content's action.
    public static func ==(lhs: FormBarButton, rhs: FormBarButton) -> Bool {
        return lhs.content == rhs.content && lhs.style == rhs.style
    }
}

/// A header, a card of rows and a footer; each is optional.
public struct FormSection: Equatable {
    public var id: AnyHashable
    public var header: String?
    public var footer: FormText?
    public var rows: [FormRow]
    /// A tap on a link in a markdown footer, with the link's target (`""` for `[text]()`). Without it the footer's links
    /// are drawn in the accent colour and take no taps.
    public var footerLinkAction: ((String) -> Void)?

    public init(id: AnyHashable, header: String?, footer: FormText?, rows: [FormRow], footerLinkAction: ((String) -> Void)? = nil) {
        self.id = id
        self.header = header
        self.footer = footer
        self.rows = rows
        self.footerLinkAction = footerLinkAction
    }

    /// Sees whether there is a footer link action (a footer that gains one takes taps), not what it does: the list runs
    /// the latest content's action.
    public static func ==(lhs: FormSection, rhs: FormSection) -> Bool {
        return lhs.id == rhs.id && lhs.header == rhs.header && lhs.footer == rhs.footer && lhs.rows == rhs.rows && (lhs.footerLinkAction == nil) == (rhs.footerLinkAction == nil)
    }
}

public struct FormRow: Equatable {
    /// Unique within the screen; the row keeps its view across updates while its id stays.
    public var id: AnyHashable
    /// What a focus request (Settings search) names.
    public var tag: AnyHashable?
    public var kind: FormRowKind

    public init(id: AnyHashable, tag: AnyHashable?, kind: FormRowKind) {
        self.id = id
        self.tag = tag
        self.kind = kind
    }
}

/// The row kinds, each rendered in one place (`formRowComponent`).
public enum FormRowKind: Equatable {
    case disclosure(FormDisclosure)
    case toggle(FormToggle)
    case action(FormAction)
    case checkbox(FormCheckbox)
    case info(FormInfo)
    case slider(FormSlider)
    case custom(AnyComponent<Empty>)
}

/// A slider row (ItemList's three settings sliders: Power Saving's threshold, Auto-Download's data usage and size limit):
/// stops or a continuous track, drawn with `ListItemSliderSelectorComponent` and a native slider, 88 pt.
public struct FormSlider: Equatable {
    public enum Content: Equatable {
        /// One label per stop. Without a title each label sits over its stop; with one only the first and last show.
        /// An index outside the labels shows the nearest stop.
        case stops(labels: [String], selectedIndex: Int, markPositions: Bool)
        /// A position from 0 to 1, with a label at each end.
        case continuous(position: CGFloat, lowerBoundLabel: String, upperBoundLabel: String)
    }

    /// What a drag reports: a stop's index, or a position from 0 to 1.
    public enum Value: Equatable {
        case stop(Int)
        case position(CGFloat)
    }

    public var content: Content
    /// Centred above the track; VoiceOver reads it as the value (without one, the selected stop's label).
    public var title: String?
    public var isEnabled: Bool
    /// VoiceOver's name for the slider, which reads as one adjustable element (the form holds no strings).
    public var accessibilityLabel: String
    public var updated: (Value) -> Void

    public init(content: Content, title: String?, isEnabled: Bool = true, accessibilityLabel: String, updated: @escaping (Value) -> Void) {
        self.content = content
        self.title = title
        self.isEnabled = isEnabled
        self.accessibilityLabel = accessibilityLabel
        self.updated = updated
    }

    /// Everything but `updated`: the list runs the latest content's closure.
    public static func ==(lhs: FormSlider, rhs: FormSlider) -> Bool {
        return lhs.content == rhs.content && lhs.title == rhs.title && lhs.isEnabled == rhs.isEnabled && lhs.accessibilityLabel == rhs.accessibilityLabel
    }
}

/// A card that tells something (ItemList's `ItemListInfoItem`, Notifications' permission warning): a destructive "!"
/// badge, a title on at most two lines, a text, and an optional close button. It takes no tap and shows no highlight.
public struct FormInfo: Equatable {
    public struct Close: Equatable {
        /// VoiceOver's name for the button (the screen passes `Common_Close`; the form holds no strings).
        public var accessibilityLabel: String
        public var action: () -> Void

        public init(accessibilityLabel: String, action: @escaping () -> Void) {
            self.accessibilityLabel = accessibilityLabel
            self.action = action
        }

        /// The label only: the list runs the latest content's action.
        public static func ==(lhs: Close, rhs: Close) -> Bool {
            return lhs.accessibilityLabel == rhs.accessibilityLabel
        }
    }

    public var title: String
    public var text: String
    public var close: Close?

    public init(title: String, text: String, close: Close?) {
        self.title = title
        self.text = text
        self.close = close
    }
}

/// A row that opens something: a title, an optional value text, an optional detail text under the title on as many lines
/// as it needs (ItemList's `.multilineDetailText` label), an optional leading icon and an icon after the title.
/// Without an action it is a static value row (ItemList's `disclosureStyle: .none, action: nil`): no arrow, no highlight,
/// and VoiceOver reads it as text, not a button.
public struct FormDisclosure: Equatable {
    public var title: String
    public var value: String
    public var detail: String
    public var icon: UIImage?
    public var titleIcon: UIImage?
    /// A pill after the title (ItemList's `titleBadge`, Data and Storage's "NEW"), read after the title.
    public var titleBadge: String?
    /// A disabled row (ItemList's `enabled: false`, Auto-Download's media types while it is off): the disabled title
    /// colour, the arrow kept, no highlight, taps ignored, read as a dimmed button.
    public var isEnabled: Bool
    public var action: (() -> Void)?

    public init(title: String, value: String, detail: String = "", icon: UIImage?, titleIcon: UIImage?, titleBadge: String? = nil, isEnabled: Bool = true, action: (() -> Void)?) {
        self.title = title
        self.value = value
        self.detail = detail
        self.icon = icon
        self.titleIcon = titleIcon
        self.titleBadge = titleBadge
        self.isEnabled = isEnabled
        self.action = action
    }

    /// Ignores what `action` does, but not whether there is one (a row that gains one gains an arrow); images compare by
    /// identity.
    public static func ==(lhs: FormDisclosure, rhs: FormDisclosure) -> Bool {
        return lhs.title == rhs.title && lhs.value == rhs.value && lhs.detail == rhs.detail && lhs.icon === rhs.icon && lhs.titleIcon === rhs.titleIcon && lhs.titleBadge == rhs.titleBadge && lhs.isEnabled == rhs.isEnabled && (lhs.action == nil) == (rhs.action == nil)
    }
}

/// A row that does something at once (ItemList's `ItemListActionItem`): a title in the style's colour, no arrow.
public struct FormAction: Equatable {
    public enum Style: Equatable {
        /// The accent colour.
        case generic
        /// The destructive colour.
        case destructive
        /// The disabled text colour and no highlight; a tap still runs the action, as ItemList's did.
        case disabled
    }

    public var title: String
    public var style: Style
    /// A leading 30 pt icon in the form's icon slot (the title then starts at 62). A `.disabled` action's is tinted by
    /// the form, so the screen passes the plain image.
    public var icon: UIImage?
    public var action: () -> Void

    public init(title: String, style: Style, icon: UIImage? = nil, action: @escaping () -> Void) {
        self.title = title
        self.style = style
        self.icon = icon
        self.action = action
    }

    /// Ignores `action`; the icon compares by identity.
    public static func ==(lhs: FormAction, rhs: FormAction) -> Bool {
        return lhs.title == rhs.title && lhs.style == rhs.style && lhs.icon === rhs.icon
    }
}

/// A row of a choice, with a check before its title while chosen (ItemList's `ItemListCheckboxItem` in its `.left`
/// style).
public struct FormCheckbox: Equatable {
    public var title: String
    public var isChecked: Bool
    public var action: () -> Void

    public init(title: String, isChecked: Bool, action: @escaping () -> Void) {
        self.title = title
        self.isChecked = isChecked
        self.action = action
    }

    /// Ignores `action`.
    public static func ==(lhs: FormCheckbox, rhs: FormCheckbox) -> Bool {
        return lhs.title == rhs.title && lhs.isChecked == rhs.isChecked
    }
}

/// A row with a switch.
public struct FormToggle: Equatable {
    /// What a touch does to the switch.
    public enum Mode: Equatable {
        /// The switch flips on a touch and reports through `updated` (ItemList's default).
        case regular
        /// The switch never flips on a touch: a tap on the row calls `updated(!isOn)`, and the screen decides, usually
        /// after asking (ItemList's `enableInteractiveChanges: false`).
        case asksFirst
        /// Drawn with a lock: a tap on the row calls `activatedWhileLocked` (ItemList's `displayLocked`).
        case locked
    }

    public var title: String
    public var isOn: Bool
    public var isEnabled: Bool
    public var mode: Mode
    /// A leading icon in the form's icon slot (Power Saving's 30 pt settings icons).
    public var icon: UIImage?
    /// An accent line under the title (Reactions' "From Everyone").
    public var subtitle: String?
    /// A secondary text under the title on as many lines as it needs (ItemList's switch `text:`); a row with a
    /// subtitle shows the subtitle instead.
    public var detail: String?
    public var updated: (Bool) -> Void
    /// A tap on the row of a `.regular` switch (Reactions opens a menu); without it the row does nothing.
    public var action: (() -> Void)?
    /// A tap on the row of a `.locked` switch.
    public var activatedWhileLocked: (() -> Void)?
    /// For a disabled `.regular` switch: what a tap on its row (the switch included) and VoiceOver's activation run
    /// (ItemList's `activatedWhileDisabled`, Power Saving's tooltip).
    public var activatedWhileDisabled: (() -> Void)?

    public init(title: String, isOn: Bool, isEnabled: Bool, mode: Mode = .regular, icon: UIImage? = nil, subtitle: String? = nil, detail: String? = nil, updated: @escaping (Bool) -> Void, action: (() -> Void)? = nil, activatedWhileLocked: (() -> Void)? = nil, activatedWhileDisabled: (() -> Void)? = nil) {
        self.title = title
        self.isOn = isOn
        self.isEnabled = isEnabled
        self.mode = mode
        self.icon = icon
        self.subtitle = subtitle
        self.detail = detail
        self.updated = updated
        self.action = action
        self.activatedWhileLocked = activatedWhileLocked
        self.activatedWhileDisabled = activatedWhileDisabled
    }

    /// Ignores the closures, but not whether `action`, `activatedWhileLocked` and `activatedWhileDisabled` are there: a
    /// row that gains one is drawn differently. The icon compares by identity, as `Image` does.
    public static func ==(lhs: FormToggle, rhs: FormToggle) -> Bool {
        return lhs.title == rhs.title && lhs.isOn == rhs.isOn && lhs.isEnabled == rhs.isEnabled && lhs.mode == rhs.mode && lhs.icon === rhs.icon && lhs.subtitle == rhs.subtitle && lhs.detail == rhs.detail && (lhs.action == nil) == (rhs.action == nil) && (lhs.activatedWhileLocked == nil) == (rhs.activatedWhileLocked == nil) && (lhs.activatedWhileDisabled == nil) == (rhs.activatedWhileDisabled == nil)
    }
}

public enum FormText: Equatable {
    case plain(String)
    /// Bold and links, as ItemList's footers.
    case markdown(String)
}

/// One element of a screen's entry list, for `formSections`: a section's header, one of its rows, or its footer, whose
/// links take taps when it has a `linkAction` (it becomes the section's `footerLinkAction`).
public enum FormElement {
    case header(String)
    case row(FormRow)
    case footer(FormText, linkAction: ((String) -> Void)? = nil)
}

/// Groups a screen's entry list into sections: consecutive entries of one section, a header only as its first entry and
/// a footer only as its last (`formSectionRuns`). A misplaced header or footer asserts and is left out in release.
///
/// Row ids must be unique across the screen, as ItemList's stable ids were (ItemList crashed on a repeat in every
/// build). A repeat is reported to `onDuplicateRowId`, which asserts by default, and left out: the first row with an id
/// is kept, so the list never gets one identity twice.
public func formSections<Entry>(_ entries: [Entry], section: (Entry) -> AnyHashable, element: (Entry) -> FormElement, onDuplicateRowId: (AnyHashable) -> Void = { id in assertionFailure("form row id \(id) is not unique") }) -> [FormSection] {
    let runs = formSectionRuns(entries, section: section, role: { entry -> FormElementRole in
        switch element(entry) {
        case .header:
            return .header
        case .row:
            return .row
        case .footer:
            return .footer
        }
    })
    var rowIds = Set<AnyHashable>()
    return runs.map { run in
        var header: String?
        if let entry = run.header, case let .header(text) = element(entry) {
            header = text
        }
        var footer: FormText?
        var footerLinkAction: ((String) -> Void)?
        if let entry = run.footer, case let .footer(text, linkAction) = element(entry) {
            footer = text
            footerLinkAction = linkAction
        }
        var rows: [FormRow] = []
        for entry in run.rows {
            if case let .row(row) = element(entry) {
                if rowIds.contains(row.id) {
                    onDuplicateRowId(row.id)
                    continue
                }
                rowIds.insert(row.id)
                rows.append(row)
            }
        }
        return FormSection(id: run.section, header: header, footer: footer, rows: rows, footerLinkAction: footerLinkAction)
    }
}
