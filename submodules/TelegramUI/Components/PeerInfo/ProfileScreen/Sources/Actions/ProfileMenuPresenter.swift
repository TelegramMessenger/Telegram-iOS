import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ContextUI
import PeerInfoCommon
import ProfileModel

/// Where a menu opens from: a header button (a reference source, as today's buttons), a row taken into the menu (an
/// extracted source, as today's rows), a tab's list row (a node, K §1.3), a preview controller (the grid's long press,
/// K §1.4, and the calendar's and Groups in Common's previews), or the bar's key (its capsule, K §3.2).
enum ProfileMenuAnchor {
    case button(UIView)
    case row(ContextExtractedContentContainingView)
    case extractedNode(ContextExtractedContentContainingNode)
    case preview(controller: ViewController, sourceView: UIView, sourceRect: CGRect?, passthroughTouches: Bool)
    case barButton(UIView)
}

/// Which overlay a menu goes into (K §10.4): today's list-row menu uses the window's, the rest the controller's.
enum ProfileMenuOverlay {
    case controller
    case window
}

/// Today's `MessageContextExtractedContentSource`, copied: a tab's list row is taken into its menu.
final class ProfileNodeExtractedContentSource: ContextExtractedContentSource {
    let keepInPlace: Bool = false
    let ignoreContentTouches: Bool = true
    let blurBackground: Bool = true

    private let sourceNode: ContextExtractedContentContainingNode

    init(sourceNode: ContextExtractedContentContainingNode) {
        self.sourceNode = sourceNode
    }

    func takeView() -> ContextControllerTakeViewInfo? {
        return ContextControllerTakeViewInfo(containingItem: .node(self.sourceNode), contentAreaInScreenSpace: mainWindowScreenBounds)
    }

    func putBack() -> ContextControllerPutBackViewInfo? {
        return ContextControllerPutBackViewInfo(contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}

/// Today's `ContextControllerContentSourceImpl`, copied: a preview controller (a gallery, a chat) as the menu's content.
/// Its source is a view (a node's, or the round avatar's), as ContextUI takes it.
final class ProfilePreviewContentSource: ContextControllerContentSource {
    let controller: ViewController
    weak var sourceView: UIView?
    let sourceRect: CGRect
    let navigationController: NavigationController? = nil
    let passthroughTouches: Bool

    init(controller: ViewController, sourceView: UIView?, sourceRect: CGRect = CGRect(), passthroughTouches: Bool = false) {
        self.controller = controller
        self.sourceView = sourceView
        self.sourceRect = sourceRect
        self.passthroughTouches = passthroughTouches
    }

    func transitionInfo() -> ContextControllerTakeControllerInfo? {
        let sourceRect = self.sourceRect
        return ContextControllerTakeControllerInfo(contentAreaInScreenSpace: CGRect(origin: CGPoint(), size: CGSize(width: 10.0, height: 10.0)), sourceNode: { [weak sourceView] in
            if let sourceView {
                return (sourceView, sourceRect.isEmpty ? sourceView.bounds : sourceRect)
            } else {
                return nil
            }
        })
    }

    func animatedIn() {
        self.controller.didAppearInContextPreview()
    }
}

/// Today's `PeerInfoContextExtractedContentSource`, for a view: the row is taken into the menu whole.
final class ProfileRowExtractedContentSource: ContextExtractedContentSource {
    var keepInPlace: Bool = false
    let ignoreContentTouches: Bool = true
    let blurBackground: Bool = true
    let actionsHorizontalAlignment: ContextActionsHorizontalAlignment = .right

    private let sourceView: ContextExtractedContentContainingView

    init(sourceView: ContextExtractedContentContainingView) {
        self.sourceView = sourceView
    }

    func takeView() -> ContextControllerTakeViewInfo? {
        return ContextControllerTakeViewInfo(containingItem: .view(self.sourceView), contentAreaInScreenSpace: mainWindowScreenBounds)
    }

    func putBack() -> ContextControllerPutBackViewInfo? {
        return ContextControllerPutBackViewInfo(contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}

/// The one menu system (spec §3): every button's and row's menu is a `[ProfileMenuEntry]` from `ProfileModel`, shown as a
/// `ContextController` whose items perform their actions through the router.
final class ProfileMenuPresenter {
    private let environment: ProfileActionEnvironment
    private let router: ProfileActionRouter

    init(environment: ProfileActionEnvironment, router: ProfileActionRouter) {
        self.environment = environment
        self.router = router
    }

    private var peerName: String {
        return self.environment.userPeer?.compactDisplayTitle ?? ""
    }

    /// `controller` is the menu a submenu's items are pushed into: an info item's link closes it, as today's does.
    func contextItems(_ entries: [ProfileMenuEntry], controller: ContextControllerProtocol? = nil) -> [ContextMenuItem] {
        let strings = self.environment.presentationData.strings
        let peerName = self.peerName
        var result: [ContextMenuItem] = []
        for entry in entries {
            switch entry {
            case .separator:
                result.append(.separator)
            case let .item(item):
                let appearance = profileMenuItemAppearance(item, strings: strings, peerName: peerName)
                let textColor: ContextMenuActionItemTextColor = item.isDestructive ? .destructive : .primary
                if item.kind == .back {
                    result.append(.action(ContextMenuActionItem(text: appearance.text, icon: appearance.icon, iconPosition: .left, action: { c, _ in
                        c?.popItems()
                    })))
                } else if let submenu = item.submenu {
                    let replacesMenu = item.replacesMenu
                    result.append(.action(ContextMenuActionItem(text: appearance.text, textColor: textColor, icon: appearance.icon, iconPosition: appearance.iconPosition, action: { [weak self] c, _ in
                        guard let self else {
                            return
                        }
                        let items = ContextController.Items(content: .list(self.contextItems(submenu, controller: c)))
                        if replacesMenu {
                            // Today's message Delete: the options replace the menu, with no Back.
                            c?.setItems(.single(items), minHeight: nil, animated: true)
                        } else {
                            c?.pushItems(items: .single(items))
                        }
                    })))
                } else {
                    switch appearance.style {
                    case .title:
                        result.append(.action(ContextMenuActionItem(text: appearance.text, textLayout: .multiline, textFont: .small, icon: appearance.icon, action: nil as ((ContextControllerProtocol?, @escaping (ContextMenuActionResult) -> Void) -> Void)?)))
                    case .info:
                        let linkAction = item.action
                        result.append(.action(ContextMenuActionItem(text: appearance.text, textLayout: .multiline, textFont: .small, parseMarkdown: true, icon: appearance.icon, textLinkAction: { [weak self, weak controller] in
                            controller?.dismiss(completion: nil)
                            guard let self, let linkAction else {
                                return
                            }
                            self.router.perform(linkAction, source: .none)
                        }, action: nil as ((ContextControllerProtocol?, @escaping (ContextMenuActionResult) -> Void) -> Void)?)))
                    case .smallAction:
                        // Today's topic exceptions item: the menu closes the default way, then it acts.
                        let action = item.action
                        result.append(.action(ContextMenuActionItem(text: appearance.text, textLayout: .multiline, textFont: .small, parseMarkdown: true, icon: appearance.icon, action: { [weak self] _, f in
                            f(.default)
                            guard let self, let action else {
                                return
                            }
                            self.router.perform(action, source: .none)
                        })))
                    case .action:
                        if !item.isEnabled {
                            // Today's disabled item (Zoom at its limit): disabled text, no action, the icon at 0.4.
                            let icon = appearance.icon
                            result.append(.action(ContextMenuActionItem(text: appearance.text, textColor: .disabled, icon: { theme in
                                return icon(theme).flatMap { ProfileMenuPresenter.dimmed($0) }
                            }, iconPosition: appearance.iconPosition, action: nil as ((ContextControllerProtocol?, @escaping (ContextMenuActionResult) -> Void) -> Void)?)))
                            continue
                        }
                        let action = item.action
                        let dismissesWithoutContent = appearance.dismissesWithoutContent
                        let actsAfterDismissal = appearance.actsAfterDismissal
                        let keepsMenuOpen = item.keepsMenuOpen
                        var longPress: ((ContextControllerProtocol?, @escaping (ContextMenuActionResult) -> Void) -> Void)?
                        if let longPressAction = item.longPressAction {
                            longPress = { [weak self] c, _ in
                                self?.router.perform(longPressAction, source: .menu(c))
                            }
                        }
                        result.append(.action(ContextMenuActionItem(text: appearance.text, textColor: textColor, icon: appearance.icon, iconPosition: appearance.iconPosition, action: { [weak self] c, f in
                            if actsAfterDismissal {
                                c?.dismiss(completion: { [weak self] in
                                    guard let self, let action else {
                                        return
                                    }
                                    self.router.perform(action, source: .none)
                                })
                                return
                            }
                            // A stay-open item acts in place; the menu's entries signal redraws it.
                            if !keepsMenuOpen {
                                f(dismissesWithoutContent ? .dismissWithoutContent : .default)
                            }
                            guard let self, let action else {
                                return
                            }
                            self.router.perform(action, source: .menu(c))
                        }, longPressAction: longPress)))
                    }
                }
            }
        }
        return result
    }

    /// Today's tip above a menu (`PeerInfoScreenOpenPhone`: the anonymous number's, whose link opens its collectible).
    private func contextTip(_ tip: ProfileMenuTip) -> ContextController.Tip {
        switch tip {
        case .anonymousNumber:
            return .animatedEmoji(text: self.environment.presentationData.strings.UserInfo_AnonymousNumberInfo, arguments: nil, file: nil, action: { [weak self] in
                self?.router.perform(.openPhoneCollectible, source: .none)
            })
        }
    }

    /// Today's 0.4 alpha on a disabled item's icon.
    private static func dimmed(_ image: UIImage) -> UIImage? {
        return generateImage(image.size, contextGenerator: { size, context in
            context.clear(CGRect(origin: CGPoint(), size: size))
            if let cgImage = image.cgImage {
                context.setAlpha(0.4)
                context.draw(cgImage, in: CGRect(origin: CGPoint(), size: size))
            }
        }, scale: image.scale)
    }

    /// Opens `entries` from `anchor`. `dismissed` runs when the menu goes away, however it closes.
    func present(_ entries: [ProfileMenuEntry], tip: ProfileMenuTip? = nil, anchor: ProfileMenuAnchor, gesture: ContextGesture?, dismissed: @escaping () -> Void) {
        guard !entries.isEmpty else {
            dismissed()
            return
        }
        self.present(.single(entries), tip: tip, anchor: anchor, gesture: gesture, overlay: .controller, passthroughTouchEvent: nil, dismissed: dismissed)
    }

    /// The general form: the entries are a signal, so a stay-open item's change redraws the menu, and the menu goes into
    /// `overlay`. Returns the menu, for a caller that dismisses it later (a bar menu, on the pane's scroll).
    @discardableResult
    func present(_ entries: Signal<[ProfileMenuEntry], NoError>, tip: ProfileMenuTip?, anchor: ProfileMenuAnchor, gesture: ContextGesture?, overlay: ProfileMenuOverlay, passthroughTouchEvent: ((UIView, CGPoint) -> ContextControllerHandledTouchEvent)?, dismissed: @escaping () -> Void) -> ContextControllerProtocol? {
        guard let controller = self.environment.controller else {
            dismissed()
            return nil
        }
        controller.view.endEditing(true)
        let source: ContextContentSource
        switch anchor {
        case let .button(view):
            source = .reference(HeaderContextReferenceContentSource(controller: controller, sourceView: view))
        case let .row(view):
            source = .extracted(ProfileRowExtractedContentSource(sourceView: view))
        case let .extractedNode(node):
            source = .extracted(ProfileNodeExtractedContentSource(sourceNode: node))
        case let .preview(previewController, sourceView, sourceRect, passthroughTouches):
            source = .controller(ProfilePreviewContentSource(controller: previewController, sourceView: sourceView, sourceRect: sourceRect ?? CGRect(), passthroughTouches: passthroughTouches))
        case let .barButton(view):
            // The bar's capsule, so the menu grows out of it (today's `navigationMenuSourceView`).
            let sourceView = controller.navigationBar?.navigationButtonContextContainer(sourceView: view) ?? view
            source = .reference(HeaderContextReferenceContentSource(controller: controller, sourceView: sourceView))
        }
        let contextTip = tip.flatMap { self.contextTip($0) }
        let items = entries
        |> map { [weak self] entries -> ContextController.Items in
            return ContextController.Items(content: .list(self?.contextItems(entries) ?? []), tip: contextTip)
        }
        let contextController = makeContextController(presentationData: self.environment.presentationData, source: source, items: items, gesture: gesture)
        if let passthroughTouchEvent {
            contextController.passthroughTouchEvent = passthroughTouchEvent
        }
        contextController.dismissed = {
            dismissed()
        }
        switch overlay {
        case .controller:
            controller.presentInGlobalOverlay(contextController)
        case .window:
            controller.window?.presentInGlobalOverlay(contextController)
        }
        return contextController
    }
}
