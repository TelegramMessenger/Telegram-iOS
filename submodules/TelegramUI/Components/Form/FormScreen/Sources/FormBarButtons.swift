import Foundation
import UIKit
import Display
import TelegramPresentationData
import ProgressNavigationButtonNode

/// The bar's left and right buttons, made as `ItemListController` made them: Close and Done are the bar's icons (the
/// `___close` and `___done` titles the bar draws as glass icons), a text is plain or bold, `.activity` is the spinner.
/// Each side keeps its item while its look stays, so the bar does not redraw on every content, and a tap runs the latest
/// content's action. An item the side replaced or dropped runs nothing, though the bar may still show it for a moment.
final class FormBarButtons {
    private struct Look {
        var content: FormBarButton.Content
        var style: FormBarButton.Style
        /// The theme a spinner was made in; nil for other styles, whose items do not take the theme's colours.
        var spinnerTheme: PresentationTheme?

        func isSame(as other: Look) -> Bool {
            return self.content == other.content && self.style == other.style && self.spinnerTheme === other.spinnerTheme
        }
    }

    /// One item's target. A bar item holds its target weakly, so the side keeps it while the item is its own and lets
    /// it go with the item: a replaced or dropped item then has no target, and the bar's tap on it does nothing
    /// (`performActionOnTarget`).
    private final class ItemTarget: NSObject {
        var action: (() -> Void)?

        @objc func pressed() {
            self.action?()
        }
    }

    private struct Side {
        var look: Look?
        var item: UIBarButtonItem?
        var target: ItemTarget?
    }

    private var left = Side()
    private var right = Side()

    func update(left: FormBarButton?, right: FormBarButton?, theme: PresentationTheme, navigationItem: UINavigationItem, animated: Bool) {
        if self.update(side: &self.left, button: left, theme: theme) {
            navigationItem.setLeftBarButton(self.left.item, animated: animated)
        }
        if self.update(side: &self.right, button: right, theme: theme) {
            navigationItem.setRightBarButton(self.right.item, animated: animated)
        }
    }

    /// Gives the side's item the button's action, or makes a new item, with a target of its own, when the look changed;
    /// returns whether the item changed.
    private func update(side: inout Side, button: FormBarButton?, theme: PresentationTheme) -> Bool {
        guard let button else {
            if side.item == nil {
                return false
            }
            side.look = nil
            side.item = nil
            side.target = nil
            return true
        }
        let look = Look(content: button.content, style: button.style, spinnerTheme: button.style == .activity ? theme : nil)
        if let current = side.look, current.isSame(as: look), side.item != nil {
            side.target?.action = button.action
            return false
        }
        let target = ItemTarget()
        target.action = button.action
        side.look = look
        side.item = self.makeItem(look: look, theme: theme, target: target)
        side.target = target
        return true
    }

    private func makeItem(look: Look, theme: PresentationTheme, target: ItemTarget) -> UIBarButtonItem {
        if look.style == .activity, let item = UIBarButtonItem(customDisplayNode: ProgressNavigationButtonNode(color: theme.rootController.navigationBar.controlColor)) {
            return item
        }
        let title: String
        switch look.content {
        case let .text(text):
            title = text
        case .close:
            title = "___close"
        case .done:
            title = "___done"
        }
        return UIBarButtonItem(title: title, style: look.style == .bold ? .done : .plain, target: target, action: #selector(ItemTarget.pressed))
    }
}
