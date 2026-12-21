import XCTest
import UIKit
import Display
import ComponentFlow
@testable import ButtonComponent

// A title in one of two buttons side by side, whose fixed width a localized title can overflow (#376: "Купить рекламу"
// in the Monetization tab's Stars balance, 132 pt of title space on a 390 pt wide iPhone).
final class ButtonTextContentFittingTests: XCTestCase {
    private func lineWidth(_ text: String, fontSize: CGFloat) -> CGFloat {
        return ButtonTextContentComponent.titleLineWidth(text: text, fontSize: fontSize)
    }

    func testTitleThatFitsKeepsItsSizeOnOneLine() {
        let layout = ButtonTextContentComponent.fittingTitleLayout(text: "Withdraw", fontSize: 17.0, minimumFontSize: 13.0, width: 132.0)
        XCTAssertEqual(layout.fontSize, 17.0)
        XCTAssertEqual(layout.maximumNumberOfLines, 1)
    }

    func testRussianBuyAdsShrinksToFitOnOneLine() {
        let text = "Купить рекламу"
        let width: CGFloat = 132.0
        XCTAssertGreaterThanOrEqual(self.lineWidth(text, fontSize: 17.0), width, "the reported overflow: it does not fit at 17 pt")

        let layout = ButtonTextContentComponent.fittingTitleLayout(text: text, fontSize: 17.0, minimumFontSize: 13.0, width: width)
        XCTAssertEqual(layout.maximumNumberOfLines, 1)
        XCTAssertLessThan(layout.fontSize, 17.0)
        XCTAssertGreaterThanOrEqual(layout.fontSize, 13.0)
        XCTAssertLessThan(self.lineWidth(text, fontSize: layout.fontSize), width)
        // The largest size that fits, in half-point steps.
        XCTAssertGreaterThanOrEqual(self.lineWidth(text, fontSize: layout.fontSize + 0.5), width)
    }

    func testTitleTooLongForTheMinimumWrapsToTwoLinesAtTheMinimum() {
        let text = "Купить рекламу"
        let width: CGFloat = 80.0
        XCTAssertGreaterThanOrEqual(self.lineWidth(text, fontSize: 13.0), width)

        let layout = ButtonTextContentComponent.fittingTitleLayout(text: text, fontSize: 17.0, minimumFontSize: 13.0, width: width)
        XCTAssertEqual(layout.fontSize, 13.0)
        XCTAssertEqual(layout.maximumNumberOfLines, 2)
    }

    // The title as the buttons lay it out: alone, after an icon (the bot revenue screen's HStack, which hands the title
    // the width the icon leaves) and over a cooldown countdown (a VStack). Each fits its width, on one line where it can.
    private func fittedTitle(_ text: String) -> AnyComponent<Empty> {
        return AnyComponent(ButtonTextContentComponent(text: text, badge: 0, textColor: .white, badgeBackground: .white, badgeForeground: .blue, minimumFontSize: 13.0))
    }

    private func size(of component: AnyComponent<Empty>, width: CGFloat) -> CGSize {
        let view = ComponentView<Empty>()
        return view.update(transition: .immediate, component: component, environment: {}, containerSize: CGSize(width: width, height: 52.0))
    }

    private var oneLineHeight: CGFloat {
        return ceil(Font.semibold(17.0).lineHeight) + 1.0
    }

    func testFittedTitleViewIsOneLineWithinTheWidth() {
        let size = self.size(of: self.fittedTitle("Купить рекламу"), width: 132.0)
        XCTAssertLessThanOrEqual(size.width, 132.0)
        XCTAssertLessThanOrEqual(size.height, self.oneLineHeight)
    }

    func testFittedTitleAfterAnIconFitsTheRemainingWidth() {
        let icon = UIGraphicsImageRenderer(size: CGSize(width: 24.0, height: 24.0)).image { _ in }
        let size = self.size(of: AnyComponent(HStack([
            AnyComponentWithIdentity(id: "icon", component: AnyComponent(Image(image: icon, size: icon.size))),
            AnyComponentWithIdentity(id: "label", component: self.fittedTitle("Купить рекламу"))
        ], spacing: 7.0)), width: 132.0)
        // The title is fitted to the 101 pt the icon leaves: "Купить рекламу" needs two lines at 13 pt there.
        let titleSize = self.size(of: self.fittedTitle("Купить рекламу"), width: 132.0 - 24.0 - 7.0)
        XCTAssertGreaterThan(titleSize.height, self.oneLineHeight)
        XCTAssertLessThanOrEqual(titleSize.height, 52.0)
        XCTAssertLessThanOrEqual(size.width, 132.0)
        XCTAssertEqual(size.height, max(24.0, titleSize.height))
    }

    func testFittedTitleOverACountdownStaysOneLine() {
        let titleSize = self.size(of: self.fittedTitle("Купить рекламу"), width: 132.0)
        let size = self.size(of: AnyComponent(VStack([
            AnyComponentWithIdentity(id: 1, component: self.fittedTitle("Купить рекламу")),
            AnyComponentWithIdentity(id: 0, component: AnyComponent(Text(text: "04:59", font: Font.with(size: 11.0, weight: .medium, traits: [.monospacedNumbers]), color: .white)))
        ], spacing: 1.0)), width: 132.0)
        XCTAssertLessThanOrEqual(size.width, 132.0)
        XCTAssertLessThanOrEqual(size.height, titleSize.height + 1.0 + ceil(Font.with(size: 11.0, weight: .medium, traits: [.monospacedNumbers]).lineHeight))
        XCTAssertLessThanOrEqual(titleSize.height, self.oneLineHeight)
    }

    func testTwoLineTitleOverACountdownFitsTheButton() {
        let size = self.size(of: AnyComponent(VStack([
            AnyComponentWithIdentity(id: 1, component: self.fittedTitle("Купить рекламу")),
            AnyComponentWithIdentity(id: 0, component: AnyComponent(Text(text: "04:59", font: Font.with(size: 11.0, weight: .medium, traits: [.monospacedNumbers]), color: .white)))
        ], spacing: 1.0)), width: 80.0)
        XCTAssertGreaterThan(self.size(of: self.fittedTitle("Купить рекламу"), width: 80.0).height, self.oneLineHeight)
        XCTAssertLessThanOrEqual(size.width, 80.0)
        XCTAssertLessThanOrEqual(size.height, 52.0)
    }

    func testMinimumAboveTheSizeNeverEnlargesTheTitle() {
        let layout = ButtonTextContentComponent.fittingTitleLayout(text: "Купить рекламу", fontSize: 17.0, minimumFontSize: 20.0, width: 80.0)
        XCTAssertEqual(layout.fontSize, 17.0)
        XCTAssertEqual(layout.maximumNumberOfLines, 2)
    }
}
