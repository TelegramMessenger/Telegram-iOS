import CoreImage
import CoreVideo
import DualRoundVideoModel
import DualRoundVideoRendering
import Foundation
import Metal
import QuartzCore

/// Compiles what a recording draws with before it is needed: on an older phone the first picture ever drawn takes
/// seconds (an iPhone XS: 2.5 s), and the circle stays empty meanwhile; a program first needed while recording stops the
/// preview and the file both (they share the Core Image context), which loses the cameras' frames. Core Image compiles a
/// program for each graph it is given, down to the kind of picture and target, so this draws the recording's own
/// pictures: the opening's first, then everything the circles go through.
@available(iOS 17.0, *)
enum DualRoundVideoWarmUp {
    private static let once: Void = {
        DispatchQueue.global(qos: .userInitiated).async {
            #if DEBUG
            DebugLog.print("drawing warms up")
            #endif
            let isComplete = Self.run()
            #if DEBUG
            DebugLog.print("drawing warmed up\(isComplete ? "" : ", in part")")
            #endif
        }
    }()

    /// Once per launch, off the main thread.
    static func start() {
        _ = Self.once
    }

    /// False when something could not be drawn (no Metal).
    static func run() -> Bool {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let texture = Self.drawable(device: device), let front = Self.cameraPicture(width: 144, height: 192), let back = Self.cameraPicture(width: 108, height: 192), let standIn = CameraLastFrames.plain(width: 72, height: 96, draw: { _ in }) else {
            return false
        }
        let compositor = DualRoundVideoCompositor(outputSide: DualRoundVideoPipeline.outputSide)
        let single = DualRoundVideoLayout.target(for: DualRoundVideoState(mainCamera: .front, isDualEnabled: false))
        let dual = DualRoundVideoLayout.target(for: DualRoundVideoState(mainCamera: .front, isDualEnabled: true))
        let live: [DualCameraPosition: CIImage] = [.front: front, .back: back]

        var isComplete = true

        func draw(_ images: [DualCameraPosition: CIImage], _ layout: DualRoundVideoLayout) {
            autoreleasepool {
                guard let commandBuffer = queue.makeCommandBuffer() else {
                    isComplete = false
                    return
                }
                compositor.render(images: images, layout: layout, to: texture, commandBuffer: commandBuffer)
                commandBuffer.commit()
                // One at a time: each holds pictures of the screen's size.
                commandBuffer.waitUntilCompleted()
            }
        }

        // The opening: the last picture standing in, the live one dissolving in over it (its first step is a drawing of
        // its own: nothing is faded yet), the live one, and the file's first frames right after it, the first camera on
        // its main side (the other's side is white while that camera is off screen).
        draw([.front: standIn, .back: standIn], single)
        for progress in [0.0, 0.5] {
            draw([.front: DualRoundVideoPreviewView.dissolve(from: standIn, to: front, progress: progress), .back: back], single)
        }
        draw(live, single)
        // The same frame as the preview usually draws it: in one pass from the camera's buffer.
        if !Self.drawDirectly(device: device, queue: queue, to: texture, layout: single) {
            isComplete = false
        }
        for images in [[.front: front], live] {
            if !Self.drawFile(compositor, images: images, layout: single) {
                isComplete = false
            }
        }
        // And the file's frame as it is usually drawn: in one pass from the camera's buffer.
        if !Self.drawFileDirectly(device: device, queue: queue, layout: single) {
            isComplete = false
        }

        // The file's frame with a camera on each side: the second one on screen, or a turn.
        if !Self.drawFile(compositor, images: live, layout: dual) {
            isComplete = false
        }

        // Then what a change of cameras goes through, on screen and in the strip.
        for layout in Self.movingLayouts() {
            draw(live, layout)
            autoreleasepool {
                if DualRoundVideoPipeline.thumbnail(images: live, layout: layout, context: compositor.context) == nil {
                    isComplete = false
                }
            }
        }
        return isComplete
    }

    /// The layouts the circles go through as the cameras change, one for each drawing the compositor makes of them: the
    /// second camera coming, the two swapping, it going, and a single camera's turn at several points (its shadow's blur
    /// grows as it lifts, and is made of other programs the bigger it is).
    static func movingLayouts() -> [DualRoundVideoLayout] {
        /// What the compositor's graph depends on.
        struct Drawing: Hashable {
            struct Circle: Hashable {
                let isStretched: Bool
                let castsShadow: Bool
            }

            let circles: [Circle]
            let turn: Int?

            init(_ layout: DualRoundVideoLayout) {
                if let flip = layout.stickerFlip {
                    self.circles = []
                    self.turn = Int(flip.progress * 10.0)
                } else {
                    let castShadow = layout.castShadow
                    self.circles = layout.orderedCameras.map { layout[$0] }.filter { $0.alpha > 0.005 && $0.scale > 0.005 }.map { item in
                        return Circle(isStretched: item.stretch != 0.0, castsShadow: castShadow?.from == item)
                    }
                    self.turn = nil
                }
            }
        }

        let animator = DualRoundVideoLayoutAnimator(state: DualRoundVideoState(mainCamera: .front, isDualEnabled: false))
        var time = CACurrentMediaTime()
        var drawings = Set([Drawing(animator.layout(at: time))])
        var layouts: [DualRoundVideoLayout] = []
        for state in [
            DualRoundVideoState(mainCamera: .front, isDualEnabled: true),
            DualRoundVideoState(mainCamera: .back, isDualEnabled: true),
            DualRoundVideoState(mainCamera: .back, isDualEnabled: false),
            DualRoundVideoState(mainCamera: .front, isDualEnabled: false)
        ] {
            animator.setState(state, animated: true, at: time)
            // (Two seconds: at rest again.)
            for _ in 0 ..< 120 {
                time += 1.0 / 60.0
                let layout = animator.layout(at: time)
                if drawings.insert(Drawing(layout)).inserted {
                    layouts.append(layout)
                }
            }
        }
        return layouts
    }

    /// One camera's circle at rest drawn by `DualRoundVideoDirectRenderer`, as the preview draws it.
    private static func drawDirectly(device: MTLDevice, queue: MTLCommandQueue, to texture: MTLTexture, layout: DualRoundVideoLayout) -> Bool {
        guard let renderer = DualRoundVideoDirectRenderer(device: device), let buffer = Self.pixelBuffer(width: 144, height: 192), let commandBuffer = queue.makeCommandBuffer() else {
            return false
        }
        let picture = DualRoundVideoPipeline.picture(of: buffer)
        let frame = DualRoundVideoCameraFrame(pixelBuffer: buffer, image: picture, orientation: .identity)
        let isDrawn = renderer.render(frame: frame, layout: layout, camera: .front, to: texture, commandBuffer: commandBuffer)
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        return isDrawn
    }

    /// The file's frame of one camera drawn by `DualRoundVideoDirectRenderer.renderSides`, as the pipeline draws it.
    private static func drawFileDirectly(device: MTLDevice, queue: MTLCommandQueue, layout: DualRoundVideoLayout) -> Bool {
        let geometry = DualRoundVideoPipeline.frameGeometry
        guard let renderer = DualRoundVideoDirectRenderer(device: device), let camera = Self.pixelBuffer(width: 144, height: 192), let buffer = Self.pixelBuffer(width: geometry.width, height: geometry.height) else {
            return false
        }
        let picture = DualRoundVideoPipeline.picture(of: camera)
        let frame = DualRoundVideoCameraFrame(pixelBuffer: camera, image: picture, orientation: .identity)
        return renderer.renderSides(frames: [.front: frame], images: [.front: picture], layout: layout, geometry: geometry, into: buffer, queue: queue)
    }

    /// The file's frame and the small pictures of the strip.
    private static func drawFile(_ compositor: DualRoundVideoCompositor, images: [DualCameraPosition: CIImage], layout: DualRoundVideoLayout) -> Bool {
        let geometry = DualRoundVideoPipeline.frameGeometry
        guard let buffer = Self.pixelBuffer(width: geometry.width, height: geometry.height) else {
            return false
        }
        compositor.renderSides(images: images, layout: layout, geometry: geometry, into: buffer)
        return DualRoundVideoPipeline.thumbnail(images: images, layout: layout, context: compositor.context) != nil
    }

    /// About a phone's preview, in pixels (a turn's blur is drawn by its size).
    private static let drawableSide = 1200

    /// As the preview's drawables are.
    private static func drawable(device: MTLDevice) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: self.drawableSide, height: self.drawableSide, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead, .shaderWrite]
        descriptor.storageMode = .private
        return device.makeTexture(descriptor: descriptor)
    }

    /// As a camera's frames come in.
    private static func cameraPicture(width: Int, height: Int) -> CIImage? {
        return Self.pixelBuffer(width: width, height: height).map(DualRoundVideoPipeline.picture(of:))
    }

    private static func pixelBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            kCVPixelBufferMetalCompatibilityKey as String: true
        ] as CFDictionary, &buffer)
        return buffer
    }
}
