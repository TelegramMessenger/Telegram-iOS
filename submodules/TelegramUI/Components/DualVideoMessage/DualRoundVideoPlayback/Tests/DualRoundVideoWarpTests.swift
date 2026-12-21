import XCTest
import UIKit
import QuartzCore
import CoreVideo
import DualRoundVideoModel
@testable import DualRoundVideoPlayback

/// The iOS 26+ warp: displacement maps for the glass rim and the flip's sheet, and the layers without it.
final class DualRoundVideoWarpTests: XCTestCase {
    private let geometry = DualRoundVideoFrameGeometry.standard

    private final class Source: DualRoundVideoFrameSource {
        let frames: [DualRoundVideoPlaybackFrame]

        init(frames: [DualRoundVideoPlaybackFrame]) {
            self.frames = frames
        }

        func frame(atOrBefore time: Double) -> DualRoundVideoPlaybackFrame? {
            return self.frames.last(where: { $0.time <= time })
        }
    }

    /// The map's pixels as (R, G, B, A) rows.
    private static func pixels(of image: CGImage) -> (width: Int, height: Int, bytes: [UInt8]) {
        let width = image.width
        let height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return (width, height, bytes)
    }

    private static func makeFrame(time: Double) -> DualRoundVideoPlaybackFrame {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary
        let status = CVPixelBufferCreate(nil, 848, 848, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attributes, &buffer)
        precondition(status == kCVReturnSuccess && buffer != nil)
        return DualRoundVideoPlaybackFrame(pixelBuffer: buffer!, time: time)
    }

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

    private static func flipLayout(progress: CGFloat) -> DualRoundVideoLayout {
        var layout = DualRoundVideoLayout.target(for: DualRoundVideoState(mainCamera: .front, isDualEnabled: false))
        layout.stickerFlip = DualRoundVideoStickerFlip(oldFace: .front, newFace: .back, progress: progress, direction: DualRoundVideoStickerFlip.defaultDirection)
        return layout
    }

    func testMapEncodingMatchesSpaceWarpView() throws {
        let amount: CGFloat = 10.0
        let offsets = [CGVector(dx: amount, dy: 0.0), CGVector(dx: 0.0, dy: -amount), CGVector(dx: 0.0, dy: 0.0)]
        let image = try XCTUnwrap(DualRoundVideoDisplacementMap.image(width: 3, height: 1, amount: amount, offset: { x, _ in offsets[x] }))
        let map = Self.pixels(of: image)
        let expected: [(r: Int, g: Int)] = [(255, 128), (128, 0), (128, 128)]
        for (x, value) in expected.enumerated() {
            let r = Int(map.bytes[x * 4])
            let g = Int(map.bytes[x * 4 + 1])
            XCTAssertLessThanOrEqual(abs(r - value.r), 1, "texel \(x): R \(r), expected \(value.r)")
            XCTAssertLessThanOrEqual(abs(g - value.g), 1, "texel \(x): G \(g), expected \(value.g)")
            // The filter scales its output by blue: an opaque, full-blue map leaves the picture opaque.
            XCTAssertEqual(map.bytes[x * 4 + 2], 255)
            XCTAssertEqual(map.bytes[x * 4 + 3], 255)
        }
    }

    func testFilterAmountIsTwiceTheMapAmount() throws {
        // Measured on the iOS 26 simulator (Task 6 calibration, the smoke harness's `calibrate` mode): a map at R = 255
        // with inputAmount 20 sampled the picture 10 points to the right, in the filtered layer's own points, at
        // identity and inside a parent scaled 0.5 alike. The filter offsets by (R − 0.5) · inputAmount; the map holds
        // offset / amount around 0.5 with a half-range of 0.5, so inputAmount is twice the amount.
        guard #available(iOS 26.0, *) else {
            throw XCTSkip("the displacement map filter is iOS 26+")
        }
        let filter = try XCTUnwrap(DualRoundVideoDisplacementMap.makeFilter(amount: 10.0))
        XCTAssertEqual((filter.value(forKey: "inputAmount") as? NSNumber)?.doubleValue ?? 0.0, 20.0, accuracy: 1e-9)
        let layer = CALayer()
        layer.filters = [filter]
        DualRoundVideoDisplacementMap.setAmount(7.5, on: layer)
        XCTAssertEqual((layer.value(forKeyPath: "filters.\(DualRoundVideoDisplacementMap.filterName).inputAmount") as? NSNumber)?.doubleValue ?? 0.0, 15.0, accuracy: 1e-9)
    }

    func testRimMapIsIdentityInside() throws {
        // The map covers the item's canvas square (2.4 radii): a 240 pt circle (radius 120 pt) spans 288 pt of it.
        let image = try XCTUnwrap(DualRoundVideoRimWarp.mapImage(shape: .circle))
        let map = Self.pixels(of: image)
        XCTAssertEqual(map.width, map.height)
        let side = CGFloat(map.width)
        let radius = side / (2.0 * DualRoundVideoLayout.canvasScale)
        let band = radius * DualRoundVideoRimWarp.band
        // The band is relative to the radius, so it spans as many texels at every size of the bubble.
        XCTAssertGreaterThanOrEqual(band, 2.0, "the band spans fewer than 2 texels")
        let center = side / 2.0
        var inside = 0
        var rimInward = 0
        for y in 0 ..< map.height {
            for x in 0 ..< map.width {
                let dx = CGFloat(x) + 0.5 - center
                let dy = CGFloat(y) + 0.5 - center
                let distance = hypot(dx, dy)
                let index = (y * map.width + x) * 4
                let r = Int(map.bytes[index])
                let g = Int(map.bytes[index + 1])
                if distance < radius - band - 1.0 {
                    XCTAssertTrue(r == 128 && g == 128, "texel (\(x), \(y)) \(radius - distance) deep: (\(r), \(g)), not neutral")
                    inside += 1
                } else if distance < radius, distance > radius - band, abs(dy) < 1.0, dx > 0.0 {
                    // On the right of the rim the picture is sampled from further in: a negative x offset.
                    XCTAssertLessThan(r, 128, "texel (\(x), \(y)) at the rim: R \(r)")
                    rimInward += 1
                }
            }
        }
        XCTAssertGreaterThan(inside, 1000)
        XCTAssertGreaterThan(rimInward, 0, "no rim texel checked")
    }

    func testWarpPathUsedOnlyOnIOS26() {
        let layout = DualRoundVideoLayout.target(for: DualRoundVideoState(mainCamera: .front, isDualEnabled: true))
        let frame = Self.makeFrame(time: 0.0)

        let view = DualRoundVideoPlaybackView(geometry: self.geometry)
        view.frame = CGRect(x: 0.0, y: 0.0, width: 288.0, height: 288.0)
        view.update(layout: layout, frame: frame, frameLeft: .front, heldFrame: nil, heldFrameLeft: nil)
        let expectsWarp: Bool
        if #available(iOS 26.0, *) {
            expectsWarp = true
        } else {
            expectsWarp = false
        }
        for camera in DualCameraPosition.allCases {
            let filters = view.warpLayer(of: camera).filters ?? []
            XCTAssertEqual(filters.count, expectsWarp ? 1 : 0, "\(camera): \(filters)")
        }

        // TG_DUAL_ROUND_VIDEO_NO_WARP=1 (DEBUG) turns it off for views made from then on.
        setenv("TG_DUAL_ROUND_VIDEO_NO_WARP", "1", 1)
        let unwarped = DualRoundVideoPlaybackView(geometry: self.geometry)
        unsetenv("TG_DUAL_ROUND_VIDEO_NO_WARP")
        unwarped.frame = view.frame
        unwarped.update(layout: layout, frame: frame, frameLeft: .front, heldFrame: nil, heldFrameLeft: nil)
        XCTAssertFalse(Self.allLayers(unwarped.layer).contains(where: { !($0.filters ?? []).isEmpty }), "NO_WARP: a layer has filters")
    }

    /// A flip's faces come from the shared cache, one per step: two refreshes within a step, and two views of one
    /// message, draw the same map and mask; the next step draws another.
    func testFlipReusesItsFacesWithinAStep() throws {
        let frame = Self.makeFrame(time: 0.0)
        func makeView() -> DualRoundVideoPlaybackView {
            let view = DualRoundVideoPlaybackView(geometry: self.geometry, warp: true)
            view.frame = CGRect(x: 0.0, y: 0.0, width: 288.0, height: 288.0)
            return view
        }
        func map(_ view: DualRoundVideoPlaybackView, _ camera: DualCameraPosition) -> CALayer? {
            return view.warpLayer(of: camera).sublayers?.first(where: { $0.name == DualRoundVideoDisplacementMap.mapLayerName })
        }
        func mask(_ view: DualRoundVideoPlaybackView, _ camera: DualCameraPosition) -> CGPath? {
            return (view.itemLayer(of: camera).mask as? CAShapeLayer)?.path ?? (view.warpLayer(of: camera).mask as? CAShapeLayer)?.path ?? (view.pictureLayer(of: camera).mask as? CAShapeLayer)?.path
        }
        let view = makeView()
        guard map(view, .front) != nil else {
            throw XCTSkip("no displacement filter here")
        }
        // 0.300 and 0.305 are both step 10 of 32.
        view.update(layout: Self.flipLayout(progress: 0.300), frame: frame, frameLeft: .front, heldFrame: frame, heldFrameLeft: .front)
        let contents = map(view, .front)?.contents as AnyObject?
        let path = mask(view, .front)
        XCTAssertNotNil(contents)
        XCTAssertNotNil(path, "no mask path found for the face")
        view.update(layout: Self.flipLayout(progress: 0.305), frame: frame, frameLeft: .front, heldFrame: frame, heldFrameLeft: .front)
        XCTAssertTrue((map(view, .front)?.contents as AnyObject?) === contents, "a refresh within the step drew another map")
        XCTAssertTrue(mask(view, .front) === path, "a refresh within the step built another mask")

        let other = makeView()
        other.update(layout: Self.flipLayout(progress: 0.302), frame: frame, frameLeft: .front, heldFrame: frame, heldFrameLeft: .front)
        XCTAssertTrue((map(other, .front)?.contents as AnyObject?) === contents, "another view of the message drew another map")

        view.update(layout: Self.flipLayout(progress: 0.34), frame: frame, frameLeft: .front, heldFrame: frame, heldFrameLeft: .front)
        XCTAssertFalse((map(view, .front)?.contents as AnyObject?) === contents, "the next step kept the map")
    }

    /// A message's flips are prepared before they play: played through at 120 Hz, a flip computes no face on the main
    /// thread.
    func testPreparedFlipComputesNothingOnTheMainThread() throws {
        // A direction and size no other test uses, so that the shared cache holds none of these faces yet.
        let direction = CGPoint(x: 0.6, y: 0.8)
        let flipDuration = DualRoundVideoLayoutAnimator.flipDuration
        let metadata = DualRoundVideoMetadata(
            hadDual: false,
            frame: self.geometry,
            duration: 3.0,
            initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: false),
            inputs: [DualRoundVideoTimedInput(time: 1.0, input: .setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: false), animated: true, flipDirection: direction))],
            reactions: [],
            flips: [1.0 ... 1.0 + flipDuration]
        )
        let view = DualRoundVideoPlaybackView(geometry: self.geometry, warp: true)
        view.frame = CGRect(x: 0.0, y: 0.0, width: 262.0, height: 262.0)
        guard view.warpLayer(of: .front).sublayers?.contains(where: { $0.name == DualRoundVideoDisplacementMap.mapLayerName }) == true else {
            throw XCTSkip("no displacement filter here")
        }
        let driver = DualRoundVideoPlaybackDriver(metadata: metadata, view: view)
        driver.sides = DualRoundVideoSideTimeline(samples: [
            DualRoundVideoSideTimeline.Sample(time: 0.0, left: .front),
            DualRoundVideoSideTimeline.Sample(time: 1.0, left: .back)
        ])
        let cache = DualRoundVideoFlipFaceCache.shared
        let computedBefore = cache.computedCount
        let prepared = self.expectation(description: "prepared")
        driver.prepareFlips(completion: {
            prepared.fulfill()
        })
        self.wait(for: [prepared], timeout: 30.0)
        XCTAssertGreaterThan(cache.computedCount, computedBefore, "nothing was prepared")

        let computedOnMain = cache.computedOnMainCount
        let frames = (0 ..< 20).map { Self.makeFrame(time: 0.9 + Double($0) / 30.0) }
        let source = Source(frames: frames)
        let replay = metadata.makeReplay()
        let side = DualRoundVideoLayout.square(in: view.bounds).width
        var drewFlip = false
        for tick in 0 ..< 72 {
            let time = 0.9 + Double(tick) / 120.0
            driver.render(at: time, source: source)
            let layout = replay.layout(at: time)
            if let flip = layout.stickerFlip {
                drewFlip = true
                // The face drawn is the one prepared for the step.
                let step = DualRoundVideoFlipFaceCache.step(of: flip.progress)
                if let prepared = cache.face(front: true, side: side, shape: layout.shape, direction: flip.direction, step: step) {
                    let map = view.warpLayer(of: flip.oldFace).sublayers?.first(where: { $0.name == DualRoundVideoDisplacementMap.mapLayerName })
                    XCTAssertTrue((map?.contents as AnyObject?) === prepared.map.image, "at \(time) the outgoing face is not the prepared one")
                }
            }
        }
        XCTAssertTrue(drewFlip)
        XCTAssertEqual(cache.computedOnMainCount, computedOnMain, "a prepared flip computed faces on the main thread")
    }

    /// A message of one flip at 1.0 s, turned by a swipe `direction`, in a 262 pt view with the warp, and its driver.
    private func swipedFlipMessage(direction: CGPoint) -> (view: DualRoundVideoPlaybackView, driver: DualRoundVideoPlaybackDriver, replay: DualRoundVideoLayoutReplay) {
        let metadata = DualRoundVideoMetadata(
            hadDual: false,
            frame: self.geometry,
            duration: 3.0,
            initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: false),
            inputs: [DualRoundVideoTimedInput(time: 1.0, input: .setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: false), animated: true, flipDirection: direction))],
            reactions: [],
            flips: [1.0 ... 1.0 + DualRoundVideoLayoutAnimator.flipDuration]
        )
        let view = DualRoundVideoPlaybackView(geometry: self.geometry, warp: true)
        view.frame = CGRect(x: 0.0, y: 0.0, width: 262.0, height: 262.0)
        let driver = DualRoundVideoPlaybackDriver(metadata: metadata, view: view)
        driver.sides = DualRoundVideoSideTimeline(samples: [
            DualRoundVideoSideTimeline.Sample(time: 0.0, left: .front),
            DualRoundVideoSideTimeline.Sample(time: 1.0, left: .back)
        ])
        return (view, driver, metadata.makeReplay())
    }

    func testFlipOutlinesAreReadFromTheReplayOnce() {
        // They depend on the message alone: a layout (every size change of the bubble, the floating player's) neither
        // reads them again nor winds the replay that draws the message back to the flips.
        let (view, driver, _) = self.swipedFlipMessage(direction: DualRoundVideoStickerFlip.defaultDirection)
        driver.prepareFlips()
        view.frame = CGRect(x: 0.0, y: 0.0, width: 200.0, height: 200.0)
        driver.prepareFlips()
        driver.prepareFlips()
        XCTAssertEqual(driver.flipOutlineReads, 1)
    }

    func testAViewPreparesItsFlipsInPlayOrder() {
        // A message's flips that turn different ways (swiped, or in another shape) have faces of their own each, and the
        // cache computes the latest asked for first: the first flip to play must not wait behind the later ones (about
        // 0.26 s each), or it would play computing its faces on the main thread.
        let cache = DualRoundVideoFlipFaceCache(recentLimit: 8)
        let view = DualRoundVideoPlaybackView(geometry: self.geometry, warp: true)
        view.frame = CGRect(x: 0.0, y: 0.0, width: 240.0, height: 240.0)
        let directions = [CGPoint(x: 0.28, y: 0.96), CGPoint(x: -0.8, y: 0.6), CGPoint(x: 0.96, y: -0.28)]
        let prepared = self.expectation(description: "prepared")
        view.prepareFlips(directions.map { (shape: .circle, direction: $0) }, cache: cache, completion: {
            prepared.fulfill()
        })
        XCTAssertEqual(view.preparedFlips.count, directions.count)
        // (Polled off the main queue's jobs: the worker runs on its own queue.)
        var firstFinished: Int?
        let deadline = CACurrentMediaTime() + 30.0
        while firstFinished == nil, CACurrentMediaTime() < deadline {
            firstFinished = view.preparedFlips.firstIndex(where: { $0.isFinished })
            if firstFinished == nil {
                usleep(1000)
            }
        }
        XCTAssertEqual(firstFinished, 0, "the first flip to play waited behind the later ones")
        self.wait(for: [prepared], timeout: 60.0)
    }

    func testAViewDrawsItsFlipsFromTheCacheItPreparedThemIn() throws {
        // A view that prepared its flips in a cache of its own draws them from it: none computed on the main thread,
        // in that cache or the shared one. (A size and direction no other test uses: the shared cache holds none.)
        let direction = CGPoint(x: 0.8, y: -0.6)
        let (view, driver, replay) = self.swipedFlipMessage(direction: direction)
        view.frame = CGRect(x: 0.0, y: 0.0, width: 214.0, height: 214.0)
        guard view.warpLayer(of: .front).sublayers?.contains(where: { $0.name == DualRoundVideoDisplacementMap.mapLayerName }) == true else {
            throw XCTSkip("no displacement filter here")
        }
        let cache = DualRoundVideoFlipFaceCache(recentLimit: 8)
        let prepared = self.expectation(description: "prepared")
        view.prepareFlips([(shape: replay.layout(at: 1.0).shape, direction: direction)], cache: cache, completion: {
            prepared.fulfill()
        })
        self.wait(for: [prepared], timeout: 30.0)
        let sharedOnMain = DualRoundVideoFlipFaceCache.shared.computedOnMainCount
        let ownOnMain = cache.computedOnMainCount
        let source = Source(frames: (0 ..< 20).map { Self.makeFrame(time: 0.9 + Double($0) / 30.0) })
        var drewFlip = false
        for tick in 0 ..< 72 {
            let time = 0.9 + Double(tick) / 120.0
            driver.render(at: time, source: source)
            if replay.layout(at: time).stickerFlip != nil {
                drewFlip = true
            }
        }
        XCTAssertTrue(drewFlip)
        XCTAssertEqual(DualRoundVideoFlipFaceCache.shared.computedOnMainCount, sharedOnMain, "drawn from the shared cache, not the one its flips were prepared in")
        XCTAssertEqual(cache.computedOnMainCount, ownOnMain, "a prepared flip computed faces on the main thread")
    }

    func testPreparedFlipsOfSeveralMessagesStayUntilTheyPlay() throws {
        // A chat shows several messages, each with its flips, and a swiped flip turns its own way: the faces a message
        // prepared must still be there when its flip plays, on every loop, whatever the others prepared since.
        let directions = [CGPoint(x: 0.28, y: 0.96), CGPoint(x: -0.8, y: 0.6), CGPoint(x: 0.96, y: -0.28)]
        let messages = directions.map { self.swipedFlipMessage(direction: $0) }
        guard messages[0].view.warpLayer(of: .front).sublayers?.contains(where: { $0.name == DualRoundVideoDisplacementMap.mapLayerName }) == true else {
            throw XCTSkip("no displacement filter here")
        }
        let cache = DualRoundVideoFlipFaceCache.shared
        for message in messages {
            let prepared = self.expectation(description: "prepared")
            message.driver.prepareFlips(completion: {
                prepared.fulfill()
            })
            self.wait(for: [prepared], timeout: 30.0)
        }
        let computedOnMain = cache.computedOnMainCount
        for loop in 0 ..< 2 {
            for (index, message) in messages.enumerated() {
                // New frames each loop, as the player's: every refresh of the flip is drawn.
                let source = Source(frames: (0 ..< 20).map { Self.makeFrame(time: 0.9 + Double($0) / 30.0) })
                var drewFlip = false
                for tick in 0 ..< 72 {
                    let time = 0.9 + Double(tick) / 120.0
                    message.driver.render(at: time, source: source)
                    if message.replay.layout(at: time).stickerFlip != nil {
                        drewFlip = true
                    }
                }
                XCTAssertTrue(drewFlip)
                XCTAssertEqual(cache.computedOnMainCount, computedOnMain, "loop \(loop), message \(index): a prepared flip computed faces on the main thread")
            }
        }
    }

    func testRigidFlipBelowWarp() {
        let view = DualRoundVideoPlaybackView(geometry: self.geometry, warp: false)
        view.frame = CGRect(x: 0.0, y: 0.0, width: 288.0, height: 288.0)
        for progress in [0.3, 0.7] as [CGFloat] {
            view.update(layout: Self.flipLayout(progress: progress), frame: Self.makeFrame(time: 0.1), frameLeft: .back, heldFrame: Self.makeFrame(time: 0.0), heldFrameLeft: .front)
            let up: DualCameraPosition = progress < 0.5 ? .front : .back
            let face = view.itemLayer(of: up)
            XCTAssertFalse(face.isHidden, "\(progress): the face up is hidden")
            XCTAssertFalse(CATransform3DIsAffine(face.transform), "\(progress): \(up)'s face does not turn in 3D")
            XCTAssertNotEqual(face.transform.m34, 0.0, "\(progress): no perspective")
            XCTAssertFalse(Self.allLayers(view.layer).contains(where: { !($0.filters ?? []).isEmpty }), "\(progress): a layer has filters")
        }
    }

    func testFlipMapErrorWithinTwoPoints() throws {
        // The expanded bubble: a 404 pt circle in its 1.2× canvas.
        let radius: CGFloat = 202.0
        let canvas = CGSize(width: radius * 2.0 * DualRoundVideoLayout.canvasScale, height: radius * 2.0 * DualRoundVideoLayout.canvasScale)
        let center = CGPoint(x: canvas.width / 2.0, y: canvas.height / 2.0)
        let direction = DualRoundVideoStickerFlip.defaultDirection
        for (name, shape) in [("circle", DualRoundVideoShapeProfile.circle), ("heart", DualRoundVideoShape.heart.profile)] {
            for progress in [0.2, 0.5, 0.8] as [CGFloat] {
                let sheet = DualRoundVideoStickerFlipGeometry.Sheet(center: center, radius: radius, shape: shape, progress: progress, direction: direction)
                let faces = DualRoundVideoStickerFlipGeometry.faces(center: center, radius: radius, shape: shape, progress: progress, direction: direction)
                for front in [true, false] {
                    let polygons = front ? faces.front : faces.back
                    guard !polygons.isEmpty else {
                        continue
                    }
                    let region = CGMutablePath()
                    for polygon in polygons where polygon.count >= 3 {
                        region.addLines(between: polygon)
                        region.closeSubpath()
                    }
                    let map = try XCTUnwrap(DualRoundVideoFlipLayers.map(front: front, size: canvas, sheet: sheet), "\(name) \(progress) \(front)")
                    XCTAssertLessThanOrEqual(max(map.image.width, map.image.height), 128, "a map redrawn every refresh is at most 128×128")
                    // What a refresh costs (map and light), for the record: this module builds -Onone in debug.
                    let start = CACurrentMediaTime()
                    _ = DualRoundVideoFlipLayers.face(front: front, size: canvas, sheet: sheet, lightStops: 24)
                    let milliseconds = (CACurrentMediaTime() - start) * 1000.0
                    let pixels = Self.pixels(of: map.image)
                    func value(_ x: Int, _ y: Int) -> CGVector {
                        let cx = min(max(x, 0), pixels.width - 1)
                        let cy = min(max(y, 0), pixels.height - 1)
                        let index = (cy * pixels.width + cx) * 4
                        let r: CGFloat = CGFloat(pixels.bytes[index]) / 255.0
                        let g: CGFloat = CGFloat(pixels.bytes[index + 1]) / 255.0
                        return CGVector(dx: (r * 2.0 - 1.0) * map.amount, dy: (g * 2.0 - 1.0) * map.amount)
                    }
                    var checked = 0
                    var within = 0
                    var worst: CGFloat = 0.0
                    for j in 0 ..< 96 {
                        for i in 0 ..< 96 {
                            let point = CGPoint(x: (CGFloat(i) + 0.5) / 96.0 * canvas.width, y: (CGFloat(j) + 0.5) / 96.0 * canvas.height)
                            guard region.contains(point) else {
                                continue
                            }
                            let alongX: CGFloat = (point.x - center.x) * sheet.along.x
                            let alongOffset: CGFloat = alongX + (point.y - center.y) * sheet.along.y
                            if sheet.folds.contains(where: { abs($0 - alongOffset) <= 4.0 }) {
                                continue
                            }
                            guard let expected = sheet.sourcePoint(of: point, front: front) else {
                                continue
                            }
                            // Bilinear between texel centres, as the map layer is sampled.
                            let mx = point.x / canvas.width * CGFloat(pixels.width) - 0.5
                            let my = point.y / canvas.height * CGFloat(pixels.height) - 0.5
                            let x0 = Int(floor(mx))
                            let y0 = Int(floor(my))
                            let fx = mx - CGFloat(x0)
                            let fy = my - CGFloat(y0)
                            let v00 = value(x0, y0)
                            let v10 = value(x0 + 1, y0)
                            let v01 = value(x0, y0 + 1)
                            let v11 = value(x0 + 1, y0 + 1)
                            let top = CGVector(dx: v00.dx + (v10.dx - v00.dx) * fx, dy: v00.dy + (v10.dy - v00.dy) * fx)
                            let bottom = CGVector(dx: v01.dx + (v11.dx - v01.dx) * fx, dy: v01.dy + (v11.dy - v01.dy) * fx)
                            let dx: CGFloat = top.dx + (bottom.dx - top.dx) * fy
                            let dy: CGFloat = top.dy + (bottom.dy - top.dy) * fy
                            let error: CGFloat = hypot(point.x + dx - expected.x, point.y + dy - expected.y)
                            worst = max(worst, error)
                            checked += 1
                            if error <= 2.0 {
                                within += 1
                            }
                        }
                    }
                    XCTAssertGreaterThan(checked, 50, "\(name) \(progress) \(front ? "front" : "back"): too few sheet points")
                    let share = Double(within) / Double(max(checked, 1))
                    XCTAssertGreaterThanOrEqual(share, 0.95, "\(name) \(progress) \(front ? "front" : "back"): \(within) of \(checked) within 2 pt (worst \(worst), amount \(map.amount))")
                    print("flip map \(name) \(progress) \(front ? "front" : "back"): \(within)/\(checked) within 2 pt, worst \(worst) pt, amount \(map.amount) pt, face in \(milliseconds) ms")
                }
            }
        }
    }
}
