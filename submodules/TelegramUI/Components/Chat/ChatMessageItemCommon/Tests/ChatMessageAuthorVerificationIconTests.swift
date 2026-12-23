import XCTest
import UIKit
import ChatMessageItemCommon

/// A bubble's author line draws the sender's third-party verification icon left of the name, as the chat header does:
/// the icon takes the name's place, the name follows it, and the name's width budget loses what the icon takes.
final class ChatMessageAuthorVerificationIconTests: XCTestCase {
    private let nameFrame = CGRect(x: 12.0, y: 7.0, width: 84.0, height: 18.0)

    /// The verified check right of the name: the chat list's 16pt compact check, 3pt from the name. The icon is the
    /// check's size and keeps its gap on the other side of the name, as the forward header's badges do.
    func testMetricsMatchVerifiedCheck() {
        XCTAssertEqual(ChatMessageAuthorVerificationIcon.size, CGSize(width: 16.0, height: 16.0))
        XCTAssertEqual(ChatMessageAuthorVerificationIcon.spacing, 3.0)
        XCTAssertEqual(ChatMessageAuthorVerificationIcon.size, ChatMessageForwardInfoBadges.iconSize)
        XCTAssertEqual(ChatMessageAuthorVerificationIcon.spacing, ChatMessageForwardInfoBadges.spacing)
    }

    /// Without an icon nothing moves and the name keeps its whole width.
    func testNoIconKeepsName() {
        XCTAssertEqual(ChatMessageAuthorVerificationIcon.leadingWidth(iconSize: nil), 0.0)
        let layout = ChatMessageAuthorVerificationIcon.layout(nameFrame: self.nameFrame, iconSize: nil)
        XCTAssertEqual(layout.name, self.nameFrame)
        XCTAssertNil(layout.icon)
    }

    /// The icon and its spacing come out of the name's width budget.
    func testLeadingWidth() {
        XCTAssertEqual(ChatMessageAuthorVerificationIcon.leadingWidth(iconSize: ChatMessageAuthorVerificationIcon.size), 19.0)
    }

    /// The icon starts where the name would have, and the name follows it after the spacing, keeping its size.
    func testIconTakesNamePlace() {
        let layout = ChatMessageAuthorVerificationIcon.layout(nameFrame: self.nameFrame, iconSize: ChatMessageAuthorVerificationIcon.size)
        guard let icon = layout.icon else {
            XCTFail("no icon frame")
            return
        }
        XCTAssertEqual(icon.minX, self.nameFrame.minX)
        XCTAssertEqual(icon.size, ChatMessageAuthorVerificationIcon.size)
        XCTAssertEqual(layout.name.minX, icon.maxX + ChatMessageAuthorVerificationIcon.spacing)
        XCTAssertEqual(layout.name.minX - self.nameFrame.minX, ChatMessageAuthorVerificationIcon.leadingWidth(iconSize: icon.size))
        XCTAssertEqual(layout.name.size, self.nameFrame.size)
        XCTAssertEqual(layout.name.minY, self.nameFrame.minY)
    }

    /// The icon is centred on the name's line, as the right-side emoji status is.
    func testIconCentredOnNameLine() {
        let layout = ChatMessageAuthorVerificationIcon.layout(nameFrame: self.nameFrame, iconSize: ChatMessageAuthorVerificationIcon.size)
        guard let icon = layout.icon else {
            XCTFail("no icon frame")
            return
        }
        XCTAssertEqual(icon.minY, self.nameFrame.minY + floor((self.nameFrame.height - icon.height) / 2.0))
    }

    /// The icon sits at the check's height: the check is a 16pt image centred in a 20pt-tall status view, which is
    /// centred on the name's line. Odd and even line heights round the same way.
    func testIconAlignedWithVerifiedCheck() {
        let checkImageSize = CGSize(width: 16.0, height: 16.0)
        let checkContainerHeight: CGFloat = 20.0
        for height: CGFloat in [16.0, 17.0, 18.0, 19.0, 20.0, 21.0, 22.0] {
            let nameFrame = CGRect(x: 12.0, y: 7.0, width: 84.0, height: height)
            let layout = ChatMessageAuthorVerificationIcon.layout(nameFrame: nameFrame, iconSize: ChatMessageAuthorVerificationIcon.size)
            guard let icon = layout.icon else {
                XCTFail("no icon frame")
                return
            }
            let checkContainerMinY = nameFrame.minY + floor((nameFrame.height - checkContainerHeight) / 2.0)
            let checkMinY = checkContainerMinY + floor((checkContainerHeight - checkImageSize.height) / 2.0)
            XCTAssertEqual(icon.minY, checkMinY, "line height \(height)")
            XCTAssertEqual(icon.height, checkImageSize.height)
        }
    }
}
