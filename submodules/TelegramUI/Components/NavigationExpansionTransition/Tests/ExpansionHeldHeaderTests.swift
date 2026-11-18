import XCTest
import UIKit
import Display
@testable import NavigationExpansionTransition

/// An upper screen whose header is the lower screen's (a bot's profile page under the chat's island): its title and
/// status stand where the pill has them, so the expansion holds them there through the flight (gliding the point or so
/// the two layouts differ by, on the clock alone), with no knock and nothing riding the page; and where the pill is
/// alone (a press at the open's start, the close's landing) the pill and its labels move as the regular profile's do.
final class ExpansionHeldHeaderTests: XCTestCase {
    private func geometry() -> ExpansionGeometry {
        let width: CGFloat = 402.0
        var g = ExpansionGeometry(
            screenSize: CGSize(width: width, height: 874.0),
            screenCornerRadii: CornerRadii(uniform: 62.0),
            origin: CGRect(x: width * 0.5 - 89.0, y: 64.0, width: 178.0, height: 44.0),
            companion: nil,
            companionPhotoDiameter: 38.0,
            avatar: nil,
            photo: nil,
            labels: [
                ExpansionLabelGeometry(sourceCenter: CGPoint(x: width * 0.5, y: 79.0), sourceSize: CGSize(width: 84.0, height: 20.0), destinationCenter: CGPoint(x: width * 0.5, y: 79.5), destinationSize: CGSize(width: 85.0, height: 21.0)),
                ExpansionLabelGeometry(sourceCenter: CGPoint(x: width * 0.5, y: 95.0), sourceSize: CGSize(width: 20.0, height: 14.0), destinationCenter: CGPoint(x: width * 0.5, y: 95.5), destinationSize: CGSize(width: 20.0, height: 15.0))
            ],
            carriedEdge: 112.0,
            appearing: [CGRect(x: 16.0, y: 780.0, width: 370.0, height: 50.0)]
        )
        g.holdsHeader = true
        return g
    }

    func test_heldHeader_labelsStandAtTheirPlacesThroughTheFlight() {
        let g = self.geometry()
        let c = ExpansionChoreography(geometry: g, path: .origin, duration: 0.55)
        for isOpening in [true, false] {
            for i in 0 ... 106 {
                let frame = c.frame(ExpansionClock(time: CGFloat(i) / 100.0, isOpening: isOpening), press: .none)
                let time = min(CGFloat(i) / 100.0, 1.0)
                for (label, labelFrame) in zip(g.labels, frame.labels) {
                    // Straight from the pill's place to the island's (a point or so apart), on the clock alone.
                    let expected = CGPoint(x: label.sourceCenter.x + (label.destinationCenter.x - label.sourceCenter.x) * time, y: label.sourceCenter.y + (label.destinationCenter.y - label.sourceCenter.y) * time)
                    XCTAssertEqual(labelFrame.center.x, expected.x, accuracy: 1e-9, "t \(i) opening \(isOpening)")
                    XCTAssertEqual(labelFrame.center.y, expected.y, accuracy: 1e-9, "t \(i) opening \(isOpening)")
                    // Each layout at the common width.
                    let width = labelFrame.sourceScale * label.sourceSize.width
                    XCTAssertEqual(labelFrame.destinationScale * label.destinationSize.width, width, accuracy: 1e-9)
                    XCTAssertGreaterThanOrEqual(width, min(label.sourceSize.width, label.destinationSize.width) - 1e-9)
                    XCTAssertLessThanOrEqual(width, max(label.sourceSize.width, label.destinationSize.width) + 1e-9)
                }
                XCTAssertEqual(frame.page, 0.0, accuracy: 1e-9)
            }
        }
    }

    func test_heldHeader_theCardIsNeverKnocked() {
        var g = self.geometry()
        // Even with a circle flying past it.
        g.companion = CGRect(x: 402.0 - 16.0 - 44.0, y: 64.0, width: 44.0, height: 44.0)
        g.avatar = CGRect(x: 197.0, y: 18.0, width: 8.0, height: 8.0)
        let c = ExpansionChoreography(geometry: g, path: .origin, duration: 0.55)
        XCTAssertNil(c.impactMoment)
        for i in 0 ... 100 {
            XCTAssertEqual(c.wobble(ExpansionClock(time: CGFloat(i) / 100.0, isOpening: true)), 0.0)
        }
    }

    /// The regular profile's expansion from the same pill and labels (its avatar 100 pt from the chat's 38 pt photo):
    /// where the pill is alone, the held header's pill and labels are its.
    private func regular(_ held: ExpansionGeometry) -> ExpansionGeometry {
        var g = held
        g.holdsHeader = false
        g.companion = CGRect(x: 402.0 - 16.0 - 44.0, y: 64.0, width: 44.0, height: 44.0)
        g.avatar = CGRect(x: 151.0, y: 76.0, width: 100.0, height: 100.0)
        return g
    }

    private func assertSamePillAndLabels(_ held: ExpansionFrame, _ regular: ExpansionFrame, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(held.card.minX, regular.card.minX, accuracy: 1e-9, message, file: file, line: line)
        XCTAssertEqual(held.card.minY, regular.card.minY, accuracy: 1e-9, message, file: file, line: line)
        XCTAssertEqual(held.card.width, regular.card.width, accuracy: 1e-9, message, file: file, line: line)
        XCTAssertEqual(held.card.height, regular.card.height, accuracy: 1e-9, message, file: file, line: line)
        for (h, r) in zip(held.labels, regular.labels) {
            XCTAssertEqual(h.center.x, r.center.x, accuracy: 1e-9, message, file: file, line: line)
            XCTAssertEqual(h.center.y, r.center.y, accuracy: 1e-9, message, file: file, line: line)
            XCTAssertEqual(h.sourceScale, r.sourceScale, accuracy: 1e-9, message, file: file, line: line)
            XCTAssertEqual(h.destinationScale, r.destinationScale, accuracy: 1e-9, message, file: file, line: line)
            XCTAssertEqual(h.sourceAlpha, r.sourceAlpha, accuracy: 1e-9, message, file: file, line: line)
        }
    }

    // Past 0 on the close (the spring's landing) the pill squashes, rises and springs back with its labels, as the regular
    // profile's dismiss does.
    func test_heldHeader_landsAsTheRegularProfileDoes() {
        let held = self.geometry()
        let c = ExpansionChoreography(geometry: held, path: .origin, duration: 0.55)
        let r = ExpansionChoreography(geometry: self.regular(held), path: .origin, duration: 0.55)
        for time: CGFloat in [0.0, -0.02, -0.04, -0.06] {
            let heldFrame = c.frame(ExpansionClock(time: time, isOpening: false), press: .none)
            self.assertSamePillAndLabels(heldFrame, r.frame(ExpansionClock(time: time, isOpening: false), press: .none, wobble: 0.0), "t \(time)")
        }
        // And it does land: smaller than the pill and above it at -0.04.
        let landing = c.frame(ExpansionClock(time: -0.04, isOpening: false), press: .none)
        XCTAssertLessThan(landing.card.width, held.origin.width - 5.0)
        XCTAssertLessThan(landing.card.midY, held.origin.midY - 5.0)
    }

    // A press still on the pill at the open's start lifts it and squeezes its labels, as on the regular profile.
    func test_heldHeader_aPressLiftsThePillAndItsLabelsAsTheRegularProfiles() {
        let held = self.geometry()
        let c = ExpansionChoreography(geometry: held, path: .origin, duration: 0.55)
        let r = ExpansionChoreography(geometry: self.regular(held), path: .origin, duration: 0.55)
        let press = ExpansionPress(origin: 1.0, companion: 0.0)
        self.assertSamePillAndLabels(c.frame(ExpansionClock(time: 0.0, isOpening: true), press: press), r.frame(ExpansionClock(time: 0.0, isOpening: true), press: press, wobble: 0.0), "pressed")
        XCTAssertGreaterThan(c.frame(ExpansionClock(time: 0.0, isOpening: true), press: press).card.width, held.origin.width + 5.0)
    }
}
