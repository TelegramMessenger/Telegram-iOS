import XCTest
import UIKit
@testable import ChatMessageInteractiveInstantVideoNode

// The widths the video node is laid out in beside an incoming video: the row less 20pt and the avatar's 38pt.
private struct Row {
    let screenWidth: CGFloat
    let width: CGFloat
    // `layoutConstants.instantVideo.dimensions`: 212pt up to 320pt screens, 240pt above.
    let videoSide: CGFloat
}

private let rows: [Row] = [
    Row(screenWidth: 320.0, width: 262.0, videoSide: 212.0),
    Row(screenWidth: 360.0, width: 302.0, videoSide: 240.0),
    Row(screenWidth: 375.0, width: 317.0, videoSide: 240.0),
    // iPhone Duo folded: the 382pt band beside the camera strip.
    Row(screenWidth: 382.0, width: 324.0, videoSide: 240.0),
    Row(screenWidth: 402.0, width: 344.0, videoSide: 240.0)
]

// Statuses from "8:05" alone at the default text size to replies, views, "edited" and the time at the largest text
// size (`PresentationFontSize.extraLargeX2`, 26pt: a 16pt date, the text size's 11/17), with room to spare.
private let statusWidths: [CGFloat] = stride(from: 30.0, through: 330.0, by: 5.0).map { $0 }
private let statusHeights: [CGFloat] = [16.0, 18.0, 22.0, 26.0, 30.0, 40.0]

private func circleOverlap(_ rect: CGRect, videoFrame: CGRect) -> CGFloat {
    let center = CGPoint(x: videoFrame.midX, y: videoFrame.midY)
    let radius = videoFrame.width / 2.0
    let nearest = CGPoint(x: min(max(center.x, rect.minX), rect.maxX), y: min(max(center.y, rect.minY), rect.maxY))
    let distance = sqrt((nearest.x - center.x) * (nearest.x - center.x) + (nearest.y - center.y) * (nearest.y - center.y))
    return max(0.0, radius - distance)
}

final class InstantVideoTranscribeLayoutTests: XCTestCase {
    private let buttonSize = instantVideoTranscribeButtonSize

    // The transcribe button never overlaps the circle, at any width or status size.
    func testButtonNeverOverlapsTheCircle() {
        for row in rows {
            let videoFrame = CGRect(origin: CGPoint(), size: CGSize(width: row.videoSide, height: row.videoSide))
            for statusWidth in statusWidths {
                for statusHeight in statusHeights {
                    let layout = incomingInstantVideoTranscribeLayout(videoFrame: videoFrame, width: row.width, buttonSize: self.buttonSize, statusSize: CGSize(width: statusWidth, height: statusHeight))
                    XCTAssertEqual(circleOverlap(layout.buttonFrame, videoFrame: videoFrame), 0.0, "\(row.screenWidth)pt, status \(statusWidth)x\(statusHeight)")
                    XCTAssertEqual(layout.buttonFrame, CGRect(origin: CGPoint(x: videoFrame.maxX - 30.0, y: videoFrame.maxY - 30.0), size: self.buttonSize))
                }
            }
        }
    }

    // The status beside the button never overlapped the circle (it started 7pt after the button, past the circle's
    // frame); it does not now either, beside or below.
    func testStatusNeverOverlapsTheCircle() {
        for row in rows {
            let videoFrame = CGRect(origin: CGPoint(), size: CGSize(width: row.videoSide, height: row.videoSide))
            for statusWidth in statusWidths {
                for statusHeight in statusHeights {
                    let layout = incomingInstantVideoTranscribeLayout(videoFrame: videoFrame, width: row.width, buttonSize: self.buttonSize, statusSize: CGSize(width: statusWidth, height: statusHeight))
                    XCTAssertEqual(circleOverlap(layout.statusFrame, videoFrame: videoFrame), 0.0, "\(row.screenWidth)pt, status \(statusWidth)x\(statusHeight)")
                    XCTAssertFalse(layout.statusFrame.intersects(layout.buttonFrame), "\(row.screenWidth)pt, status \(statusWidth)x\(statusHeight)")
                }
            }
        }
    }

    // The status stays on the screen: it ends 4pt before the width the node is laid out in, and never starts left of
    // the circle.
    func testStatusStaysInsideTheRow() {
        for row in rows {
            let videoFrame = CGRect(origin: CGPoint(), size: CGSize(width: row.videoSide, height: row.videoSide))
            for statusWidth in statusWidths where statusWidth <= row.width - 4.0 {
                let layout = incomingInstantVideoTranscribeLayout(videoFrame: videoFrame, width: row.width, buttonSize: self.buttonSize, statusSize: CGSize(width: statusWidth, height: 18.0))
                XCTAssertLessThanOrEqual(layout.statusFrame.maxX, row.width - 4.0, "\(row.screenWidth)pt, status \(statusWidth)")
                XCTAssertGreaterThanOrEqual(layout.statusFrame.minX, videoFrame.minX, "\(row.screenWidth)pt, status \(statusWidth)")
            }
        }
    }

    // Where it fits, the status keeps its place 7pt after the button, at the circle's bottom: nothing changes there.
    func testStatusThatFitsStaysBesideTheButton() {
        let videoFrame = CGRect(origin: CGPoint(), size: CGSize(width: 240.0, height: 240.0))
        let layout = incomingInstantVideoTranscribeLayout(videoFrame: videoFrame, width: 344.0, buttonSize: self.buttonSize, statusSize: CGSize(width: 80.0, height: 18.0))
        XCTAssertFalse(layout.statusIsBelow)
        XCTAssertEqual(layout.statusFrame, CGRect(x: 247.0, y: 222.0, width: 80.0, height: 18.0))
    }

    // The report's status on a 375pt screen (replies, views, the time: about 100pt) doesn't fit after the button
    // (it ran 30pt past the row): it goes below the circle, right under the button, ending at the circle's right edge.
    func testStatusThatDoesNotFitGoesBelowTheCircle() {
        let videoFrame = CGRect(origin: CGPoint(), size: CGSize(width: 240.0, height: 240.0))
        let layout = incomingInstantVideoTranscribeLayout(videoFrame: videoFrame, width: 317.0, buttonSize: self.buttonSize, statusSize: CGSize(width: 100.0, height: 18.0))
        XCTAssertTrue(layout.statusIsBelow)
        XCTAssertEqual(layout.statusFrame, CGRect(x: 140.0, y: 242.0, width: 100.0, height: 18.0))
    }

    // The status that exactly fits stays beside.
    func testExactFitStaysBeside() {
        let videoFrame = CGRect(origin: CGPoint(), size: CGSize(width: 240.0, height: 240.0))
        let layout = incomingInstantVideoTranscribeLayout(videoFrame: videoFrame, width: 247.0 + 100.0 + 4.0, buttonSize: self.buttonSize, statusSize: CGSize(width: 100.0, height: 18.0))
        XCTAssertFalse(layout.statusIsBelow)
        XCTAssertEqual(layout.statusFrame.maxX, 351.0 - 4.0)
    }
}

final class InstantVideoDateAndStatusWidthTests: XCTestCase {
    private func enlargedFrame(width: CGFloat) -> CGRect {
        // `maximumDisplaySize`: the constrained width less 2pt, at most 404pt.
        let side = min(404.0, width + 38.0 - 2.0)
        return CGRect(origin: CGPoint(), size: CGSize(width: side, height: side))
    }

    // Following the transcribe button, the status stands beside or below the circle, so it is measured from the circle
    // as drawn: 112pt on a 375pt screen, not the 55.5pt the enlarged frame's middle left (which cut "349 16:35" to
    // "349…:35").
    func testBesideTheButtonIsMeasuredFromTheDrawnCircle() {
        let drawn = CGRect(origin: CGPoint(), size: CGSize(width: 240.0, height: 240.0))
        let width = instantVideoFreeDateAndStatusMaxWidth(width: 317.0, enlargedVideoFrame: self.enlargedFrame(width: 317.0), drawnVideoFrame: drawn, isPreview: false, followsTranscribeButton: true)
        XCTAssertEqual(width, 112.0, accuracy: 0.001)
    }

    // Elsewhere the status stands over the bottom of the circle's frame (`min(midX + 55, maxX - width - 4)`), where a
    // wider one would slide further over the circle: its width is what it was, at every width, so it overlaps the circle
    // no more than before.
    func testOverTheCircleTheWidthIsUnchanged() {
        for row in rows {
            let enlarged = self.enlargedFrame(width: row.width)
            let drawn = CGRect(origin: CGPoint(), size: CGSize(width: row.videoSide, height: row.videoSide))
            for isPreview in [false, true] {
                let before = row.width - enlarged.midX - (isPreview ? 65.0 : 85.0)
                let width = instantVideoFreeDateAndStatusMaxWidth(width: row.width, enlargedVideoFrame: enlarged, drawnVideoFrame: drawn, isPreview: isPreview, followsTranscribeButton: false)
                XCTAssertEqual(width, before, "\(row.screenWidth)pt")
            }
        }
    }

    // A status below the circle has the row. The widest date leaves the rest of it for the icons and counts beside it
    // (replies, views, stars, the pin; reactions are never inline in a round video's status), which take about 180pt at
    // the largest text size: at every width the widest status still ends before the row's edge.
    func testWidestStatusBelowStaysInsideTheRow() {
        let largestIconsWidth: CGFloat = 180.0
        for row in rows {
            let drawn = CGRect(origin: CGPoint(), size: CGSize(width: row.videoSide, height: row.videoSide))
            let dateWidth = instantVideoFreeDateAndStatusMaxWidth(width: row.width, enlargedVideoFrame: self.enlargedFrame(width: row.width), drawnVideoFrame: drawn, isPreview: false, followsTranscribeButton: true)
            let statusWidth = dateWidth + largestIconsWidth
            let layout = incomingInstantVideoTranscribeLayout(videoFrame: drawn, width: row.width, buttonSize: instantVideoTranscribeButtonSize, statusSize: CGSize(width: statusWidth, height: 26.0))
            XCTAssertTrue(layout.statusIsBelow)
            XCTAssertLessThanOrEqual(layout.statusFrame.maxX, row.width - 4.0, "\(row.screenWidth)pt")
            XCTAssertEqual(circleOverlap(layout.statusFrame, videoFrame: drawn), 0.0)
        }
    }
}
