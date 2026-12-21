import Foundation
import UIKit
import Display
import ComponentFlow
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import ViewControllerComponent
import AccountContext
import MultilineTextComponent
import BundleIconComponent
import ButtonComponent
import ResizableSheetComponent
import GlassBarButtonComponent
import GiftItemComponent

/// The gifts under the market's filters that are not on sale, a page at a time: first the ones that take offers,
/// then the rest.
final class GiftUnlistedGiftsLoader {
    private let context: AccountContext
    private let giftIds: [Int64]
    private let attributes: [ResaleGiftsContext.Attribute]

    private(set) var offerable: [StarGift.UniqueGift] = []
    private(set) var other: [StarGift.UniqueGift] = []
    private var offerableNextOffset: String? = ""
    private var otherNextOffset: String? = ""
    private var isLoading = false
    private let disposable = MetaDisposable()

    var updated: (() -> Void)?

    init(context: AccountContext, giftIds: [Int64], attributes: [ResaleGiftsContext.Attribute]) {
        self.context = context
        self.giftIds = giftIds
        self.attributes = attributes
        self.loadMore()
    }

    deinit {
        self.disposable.dispose()
    }

    var isEmpty: Bool {
        return self.offerable.isEmpty && self.other.isEmpty
    }

    var canLoadMore: Bool {
        return self.offerableNextOffset != nil || self.otherNextOffset != nil
    }

    func loadMore() {
        guard !self.isLoading else {
            return
        }
        let offerable: Bool
        let offset: String
        if let offerableNextOffset = self.offerableNextOffset {
            offerable = true
            offset = offerableNextOffset
        } else if let otherNextOffset = self.otherNextOffset {
            offerable = false
            offset = otherNextOffset
        } else {
            return
        }
        self.isLoading = true
        self.disposable.set((self.context.engine.payments.getUnlistedStarGifts(giftIds: self.giftIds, attributes: self.attributes, offerable: offerable, offset: offset, limit: 60)
        |> deliverOnMainQueue).startStrict(next: { [weak self] page in
            guard let self else {
                return
            }
            self.isLoading = false
            // A failed page ends its section rather than retrying in a loop.
            let nextOffset = page?.nextOffset.flatMap { $0.isEmpty ? nil : $0 }
            let gifts = page?.gifts ?? []
            if offerable {
                self.offerable.append(contentsOf: gifts)
                self.offerableNextOffset = gifts.isEmpty ? nil : nextOffset
            } else {
                self.other.append(contentsOf: gifts)
                self.otherNextOffset = gifts.isEmpty ? nil : nextOffset
            }
            self.updated?()
        }))
    }
}

private final class GiftUnlistedSheetContent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let loader: GiftUnlistedGiftsLoader
    let boundsUpdated: ActionSlot<ResizableSheetComponentEnvironment.BoundsUpdate>
    let openGift: (StarGift.UniqueGift, [StarGift.UniqueGift]) -> Void

    init(context: AccountContext, loader: GiftUnlistedGiftsLoader, boundsUpdated: ActionSlot<ResizableSheetComponentEnvironment.BoundsUpdate>, openGift: @escaping (StarGift.UniqueGift, [StarGift.UniqueGift]) -> Void) {
        self.context = context
        self.loader = loader
        self.boundsUpdated = boundsUpdated
        self.openGift = openGift
    }

    static func ==(lhs: GiftUnlistedSheetContent, rhs: GiftUnlistedSheetContent) -> Bool {
        return lhs.context === rhs.context && lhs.loader === rhs.loader
    }

    private struct Item {
        let gift: StarGift.UniqueGift
        let frame: CGRect
        let section: Int
    }

    final class View: UIView {
        private let offerableTitle = ComponentView<Empty>()
        private let otherTitle = ComponentView<Empty>()
        private var itemViews: [AnyHashable: ComponentView<Empty>] = [:]

        private var component: GiftUnlistedSheetContent?
        private var environment: EnvironmentType?
        private weak var state: EmptyComponentState?
        private var currentBounds: CGRect?
        private var items: [Item] = []
        private var contentHeight: CGFloat = 0.0

        func updateItems(transition: ComponentTransition) {
            guard let component = self.component, let environment = self.environment else {
                return
            }
            let bounds = self.currentBounds ?? CGRect(origin: .zero, size: CGSize(width: self.bounds.width, height: 1000.0))
            let visibleBounds = bounds.insetBy(dx: 0.0, dy: -200.0)

            var validIds = Set<AnyHashable>()
            for item in self.items {
                guard item.frame.intersects(visibleBounds) else {
                    continue
                }
                let id = AnyHashable(item.gift.id)
                validIds.insert(id)

                let itemView: ComponentView<Empty>
                if let current = self.itemViews[id] {
                    itemView = current
                } else {
                    itemView = ComponentView()
                    self.itemViews[id] = itemView
                }

                var ribbonColor: GiftItemComponent.Ribbon.Color = .blue
                for attribute in item.gift.attributes {
                    if case let .backdrop(_, _, innerColor, outerColor, _, _, _) = attribute {
                        ribbonColor = .custom(outerColor, innerColor)
                        break
                    }
                }
                let gift = item.gift
                let sectionGifts = item.section == 0 ? component.loader.offerable : component.loader.other
                let _ = itemView.update(
                    transition: .immediate,
                    component: AnyComponent(GiftItemComponent(
                        context: component.context,
                        theme: environment.theme,
                        strings: environment.strings,
                        peer: nil,
                        subject: .uniqueGift(gift: gift, price: nil),
                        ribbon: GiftItemComponent.Ribbon(text: "#\(gift.number)", font: .monospaced, color: ribbonColor),
                        mode: .grid,
                        action: { [weak self] in
                            self?.component?.openGift(gift, sectionGifts)
                        }
                    )),
                    environment: {},
                    containerSize: item.frame.size
                )
                if let view = itemView.view {
                    if view.superview == nil {
                        self.addSubview(view)
                    }
                    view.frame = item.frame
                }
            }
            for (id, itemView) in self.itemViews where !validIds.contains(id) {
                itemView.view?.removeFromSuperview()
                self.itemViews.removeValue(forKey: id)
            }

            if bounds.maxY > self.contentHeight - 400.0, component.loader.canLoadMore {
                component.loader.loadMore()
            }
        }

        func update(component: GiftUnlistedSheetContent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            let environment = environment[EnvironmentType.self].value
            if self.component == nil {
                component.boundsUpdated.connect { [weak self] update in
                    guard let self else {
                        return
                    }
                    self.currentBounds = update.bounds
                    self.updateItems(transition: .immediate)
                }
                component.loader.updated = { [weak state] in
                    state?.updated(transition: .immediate)
                }
            }
            self.component = component
            self.environment = environment
            self.state = state
            let theme = environment.theme

            let sideInset: CGFloat = 16.0 + environment.safeInsets.left
            let spacing: CGFloat = 10.0
            let itemWidth = floorToScreenPixels((availableSize.width - sideInset * 2.0 - spacing * 2.0) / 3.0)
            let itemSize = CGSize(width: itemWidth, height: itemWidth)

            var contentHeight: CGFloat = 76.0
            var items: [Item] = []

            func layoutSection(index: Int, title: ComponentView<Empty>, text: String, gifts: [StarGift.UniqueGift]) {
                guard !gifts.isEmpty else {
                    title.view?.removeFromSuperview()
                    return
                }
                let titleSize = title.update(
                    transition: .immediate,
                    component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: text.uppercased(), font: Font.regular(13.0), textColor: theme.list.freeTextColor)))),
                    environment: {},
                    containerSize: CGSize(width: availableSize.width - sideInset * 2.0 - 32.0, height: 100.0)
                )
                if let view = title.view {
                    if view.superview == nil {
                        self.addSubview(view)
                    }
                    view.frame = CGRect(origin: CGPoint(x: sideInset + 16.0, y: contentHeight), size: titleSize)
                }
                contentHeight += titleSize.height + 10.0
                for (i, gift) in gifts.enumerated() {
                    let column = i % 3
                    let row = i / 3
                    let frame = CGRect(origin: CGPoint(x: sideInset + CGFloat(column) * (itemSize.width + spacing), y: contentHeight + CGFloat(row) * (itemSize.height + spacing)), size: itemSize)
                    items.append(Item(gift: gift, frame: frame, section: index))
                }
                let rows = (gifts.count + 2) / 3
                contentHeight += CGFloat(rows) * itemSize.height + CGFloat(max(0, rows - 1)) * spacing + 24.0
            }
            layoutSection(index: 0, title: self.offerableTitle, text: environment.strings.Gift_Store_Unlisted_Offerable, gifts: component.loader.offerable)
            layoutSection(index: 1, title: self.otherTitle, text: environment.strings.Gift_Store_Unlisted_NotOfferable, gifts: component.loader.other)

            self.items = items
            contentHeight += 52.0 + 30.0 + max(environment.safeInsets.bottom, 16.0)
            self.contentHeight = contentHeight

            self.updateItems(transition: transition)

            return CGSize(width: availableSize.width, height: contentHeight)
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

private final class GiftUnlistedSheetContainerComponent: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let count: Int32
    let loader: GiftUnlistedGiftsLoader
    let openGift: (StarGift.UniqueGift, [StarGift.UniqueGift]) -> Void

    init(context: AccountContext, count: Int32, loader: GiftUnlistedGiftsLoader, openGift: @escaping (StarGift.UniqueGift, [StarGift.UniqueGift]) -> Void) {
        self.context = context
        self.count = count
        self.loader = loader
        self.openGift = openGift
    }

    static func ==(lhs: GiftUnlistedSheetContainerComponent, rhs: GiftUnlistedSheetContainerComponent) -> Bool {
        return lhs.context === rhs.context && lhs.count == rhs.count && lhs.loader === rhs.loader
    }

    static var body: Body {
        let sheet = Child(ResizableSheetComponent<EnvironmentType>.self)
        let animateOut = StoredActionSlot(Action<Void>.self)
        let boundsUpdated = ActionSlot<ResizableSheetComponentEnvironment.BoundsUpdate>()

        return { context in
            let component = context.component
            let environment = context.environment[EnvironmentType.self]
            let controller = environment.controller
            let theme = environment.theme

            let dismiss: (Bool) -> Void = { animated in
                if animated {
                    animateOut.invoke(Action { _ in
                        controller()?.dismiss(completion: nil)
                    })
                } else {
                    controller()?.dismiss(completion: nil)
                }
            }

            let titleText = NSMutableAttributedString(string: environment.strings.Gift_Store_Unlisted_Title, font: Font.semibold(17.0), textColor: theme.actionSheet.primaryTextColor)
            titleText.append(NSAttributedString(string: "\n" + environment.strings.Gift_Store_Unlisted_Gifts(component.count), font: Font.regular(13.0), textColor: theme.actionSheet.secondaryTextColor))

            let sheet = sheet.update(
                component: ResizableSheetComponent<EnvironmentType>(
                    content: AnyComponent<EnvironmentType>(GiftUnlistedSheetContent(
                        context: component.context,
                        loader: component.loader,
                        boundsUpdated: boundsUpdated,
                        openGift: component.openGift
                    )),
                    titleItem: AnyComponent(
                        MultilineTextComponent(text: .plain(titleText), horizontalAlignment: .center, maximumNumberOfLines: 2)
                    ),
                    leftItem: AnyComponent(
                        GlassBarButtonComponent(
                            size: CGSize(width: 44.0, height: 44.0),
                            backgroundColor: nil,
                            isDark: theme.overallDarkAppearance,
                            state: .glass,
                            component: AnyComponentWithIdentity(id: "close", component: AnyComponent(
                                BundleIconComponent(name: "Navigation/Close", tintColor: theme.chat.inputPanel.panelControlColor)
                            )),
                            action: { _ in
                                dismiss(true)
                            }
                        )
                    ),
                    rightItem: nil,
                    bottomItem: AnyComponent(
                        ButtonComponent(
                            background: ButtonComponent.Background(
                                style: .glass,
                                color: theme.list.itemCheckColors.fillColor,
                                foreground: theme.list.itemCheckColors.foregroundColor,
                                pressedColor: theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.9)
                            ),
                            content: AnyComponentWithIdentity(id: AnyHashable(0), component: AnyComponent(
                                Text(text: environment.strings.Common_OK, font: Font.semibold(17.0), color: theme.list.itemCheckColors.foregroundColor)
                            )),
                            action: {
                                dismiss(true)
                            }
                        )
                    ),
                    backgroundColor: .color(theme.list.modalBlocksBackgroundColor),
                    isFullscreen: false,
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
                        },
                        boundsUpdated: boundsUpdated
                    )
                },
                availableSize: context.availableSize,
                transition: context.transition
            )
            context.add(sheet
                .position(CGPoint(x: context.availableSize.width / 2.0, y: context.availableSize.height / 2.0))
            )
            return context.availableSize
        }
    }
}

/// "Not for Sale": the gifts under the market's filters that are off the market, those that take offers first.
/// Tapping one opens it, where an offer can be made.
final class GiftUnlistedSheetScreen: ViewControllerComponentContainer {
    /// `loader` has its first gifts already: the sheet opens on them.
    init(context: AccountContext, count: Int32, loader: GiftUnlistedGiftsLoader, openGift: @escaping (StarGift.UniqueGift, [StarGift.UniqueGift]) -> Void) {
        super.init(
            context: context,
            component: GiftUnlistedSheetContainerComponent(
                context: context,
                count: count,
                loader: loader,
                openGift: openGift
            ),
            navigationBarAppearance: .none,
            statusBarStyle: .ignore,
            theme: .default
        )
        self.navigationPresentation = .flatModal
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
