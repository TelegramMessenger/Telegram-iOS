import Foundation
import UIKit
import XCTest
import ComponentFlow
import TelegramPresentationData
import LiquidLens
@testable import HorizontalTabsComponent

/// A tab whose content grows after the bar is first laid out: the profile's Gifts tab, which gains the icons of the
/// first gifts once they load, in the `.fit` bar of the profile's shared media (issue #130). The bar and the pill must take
/// the grown width in the update that grows the tab, not in a later one: the reporter saw the pill cover only the word
/// "Gifts" for a few seconds while the icons were already drawn beyond it.
final class HorizontalTabsGrowingTabTests: XCTestCase {
    private static let containerSize = CGSize(width: 370.0, height: 44.0)
    // The glass border around the lens, and ItemComponent's side inset around the content.
    private static let lensInset: CGFloat = 3.0
    private static let tabPadding: CGFloat = 16.0

    private static let titleOnlyWidth: CGFloat = 40.0
    private static let withIconsWidth: CGFloat = 100.0

    func testTheSelectedPillFollowsAGrowingTabInTheSameUpdate() {
        for transition in [ComponentTransition.immediate, .spring(duration: 0.4)] {
            let componentView = ComponentView<Empty>()
            let _ = self.update(componentView, giftsWidth: Self.titleOnlyWidth, tabCount: 2, selectedTab: AnyHashable(0), transition: .immediate)
            let lensView = self.lensView(in: componentView)
            XCTAssertEqual(lensView?.selectionSize?.width ?? 0.0, Self.titleOnlyWidth + Self.tabPadding * 2.0, accuracy: 0.001)

            let size = self.update(componentView, giftsWidth: Self.withIconsWidth, tabCount: 2, selectedTab: AnyHashable(0), transition: transition)
            let grownTabWidth = Self.withIconsWidth + Self.tabPadding * 2.0
            XCTAssertEqual(lensView?.selectionOrigin?.x ?? -1.0, 0.0, accuracy: 0.001)
            XCTAssertEqual(lensView?.selectionSize?.width ?? 0.0, grownTabWidth, accuracy: 0.001)
            XCTAssertEqual(size.width, grownTabWidth + Self.otherTabWidth + Self.lensInset * 2.0, accuracy: 0.001)
            XCTAssertEqual(lensView?.frame.width ?? 0.0, size.width - Self.lensInset * 2.0, accuracy: 0.001)
        }
    }

    func testAPillOnALaterTabMovesWithTheGrowingTabBeforeIt() {
        let componentView = ComponentView<Empty>()
        let _ = self.update(componentView, giftsWidth: Self.titleOnlyWidth, tabCount: 2, selectedTab: AnyHashable(1), transition: .immediate)
        let lensView = self.lensView(in: componentView)
        XCTAssertEqual(lensView?.selectionOrigin?.x ?? -1.0, Self.titleOnlyWidth + Self.tabPadding * 2.0, accuracy: 0.001)

        let _ = self.update(componentView, giftsWidth: Self.withIconsWidth, tabCount: 2, selectedTab: AnyHashable(1), transition: .immediate)
        XCTAssertEqual(lensView?.selectionOrigin?.x ?? -1.0, Self.withIconsWidth + Self.tabPadding * 2.0, accuracy: 0.001)
        XCTAssertEqual(lensView?.selectionSize?.width ?? 0.0, Self.otherTabWidth, accuracy: 0.001)
    }

    /// A lone tab has no pill (#122): the bar alone is its background, so the bar must fit the grown tab.
    func testALoneTabsBarFitsTheGrownTab() {
        let componentView = ComponentView<Empty>()
        let initialSize = self.update(componentView, giftsWidth: Self.titleOnlyWidth, tabCount: 1, selectedTab: nil, transition: .immediate)
        XCTAssertEqual(initialSize.width, Self.titleOnlyWidth + Self.tabPadding * 2.0 + Self.lensInset * 2.0, accuracy: 0.001)

        let size = self.update(componentView, giftsWidth: Self.withIconsWidth, tabCount: 1, selectedTab: nil, transition: .immediate)
        XCTAssertEqual(size.width, Self.withIconsWidth + Self.tabPadding * 2.0 + Self.lensInset * 2.0, accuracy: 0.001)
        XCTAssertEqual(self.lensView(in: componentView)?.frame.width ?? 0.0, size.width - Self.lensInset * 2.0, accuracy: 0.001)
    }

    // MARK: - Helpers

    private static let otherContentWidth: CGFloat = 50.0
    private static var otherTabWidth: CGFloat {
        return otherContentWidth + tabPadding * 2.0
    }

    /// Content of a fixed size, standing in for the Gifts tab's title and icons.
    private final class FixedSizeComponent: Component {
        let size: CGSize

        init(size: CGSize) {
            self.size = size
        }

        static func ==(lhs: FixedSizeComponent, rhs: FixedSizeComponent) -> Bool {
            return lhs.size == rhs.size
        }

        final class View: UIView {
        }

        func makeView() -> View {
            return View()
        }

        func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            return self.size
        }
    }

    private func update(_ componentView: ComponentView<Empty>, giftsWidth: CGFloat, tabCount: Int, selectedTab: AnyHashable?, transition: ComponentTransition) -> CGSize {
        let contentWidths = [giftsWidth, Self.otherContentWidth].prefix(tabCount)
        let tabs = contentWidths.enumerated().map { index, width in
            HorizontalTabsComponent.Tab(
                id: AnyHashable(index),
                content: .custom(AnyComponent(FixedSizeComponent(size: CGSize(width: width, height: 18.0)))),
                badge: nil,
                action: {}
            )
        }
        let size = componentView.update(
            transition: transition,
            component: AnyComponent(HorizontalTabsComponent(
                context: nil,
                theme: defaultDarkPresentationTheme,
                tabs: tabs,
                selectedTab: selectedTab,
                isEditing: false,
                layout: .fit
            )),
            environment: {},
            containerSize: Self.containerSize
        )
        componentView.view?.frame = CGRect(origin: .zero, size: size)
        return size
    }

    private func lensView(in componentView: ComponentView<Empty>) -> LiquidLensView? {
        guard let view = componentView.view else {
            XCTFail("no view")
            return nil
        }
        let lensViews = self.descendants(of: view).compactMap { $0 as? LiquidLensView }
        XCTAssertEqual(lensViews.count, 1)
        return lensViews.first
    }

    private func descendants(of view: UIView) -> [UIView] {
        return view.subviews.flatMap { [$0] + self.descendants(of: $0) }
    }
}
