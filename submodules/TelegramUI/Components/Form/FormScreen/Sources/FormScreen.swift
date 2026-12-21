import Foundation
import UIKit
import Display
import ComponentFlow
import SwiftSignalKit
import AccountContext
import TelegramPresentationData
import ViewControllerComponent

/// The ComponentFlow form screen, which settings-style screens are built on (the replacement for `ItemListController`).
/// A screen hands it a signal of `FormScreenContent`, built from its state the way it built ItemList entries, and keeps
/// its own data handling; the form screen draws the sections with one set of row kinds.
open class FormScreen: ViewControllerComponentContainer, KeyShortcutResponder {
    /// Called on every appearance; true the first time.
    public var didAppear: ((Bool) -> Void)?
    /// Called on every disappearance, with whether it animated.
    public var didDisappear: ((Bool) -> Void)?

    private let focusTag: AnyHashable?
    private var content: FormScreenContent?
    private let barButtons = FormBarButtons()
    private var contentDisposable: Disposable?
    private var isFirstAppearance = true

    private let _ready = Promise<Bool>()
    private var didSetReady = false
    override open var ready: Promise<Bool> {
        return self._ready
    }

    /// `focusTag` names a row to scroll into view and flash once it exists, as ItemList's `focusOnItemTag`.
    public convenience init(context: AccountContext, content: Signal<FormScreenContent, NoError>, focusTag: AnyHashable? = nil) {
        self.init(sharedContext: context.sharedContext, content: content, focusTag: focusTag)
    }

    /// For a screen that has no account, such as Crash Logs, which opens from the login screen too.
    public init(sharedContext: SharedAccountContext, content: Signal<FormScreenContent, NoError>, focusTag: AnyHashable? = nil) {
        self.focusTag = focusTag

        super.init(component: FormScreenComponent(content: nil, focusTag: focusTag), navigationBarAppearance: .default, updatedPresentationData: (sharedContext.currentPresentationData.with { $0 }, sharedContext.presentationData))

        // What the container's account init sets: the glass bar in a modal presentation.
        self._hasGlassStyle = true

        // The container builds its bar without `navigationBarPresentationData(for:proposed:)` and calls it only on a
        // later presentation-data update, so the bar's edge colour is applied here once.
        let presentationData = sharedContext.currentPresentationData.with { $0 }
        self.navigationBar?.updatePresentationData(self.navigationBarPresentationData(for: presentationData, proposed: NavigationBarPresentationData(presentationData: presentationData, hideBackground: false, hideBadge: false)), transition: .immediate)

        self.scrollToTop = { [weak self] in
            self?.componentView?.listView.scrollToTop()
        }

        self.contentDisposable = (content
        |> deliverOnMainQueue).startStrict(next: { [weak self] content in
            self?.apply(content: content)
        })
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.contentDisposable?.dispose()
    }

    /// The bar follows the content's theme, which a screen may pick apart from the app's, as `ItemListController`'s did.
    /// The container calls this on each of the app's presentation-data updates, just after it gives the status bar the
    /// app's style, so the content's style is put back here.
    override open func navigationBarPresentationData(for presentationData: PresentationData, proposed: NavigationBarPresentationData) -> NavigationBarPresentationData {
        if let content = self.content {
            self.statusBar.statusBarStyle = content.presentationData.theme.rootController.statusBarStyle.style
        }
        return self.formNavigationBarPresentationData(self.content?.presentationData ?? presentationData)
    }

    /// The page's colour under the bar's edge, as `ItemListController`.
    private func formNavigationBarPresentationData(_ presentationData: PresentationData) -> NavigationBarPresentationData {
        return NavigationBarPresentationData(presentationData: presentationData, hideBackground: false, hideBadge: false, edgeEffectColor: presentationData.theme.list.blocksBackgroundColor)
    }

    override open func displayNodeDidLoad() {
        super.displayNodeDidLoad()

        if let content = self.content {
            self.updateComponent(component: AnyComponent(FormScreenComponent(content: content, focusTag: self.focusTag)), transition: .immediate)
        }
    }

    override open func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        let isFirstAppearance = self.isFirstAppearance
        self.isFirstAppearance = false
        self.didAppear?(isFirstAppearance)
    }

    override open func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)

        self.didDisappear?(animated)
    }

    /// A hardware keyboard's Escape goes back, as `ItemListController`'s did.
    open var keyShortcuts: [KeyShortcut] {
        return formKeyShortcuts(isTabRoot: { [weak self] in
            return self?.navigationController?.topViewController is TabBarController
        }, back: { [weak self] in
            _ = self?.navigationBar?.executeBack()
        })
    }

    /// The whole row with this tag, for a menu that opens over the row.
    public func rowView(tag: AnyHashable) -> UIView? {
        return self.componentView?.listView.rowView(tag: tag)
    }

    /// What a menu of the row with this tag opens from: a disclosure's value text, a switch row's subtitle or, without
    /// one, its switch; the whole row when there is none of these (a value not drawn, or another kind).
    public func rowValueView(tag: AnyHashable) -> UIView? {
        return self.componentView?.listView.rowValueView(tag: tag)
    }

    /// Dims what the row's menu opens from (see `rowValueView(tag:)`) while the menu is open.
    public func setRowHasContextMenu(tag: AnyHashable, _ hasContextMenu: Bool) {
        self.componentView?.listView.setRowHasContextMenu(tag: tag, hasContextMenu)
    }

    private var componentView: FormScreenComponent.View? {
        guard self.isNodeLoaded else {
            return nil
        }
        return self.node.hostView.componentView as? FormScreenComponent.View
    }

    private func apply(content: FormScreenContent) {
        let previous = self.content
        self.content = content

        if self.title != content.title {
            self.title = content.title
        }
        if previous?.backTitle != content.backTitle {
            if let backTitle = content.backTitle {
                self.navigationItem.backBarButtonItem = UIBarButtonItem(title: backTitle, style: .plain, target: nil, action: nil)
            } else if previous != nil {
                self.navigationItem.backBarButtonItem = nil
            }
        }
        // As `ItemListController`: any change of the content's presentation data (its theme, or its strings, which the
        // bar's back button reads) updates the bar, and the status bar takes the content's theme.
        if previous == nil || previous?.presentationData != content.presentationData {
            self.navigationBar?.updatePresentationData(self.formNavigationBarPresentationData(content.presentationData), transition: .immediate)
            self.statusBar.updateStatusBarStyle(content.presentationData.theme.rootController.statusBarStyle.style, animated: previous != nil)
        }
        self.barButtons.update(left: content.leftButton, right: content.rightButton, theme: content.presentationData.theme, navigationItem: self.navigationItem, animated: previous != nil)

        if self.isNodeLoaded {
            var appearanceChanged = false
            if let previous {
                appearanceChanged = previous.presentationData.theme !== content.presentationData.theme || previous.presentationData.listsFontSize != content.presentationData.listsFontSize
            }
            let transition = formContentTransition(isFirstContent: previous == nil, animateChanges: content.animateChanges, appearanceChanged: appearanceChanged)
            self.updateComponent(component: AnyComponent(FormScreenComponent(content: content, focusTag: self.focusTag)), transition: transition)
        }

        if !self.didSetReady {
            self.didSetReady = true
            self._ready.set(.single(true))
        }
    }
}

/// Escape goes back unless the form is a tab's root, as `ItemListController.keyShortcuts`. A form pushed from the
/// Settings tab has no other Escape: the tab's root offers none (the chat list's closes whatever covers it).
func formKeyShortcuts(isTabRoot: @escaping () -> Bool, back: @escaping () -> Void) -> [KeyShortcut] {
    return [KeyShortcut(input: UIKeyCommand.inputEscape, modifiers: [], action: {
        if !isTabRoot() {
            back()
        }
    })]
}
