import XCTest
import UIKit
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import UniversalMediaPlayer
import InstantVideoRadialStatusNode
import DualRoundVideoModel
@testable import ChatMessageInteractiveInstantVideoNode

/// The round video overlay (dim, seek ring, handle, play icon) on a dual message keeps to the message's shape, over the
/// canvas its shape reaches into, instead of the circle.
final class DualRoundVideoStatusOutlineTests: XCTestCase {
    /// A heart from 0.5 s on.
    private let metadata = DualRoundVideoMetadata(hadDual: false, frame: .standard, duration: 2.0, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: false), inputs: [DualRoundVideoTimedInput(time: 0.5, input: .setShape(.heart, animated: true))], reactions: [], flips: [])

    private func message(derivedData: [String: Data]?) -> EngineMessage {
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1))
        var attributes: [EngineMessage.Attribute] = []
        if let derivedData {
            attributes.append(DerivedDataMessageAttribute(data: derivedData.mapValues { EngineCodableEntry(data: $0) }))
        }
        return EngineMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: attributes, media: [], peers: [:], associatedMessages: [:], associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testOnlyADualMessagePlayingDualHasAnOutline() {
        let dual = self.message(derivedData: [DualRoundVideoMetadata.derivedDataKey: self.metadata.encodedData()])
        XCTAssertNotNil(dualRoundVideoStatusOutline(message: dual, contentOutset: 1.5, isPlaybackEnabled: true))
        XCTAssertNil(dualRoundVideoStatusOutline(message: self.message(derivedData: nil), contentOutset: 1.5, isPlaybackEnabled: true), "a plain round video")
        // The killswitch plays it plain, in its circle.
        XCTAssertNil(dualRoundVideoStatusOutline(message: dual, contentOutset: 1.5, isPlaybackEnabled: false), "under the playback killswitch")
    }

    func testTheOutlineIsTheMessagesLayoutAtTheTime() throws {
        let outline = DualRoundVideoStatusOutline(layout: .recorded(self.metadata), contentOutset: 1.5)
        let replay = self.metadata.makeReplay()
        for time in [1.5, 0.0, 0.7, 1.9] {
            XCTAssertEqual(try XCTUnwrap(outline.layout(at: time)), replay.layout(at: time), "at \(time)")
        }
        XCTAssertTrue(try XCTUnwrap(outline.layout(at: 0.0)).shape.isCircle)
        XCTAssertEqual(try XCTUnwrap(outline.layout(at: 1.9)).shape, DualRoundVideoShape.heart.profile)
    }

    /// Review Focus 5: a received message's overlay, before its file's timescale is known (no presentation has read
    /// it), draws the layout the message starts in at every time; once the presentation publishes the timed layout, it
    /// follows the message.
    func testOutlineStartLayoutWithoutPresentation() throws {
        let sides = DualRoundVideoSideTimeline(samples: [DualRoundVideoSideTimeline.Sample(time: 0.0, left: .front)])
        let list = try XCTUnwrap(DualRoundVideoDisplayEncoding.events(of: self.metadata, sides: sides, timescale: 600))
        let events = DualRoundVideoDisplayEvents(events: list, frameWidth: 848, frameHeight: 848, duration: 2.0)
        let shownLayoutTime = DualRoundVideoShownLayoutTime.of(peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(7)), stableId: 301)
        let outline = DualRoundVideoStatusOutline(layout: .events(events), contentOutset: 1.5, shownLayoutTime: shownLayoutTime)
        XCTAssertNil(shownLayoutTime.metadata)
        let start = try XCTUnwrap(outline.layout(at: 0.0))
        XCTAssertTrue(start.shape.isCircle)
        XCTAssertEqual(outline.layout(at: 1.9), start)

        var changes = 0
        outline.shownTimeChanged = {
            changes += 1
        }
        let timed = try XCTUnwrap(events.metadata(timescale: 600))
        shownLayoutTime.update(metadata: timed, writer: shownLayoutTime.beginWriter())
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(shownLayoutTime.metadata, timed)
        XCTAssertEqual(try XCTUnwrap(outline.layout(at: 1.9)).shape, DualRoundVideoShape.heart.profile)
        XCTAssertTrue(try XCTUnwrap(outline.layout(at: 0.0)).shape.isCircle)
    }

    func testTheCircleIsTheMiddleOfTheCanvas() {
        let circle = CGRect(x: 10.0, y: 20.0, width: 379.0, height: 379.0)
        let outline = DualRoundVideoStatusOutline(layout: .recorded(self.metadata), contentOutset: 1.5)
        let found = outline.circleFrame(in: DualRoundVideoLayout.canvas(around: circle))
        XCTAssertEqual(found.minX, circle.minX, accuracy: 0.001)
        XCTAssertEqual(found.minY, circle.minY, accuracy: 0.001)
        XCTAssertEqual(found.width, circle.width, accuracy: 0.001)
    }

    func testTheDimEndsHalfAPointInsideTheMessage() throws {
        // At 0 s the message is a plain circle: its dim is the circle the message draws, less half a point.
        let circle = CGRect(x: 10.0, y: 20.0, width: 240.0, height: 240.0)
        // The bubble lays the overlay 1.5 pt inside the video, the floating player on it.
        for outset in [CGFloat(1.5), 0.0] {
            let dim = DualRoundVideoStatusOutline(layout: .recorded(self.metadata), contentOutset: outset).shape(at: 0.0).fillPath(circle: circle).boundingBoxOfPath
            let expected = circle.insetBy(dx: -outset + 0.5, dy: -outset + 0.5)
            XCTAssertEqual(dim.minX, expected.minX, accuracy: 0.01, "outset \(outset)")
            XCTAssertEqual(dim.minY, expected.minY, accuracy: 0.01, "outset \(outset)")
            XCTAssertEqual(dim.width, expected.width, accuracy: 0.01, "outset \(outset)")
            XCTAssertEqual(dim.height, expected.height, accuracy: 0.01, "outset \(outset)")
        }
    }

    func testASeekGoesByTheAngleAroundTheCircle() {
        // The chat sets the overlay's bounds to its frame, the canvas around the circle: their origin is not zero.
        let circle = CGRect(x: 30.0, y: 50.0, width: 240.0, height: 240.0)
        let node = InstantVideoRadialStatusNode(color: UIColor(white: 1.0, alpha: 0.6), hasSeek: true)
        node.outline = DualRoundVideoStatusOutline(layout: .recorded(self.metadata), contentOutset: 1.5)
        node.bounds = DualRoundVideoLayout.canvas(around: circle)
        XCTAssertEqual(node.circleFrame.midX, circle.midX, accuracy: 0.001)
        XCTAssertEqual(node.circleFrame.midY, circle.midY, accuracy: 0.001)
        let center = CGPoint(x: circle.midX, y: circle.midY)
        XCTAssertEqual(node.seekFraction(at: CGPoint(x: center.x + 0.5, y: center.y - 100.0)), 0.0, accuracy: 0.01, "12 o'clock")
        XCTAssertEqual(node.seekFraction(at: CGPoint(x: center.x + 100.0, y: center.y)), 0.25, accuracy: 0.001, "3 o'clock")
        XCTAssertEqual(node.seekFraction(at: CGPoint(x: center.x, y: center.y + 100.0)), 0.5, accuracy: 0.001, "6 o'clock")
        XCTAssertEqual(node.seekFraction(at: CGPoint(x: center.x - 100.0, y: center.y)), 0.75, accuracy: 0.001, "9 o'clock")

        // A plain round video's overlay keeps its old centre, the middle of its size.
        let plain = InstantVideoRadialStatusNode(color: UIColor(white: 1.0, alpha: 0.6), hasSeek: true)
        plain.bounds = CGRect(x: 0.0, y: 0.0, width: 240.0, height: 240.0)
        XCTAssertEqual(plain.seekFraction(at: CGPoint(x: 240.0, y: 120.0)), 0.25, accuracy: 0.001)
        XCTAssertEqual(plain.seekFraction(at: CGPoint(x: 0.0, y: 120.0)), 0.75, accuracy: 0.001)
    }

    func testASeekOnAShapeGoesToTheHandleUnderTheFinger() throws {
        // A paused heart (1.5 s of 2): the ring keeps its distance from the heart along the heart's normals, so the
        // handle of a fraction is not on that fraction's ray from the centre (12.7 pt off it beside the cleft).
        let circle = CGRect(x: 30.0, y: 50.0, width: 240.0, height: 240.0)
        let node = InstantVideoRadialStatusNode(color: UIColor(white: 1.0, alpha: 0.6), hasSeek: true)
        node.outline = DualRoundVideoStatusOutline(layout: .recorded(self.metadata), contentOutset: 1.5)
        node.bounds = DualRoundVideoLayout.canvas(around: circle)
        node.status = .single(MediaPlayerStatus(generationTimestamp: CACurrentMediaTime(), duration: 2.0, dimensions: CGSize(width: 848.0, height: 848.0), timestamp: 1.5, baseRate: 1.0, seekId: 0, status: .paused, soundEnabled: false))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        XCTAssertNotNil(node.duration, "the status never arrived")
        try Self.finishPopAnimations()

        let layout = try XCTUnwrap(DualRoundVideoStatusOutline(layout: .recorded(self.metadata), contentOutset: 1.5).layout(at: 1.5))
        XCTAssertEqual(layout.shape, DualRoundVideoShape.heart.profile)
        let center = CGPoint(x: circle.midX, y: circle.midY)
        var largestRayOffset: CGFloat = 0.0
        for step in 1 ..< 100 {
            let fraction = CGFloat(step) / 100.0
            // Where the handle of `fraction` is drawn (the paused overlay's ring: 24.5 pt in).
            let handle = try XCTUnwrap(layout.statusRing(in: circle, inset: 24.5, from: 0.0, through: fraction).last)
            XCTAssertEqual(node.seekFraction(at: handle), Double(fraction), accuracy: 0.002, "a finger on the handle of \(fraction)")
            // The finger further out on the same ray seeks to the same place.
            let further = CGPoint(x: center.x + (handle.x - center.x) * 1.2, y: center.y + (handle.y - center.y) * 1.2)
            XCTAssertEqual(node.seekFraction(at: further), Double(fraction), accuracy: 0.002, "further out on the ray of \(fraction)")
            var rayAngle = atan2(handle.y - center.y, handle.x - center.x) - (-CGFloat.pi / 2.0 + 2.0 * CGFloat.pi * fraction)
            rayAngle = atan2(sin(rayAngle), cos(rayAngle))
            largestRayOffset = max(largestRayOffset, abs(rayAngle) * hypot(handle.x - center.x, handle.y - center.y))
        }
        // Without the search a finger on the handle would have seeked this far away from it.
        XCTAssertGreaterThan(largestRayOffset, 8.0)
    }

    /// An outline that records the times it is drawn at.
    private final class RecordingOutline: InstantVideoRadialStatusOutline {
        let inner: DualRoundVideoStatusOutline
        var shownTime: Double?
        var shownTimeChanged: (() -> Void)?
        var asked: [Double] = []

        init(inner: DualRoundVideoStatusOutline) {
            self.inner = inner
        }

        func circleFrame(in bounds: CGRect) -> CGRect {
            return self.inner.circleFrame(in: bounds)
        }

        func shape(at time: Double) -> InstantVideoRadialStatusOutlineShape {
            self.asked.append(time)
            return self.inner.shape(at: time)
        }
    }

    /// The overlay draws the outline the video shows (a seek's frame is decoded after the ring moved), and redraws
    /// when that changes; until the video was drawn, the outline at the ring's time.
    func testTheOverlayDrawsTheOutlineTheVideoShows() throws {
        let circle = CGRect(x: 0.0, y: 0.0, width: 240.0, height: 240.0)
        let outline = RecordingOutline(inner: DualRoundVideoStatusOutline(layout: .recorded(self.metadata), contentOutset: 1.5))
        let node = InstantVideoRadialStatusNode(color: UIColor(white: 1.0, alpha: 0.6), hasSeek: true)
        node.displaysAsynchronously = false
        node.outline = outline
        node.frame = DualRoundVideoLayout.canvas(around: circle)
        node.status = .single(MediaPlayerStatus(generationTimestamp: CACurrentMediaTime(), duration: 2.0, dimensions: CGSize(width: 848.0, height: 848.0), timestamp: 1.5, baseRate: 1.0, seekId: 0, status: .paused, soundEnabled: false))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        XCTAssertNotNil(node.duration, "the status never arrived")
        try Self.finishPopAnimations()
        let layer = try XCTUnwrap(node.layer as? _ASDisplayLayer)

        _ = node.drawParameters(forAsyncLayer: layer)
        XCTAssertEqual(try XCTUnwrap(outline.asked.last), 1.5, accuracy: 0.001, "no video drawn: the ring's time")

        outline.shownTime = 0.2
        _ = node.drawParameters(forAsyncLayer: layer)
        XCTAssertEqual(outline.asked.last, 0.2, "drawn at the video's time")
        let askedBeforeSeek = outline.asked.count
        _ = node.seekFraction(at: CGPoint(x: circle.maxX, y: circle.midY))
        XCTAssertGreaterThan(outline.asked.count, askedBeforeSeek, "a seek reads the outline")
        XCTAssertEqual(outline.asked[askedBeforeSeek...].filter { abs($0 - 0.2) > 0.001 }, [], "a seek finds the handle on the ring drawn")

        // The video draws another time: the overlay draws again.
        layer.displayIfNeeded()
        XCTAssertFalse(layer.needsDisplay())
        let changed = try XCTUnwrap(outline.shownTimeChanged, "the node does not listen")
        changed()
        XCTAssertTrue(layer.needsDisplay())

        // Another outline in its place: only the new one is listened to.
        let second = RecordingOutline(inner: DualRoundVideoStatusOutline(layout: .recorded(self.metadata), contentOutset: 1.5))
        node.outline = second
        XCTAssertNil(outline.shownTimeChanged, "a replaced outline is no longer listened to")
        layer.displayIfNeeded()
        let secondChanged = try XCTUnwrap(second.shownTimeChanged, "the node does not listen to its new outline")
        secondChanged()
        XCTAssertTrue(layer.needsDisplay())

        node.outline = nil
        XCTAssertNil(second.shownTimeChanged, "a removed outline is no longer listened to")
    }

    func testThePausedOverlayCoversTheHeartAndNotTheChat() throws {
        // A paused heart, drawn as the chat lays it out: over the canvas around its (inset) circle.
        let circle = CGRect(x: 0.0, y: 0.0, width: 240.0, height: 240.0)
        let canvas = DualRoundVideoLayout.canvas(around: circle)
        let node = InstantVideoRadialStatusNode(color: UIColor(white: 1.0, alpha: 0.6), hasSeek: true)
        node.displaysAsynchronously = false
        node.outline = DualRoundVideoStatusOutline(layout: .recorded(self.metadata), contentOutset: 1.5)
        node.frame = CGRect(origin: CGPoint(), size: canvas.size)
        node.status = .single(MediaPlayerStatus(generationTimestamp: CACurrentMediaTime(), duration: 2.0, dimensions: CGSize(width: 848.0, height: 848.0), timestamp: 1.5, baseRate: 1.0, seekId: 0, status: .paused, soundEnabled: false))
        // The status arrives on the main queue; the dim springs in.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        XCTAssertNotNil(node.duration, "the status never arrived")
        try Self.finishPopAnimations()
        // What the node draws for its layer (off a window it never displays by itself).
        let layer = try XCTUnwrap(node.layer as? _ASDisplayLayer)
        let parameters = node.drawParameters(forAsyncLayer: layer)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2.0
        let rendered = UIGraphicsImageRenderer(size: canvas.size, format: format).image { _ in
            InstantVideoRadialStatusNode.draw(CGRect(origin: CGPoint(), size: canvas.size), withParameters: parameters, isCancelled: { false }, isRasterizing: false)
        }
        let image = try XCTUnwrap(rendered.cgImage)
        let scale = CGFloat(image.width) / canvas.width

        let pixels = try XCTUnwrap(Self.alpha(of: image))
        func alpha(_ point: CGPoint) -> UInt8 {
            let x = min(image.width - 1, max(0, Int(point.x * scale)))
            let y = min(image.height - 1, max(0, Int(point.y * scale)))
            return pixels[y * image.width + x]
        }

        let square = DualRoundVideoLayout.square(in: CGRect(origin: CGPoint(), size: canvas.size))
        let center = CGPoint(x: square.midX, y: square.midY)
        let radius = square.width / 2.0
        let heart = DualRoundVideoShape.heart.profile
        func point(angle: CGFloat, radius r: CGFloat) -> CGPoint {
            return CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
        }
        // The cleft at 12 o'clock: inside the circle, outside the heart, the chat shows through.
        let cleft = heart.radius(at: -.pi / 2.0)
        XCTAssertLessThan(cleft, 0.95)
        XCTAssertEqual(alpha(point(angle: -.pi / 2.0, radius: radius * (cleft + 1.0) / 2.0)), 0, "the cleft is dimmed")
        // A lobe past the circle is dimmed.
        let lobeAngle = -CGFloat.pi * 0.95
        XCTAssertGreaterThan(heart.radius(at: lobeAngle), 1.03)
        XCTAssertGreaterThan(alpha(point(angle: lobeAngle, radius: radius * 1.01)), 0, "the lobe past the circle is not dimmed")
        // The seek track lies just below the cleft, not across it (where the circle's would be).
        XCTAssertGreaterThan(alpha(point(angle: -.pi / 2.0, radius: radius * cleft - 24.5)), alpha(point(angle: -.pi / 2.0, radius: radius * cleft - 12.0)), "no track below the cleft")
        // The arc (1.5 s of 2) is even all along: the dim, the track and the arc over each other, nowhere brighter (a
        // translucent polyline's stroke left beads), but at the handle.
        let arc = DualRoundVideoStatusOutline(layout: .recorded(self.metadata), contentOutset: 1.5).layout(at: 1.5)?.statusRing(in: square, inset: 24.5, from: 0.0, through: 0.75) ?? []
        XCTAssertGreaterThan(arc.count, 100)
        let plateau = 255.0 * (1.0 - (1.0 - 0.35) * (1.0 - 0.6 * 0.2) * (1.0 - 0.6))
        let handle = arc.last ?? CGPoint()
        for point in arc where hypot(point.x - handle.x, point.y - handle.y) > 12.0 {
            XCTAssertLessThan(Double(alpha(point)), plateau + 6.0, "a bead on the arc at \(point)")
        }
    }

    /// Both cameras, the back one in the picture-in-picture.
    private let dualMetadata = DualRoundVideoMetadata(hadDual: true, frame: .standard, duration: 2.0, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), inputs: [], reactions: [], flips: [])

    /// An outline whose cover lets `alpha` of it through: a picture-in-picture fading in or out.
    private final class TranslucentCoverOutline: InstantVideoRadialStatusOutline {
        private struct Shape: InstantVideoRadialStatusOutlineShape {
            let inner: InstantVideoRadialStatusOutlineShape
            let alpha: CGFloat

            func fillPath(circle: CGRect) -> CGPath {
                return self.inner.fillPath(circle: circle)
            }

            func ring(circle: CGRect, inset: CGFloat, from: CGFloat, through: CGFloat) -> [CGPoint] {
                return self.inner.ring(circle: circle, inset: inset, from: from, through: through)
            }

            func cover(circle: CGRect) -> (path: CGPath, alpha: CGFloat)? {
                return self.inner.cover(circle: circle).map { ($0.path, self.alpha) }
            }
        }

        let inner: DualRoundVideoStatusOutline
        let alpha: CGFloat
        var shownTime: Double? {
            return nil
        }
        var shownTimeChanged: (() -> Void)?

        init(inner: DualRoundVideoStatusOutline, alpha: CGFloat) {
            self.inner = inner
            self.alpha = alpha
        }

        func circleFrame(in bounds: CGRect) -> CGRect {
            return self.inner.circleFrame(in: bounds)
        }

        func shape(at time: Double) -> InstantVideoRadialStatusOutlineShape {
            return Shape(inner: self.inner.shape(at: time), alpha: self.alpha)
        }
    }

    /// The alpha a paused overlay over a `circle` (at the origin) draws, by point in the node, as the chat lays it out.
    private func pausedOverlayAlpha(outline: InstantVideoRadialStatusOutline, circle: CGRect) throws -> (CGPoint) -> UInt8 {
        let canvas = DualRoundVideoLayout.canvas(around: circle)
        let node = InstantVideoRadialStatusNode(color: UIColor(white: 1.0, alpha: 0.6), hasSeek: true)
        node.displaysAsynchronously = false
        node.outline = outline
        node.frame = CGRect(origin: CGPoint(), size: canvas.size)
        node.status = .single(MediaPlayerStatus(generationTimestamp: CACurrentMediaTime(), duration: 2.0, dimensions: CGSize(width: 848.0, height: 848.0), timestamp: 1.5, baseRate: 1.0, seekId: 0, status: .paused, soundEnabled: false))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        XCTAssertNotNil(node.duration, "the status never arrived")
        try Self.finishPopAnimations()
        let layer = try XCTUnwrap(node.layer as? _ASDisplayLayer)
        let parameters = node.drawParameters(forAsyncLayer: layer)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2.0
        let rendered = UIGraphicsImageRenderer(size: canvas.size, format: format).image { _ in
            InstantVideoRadialStatusNode.draw(CGRect(origin: CGPoint(), size: canvas.size), withParameters: parameters, isCancelled: { false }, isRasterizing: false)
        }
        let image = try XCTUnwrap(rendered.cgImage)
        let scale = CGFloat(image.width) / canvas.width
        let pixels = try XCTUnwrap(Self.alpha(of: image))
        return { point in
            let x = min(image.width - 1, max(0, Int(point.x * scale)))
            let y = min(image.height - 1, max(0, Int(point.y * scale)))
            return pixels[y * image.width + x]
        }
    }

    func testTheSecondCameraIsOverTheOverlay() throws {
        let circle = CGRect(x: 0.0, y: 0.0, width: 240.0, height: 240.0)
        let outline = DualRoundVideoStatusOutline(layout: .recorded(self.dualMetadata), contentOutset: 1.5)
        let alpha = try self.pausedOverlayAlpha(outline: outline, circle: circle)

        // The node's square, and the one the message's layers draw in (the bubble's overlay is 1.5 pt inside it).
        let square = DualRoundVideoLayout.square(in: CGRect(origin: CGPoint(), size: DualRoundVideoLayout.canvas(around: circle).size))
        let drawn = square.insetBy(dx: -1.5, dy: -1.5)
        let layout = try XCTUnwrap(outline.layout(at: 1.5))
        let pip = layout[.back]
        XCTAssertLessThan(pip.scale, 0.5)
        let pipCenter = CGPoint(x: drawn.minX + pip.center.x * drawn.width, y: drawn.minY + pip.center.y * drawn.height)
        let pipRadius = pip.radius * drawn.width
        let center = CGPoint(x: square.midX, y: square.midY)
        let toCenter = CGPoint(x: (center.x - pipCenter.x) / hypot(center.x - pipCenter.x, center.y - pipCenter.y), y: (center.y - pipCenter.y) / hypot(center.x - pipCenter.x, center.y - pipCenter.y))
        func fromPip(_ distance: CGFloat) -> CGPoint {
            return CGPoint(x: pipCenter.x + toCenter.x * distance, y: pipCenter.y + toCenter.y * distance)
        }

        XCTAssertEqual(alpha(pipCenter), 0, "the dim over the second camera")
        XCTAssertEqual(alpha(fromPip(pipRadius - 1.5)), 0, "the dim inside the second camera's edge")
        XCTAssertGreaterThan(alpha(fromPip(pipRadius + 1.5)), 50, "no dim on the big picture beside the second camera")

        // The seek track (24.5 pt in) runs under the second camera at 1:30, over the dim at 7:30.
        let ringRadius = square.width / 2.0 - 24.5
        let underPip = CGPoint(x: center.x + cos(-CGFloat.pi / 4.0) * ringRadius, y: center.y + sin(-CGFloat.pi / 4.0) * ringRadius)
        XCTAssertLessThan(hypot(underPip.x - pipCenter.x, underPip.y - pipCenter.y), pipRadius - 4.0)
        XCTAssertEqual(alpha(underPip), 0, "the track over the second camera")
        let opposite = CGPoint(x: center.x + cos(CGFloat.pi * 3.0 / 4.0) * ringRadius, y: center.y + sin(CGFloat.pi * 3.0 / 4.0) * ringRadius)
        XCTAssertGreaterThan(alpha(opposite), alpha(fromPip(pipRadius + 1.5)), "no track elsewhere")
    }

    func testAFadingSecondCameraLetsTheOverlayThrough() throws {
        let circle = CGRect(x: 0.0, y: 0.0, width: 240.0, height: 240.0)
        let inner = DualRoundVideoStatusOutline(layout: .recorded(self.dualMetadata), contentOutset: 1.5)
        let uncovered = try self.pausedOverlayAlpha(outline: TranslucentCoverOutline(inner: inner, alpha: 0.0), circle: circle)
        let half = try self.pausedOverlayAlpha(outline: TranslucentCoverOutline(inner: inner, alpha: 0.5), circle: circle)

        let square = DualRoundVideoLayout.square(in: CGRect(origin: CGPoint(), size: DualRoundVideoLayout.canvas(around: circle).size))
        let drawn = square.insetBy(dx: -1.5, dy: -1.5)
        let pip = try XCTUnwrap(inner.layout(at: 1.5))[.back]
        let pipCenter = CGPoint(x: drawn.minX + pip.center.x * drawn.width, y: drawn.minY + pip.center.y * drawn.height)
        // A cover that lets everything through is no cover; one at half lets half the dim through.
        let dim = Double(uncovered(pipCenter))
        XCTAssertGreaterThan(dim, 50.0)
        XCTAssertEqual(Double(half(pipCenter)), dim * 0.5, accuracy: 3.0)
        // Away from it, the same overlay.
        let elsewhere = CGPoint(x: square.minX + square.width * 0.3, y: square.minY + square.height * 0.7)
        XCTAssertEqual(half(elsewhere), uncovered(elsewhere))
    }

    /// POP's springs run on its display link, which a test process does not drive: renders them at their start and
    /// again well past their end (`POPAnimatorPrivate.h`'s `renderTime:`).
    private static func finishPopAnimations() throws {
        let animatorClass = try XCTUnwrap(NSClassFromString("POPAnimator") as? NSObject.Type)
        let shared = try XCTUnwrap(animatorClass.perform(NSSelectorFromString("sharedAnimator"))?.takeUnretainedValue() as? NSObject)
        let selector = NSSelectorFromString("renderTime:")
        guard shared.responds(to: selector) else {
            XCTFail("POPAnimator has no renderTime:")
            return
        }
        typealias RenderTime = @convention(c) (AnyObject, Selector, CFTimeInterval) -> Void
        let render = unsafeBitCast(shared.method(for: selector), to: RenderTime.self)
        let now = CACurrentMediaTime()
        render(shared, selector, now)
        render(shared, selector, now + 5.0)
    }

    /// The image's alpha, row by row.
    private static func alpha(of image: CGImage) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else {
                return false
            }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        return drawn ? pixels : nil
    }
}
