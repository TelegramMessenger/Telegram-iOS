import Foundation
import UIKit
import Display
import StoryCaptionsModel

private final class VideoCaptionsDisplayLinkTarget {
    private let action: () -> Void

    init(_ action: @escaping () -> Void) {
        self.action = action
    }

    @objc func tick() {
        self.action()
    }
}

/// The caption's line over a video: the phrase at `currentTime` with the word being spoken on a plate, drawn as a captions
/// object's word-highlight style is. Its owner sets the frame (`size(width:)`); the line is at the bottom.
public final class VideoCaptionsView: UIView {
    /// The video's playback position (seconds), read every frame; nil draws nothing.
    public var currentTime: (() -> Double?)?

    private let imageLayer = SimpleLayer()
    private var displayLink: CADisplayLink?

    private var words: [CaptionWord] = []
    private var style: CaptionsStyle
    private var lineWidth: CGFloat = 0.0
    private var layout: CaptionsLayout?
    private var layoutGeneration = 0
    private var drawnState: CaptionsFrameState?

    override public init(frame: CGRect) {
        self.style = VideoCaptionsView.style(fontSize: 17.0)
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.isAccessibilityElement = false
        self.imageLayer.contentsGravity = .resize
        self.layer.addSublayer(self.imageLayer)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    deinit {
        self.displayLink?.invalidate()
    }

    private static func style(fontSize: CGFloat) -> CaptionsStyle {
        return CaptionsStyle(animation: .wordHighlight, alignment: .center, background: .regular, fontName: nil, fontSize: fontSize, color: CaptionsColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0))
    }

    /// The view's size for `width`; `fontSize` the captions'.
    public func size(width: CGFloat, fontSize: CGFloat) -> CGSize {
        let style = VideoCaptionsView.style(fontSize: fontSize)
        let lineHeight = CoreTextCaptionsMeasurer().lineHeight(face: .system(bold: true), fontSize: fontSize)
        return CGSize(width: width, height: ceil(lineHeight + CaptionsCanvas.margin(style: style) * 2.0))
    }

    public func update(words: [CaptionWord]) {
        if self.words != words {
            self.words = words
            self.updateLayout()
        }
    }

    public func update(fontSize: CGFloat, width: CGFloat) {
        let style = VideoCaptionsView.style(fontSize: fontSize)
        let lineWidth = max(1.0, floor(width - CaptionsCanvas.margin(style: style) * 2.0))
        if self.style != style || self.lineWidth != lineWidth {
            self.style = style
            self.lineWidth = lineWidth
            self.updateLayout()
        }
    }

    /// Off the main queue: a long video has thousands of words to measure.
    private func updateLayout() {
        self.layoutGeneration += 1
        let generation = self.layoutGeneration
        let words = self.words
        let style = self.style
        let lineWidth = self.lineWidth
        guard !words.isEmpty, lineWidth > 1.0 else {
            self.layout = nil
            self.redraw()
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let layout = CaptionsLayout(words: words, style: style, width: lineWidth, measurer: CoreTextCaptionsMeasurer(), phrasing: .line)
            DispatchQueue.main.async {
                guard let self, self.layoutGeneration == generation else {
                    return
                }
                self.layout = layout
                self.drawnState = nil
                self.redraw()
            }
        }
    }

    override public func didMoveToWindow() {
        super.didMoveToWindow()

        if self.window != nil {
            if self.displayLink == nil {
                let target = VideoCaptionsDisplayLinkTarget { [weak self] in
                    self?.redraw()
                }
                let displayLink = CADisplayLink(target: target, selector: #selector(VideoCaptionsDisplayLinkTarget.tick))
                displayLink.add(to: .main, forMode: .common)
                self.displayLink = displayLink
            }
        } else {
            self.displayLink?.invalidate()
            self.displayLink = nil
        }
    }

    private func redraw() {
        // Read even with nothing to draw: the owner follows the position here.
        let time = self.currentTime?()
        let state: CaptionsFrameState
        if let layout = self.layout, let time, time.isFinite {
            state = layout.state(at: time, trimRange: nil)
        } else {
            state = CaptionsFrameState()
        }
        if self.drawnState == state {
            return
        }
        self.drawnState = state

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let layout = self.layout, let image = CaptionsCanvas.image(state, style: self.style, boxSize: layout.boxSize, scale: UIScreenScale) {
            let size = CaptionsCanvas.size(boxSize: layout.boxSize, style: self.style)
            self.imageLayer.contents = image
            self.imageLayer.bounds = CGRect(origin: CGPoint(), size: size)
            self.updateImagePosition()
        } else {
            self.imageLayer.contents = nil
        }
        CATransaction.commit()
    }

    private func updateImagePosition() {
        self.imageLayer.position = CGPoint(x: self.bounds.midX, y: self.bounds.maxY - self.imageLayer.bounds.height / 2.0)
    }

    override public func layoutSubviews() {
        super.layoutSubviews()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.updateImagePosition()
        CATransaction.commit()
    }
}
