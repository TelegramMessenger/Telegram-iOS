import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
import TelegramUIPreferences
import CoreList
import CoreListComponentHost
import FormLayout

/// The form's list: one CoreList item per header, row and footer. It owns the state that spans rows (which row is
/// highlighted, and so which separators are hidden; a pending focus request) and re-applies it to the loaded block
/// views after every pass, so a view loaded later or reused shows it too.
final class FormListView: UIView {
    let coreList = CoreVirtualListView(forEmbedding: CGRect(), deceleration: .keyframe)

    /// A row tag to scroll into view and flash once that row exists (Settings search opens a screen focused on a row).
    var pendingFocusTag: AnyHashable?
    /// ItemList's `ensureItemNodeVisible` curve (`.Default(duration: 0.25)`), for a focused row that turns up after the
    /// first content; tests make it immediate.
    var focusScrollTransition: CoreListTransition = .spring(duration: 0.25)
    /// News's scroll to top; tests make it immediate.
    var scrollToTopTransition: CoreListTransition = .spring(duration: 0.5)

    private var listItems = FormListItems(items: [], identities: [], rowIndexByTag: [:], rowIndexById: [:], positions: [:])
    private var size = CGSize()
    private var insets = UIEdgeInsets()
    private var hasUpdated = false

    private var highlightedRowId: AnyHashable?
    /// The latest content's rows. A tap or a switch runs these rows' closures, which can differ from those of the
    /// content a row was drawn with: closures do not take part in equality, so such a row keeps its views.
    private var rowsById: [AnyHashable: FormRow] = [:]
    /// The latest content's footer link actions, by section id.
    private var footerLinkActionsBySection: [AnyHashable: (String) -> Void] = [:]
    private var highlightStyle: FormHighlightStyle = .press

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.addSubview(self.coreList)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    /// `insets` are the list's top and bottom insets (the bar, the home indicator or the keyboard); `sideInsets` are
    /// where the cards start and end.
    func update(sections: [FormSection], theme: PresentationTheme, fontSize: PresentationFontSize, size: CGSize, insets: UIEdgeInsets, sideInsets: UIEdgeInsets, transition: CoreListTransition) {
        let isFirstContent = self.listItems.items.isEmpty
        let listItems = formListItems(sections: sections, theme: theme, fontSize: fontSize, sideInsets: sideInsets, pixel: UIScreenPixel, highlightChanged: { [weak self] rowId, isHighlighted in
            guard let self, let index = self.listItems.rowIndexById[rowId] else {
                return
            }
            self.setRowHighlighted(index: index, isHighlighted: isHighlighted, transition: isHighlighted ? .immediate : .easeInOut(duration: 0.2))
        }, event: { [weak self] identity, event in
            self?.dispatch(identity: identity, event: event)
        })
        var rowsById: [AnyHashable: FormRow] = [:]
        var footerLinkActionsBySection: [AnyHashable: (String) -> Void] = [:]
        for section in sections {
            for row in section.rows {
                rowsById[row.id] = row
            }
            if let footerLinkAction = section.footerLinkAction {
                footerLinkActionsBySection[section.id] = footerLinkAction
            }
        }
        self.rowsById = rowsById
        self.footerLinkActionsBySection = footerLinkActionsBySection
        self.listItems = listItems
        self.size = size
        self.insets = UIEdgeInsets(top: insets.top, left: 0.0, bottom: insets.bottom, right: 0.0)

        // A row that leaves while highlighted does not bring its highlight back with it.
        if let highlightedRowId = self.highlightedRowId, listItems.rowIndexById[highlightedRowId] == nil {
            self.highlightedRowId = nil
        }

        // The first content is there when the screen appears, whatever transition came with it: nothing fades in.
        let isFirstUpdate = !self.hasUpdated
        self.hasUpdated = true

        self.coreList.frame = CGRect(origin: CGPoint(), size: size)
        self.coreList.applyChanges(items: listItems.items, newSize: size, newInsets: self.insets, transition: isFirstUpdate ? .immediate : transition)
        self.syncRowState(transition: .immediate)

        if let tag = self.pendingFocusTag, let index = listItems.rowIndexByTag[tag] {
            self.pendingFocusTag = nil
            // A focus that comes with the first content scrolls at once, as ItemList's first layout did: the screen
            // arrives already scrolled.
            self.focus(index: index, scrollTransition: isFirstContent ? .immediate : self.focusScrollTransition)
        }
    }

    /// Runs what a block reported with the latest content's closures: a row's by its id, a footer link's by its section.
    private func dispatch(identity: FormBlockIdentity, event: FormBlockEvent) {
        switch identity {
        case let .row(rowId):
            guard let row = self.rowsById[rowId] else {
                return
            }
            switch event {
            case .tap:
                switch row.kind {
                case let .disclosure(disclosure):
                    // A disabled row takes no taps, as ItemList's `selected()`.
                    if disclosure.isEnabled {
                        disclosure.action?()
                    }
                case let .action(formAction):
                    formAction.action()
                case let .checkbox(checkbox):
                    checkbox.action()
                case let .toggle(toggle):
                    // A row tap on a switch, which `formRowComponent` gives an enabled switch's row, and a disabled regular
                    // one's that reports taps.
                    switch toggle.mode {
                    case .regular:
                        if toggle.isEnabled {
                            toggle.action?()
                        } else {
                            toggle.activatedWhileDisabled?()
                        }
                    case .asksFirst:
                        toggle.updated(!toggle.isOn)
                    case .locked:
                        toggle.activatedWhileLocked?()
                    }
                case .info, .slider, .custom:
                    break
                }
            case let .toggle(isOn):
                if case let .toggle(toggle) = row.kind {
                    toggle.updated(isOn)
                }
            case .close:
                if case let .info(info) = row.kind {
                    info.close?.action()
                }
            case let .slider(value):
                if case let .slider(slider) = row.kind {
                    slider.updated(value)
                }
            case .link:
                break
            }
        case let .footer(sectionId):
            guard case let .link(target) = event, let action = self.footerLinkActionsBySection[sectionId] else {
                return
            }
            action(target)
        case .header:
            break
        }
    }

    /// The loaded block of the row with this tag.
    func blockView(tag: AnyHashable) -> FormBlockComponent.View? {
        guard let index = self.listItems.rowIndexByTag[tag] else {
            return nil
        }
        return self.blockView(at: index)
    }

    /// The loaded block at this index of the list.
    func blockView(at index: Int) -> FormBlockComponent.View? {
        return (self.coreList.loadedItemView(at: index) as? CoreListComponentItemView)?.componentView as? FormBlockComponent.View
    }

    /// The whole view of the row with this tag, while it is loaded.
    func rowView(tag: AnyHashable) -> UIView? {
        return self.blockView(tag: tag)?.rowView
    }

    /// What a context menu of the row with this tag opens from: its value text (a switch row's subtitle, or its switch),
    /// or the row itself when its title leaves the value no room (the value is not drawn then), so the menu always has
    /// a place to open from.
    func rowValueView(tag: AnyHashable) -> UIView? {
        guard let block = self.blockView(tag: tag) else {
            return nil
        }
        return block.menuAnchorView ?? block.rowView
    }

    /// While a row's menu is open what it opens from is dimmed; a row whose value is not drawn shows no change.
    func setRowHasContextMenu(tag: AnyHashable, _ hasContextMenu: Bool) {
        guard let valueView = self.blockView(tag: tag)?.menuAnchorView else {
            return
        }
        if hasContextMenu {
            valueView.alpha = 0.5
        } else {
            ComponentTransition.easeInOut(duration: 0.3).setAlpha(view: valueView, alpha: 1.0)
        }
    }

    /// Shows or ends a row's highlight. A highlighted row hides the separator under it and the one above it, as ItemList
    /// and `ListSectionComponent` do. Ending the highlight of a row that is not the highlighted one does nothing.
    func setRowHighlighted(index: Int, isHighlighted: Bool, style: FormHighlightStyle = .press, transition: ComponentTransition) {
        guard index >= 0, index < self.listItems.identities.count, case let .row(rowId) = self.listItems.identities[index] else {
            return
        }
        if isHighlighted {
            self.highlightedRowId = rowId
            self.highlightStyle = style
        } else {
            guard self.highlightedRowId == rowId else {
                return
            }
            self.highlightedRowId = nil
        }
        self.syncRowState(transition: transition)
    }

    func scrollToTop() {
        if self.listItems.items.isEmpty {
            return
        }
        self.coreList.applyChanges(scrollTo: CoreListScrollTarget(index: 0, pointOffset: 0.0), transition: self.scrollToTopTransition)
        self.syncRowState(transition: .immediate)
    }

    private func focus(index: Int, scrollTransition: CoreListTransition) {
        guard case let .row(rowId) = self.listItems.identities[index] else {
            return
        }
        let visibleTop = self.insets.top
        let visibleBottom = self.size.height - self.insets.bottom
        var isVisible = false
        if let view = self.coreList.loadedItemView(at: index) {
            let frame = self.coreList.presentedFrame(of: view)
            isVisible = frame.minY >= visibleTop && frame.maxY <= visibleBottom
        }
        if !isVisible {
            // Bottom-aligned, as ItemList's `ensureItemNodeVisible`: the target's top lands at the top inset plus the
            // returned value.
            let visibleHeight = visibleBottom - visibleTop
            self.coreList.applyChanges(scrollTo: CoreListScrollTarget(index: index, pinsRow: false, resolve: { measuredHeight, _ in
                return max(0.0, visibleHeight - measuredHeight)
            }), transition: scrollTransition)
        }

        self.setRowHighlighted(index: index, isHighlighted: true, style: .focus, transition: .immediate)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: { [weak self] in
            guard let self, let index = self.listItems.rowIndexById[rowId] else {
                return
            }
            self.setRowHighlighted(index: index, isHighlighted: false, transition: .easeInOut(duration: 0.3))
        })
    }

    /// Applies the highlight and the separators it hides to every loaded block.
    private func syncRowState(transition: ComponentTransition) {
        var highlightedIndex: Int?
        var hiddenSeparators = Set<Int>()
        if let rowId = self.highlightedRowId, let index = self.listItems.rowIndexById[rowId], let position = self.listItems.positions[index] {
            highlightedIndex = index
            switch position {
            case .top:
                hiddenSeparators.insert(index)
            case .middle:
                hiddenSeparators.insert(index)
                hiddenSeparators.insert(index - 1)
            case .bottom:
                hiddenSeparators.insert(index - 1)
            case .single:
                break
            }
        }
        for (index, view) in self.coreList.loadedItemEntries {
            guard let block = (view as? CoreListComponentItemView)?.componentView as? FormBlockComponent.View else {
                continue
            }
            if index == highlightedIndex {
                block.setHighlightShown(true, style: self.highlightStyle, transition: transition)
            } else if block.isHighlightShown {
                block.setHighlightShown(false, transition: transition)
            }
            let separatorHidden = hiddenSeparators.contains(index)
            if block.isSeparatorHidden != separatorHidden {
                block.setSeparatorHidden(separatorHidden, transition: transition)
            }
        }
    }
}
