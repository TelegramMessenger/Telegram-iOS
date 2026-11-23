import Foundation
import UIKit
import Display
import AccountContext
import MediaEditor
import StoryCaptionsModel

private final class DrawingCaptionsDisplayLinkTarget: NSObject {
    private let action: () -> Void

    init(_ action: @escaping () -> Void) {
        self.action = action
    }

    @objc func tick() {
        self.action()
    }
}

private let transparentContents: CGImage? = {
    let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    context?.clear(CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0))
    return context?.makeImage()
}()

/// The canvas object of a `DrawingCaptionsEntity`: draws the captions' state at the editor's playback time into its
/// layer, redrawing only when that state changes.
public final class DrawingCaptionsEntityView: DrawingEntityView {
    var captionsEntity: DrawingCaptionsEntity {
        return self.entity as! DrawingCaptionsEntity
    }

    /// Opens the words' correction screen; set by the editor's tools interaction.
    var requestEdit: (() -> Void)?

    /// The editor's playback position in asset seconds, and the current trim; set by `DrawingEntitiesView`.
    var currentPlaybackTime: (() -> Double?)?
    var videoTrimRange: (() -> Range<Double>?)?
    /// Whether the editor's video is playing now; the display link runs only then.
    var isPlaybackActive: (() -> Bool)?

    /// What the layout depends on. The colour only changes the drawing (`Drawn`), so a colour drag does not relayout.
    private struct LayoutKey: Equatable {
        let words: [CaptionWord]
        let style: CaptionsStyle
        let width: CGFloat

        init(words: [CaptionWord], style: CaptionsStyle, width: CGFloat) {
            var style = style
            style.color = CaptionsColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 1.0)
            self.words = words
            self.style = style
            self.width = width
        }
    }

    private var layoutKey: LayoutKey?
    private var layout: CaptionsLayout?

    private enum Drawn: Equatable {
        case empty
        case state(CaptionsFrameState, pixelScale: CGFloat, color: CaptionsColor)
    }
    private var drawn: Drawn?

    private var displayLink: CADisplayLink?
    private var lastTime: Double = 0.0

    init(context: AccountContext, entity: DrawingCaptionsEntity) {
        super.init(context: context, entity: entity)

        self.isOpaque = false
        self.backgroundColor = nil
        self.layer.contentsGravity = .resize
        self.layer.contents = transparentContents

        self.update(animated: false)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.displayLink?.invalidate()
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if self.window == nil {
            self.stopDisplayLink()
        } else {
            self.redraw(force: true)
            if self.isPlaybackActive?() == true {
                self.startDisplayLink()
            }
        }
    }

    private var isSelected: Bool {
        return self.selectionView != nil
    }

    /// Rebuilds the layout after a change of the words, style or width, then redraws.
    public func updateContent() {
        self.layoutKey = nil
        self.update(animated: false)
    }

    private func currentLayout() -> CaptionsLayout {
        let entity = self.captionsEntity
        let key = LayoutKey(words: entity.payload.words, style: entity.captionsStyle, width: entity.width)
        if let layout = self.layout, self.layoutKey == key {
            return layout
        }
        let layout = CaptionsLayout(words: key.words, style: entity.captionsStyle, width: key.width, measurer: CoreTextCaptionsMeasurer())
        self.layout = layout
        self.layoutKey = key
        self.drawn = nil
        return layout
    }

    public override func update(animated: Bool = false) {
        let entity = self.captionsEntity
        let layout = self.currentLayout()
        let canvasSize = CaptionsCanvas.size(boxSize: layout.boxSize, style: entity.captionsStyle)

        self.bounds = CGRect(origin: .zero, size: canvasSize)
        self.center = entity.position
        self.transform = CGAffineTransformScale(CGAffineTransformMakeRotation(entity.rotation), entity.scale, entity.scale)

        self.redraw(force: false)

        super.update(animated: animated)
    }

    override func updateSelectionView() {
        guard let selectionView = self.selectionView as? DrawingCaptionsEntitySelectionView else {
            return
        }
        self.pushIdentityTransformForMeasurement()

        selectionView.transform = .identity
        let bounds = self.selectionBounds
        let center = bounds.center

        let scale = self.superview?.superview?.layer.value(forKeyPath: "transform.scale.x") as? CGFloat ?? 1.0
        selectionView.center = self.convert(center, to: selectionView.superview)

        selectionView.bounds = CGRect(origin: .zero, size: CGSize(width: (bounds.width * self.captionsEntity.scale) * scale + selectionView.selectionInset * 2.0, height: (bounds.height * self.captionsEntity.scale) * scale + selectionView.selectionInset * 2.0))
        selectionView.transform = CGAffineTransformMakeRotation(self.captionsEntity.rotation)

        self.popIdentityTransformForMeasurement()
    }

    override func makeSelectionView() -> DrawingEntitySelectionView? {
        if let selectionView = self.selectionView {
            return selectionView
        }
        let selectionView = DrawingCaptionsEntitySelectionView()
        selectionView.entityView = self
        return selectionView
    }

    override func selectedTapAction() -> Bool {
        self.requestEdit?()
        return true
    }

    public override func play() {
        self.startDisplayLink()
    }

    public override func pause() {
        self.stopDisplayLink()
        self.redraw(force: false, isPlaying: false)
    }

    public override func seek(to timestamp: Double) {
        self.lastTime = timestamp
        self.redraw(force: false, time: timestamp)
    }

    override func resetToStart() {
        self.seek(to: self.videoTrimRange?()?.lowerBound ?? 0.0)
    }

    override func invalidate() {
        self.stopDisplayLink()
        super.invalidate()
    }

    override func reset() {
        self.stopDisplayLink()
        super.reset()
    }

    private func startDisplayLink() {
        guard self.displayLink == nil else {
            return
        }
        let target = DrawingCaptionsDisplayLinkTarget { [weak self] in
            guard let self else {
                return
            }
            self.redraw(force: false)
            // `play()` also comes from inserting an entity while the video is paused: stop once nothing plays.
            if let isPlaybackActive = self.isPlaybackActive, !isPlaybackActive() {
                self.stopDisplayLink()
            }
        }
        let displayLink = CADisplayLink(target: target, selector: #selector(DrawingCaptionsDisplayLinkTarget.tick))
        displayLink.add(to: .main, forMode: .common)
        self.displayLink = displayLink
    }

    private func stopDisplayLink() {
        self.displayLink?.invalidate()
        self.displayLink = nil
    }

    /// Pixels per point of the view's own bounds: the entity's scale, the canvas' scale on screen and the screen's.
    /// `CaptionsCanvas.image` lowers it further when the image would pass `CaptionsCanvas.maxPixelCount`.
    private var pixelScale: CGFloat {
        var containerScale: CGFloat = 1.0
        if let superview = self.superview, self.window != nil {
            containerScale = superview.convert(CGRect(x: 0.0, y: 0.0, width: 100.0, height: 0.0), to: nil).width / 100.0
        }
        let value = self.captionsEntity.scale * containerScale * UIScreenScale
        return min(4.0, max(0.25, (value * 4.0).rounded(.up) / 4.0))
    }

    /// `isPlaying` overrides the editor's playback state (`pause()` knows it has stopped).
    private func redraw(force: Bool, time: Double? = nil, isPlaying: Bool? = nil) {
        let entity = self.captionsEntity
        let layout = self.currentLayout()
        var time = time ?? self.currentPlaybackTime?() ?? self.lastTime
        if !time.isFinite {
            time = self.lastTime
        }
        self.lastTime = time

        var state = layout.state(at: time, trimRange: self.videoTrimRange?())
        // The dimmed nearest phrase only while paused: during playback an empty state stays transparent and the
        // phrase fades in at its own time, instead of showing dimmed and then snapping to full opacity.
        let isPlaying = isPlaying ?? (self.isPlaybackActive?() ?? false)
        if state.isEmpty && self.isSelected && !isPlaying {
            state = layout.placeholderState(near: time)
        }

        let drawn: Drawn
        if state.isEmpty {
            drawn = .empty
        } else {
            drawn = .state(state, pixelScale: self.pixelScale, color: entity.captionsStyle.color)
        }
        if !force && drawn == self.drawn {
            return
        }
        self.drawn = drawn

        switch drawn {
        case .empty:
            self.layer.contents = transparentContents
        case let .state(state, pixelScale, _):
            let image = CaptionsCanvas.image(state, style: entity.captionsStyle, boxSize: layout.boxSize, scale: pixelScale)
            self.layer.contents = image ?? transparentContents
        }
    }

    /// Called by `DrawingEntitiesView` when the selection leaves this view, so the dimmed placeholder goes away.
    func selectionDidChange() {
        self.redraw(force: false)
    }
}

final class DrawingCaptionsEntitySelectionView: DrawingEntitySelectionView {
    private let border = SimpleShapeLayer()

    private var longPressGestureRecognizer: UILongPressGestureRecognizer?

    override init(frame: CGRect) {
        super.init(frame: frame)

        self.backgroundColor = .clear
        self.isOpaque = false

        self.border.lineCap = .round
        self.border.fillColor = UIColor.clear.cgColor
        self.border.strokeColor = UIColor(rgb: 0xffffff, alpha: 0.75).cgColor
        self.layer.addSublayer(self.border)

        self.snapTool.onSnapUpdated = { [weak self] type, snapped in
            if let self, let entityView = self.entityView {
                entityView.onSnapUpdated(type, snapped)
            }
        }

        let longPressGestureRecognizer = UILongPressGestureRecognizer(target: self, action: #selector(self.handleLongPress(_:)))
        self.addGestureRecognizer(longPressGestureRecognizer)
        self.longPressGestureRecognizer = longPressGestureRecognizer
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var scale: CGFloat = 1.0 {
        didSet {
            self.setNeedsLayout()
        }
    }

    override var selectionInset: CGFloat {
        return 15.0
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        return true
    }

    private let snapTool = DrawingEntitySnapTool()

    @objc private func handleLongPress(_ gestureRecognizer: UILongPressGestureRecognizer) {
        if case .began = gestureRecognizer.state {
            self.longPressed()
        }
    }

    override func handlePan(_ gestureRecognizer: UIPanGestureRecognizer) {
        guard let entityView = self.entityView, let entity = entityView.entity as? DrawingCaptionsEntity else {
            return
        }
        switch gestureRecognizer.state {
        case .began:
            self.tapGestureRecognizer?.isEnabled = false
            self.tapGestureRecognizer?.isEnabled = true

            self.longPressGestureRecognizer?.isEnabled = false
            self.longPressGestureRecognizer?.isEnabled = true

            self.snapTool.maybeSkipFromStart(entityView: entityView, position: entity.position)
            entityView.onInteractionUpdated(true)
        case .changed:
            let delta = gestureRecognizer.translation(in: entityView.superview)
            let velocity = gestureRecognizer.velocity(in: entityView.superview)

            var updatedPosition = entity.position
            updatedPosition.x += delta.x
            updatedPosition.y += delta.y
            updatedPosition = self.snapTool.update(entityView: entityView, velocity: velocity, delta: delta, updatedPosition: updatedPosition, size: entityView.frame.size)

            entity.position = updatedPosition
            entityView.update()

            gestureRecognizer.setTranslation(.zero, in: entityView)
        case .ended, .cancelled:
            self.snapTool.reset()
            entityView.onInteractionUpdated(false)
        default:
            break
        }

        entityView.onPositionUpdated(entity.position)
    }

    override func handlePinch(_ gestureRecognizer: UIPinchGestureRecognizer) {
        guard let entityView = self.entityView as? DrawingCaptionsEntityView else {
            return
        }
        let entity = entityView.captionsEntity

        switch gestureRecognizer.state {
        case .began, .changed:
            if case .began = gestureRecognizer.state {
                entityView.onInteractionUpdated(true)
            }
            let scale = gestureRecognizer.scale
            entity.scale = min(4.0, max(0.1, entity.scale * scale))
            entityView.update()

            gestureRecognizer.scale = 1.0
        case .ended, .cancelled:
            entityView.onInteractionUpdated(false)
        default:
            break
        }
    }

    override func handleRotate(_ gestureRecognizer: UIRotationGestureRecognizer) {
        guard let entityView = self.entityView as? DrawingCaptionsEntityView else {
            return
        }
        let entity = entityView.captionsEntity

        let velocity = gestureRecognizer.velocity
        var updatedRotation = entity.rotation
        var rotation: CGFloat = 0.0

        switch gestureRecognizer.state {
        case .began:
            self.snapTool.maybeSkipFromStart(entityView: entityView, rotation: entity.rotation)
            entityView.onInteractionUpdated(true)
        case .changed:
            rotation = gestureRecognizer.rotation
            updatedRotation += rotation

            updatedRotation = self.snapTool.update(entityView: entityView, velocity: velocity, delta: rotation, updatedRotation: updatedRotation)
            entity.rotation = updatedRotation
            entityView.update()

            gestureRecognizer.rotation = 0.0
        case .ended, .cancelled:
            self.snapTool.rotationReset()
            entityView.onInteractionUpdated(false)
        default:
            break
        }

        entityView.onPositionUpdated(entity.position)
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        return self.bounds.insetBy(dx: -22.0, dy: -22.0).contains(point)
    }

    override func layoutSubviews() {
        let inset = self.selectionInset - 10.0

        let width: CGFloat = self.bounds.width - inset * 2.0
        let height: CGFloat = self.bounds.height - inset * 2.0
        let cornerRadius: CGFloat = 12.0 - self.scale

        let perimeter: CGFloat = 2.0 * (width + height - cornerRadius * (4.0 - .pi))
        let count = 12
        let relativeDashLength: CGFloat = 0.25
        let dashLength = perimeter / CGFloat(count)
        self.border.lineDashPattern = [dashLength * relativeDashLength, dashLength * relativeDashLength] as [NSNumber]

        self.border.lineWidth = 2.0 / self.scale
        self.border.path = UIBezierPath(roundedRect: CGRect(origin: CGPoint(x: inset, y: inset), size: CGSize(width: width, height: height)), cornerRadius: cornerRadius).cgPath
    }
}
