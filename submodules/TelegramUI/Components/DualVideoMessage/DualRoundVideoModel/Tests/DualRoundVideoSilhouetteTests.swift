import XCTest
import CoreGraphics
import DualRoundVideoModel

/// The outline the compositor's alpha covers, as a path: what the chat cuts the opaque file to.
final class DualRoundVideoSilhouetteTests: XCTestCase {
    private let square = CGRect(x: 0.0, y: 0.0, width: 480.0, height: 480.0)

    func testCircleSilhouetteIsTheMainCircle() {
        let animator = DualRoundVideoLayoutAnimator(state: DualRoundVideoState(mainCamera: .front, isDualEnabled: false))
        let box = animator.layout(at: 1.0).silhouette(in: self.square).boundingBoxOfPath
        XCTAssertEqual(box.minX, 0.0, accuracy: 0.5)
        XCTAssertEqual(box.minY, 0.0, accuracy: 0.5)
        XCTAssertEqual(box.maxX, 480.0, accuracy: 0.5)
        XCTAssertEqual(box.maxY, 480.0, accuracy: 0.5)
    }

    func testShapeSilhouetteFollowsProfile() {
        for shape in [DualRoundVideoShape.heart, .hexagon] {
            let animator = DualRoundVideoLayoutAnimator(state: DualRoundVideoState(mainCamera: .front, isDualEnabled: false))
            animator.setShape(shape, animated: false, at: 0.0)
            let path = animator.layout(at: 1.0).silhouette(in: self.square)
            let center = CGPoint(x: self.square.midX, y: self.square.midY)
            for i in 0 ..< 64 {
                let angle = 2.0 * Double.pi * Double(i) / 64.0
                let r = shape.profile.radius(at: CGFloat(angle)) * self.square.width / 2.0
                let direction = CGPoint(x: cos(angle), y: sin(angle))
                let inside = CGPoint(x: center.x + direction.x * r * 0.98, y: center.y + direction.y * r * 0.98)
                let outside = CGPoint(x: center.x + direction.x * r * 1.02, y: center.y + direction.y * r * 1.02)
                XCTAssertTrue(path.contains(inside), "\(shape) at \(angle): 0.98 r is outside")
                XCTAssertFalse(path.contains(outside), "\(shape) at \(angle): 1.02 r is inside")
            }
        }
    }

    func testDualSilhouetteIncludesPip() {
        for corner in DualRoundVideoCorner.allCases {
            let state = DualRoundVideoState(mainCamera: .back, isDualEnabled: true)
            let animator = DualRoundVideoLayoutAnimator(state: state)
            animator.reset(to: state, shape: .circle, corner: corner, at: 0.0)
            let layout = animator.layout(at: 1.0)
            let pip = layout.front
            let side = self.square.width
            let pipCenter = CGPoint(x: pip.center.x * side, y: pip.center.y * side)
            let cornerPoint = CGPoint(x: corner.mirror.x > 0.0 ? side : 0.0, y: corner.mirror.y > 0.0 ? 0.0 : side)
            let toCorner = CGPoint(x: cornerPoint.x - pipCenter.x, y: cornerPoint.y - pipCenter.y)
            let length = hypot(toCorner.x, toCorner.y)
            let edge = CGPoint(x: pipCenter.x + toCorner.x / length * pip.radius * side * 0.95, y: pipCenter.y + toCorner.y / length * pip.radius * side * 0.95)
            let path = layout.silhouette(in: self.square)
            XCTAssertTrue(path.contains(pipCenter), "\(corner): PiP centre outside")
            XCTAssertTrue(path.contains(edge), "\(corner): PiP edge towards the corner outside")
        }
    }

    func testFlipSilhouetteStaysInCanvas() {
        let canvas = DualRoundVideoLayout.canvas(around: self.square)
        for progress in [0.25, 0.5, 0.75] {
            // A button flip runs its progress at a constant speed over 0.36 s.
            let animator = DualRoundVideoLayoutAnimator(state: DualRoundVideoState(mainCamera: .front, isDualEnabled: false))
            _ = animator.setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: false), animated: true, at: 0.0)
            let layout = animator.layout(at: progress * 0.36)
            XCTAssertNotNil(layout.stickerFlip)
            let box = layout.silhouette(in: self.square).boundingBoxOfPath
            XCTAssertFalse(box.isEmpty, "flip at \(progress): empty silhouette")
            XCTAssertTrue(canvas.insetBy(dx: -0.5, dy: -0.5).contains(box), "flip at \(progress): \(box) leaves \(canvas)")
        }
    }

    /// The chat's playback overlay stays under the picture-in-picture: its outline is the silhouette's for that circle.
    func testPictureInPictureIsTheSmallerCircleOverTheBigger() throws {
        let side = self.square.width
        for corner in DualRoundVideoCorner.allCases {
            let state = DualRoundVideoState(mainCamera: .back, isDualEnabled: true)
            let animator = DualRoundVideoLayoutAnimator(state: state)
            animator.reset(to: state, shape: .heart, corner: corner, at: 0.0)
            let layout = animator.layout(at: 1.0)
            let pip = try XCTUnwrap(layout.pictureInPicture(in: self.square), "\(corner)")
            XCTAssertEqual(pip.alpha, 1.0)
            let item = layout.front
            let box = pip.path.boundingBoxOfPath
            XCTAssertEqual(box.midX, item.center.x * side, accuracy: 0.5, "\(corner)")
            XCTAssertEqual(box.midY, item.center.y * side, accuracy: 0.5, "\(corner)")
            XCTAssertEqual(box.width, item.scale * side, accuracy: 0.5, "\(corner): round, not in the heart")
            XCTAssertFalse(pip.path.contains(CGPoint(x: self.square.midX, y: self.square.midY)), "\(corner): the big picture's middle")
            // Every point of it is in the silhouette.
            let silhouette = layout.silhouette(in: self.square)
            for i in 0 ..< 16 {
                let angle = 2.0 * CGFloat.pi * CGFloat(i) / 16.0
                let point = CGPoint(x: item.center.x * side + cos(angle) * item.radius * side * 0.97, y: item.center.y * side + sin(angle) * item.radius * side * 0.97)
                XCTAssertTrue(pip.path.contains(point), "\(corner) at \(angle)")
                XCTAssertTrue(silhouette.contains(point), "\(corner) at \(angle)")
            }
        }
    }

    func testNoPictureInPictureWithOneCameraAFlipOrTheSmallerUnder() {
        let single = DualRoundVideoLayout.target(for: DualRoundVideoState(mainCamera: .front, isDualEnabled: false))
        XCTAssertNil(single.pictureInPicture(in: self.square), "one camera")

        let dual = DualRoundVideoLayout.target(for: DualRoundVideoState(mainCamera: .front, isDualEnabled: true))
        XCTAssertNotNil(dual.pictureInPicture(in: self.square))

        var flipping = dual
        flipping.stickerFlip = DualRoundVideoStickerFlip(oldFace: .front, newFace: .back, progress: 0.5, direction: DualRoundVideoStickerFlip.defaultDirection)
        XCTAssertNil(flipping.pictureInPicture(in: self.square), "a flip draws one sheet")

        // A swap: the smaller circle under the bigger one is not over anything.
        var swapped = dual
        swapped.back.zIndex = -1
        XCTAssertNil(swapped.pictureInPicture(in: self.square), "the smaller one under")

        // Fading in: as opaque as it is drawn.
        var fading = dual
        fading.back.alpha = 0.4
        XCTAssertEqual(fading.pictureInPicture(in: self.square)?.alpha ?? 0.0, 0.4, accuracy: 0.0001)
    }

    /// A thumbnail (the message at its start over its whole canvas) is cut to the shape it starts in.
    func testStartOutlineIsTheShapeAtTheStartInTheCanvasSquare() {
        let canvas = CGRect(x: 0.0, y: 0.0, width: 120.0, height: 120.0)
        let square = DualRoundVideoLayout.square(in: canvas)
        let center = CGPoint(x: canvas.midX, y: canvas.midY)

        let heart = DualRoundVideoMetadata(hadDual: false, frame: .standard, duration: 2.0, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: false), inputs: [DualRoundVideoTimedInput(time: 0.0, input: .setShape(.heart, animated: false)), DualRoundVideoTimedInput(time: 1.0, input: .setShape(.hexagon, animated: false))], reactions: [], flips: [])
        let outline = heart.startOutline(inCanvas: canvas)
        XCTAssertTrue(outline.contains(center))
        // The heart's cleft at 12 o'clock is cut away, the circle's top is not where its outline is.
        let cleft = DualRoundVideoShape.heart.profile.radius(at: -.pi / 2.0)
        XCTAssertFalse(outline.contains(CGPoint(x: center.x, y: center.y - square.width / 2.0 * (cleft + 1.0) / 2.0)), "the cleft")
        XCTAssertTrue(outline.contains(CGPoint(x: center.x, y: center.y - square.width / 2.0 * cleft * 0.9)), "below the cleft")
        // Not the canvas's corners, which the thumbnail fills with white.
        XCTAssertFalse(outline.contains(CGPoint(x: 2.0, y: 2.0)))
        XCTAssertFalse(outline.contains(CGPoint(x: canvas.maxX - 2.0, y: canvas.maxY - 2.0)))

        // A circle at the start: the circle's square in the canvas, whatever comes later.
        let circle = DualRoundVideoMetadata(hadDual: false, frame: .standard, duration: 2.0, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: false), inputs: [DualRoundVideoTimedInput(time: 1.0, input: .setShape(.heart, animated: false))], reactions: [], flips: [])
        let box = circle.startOutline(inCanvas: canvas).boundingBoxOfPath
        XCTAssertEqual(box.minX, square.minX, accuracy: 0.2)
        XCTAssertEqual(box.minY, square.minY, accuracy: 0.2)
        XCTAssertEqual(box.width, square.width, accuracy: 0.2)
        XCTAssertEqual(box.height, square.height, accuracy: 0.2)
    }
}

