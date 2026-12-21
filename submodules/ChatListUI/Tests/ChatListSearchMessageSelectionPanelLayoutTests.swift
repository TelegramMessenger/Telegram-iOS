import XCTest
import UIKit
import Display
@testable import ChatListUI

// The search's message selection panel (a search tab's Delete / Share / Forward) is the chat's message selection row:
// 40pt glass buttons whose row ends 8pt above the bottom inset, stepping 8pt in from the sides (18pt more beside a
// rounded screen's corners over a small bottom inset), Share centred between Delete and Forward.
final class ChatListSearchMessageSelectionPanelLayoutTests: XCTestCase {
    private func layout(size: CGSize, deviceMetrics: DeviceMetrics, bottomInset: CGFloat, safeInsets: UIEdgeInsets = UIEdgeInsets()) -> ContainerViewLayout {
        return ContainerViewLayout(size: size, metrics: LayoutMetrics(widthClass: .compact, heightClass: .regular, orientation: nil), deviceMetrics: deviceMetrics, intrinsicInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: bottomInset, right: 0.0), safeInsets: safeInsets, reservedCorners: ContainerViewLayoutCorners(topLeft: nil, topRight: nil, bottomLeft: nil, bottomRight: nil), division: nil, additionalInsets: UIEdgeInsets(), statusBarHeight: nil, inputHeight: nil, inputHeightIsInteractivellyChanging: false, inVoiceOver: false, presentedInFormSheet: false)
    }

    func test_roundedCorners_rowSitsWhereTheChatsDoes() {
        let layout = self.layout(size: CGSize(width: 402.0, height: 874.0), deviceMetrics: .iPhone18Pro, bottomInset: 20.0)

        XCTAssertEqual(ChatListSearchMessageSelectionPanelNode.height(layout: layout), 68.0)

        let frames = ChatListSearchMessageSelectionPanelNode.buttonFrames(layout: layout)
        XCTAssertEqual(frames.delete, CGRect(x: 26.0, y: 0.0, width: 40.0, height: 40.0))
        XCTAssertEqual(frames.forward, CGRect(x: 336.0, y: 0.0, width: 40.0, height: 40.0))
        XCTAssertEqual(frames.share.midX, 201.0)
        XCTAssertEqual(frames.share.size, CGSize(width: 40.0, height: 40.0))
    }

    func test_homeButtonIPhone_noCornerStep() {
        let layout = self.layout(size: CGSize(width: 375.0, height: 667.0), deviceMetrics: .iPhone6, bottomInset: 0.0)

        XCTAssertEqual(ChatListSearchMessageSelectionPanelNode.height(layout: layout), 48.0)

        let frames = ChatListSearchMessageSelectionPanelNode.buttonFrames(layout: layout)
        XCTAssertEqual(frames.delete.minX, 8.0)
        XCTAssertEqual(frames.forward.maxX, 367.0)
    }

    func test_landscape_keepsClearOfTheSafeInsets() {
        let layout = self.layout(size: CGSize(width: 874.0, height: 402.0), deviceMetrics: .iPhone18Pro, bottomInset: 20.0, safeInsets: UIEdgeInsets(top: 0.0, left: 62.0, bottom: 0.0, right: 62.0))

        let frames = ChatListSearchMessageSelectionPanelNode.buttonFrames(layout: layout)
        XCTAssertEqual(frames.delete.minX, 62.0 + 8.0 + 18.0)
        XCTAssertEqual(frames.forward.maxX, 874.0 - 62.0 - 8.0 - 18.0)
    }

    // The filter bar (resting 32pt above the bottom over a 20pt inset) moves up to sit 8pt above the buttons.
    func test_filterBar_stacksAboveTheButtons() {
        let layout = self.layout(size: CGSize(width: 402.0, height: 874.0), deviceMetrics: .iPhone18Pro, bottomInset: 20.0)

        XCTAssertEqual(ChatListSearchMessageSelectionPanelNode.stackedBottomInset(layout: layout, restingBottomInset: 32.0), 76.0)
    }

    // Above the keyboard the bar is already clear of the panel (which the keyboard covers) and stays where it rests.
    func test_filterBar_aboveTheKeyboard_staysWhereItRests() {
        let layout = self.layout(size: CGSize(width: 402.0, height: 874.0), deviceMetrics: .iPhone18Pro, bottomInset: 20.0)

        XCTAssertEqual(ChatListSearchMessageSelectionPanelNode.stackedBottomInset(layout: layout, restingBottomInset: 344.0), 344.0)
    }
}
