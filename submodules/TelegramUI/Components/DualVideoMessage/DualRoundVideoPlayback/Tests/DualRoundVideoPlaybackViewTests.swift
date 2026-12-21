import XCTest
import UIKit
import QuartzCore
import CoreVideo
import DualRoundVideoModel
@testable import DualRoundVideoPlayback

/// The layer renderer of the side-by-side file: each camera's layer shows its side of the frame, cut to its outline.
final class DualRoundVideoPlaybackViewTests: XCTestCase {
    private let geometry = DualRoundVideoFrameGeometry.standard
    /// The canvas: 1.2 times a 240 pt circle.
    private let canvas = CGRect(x: 0.0, y: 0.0, width: 288.0, height: 288.0)

    private final class Source: DualRoundVideoFrameSource {
        var frames: [DualRoundVideoPlaybackFrame]

        init(frames: [DualRoundVideoPlaybackFrame]) {
            self.frames = frames
        }

        func frame(atOrBefore time: Double) -> DualRoundVideoPlaybackFrame? {
            return self.frames.last(where: { $0.time <= time })
        }
    }

    private static func makeFrame(time: Double) -> DualRoundVideoPlaybackFrame {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary
        let status = CVPixelBufferCreate(nil, 848, 848, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attributes, &buffer)
        precondition(status == kCVReturnSuccess && buffer != nil)
        return DualRoundVideoPlaybackFrame(pixelBuffer: buffer!, time: time)
    }

    private static func surface(of frame: DualRoundVideoPlaybackFrame) -> AnyObject {
        return CVPixelBufferGetIOSurface(frame.pixelBuffer)!.takeUnretainedValue()
    }

    private func makeView() -> DualRoundVideoPlaybackView {
        let view = DualRoundVideoPlaybackView(geometry: self.geometry)
        view.frame = self.canvas
        return view
    }

    private static func target(_ main: DualCameraPosition, dual: Bool) -> DualRoundVideoLayout {
        return DualRoundVideoLayout.target(for: DualRoundVideoState(mainCamera: main, isDualEnabled: dual))
    }

    /// Every layer under `layer`, masks included.
    private static func allLayers(_ layer: CALayer) -> [CALayer] {
        var result = [layer]
        if let mask = layer.mask {
            result.append(contentsOf: self.allLayers(mask))
        }
        for sublayer in layer.sublayers ?? [] {
            result.append(contentsOf: self.allLayers(sublayer))
        }
        return result
    }

    /// Whether a layer draws: neither it nor a layer above it (up to the view's) is hidden or transparent.
    private static func draws(_ layer: CALayer, in root: CALayer) -> Bool {
        var current: CALayer? = layer
        while let item = current, item !== root {
            if item.isHidden || item.opacity <= 0.0 {
                return false
            }
            current = item.superlayer
        }
        return true
    }

    private static func same(_ rect: CGRect, _ other: CGRect, accuracy: CGFloat) -> Bool {
        return abs(rect.minX - other.minX) <= accuracy && abs(rect.minY - other.minY) <= accuracy && abs(rect.maxX - other.maxX) <= accuracy && abs(rect.maxY - other.maxY) <= accuracy
    }

    func testPictureLayersCutBySide() {
        let view = self.makeView()
        let frame = Self.makeFrame(time: 1.0)
        view.update(layout: Self.target(.front, dual: true), frame: frame, frameLeft: .front, heldFrame: nil, heldFrameLeft: nil)

        let front = view.pictureLayer(of: .front)
        let back = view.pictureLayer(of: .back)
        XCTAssertTrue((front.contents as AnyObject?) === Self.surface(of: frame), "front: not the frame's surface")
        XCTAssertTrue((back.contents as AnyObject?) === Self.surface(of: frame), "back: not the frame's surface")
        XCTAssertEqual(front.contentsRect, self.geometry.contentsRect(of: .main))
        XCTAssertEqual(back.contentsRect, self.geometry.contentsRect(of: .secondary))
        XCTAssertEqual(front.contentsGravity, .resize)
        XCTAssertTrue(Self.draws(front, in: view.layer))
        XCTAssertTrue(Self.draws(back, in: view.layer))

        // Each picture covers its item's canvas square: the circle plus the margin, as its side holds it.
        let square = DualRoundVideoLayout.square(in: view.bounds)
        for camera in DualCameraPosition.allCases {
            let item = Self.target(.front, dual: true)[camera]
            let itemSquare = CGRect(x: square.minX + item.frame.minX * square.width, y: square.minY + item.frame.minY * square.height, width: item.frame.width * square.width, height: item.frame.height * square.height)
            let expected = DualRoundVideoLayout.canvas(around: itemSquare)
            let picture = view.pictureLayer(of: camera)
            let shown = view.layer.convert(picture.bounds, from: picture)
            XCTAssertTrue(Self.same(shown, expected, accuracy: 0.01), "\(camera): picture at \(shown), item canvas \(expected)")
        }
    }

    func testMasksMatchSilhouette() {
        var heart = Self.target(.front, dual: true)
        heart.shape = DualRoundVideoShape.heart.profile

        var jelly = Self.target(.back, dual: true)
        jelly.front.stretch = 0.2
        XCTAssertLessThan(jelly.front.scale, 0.5, "the front is the PiP")

        // A swap with the heart on: the circle growing into the main slot takes the shape on gradually.
        let animator = DualRoundVideoLayoutAnimator(state: DualRoundVideoState(mainCamera: .front, isDualEnabled: true))
        animator.setShape(.heart, animated: false, at: 0.0)
        _ = animator.setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: true), animated: true, at: 0.0)
        var midSwap: DualRoundVideoLayout?
        for step in 1 ... 200 {
            let layout = animator.layout(at: Double(step) * 0.005)
            if layout.stickerFlip == nil, layout.front.alpha > 0.005, layout.back.alpha > 0.005, DualCameraPosition.allCases.contains(where: { layout[$0].scale > 0.6 && layout[$0].scale < 0.9 }) {
                midSwap = layout
                break
            }
        }
        guard let midSwap else {
            XCTFail("no moment of the swap with both circles drawn and one taking the shape on")
            return
        }

        for (name, layout) in [("heart", heart), ("PiP jelly", jelly), ("mid-swap", midSwap)] {
            let view = self.makeView()
            view.update(layout: layout, frame: Self.makeFrame(time: 0.0), frameLeft: layout.leftCamera, heldFrame: nil, heldFrameLeft: nil)
            let silhouette = layout.silhouette(in: DualRoundVideoLayout.square(in: view.bounds))
            var mismatches = 0
            var inside = 0
            for j in 0 ..< 64 {
                for i in 0 ..< 64 {
                    let point = CGPoint(x: (CGFloat(i) + 0.5) / 64.0 * view.bounds.width, y: (CGFloat(j) + 0.5) / 64.0 * view.bounds.height)
                    let expected = silhouette.contains(point)
                    var covered = false
                    for camera in DualCameraPosition.allCases {
                        let item = view.itemLayer(of: camera)
                        guard Self.draws(item, in: view.layer), let mask = item.mask as? CAShapeLayer, let path = mask.path else {
                            continue
                        }
                        // The point in the mask's own space, through the item layer's real geometry (its transform).
                        let local = view.layer.convert(point, to: item)
                        let inMask = CGPoint(x: local.x - mask.frame.minX, y: local.y - mask.frame.minY)
                        if path.contains(inMask) {
                            covered = true
                        }
                    }
                    if covered != expected {
                        mismatches += 1
                    }
                    if expected {
                        inside += 1
                    }
                }
            }
            XCTAssertGreaterThan(inside, 64 * 64 / 4, "\(name): the silhouette covers too little to compare")
            XCTAssertEqual(mismatches, 0, "\(name): \(mismatches) of 4096 grid points disagree with the silhouette")
        }
    }

    /// The overlay over the message draws its outline at the time whose layout the view was given: a frame of another
    /// time than the clock (a seek's, a scrub's) is drawn with its own time's layout until the next one is decoded.
    func testLayoutTimeIsTheTimeTheViewWasLaidOutAt() {
        let metadata = DualRoundVideoMetadata(hadDual: false, frame: self.geometry, duration: 3.0, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: false), inputs: [DualRoundVideoTimedInput(time: 0.5, input: .setShape(.heart, animated: true))], reactions: [], flips: [])
        let view = self.makeView()
        let driver = DualRoundVideoPlaybackDriver(metadata: metadata, view: view)
        XCTAssertNil(driver.layoutTime, "nothing drawn yet")

        // No frame yet: the preview, at the time drawn.
        driver.render(at: 0.3, source: Source(frames: []))
        XCTAssertEqual(driver.layoutTime, 0.3)

        driver.sides = DualRoundVideoSideTimeline(samples: [DualRoundVideoSideTimeline.Sample(time: 0.0, left: .front)])
        let early = Self.makeFrame(time: 0.4)
        // A scrub to 2.0 before its frame is decoded: the frame shown is 0.4's, drawn with 0.4's layout.
        driver.render(at: 2.0, source: Source(frames: [early]))
        XCTAssertEqual(driver.layoutTime, 0.4)
        // Again, with nothing new to draw.
        driver.render(at: 2.0, source: Source(frames: [early]))
        XCTAssertEqual(driver.layoutTime, 0.4)
        // The scrub's frame arrives: the clock's layout.
        driver.render(at: 2.0, source: Source(frames: [early, Self.makeFrame(time: 1.97)]))
        XCTAssertEqual(driver.layoutTime, 2.0)
    }

    func testStalledFrameKeepsItsSides() {
        // A swap from 0.5; the file trades its sides at 0.7.
        let metadata = DualRoundVideoMetadata(
            hadDual: true,
            frame: self.geometry,
            duration: 3.0,
            initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: true),
            inputs: [DualRoundVideoTimedInput(time: 0.5, input: .setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: true), animated: true, flipDirection: nil))],
            reactions: [],
            flips: []
        )
        let sides = DualRoundVideoSideTimeline(samples: [
            DualRoundVideoSideTimeline.Sample(time: 0.0, left: .front),
            DualRoundVideoSideTimeline.Sample(time: 0.7, left: .back)
        ])
        let view = self.makeView()
        let driver = DualRoundVideoPlaybackDriver(metadata: metadata, view: view)
        driver.sides = sides

        // The decoder stalls on a frame from before the trade while the clock runs past the swap.
        let stalled = Self.makeFrame(time: 0.65)
        XCTAssertEqual(metadata.makeReplay().layout(at: 1.2).leftCamera, .back, "the layout has traded by 1.2")
        XCTAssertEqual(sides.left(at: stalled.time), .front, "the stalled frame is from before the trade")
        driver.render(at: 1.2, source: Source(frames: [stalled]))
        XCTAssertEqual(view.pictureLayer(of: .front).contentsRect, self.geometry.contentsRect(of: .main), "front: the stalled frame holds it on its main side")
        XCTAssertEqual(view.pictureLayer(of: .back).contentsRect, self.geometry.contentsRect(of: .secondary), "back: the stalled frame holds it on its secondary side")

        // Once a frame from after the trade arrives, the sides follow it.
        driver.render(at: 1.25, source: Source(frames: [stalled, Self.makeFrame(time: 0.75)]))
        XCTAssertEqual(view.pictureLayer(of: .front).contentsRect, self.geometry.contentsRect(of: .secondary))
        XCTAssertEqual(view.pictureLayer(of: .back).contentsRect, self.geometry.contentsRect(of: .main))
    }

    func testShowsPreviewUntilSidesAreKnown() {
        let metadata = DualRoundVideoMetadata(hadDual: true, frame: self.geometry, duration: 3.0, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), inputs: [], reactions: [], flips: [])
        let view = self.makeView()
        view.previewImage = UIGraphicsImageRenderer(size: CGSize(width: 8.0, height: 8.0)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0.0, y: 0.0, width: 8.0, height: 8.0))
        }
        let driver = DualRoundVideoPlaybackDriver(metadata: metadata, view: view)
        let source = Source(frames: [Self.makeFrame(time: 0.0)])

        driver.render(at: 0.1, source: source)
        XCTAssertTrue(Self.draws(view.previewLayer, in: view.layer), "sides unknown: the preview shows")
        XCTAssertNotNil(view.previewLayer.contents)
        for camera in DualCameraPosition.allCases {
            XCTAssertFalse(Self.draws(view.pictureLayer(of: camera), in: view.layer), "sides unknown: \(camera)'s picture is hidden")
        }
        // The preview is the canvas flattened onto white: it is cut to the layout's outline.
        let layout = metadata.makeReplay().layout(at: 0.1)
        let silhouette = layout.silhouette(in: DualRoundVideoLayout.square(in: view.bounds)).boundingBoxOfPath
        let previewMask = (view.previewLayer.mask as? CAShapeLayer)?.path?.boundingBoxOfPath
        XCTAssertNotNil(previewMask, "the preview has no outline mask")
        if let previewMask {
            XCTAssertTrue(Self.same(previewMask, silhouette, accuracy: 0.01), "preview mask \(previewMask), silhouette \(silhouette)")
        }

        driver.sides = DualRoundVideoSideTimeline(samples: [DualRoundVideoSideTimeline.Sample(time: 0.0, left: .front)])
        driver.render(at: 0.2, source: source)
        XCTAssertFalse(Self.draws(view.previewLayer, in: view.layer), "sides known: the preview is hidden")
        for camera in DualCameraPosition.allCases {
            XCTAssertTrue(Self.draws(view.pictureLayer(of: camera), in: view.layer), "sides known: \(camera)'s picture shows")
        }
    }

    func testFlipDrawsHeldOutgoingFace() {
        // A single-camera flip from the front to the back at 1.0; the file trades its sides on the flip's first frame.
        let flipDuration = DualRoundVideoLayoutAnimator.flipDuration
        let metadata = DualRoundVideoMetadata(
            hadDual: false,
            frame: self.geometry,
            duration: 3.0,
            initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: false),
            inputs: [DualRoundVideoTimedInput(time: 1.0, input: .setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: false), animated: true, flipDirection: DualRoundVideoStickerFlip.defaultDirection))],
            reactions: [],
            flips: [1.0 ... 1.0 + flipDuration]
        )
        let flipping = metadata.makeReplay().layout(at: 1.1)
        XCTAssertNotNil(flipping.stickerFlip, "a flip runs at 1.1")
        XCTAssertEqual(flipping.stickerFlip?.oldFace, .front)
        XCTAssertLessThan(flipping.stickerFlip?.progress ?? 1.0, 0.5, "the outgoing face is up at 1.1")

        let view = self.makeView()
        let driver = DualRoundVideoPlaybackDriver(metadata: metadata, view: view)
        driver.sides = DualRoundVideoSideTimeline(samples: [
            DualRoundVideoSideTimeline.Sample(time: 0.0, left: .front),
            DualRoundVideoSideTimeline.Sample(time: 1.0, left: .back)
        ])
        let before = Self.makeFrame(time: 0.95)
        let during = Self.makeFrame(time: 1.1)
        driver.render(at: 0.95, source: Source(frames: [before]))
        driver.render(at: 1.1, source: Source(frames: [before, during]))

        let old = view.pictureLayer(of: .front)
        let new = view.pictureLayer(of: .back)
        XCTAssertTrue((old.contents as AnyObject?) === Self.surface(of: before), "the outgoing face shows the frame held from before the flip")
        XCTAssertEqual(old.contentsRect, self.geometry.contentsRect(of: .main))
        XCTAssertTrue((new.contents as AnyObject?) === Self.surface(of: during), "the incoming face shows the frame shown")
        XCTAssertEqual(new.contentsRect, self.geometry.contentsRect(of: .main))
        XCTAssertTrue(Self.draws(old, in: view.layer), "the outgoing face is up")

        // Both faces lie on the main circle (the layout's items do not place a flip's faces).
        for camera in DualCameraPosition.allCases {
            let picture = view.pictureLayer(of: camera)
            let shown = view.layer.convert(picture.bounds, from: picture)
            XCTAssertTrue(Self.same(shown, view.bounds, accuracy: 0.01), "\(camera): face at \(shown), not on the main circle's canvas \(view.bounds)")
        }
        // Each face is cut to the sheet: at the flip's progress below the warp, at its nearest step with it
        // (`DualRoundVideoFlipFaceCache`).
        var drawn = flipping
        if let flip = flipping.stickerFlip, !(view.warpLayer(of: .front).filters ?? []).isEmpty {
            drawn.stickerFlip = DualRoundVideoStickerFlip(oldFace: flip.oldFace, newFace: flip.newFace, progress: DualRoundVideoFlipFaceCache.progress(ofStep: DualRoundVideoFlipFaceCache.step(of: flip.progress)), direction: flip.direction)
        }
        let item = view.itemLayer(of: .front)
        let mask = (item.mask as? CAShapeLayer)?.path?.boundingBoxOfPath
        let sheet = drawn.silhouette(in: DualRoundVideoLayout.square(in: view.bounds)).boundingBoxOfPath
        XCTAssertNotNil(mask)
        if let mask {
            let shown = view.layer.convert(mask, from: item)
            XCTAssertTrue(Self.same(shown, sheet, accuracy: 0.01), "outgoing face's mask \(shown), sheet \(sheet)")
        }
    }

    /// The recorder writes a camera's side only while it is on screen. The second camera coming on is drawn (at the
    /// clock) before a frame that holds it is shown: until one is, it takes the main side's picture, never the white
    /// of a frame from before it came.
    func testASecondCameraComingOnTakesTheMainSideUntilAFrameHoldsIt() {
        let metadata = DualRoundVideoMetadata(
            hadDual: true,
            frame: self.geometry,
            duration: 3.0,
            initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: false),
            inputs: [DualRoundVideoTimedInput(time: 0.5, input: .setState(DualRoundVideoState(mainCamera: .front, isDualEnabled: true), animated: true, flipDirection: nil))],
            reactions: [],
            flips: []
        )
        let replay = metadata.makeReplay()
        XCTAssertFalse(replay.layout(at: 0.48).drawsPicture(of: .back), "not on screen yet at 0.48")
        XCTAssertTrue(replay.layout(at: 0.55).drawsPicture(of: .back), "on its way at 0.55")
        XCTAssertTrue(replay.layout(at: 0.56).drawsPicture(of: .back), "on its way at 0.56")

        let view = self.makeView()
        let driver = DualRoundVideoPlaybackDriver(metadata: metadata, view: view)
        driver.sides = DualRoundVideoSideTimeline(samples: [DualRoundVideoSideTimeline.Sample(time: 0.0, left: .front)])
        let before = Self.makeFrame(time: 0.48)
        driver.render(at: 0.56, source: Source(frames: [before]))
        let back = view.pictureLayer(of: .back)
        XCTAssertTrue(Self.draws(back, in: view.layer), "the second camera is drawn at 0.56")
        XCTAssertEqual(back.contentsRect, self.geometry.contentsRect(of: .main), "its side of a frame from before it came is white")

        driver.render(at: 0.58, source: Source(frames: [before, Self.makeFrame(time: 0.55)]))
        XCTAssertEqual(back.contentsRect, self.geometry.contentsRect(of: .secondary), "a frame from after it came holds it")
        XCTAssertEqual(view.pictureLayer(of: .front).contentsRect, self.geometry.contentsRect(of: .main))
    }

    /// A single camera's flip: its first refreshes show a frame from before it, which did not record the new face.
    func testAFlipsNewFaceTakesTheMainSideOfAFrameFromBeforeIt() {
        let flipDuration = DualRoundVideoLayoutAnimator.flipDuration
        let metadata = DualRoundVideoMetadata(
            hadDual: false,
            frame: self.geometry,
            duration: 3.0,
            initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: false),
            inputs: [DualRoundVideoTimedInput(time: 1.0, input: .setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: false), animated: true, flipDirection: DualRoundVideoStickerFlip.defaultDirection))],
            reactions: [],
            flips: [1.0 ... 1.0 + flipDuration]
        )
        let replay = metadata.makeReplay()
        XCTAssertNotNil(replay.layout(at: 1.03).stickerFlip, "the flip runs at 1.03")
        XCTAssertFalse(replay.layout(at: 0.97).drawsPicture(of: .back))

        let view = self.makeView()
        let driver = DualRoundVideoPlaybackDriver(metadata: metadata, view: view)
        driver.sides = DualRoundVideoSideTimeline(samples: [
            DualRoundVideoSideTimeline.Sample(time: 0.0, left: .front),
            DualRoundVideoSideTimeline.Sample(time: 1.033, left: .back)
        ])
        let before = Self.makeFrame(time: 0.97)
        driver.render(at: 0.97, source: Source(frames: [before]))
        driver.render(at: 1.03, source: Source(frames: [before]))
        let new = view.pictureLayer(of: .back)
        XCTAssertTrue((new.contents as AnyObject?) === Self.surface(of: before))
        XCTAssertEqual(new.contentsRect, self.geometry.contentsRect(of: .main), "the new face of a frame from before the flip is white")
    }

    /// A received message's times are its file's ticks, rounded: a flip that began just after a frame may be read as
    /// beginning on it. That frame's other side is taken as white, never as holding a picture the recorder did not write.
    func testAFlipReadAsBeginningOnAFrameTakesTheMainSideForItsNewFace() {
        let flipDuration = DualRoundVideoLayoutAnimator.flipDuration
        let metadata = DualRoundVideoMetadata(
            hadDual: false,
            frame: self.geometry,
            duration: 3.0,
            initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: false),
            inputs: [DualRoundVideoTimedInput(time: 1.0, input: .setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: false), animated: true, flipDirection: DualRoundVideoStickerFlip.defaultDirection))],
            reactions: [],
            flips: [1.0 ... 1.0 + flipDuration]
        )
        XCTAssertTrue(metadata.makeReplay().layout(at: 1.0).drawsPicture(of: .back), "read on its own, the frame at 1.0 has the flip begun")

        let view = self.makeView()
        let driver = DualRoundVideoPlaybackDriver(metadata: metadata, view: view)
        driver.sides = DualRoundVideoSideTimeline(samples: [
            DualRoundVideoSideTimeline.Sample(time: 0.0, left: .front),
            DualRoundVideoSideTimeline.Sample(time: 1.033, left: .back)
        ])
        let onTheFlip = Self.makeFrame(time: 1.0)
        driver.render(at: 1.02, source: Source(frames: [onTheFlip]))
        XCTAssertEqual(view.pictureLayer(of: .back).contentsRect, self.geometry.contentsRect(of: .main))
    }

    func testKeepsTheLastFrameWhileTheOutputHasNone() {
        // A seek, a scrub or the loop's wrap flushes the frames decoded: until the next one is, the last one stays —
        // the preview (the message drawn at its start) never comes back between two frames.
        let metadata = DualRoundVideoMetadata(hadDual: true, frame: self.geometry, duration: 3.0, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), inputs: [], reactions: [], flips: [])
        let view = self.makeView()
        view.previewImage = UIGraphicsImageRenderer(size: CGSize(width: 8.0, height: 8.0)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0.0, y: 0.0, width: 8.0, height: 8.0))
        }
        let driver = DualRoundVideoPlaybackDriver(metadata: metadata, view: view)
        driver.sides = DualRoundVideoSideTimeline(samples: [DualRoundVideoSideTimeline.Sample(time: 0.0, left: .front)])
        let last = Self.makeFrame(time: 2.97)
        driver.render(at: 2.98, source: Source(frames: [last]))
        XCTAssertFalse(Self.draws(view.previewLayer, in: view.layer))

        // The wrap: the clock is back at the start, the output has nothing yet.
        driver.render(at: 0.02, source: Source(frames: []))
        XCTAssertFalse(Self.draws(view.previewLayer, in: view.layer), "the preview came back while the output had no frame")
        XCTAssertTrue((view.pictureLayer(of: .front).contents as AnyObject?) === Self.surface(of: last), "the last frame stays")
        XCTAssertTrue(Self.draws(view.pictureLayer(of: .front), in: view.layer))

        // The first frame of the new pass takes over.
        let first = Self.makeFrame(time: 0.0)
        driver.render(at: 0.05, source: Source(frames: [first]))
        XCTAssertTrue((view.pictureLayer(of: .front).contents as AnyObject?) === Self.surface(of: first))
    }

    func testFlipTakesTheOutgoingFaceFromTheHeldFrameOnlyWhenItHoldsIt() {
        // A flip from the front to the back at 1.0, where the frame held from before it has the BACK camera on its main
        // side (as one from before an earlier flip does, when a flip is steered or follows another at once): its main
        // side is not the outgoing face, so that face comes from the frame shown, on the side holding the front.
        let flipDuration = DualRoundVideoLayoutAnimator.flipDuration
        let metadata = DualRoundVideoMetadata(
            hadDual: false,
            frame: self.geometry,
            duration: 3.0,
            initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: false),
            inputs: [DualRoundVideoTimedInput(time: 1.0, input: .setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: false), animated: true, flipDirection: DualRoundVideoStickerFlip.defaultDirection))],
            reactions: [],
            flips: [1.0 ... 1.0 + flipDuration]
        )
        let view = self.makeView()
        let driver = DualRoundVideoPlaybackDriver(metadata: metadata, view: view)
        driver.sides = DualRoundVideoSideTimeline(samples: [DualRoundVideoSideTimeline.Sample(time: 0.0, left: .back)])
        let before = Self.makeFrame(time: 0.95)
        let during = Self.makeFrame(time: 1.1)
        driver.render(at: 0.95, source: Source(frames: [before]))
        driver.render(at: 1.1, source: Source(frames: [before, during]))

        let old = view.pictureLayer(of: .front)
        XCTAssertFalse((old.contents as AnyObject?) === Self.surface(of: before), "the outgoing face shows the held frame's main side, which is the back camera")
        XCTAssertTrue((old.contents as AnyObject?) === Self.surface(of: during))
        XCTAssertEqual(old.contentsRect, self.geometry.contentsRect(of: .secondary))
    }

    func testAStallInAFlipKeepsTheHeldOutgoingFace() {
        // The decoder stalls in a flip: the newest frame falls more than 0.1 s behind the clock, so it is drawn with its
        // own time's layout, a step back from the refresh before. That is no seek: the frame held from before the flip
        // stays on the outgoing face.
        let flipDuration = DualRoundVideoLayoutAnimator.flipDuration
        let metadata = DualRoundVideoMetadata(
            hadDual: false,
            frame: self.geometry,
            duration: 3.0,
            initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: false),
            inputs: [DualRoundVideoTimedInput(time: 1.0, input: .setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: false), animated: true, flipDirection: DualRoundVideoStickerFlip.defaultDirection))],
            reactions: [],
            flips: [1.0 ... 1.0 + flipDuration]
        )
        let view = self.makeView()
        let driver = DualRoundVideoPlaybackDriver(metadata: metadata, view: view)
        driver.sides = DualRoundVideoSideTimeline(samples: [
            DualRoundVideoSideTimeline.Sample(time: 0.0, left: .front),
            DualRoundVideoSideTimeline.Sample(time: 1.0, left: .back)
        ])
        let before = Self.makeFrame(time: 0.95)
        let during = Self.makeFrame(time: 1.033)
        driver.render(at: 0.95, source: Source(frames: [before]))
        driver.render(at: 1.05, source: Source(frames: [before, during]))
        let old = view.pictureLayer(of: .front)
        XCTAssertTrue((old.contents as AnyObject?) === Self.surface(of: before))

        // At 1.17 the newest frame is still 1.033.
        driver.render(at: 1.17, source: Source(frames: [before, during]))
        XCTAssertTrue((old.contents as AnyObject?) === Self.surface(of: before), "a stall dropped the frame held from before the flip")
        XCTAssertEqual(old.contentsRect, self.geometry.contentsRect(of: .main))

        // A loop back to the start still forgets it: played up to the flip again in steps shorter than 0.5 s (so only
        // the jump back can have reset it), the outgoing face shows the frame from just before the flip in this pass.
        let again = Self.makeFrame(time: 0.9)
        driver.render(at: 0.1, source: Source(frames: [Self.makeFrame(time: 0.1)]))
        driver.render(at: 0.5, source: Source(frames: [Self.makeFrame(time: 0.5)]))
        driver.render(at: 0.9, source: Source(frames: [again]))
        driver.render(at: 1.05, source: Source(frames: [again, Self.makeFrame(time: 1.033)]))
        XCTAssertTrue((old.contents as AnyObject?) === Self.surface(of: again), "the frame held before the loop came back")
    }

    func testDriverSkipsARefreshThatChangesNothing() {
        // The display link runs at the screen's rate (120 Hz on ProMotion), the file at 30: most refreshes bring neither a
        // new frame nor a new layout (at rest it does not move), and draw nothing.
        let metadata = DualRoundVideoMetadata(hadDual: true, frame: self.geometry, duration: 3.0, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), inputs: [], reactions: [], flips: [])
        let view = self.makeView()
        let driver = DualRoundVideoPlaybackDriver(metadata: metadata, view: view)
        driver.sides = DualRoundVideoSideTimeline(samples: [DualRoundVideoSideTimeline.Sample(time: 0.0, left: .front)])
        let frame = Self.makeFrame(time: 1.0)
        driver.render(at: 1.01, source: Source(frames: [frame]))
        let picture = view.pictureLayer(of: .front)
        XCTAssertTrue((picture.contents as AnyObject?) === Self.surface(of: frame))

        // Marked: a draw would put the frame's surface back.
        picture.contents = nil
        driver.render(at: 1.01, source: Source(frames: [frame]))
        XCTAssertNil(picture.contents, "the same moment drew again")
        driver.render(at: 1.018, source: Source(frames: [frame]))
        XCTAssertNil(picture.contents, "a refresh at rest with the same frame drew again")

        // A new frame draws.
        let next = Self.makeFrame(time: 1.033)
        driver.render(at: 1.035, source: Source(frames: [frame, next]))
        XCTAssertTrue((picture.contents as AnyObject?) === Self.surface(of: next))
    }

    func testShadowPathIsKeptWhileTheShadowStays() {
        let view = self.makeView()
        let rest = Self.target(.back, dual: true)
        XCTAssertNotNil(rest.castShadow, "the fixture casts a shadow")
        // (Counted: a shape layer keeps its path object when given an equal one, so identity cannot tell.)
        view.update(layout: rest, frame: Self.makeFrame(time: 0.0), frameLeft: .back, heldFrame: nil, heldFrameLeft: nil)
        XCTAssertNotNil((view.shadowLayer.mask as? CAShapeLayer)?.path)
        XCTAssertEqual(view.shadowOutlineBuildCount, 1)
        view.update(layout: rest, frame: Self.makeFrame(time: 0.033), frameLeft: .back, heldFrame: nil, heldFrameLeft: nil)
        XCTAssertEqual(view.shadowOutlineBuildCount, 1, "the shadow's outline was built again for the same layout")

        // Another size builds it again.
        view.frame = CGRect(x: 0.0, y: 0.0, width: 240.0, height: 240.0)
        view.update(layout: rest, frame: Self.makeFrame(time: 0.066), frameLeft: .back, heldFrame: nil, heldFrameLeft: nil)
        XCTAssertEqual(view.shadowOutlineBuildCount, 2)
    }

    func testNoMetalLayer() {
        let view = self.makeView()
        var rest = Self.target(.back, dual: true)
        rest.shape = DualRoundVideoShape.heart.profile
        view.update(layout: rest, frame: Self.makeFrame(time: 0.0), frameLeft: .back, heldFrame: nil, heldFrameLeft: nil)
        XCTAssertNotNil(rest.castShadow, "the fixture casts a shadow")
        var layers = Self.allLayers(view.layer)
        XCTAssertGreaterThan(layers.count, 6)
        XCTAssertFalse(layers.contains(where: { $0 is CAMetalLayer }), "at rest: a Metal layer")

        var flip = Self.target(.front, dual: false)
        flip.stickerFlip = DualRoundVideoStickerFlip(oldFace: .front, newFace: .back, progress: 0.3, direction: DualRoundVideoStickerFlip.defaultDirection)
        view.update(layout: flip, frame: Self.makeFrame(time: 0.1), frameLeft: .back, heldFrame: Self.makeFrame(time: 0.0), heldFrameLeft: .front)
        layers = Self.allLayers(view.layer)
        XCTAssertFalse(layers.contains(where: { $0 is CAMetalLayer }), "in a flip: a Metal layer")
    }

    /// A regression guard only: in this test process (no window, no Metal device for an offscreen renderer) Core
    /// Animation adds no implicit animations at all, so this passes with actions left on too (measured with that
    /// mutant). The recorded frames of the chat's bubble are the check.
    func testUpdateCreatesNoImplicitAnimations() {
        let view = self.makeView()
        view.update(layout: Self.target(.front, dual: true), frame: Self.makeFrame(time: 0.0), frameLeft: .front, heldFrame: nil, heldFrameLeft: nil)
        CATransaction.flush()

        // Everything moves: a swap's sides, the shape, the jelly, the alpha.
        var next = Self.target(.back, dual: true)
        next.shape = DualRoundVideoShape.heart.profile
        next.front.stretch = 0.15
        next.front.alpha = 0.6
        view.update(layout: next, frame: Self.makeFrame(time: 0.04), frameLeft: .back, heldFrame: nil, heldFrameLeft: nil)
        for layer in Self.allLayers(view.layer) {
            XCTAssertTrue((layer.animationKeys() ?? []).isEmpty, "\(layer) animates \(layer.animationKeys() ?? [])")
        }
    }

    // MARK: A new frame of a layout at rest

    /// What a view draws for each camera, pictures aside: placement, mask, cut of the frame.
    private static func drawn(_ view: DualRoundVideoPlaybackView) -> [String] {
        return DualCameraPosition.allCases.map { camera in
            let item = view.itemLayer(of: camera)
            let picture = view.pictureLayer(of: camera)
            let maskBox = (item.mask as? CAShapeLayer)?.path?.boundingBoxOfPath ?? .null
            return "\(camera) hidden \(item.isHidden) opacity \(item.opacity) frame \(item.frame) transform \(item.transform.m11),\(item.transform.m12),\(item.transform.m21),\(item.transform.m22) mask \(maskBox) cut \(picture.contentsRect)"
        }
    }

    func testANewFrameOfTheSameLayoutChangesOnlyThePictures() {
        for layout in [Self.target(.front, dual: true), Self.target(.back, dual: false)] {
            let view = self.makeView()
            let first = Self.makeFrame(time: 1.0)
            let second = Self.makeFrame(time: 1.033)
            view.update(layout: layout, frame: first, frameLeft: .front, heldFrame: nil, heldFrameLeft: nil)
            view.update(layout: layout, frame: second, frameLeft: .front, heldFrame: nil, heldFrameLeft: nil)
            XCTAssertEqual(view.fullApplyCount, 1, "the second frame set only the pictures")

            // Drawn as a view given the second frame at once draws it.
            let reference = self.makeView()
            reference.update(layout: layout, frame: second, frameLeft: .front, heldFrame: nil, heldFrameLeft: nil)
            XCTAssertEqual(Self.drawn(view), Self.drawn(reference))
            for camera in DualCameraPosition.allCases where !reference.itemLayer(of: camera).isHidden {
                XCTAssertTrue((view.pictureLayer(of: camera).contents as AnyObject?) === Self.surface(of: second), "\(camera)")
            }
        }
    }

    /// Driven from a display link, nothing is around the update: a transaction of its own was a commit to the render
    /// server per message per refresh (most of the update's time on an iPhone XS). A new picture goes in the run loop's
    /// one commit instead, so its layer must not animate a change of contents by itself. (This test process looks up no
    /// implicit actions at all, see `testUpdateCreatesNoImplicitAnimations`: the layer's own action is what is checked.)
    func testANewFrameOfTheSameLayoutOpensNoTransactionOfItsOwn() {
        let view = self.makeView()
        let layout = Self.target(.front, dual: true)
        view.update(layout: layout, frame: Self.makeFrame(time: 1.0), frameLeft: .front, heldFrame: nil, heldFrameLeft: nil)
        XCTAssertEqual(view.transactionCount, 1, "drawn in full in a transaction of its own")
        view.update(layout: layout, frame: Self.makeFrame(time: 1.033), frameLeft: .front, heldFrame: nil, heldFrameLeft: nil)
        XCTAssertEqual(view.transactionCount, 1, "the second frame's pictures went in without one")
        for camera in DualCameraPosition.allCases {
            XCTAssertTrue(view.pictureLayer(of: camera).actions?["contents"] is NSNull, "\(camera)'s picture animates new contents")
        }
    }

    func testAnotherLayoutIsDrawnInFull() {
        let view = self.makeView()
        view.update(layout: Self.target(.front, dual: true), frame: Self.makeFrame(time: 1.0), frameLeft: .front, heldFrame: nil, heldFrameLeft: nil)
        var moved = Self.target(.front, dual: true)
        moved.back.stretch = 0.1
        view.update(layout: moved, frame: Self.makeFrame(time: 1.033), frameLeft: .front, heldFrame: nil, heldFrameLeft: nil)
        view.update(layout: Self.target(.back, dual: true), frame: Self.makeFrame(time: 1.066), frameLeft: .back, heldFrame: nil, heldFrameLeft: nil)
        XCTAssertEqual(view.fullApplyCount, 3)

        let reference = self.makeView()
        reference.update(layout: Self.target(.back, dual: true), frame: Self.makeFrame(time: 1.066), frameLeft: .back, heldFrame: nil, heldFrameLeft: nil)
        XCTAssertEqual(Self.drawn(view), Self.drawn(reference))
    }

    func testAnotherSizeIsDrawnInFull() {
        let view = self.makeView()
        let layout = Self.target(.front, dual: true)
        view.update(layout: layout, frame: Self.makeFrame(time: 1.0), frameLeft: .front, heldFrame: nil, heldFrameLeft: nil)
        view.frame = CGRect(x: 0.0, y: 0.0, width: 360.0, height: 360.0)
        view.layoutIfNeeded()
        XCTAssertEqual(view.fullApplyCount, 2)
        view.update(layout: layout, frame: Self.makeFrame(time: 1.033), frameLeft: .front, heldFrame: nil, heldFrameLeft: nil)
        XCTAssertEqual(view.fullApplyCount, 2)

        let reference = DualRoundVideoPlaybackView(geometry: self.geometry)
        reference.frame = view.frame
        reference.update(layout: layout, frame: Self.makeFrame(time: 1.033), frameLeft: .front, heldFrame: nil, heldFrameLeft: nil)
        XCTAssertEqual(Self.drawn(view), Self.drawn(reference))
    }

    func testThePreviewBetweenFramesForgetsTheLayout() {
        let view = self.makeView()
        let layout = Self.target(.front, dual: true)
        view.update(layout: layout, frame: Self.makeFrame(time: 1.0), frameLeft: .front, heldFrame: nil, heldFrameLeft: nil)
        view.update(layout: layout, frame: nil, frameLeft: nil, heldFrame: nil, heldFrameLeft: nil)
        view.update(layout: layout, frame: Self.makeFrame(time: 1.033), frameLeft: .front, heldFrame: nil, heldFrameLeft: nil)
        XCTAssertEqual(view.fullApplyCount, 2, "back from the preview, everything is set again")
        XCTAssertTrue(Self.draws(view.pictureLayer(of: .front), in: view.layer))
    }
}
