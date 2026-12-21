import Foundation
import UIKit
import Display
import ComponentFlow
import AudioTranscriptionButtonComponent
import LottieAnimationComponent
import MultilineTextComponent
import TelegramPresentationData

/// How long the preview's fade, its pill and the lines below it take to come and go as it opens and folds.
let transcriptionPreviewAnimationDuration: Double = 0.25

/// The chevron's, the pill's and the spoken word's colour in a voice message's bubble (the mockups of 2026-12-15): the
/// media control's, but in a light outgoing bubble with dark text its secondary text's, as the control's is too light
/// there.
func transcriptionForegroundColor(theme: PresentationThemePartedColors, incoming: Bool, isDark: Bool) -> UIColor {
    if incoming || isDark || theme.primaryTextColor.lightness > 0.5 {
        return theme.mediaActiveControlColor
    }
    return theme.secondaryTextColor
}

/// "→A Show transcript" over a transcription's preview (`TranscriptionPreview`). It takes no touches: a tap on it, as one
/// anywhere on the preview, is the file node's.
final class TranscriptionPreviewPill: UIView {
    // The icon is drawn 19pt wide in the middle of the transcription button's 30pt animation.
    private static let iconSize: CGFloat = 30.0
    private static let iconWidth: CGFloat = 19.0
    private static let leftInset: CGFloat = 9.0
    private static let iconSpacing: CGFloat = 6.0
    private static let rightInset: CGFloat = 13.0

    private let icon = ComponentView<Empty>()
    private let title = ComponentView<Empty>()

    static func title(_ text: String, baseFontSize: CGFloat, color: UIColor) -> NSAttributedString {
        return NSAttributedString(string: text, font: Font.medium(floor(baseFontSize * 15.0 / 17.0)), textColor: color)
    }

    static func width(title: NSAttributedString) -> CGFloat {
        return self.leftInset + self.iconWidth + self.iconSpacing + ceil(title.size().width) + self.rightInset
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(title: NSAttributedString, size: CGSize, backgroundColor: UIColor, foregroundColor: UIColor) {
        self.backgroundColor = backgroundColor
        self.layer.cornerRadius = size.height / 2.0

        let iconComponentSize = CGSize(width: TranscriptionPreviewPill.iconSize, height: TranscriptionPreviewPill.iconSize)
        let _ = self.icon.update(
            transition: .immediate,
            component: AnyComponent(LottieAnimationComponent(
                animation: LottieAnimationComponent.AnimationItem(name: "voiceToText", mode: .still(position: .begin)),
                colors: AudioTranscriptionButtonComponent.iconColors(foregroundColor),
                size: iconComponentSize
            )),
            environment: {},
            containerSize: iconComponentSize
        )
        if let iconView = self.icon.view {
            if iconView.superview == nil {
                self.addSubview(iconView)
            }
            iconView.frame = CGRect(origin: CGPoint(x: TranscriptionPreviewPill.leftInset - (TranscriptionPreviewPill.iconSize - TranscriptionPreviewPill.iconWidth) / 2.0, y: floor((size.height - TranscriptionPreviewPill.iconSize) / 2.0)), size: iconComponentSize)
        }

        let titleX = TranscriptionPreviewPill.leftInset + TranscriptionPreviewPill.iconWidth + TranscriptionPreviewPill.iconSpacing
        let titleSize = self.title.update(
            transition: .immediate,
            component: AnyComponent(MultilineTextComponent(text: .plain(title), maximumNumberOfLines: 1)),
            environment: {},
            containerSize: CGSize(width: max(0.0, size.width - titleX - TranscriptionPreviewPill.rightInset + 1.0), height: 100.0)
        )
        if let titleView = self.title.view {
            if titleView.superview == nil {
                self.addSubview(titleView)
            }
            titleView.frame = CGRect(origin: CGPoint(x: titleX, y: floorToScreenPixels((size.height - titleSize.height) / 2.0)), size: titleSize)
        }
    }
}

/// The mask of a transcription's text: its preview's fade (`TranscriptionPreview.maskImage`) and, over it, everything, which
/// fades in as the text opens and out as it folds to the preview.
final class TranscriptionPreviewMaskView: UIView {
    private struct Geometry: Equatable {
        let preview: TranscriptionPreview
        let width: CGFloat
        let inset: CGFloat
        let pillFrame: CGRect
    }

    private let fadeView = UIImageView()
    private let wholeView = UIView()
    private var geometry: Geometry?
    private(set) var showsWhole = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.wholeView.backgroundColor = .black
        self.wholeView.alpha = 0.0
        self.addSubview(self.fadeView)
        self.addSubview(self.wholeView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(preview: TranscriptionPreview, width: CGFloat, inset: CGFloat, pillFrame: CGRect) {
        let geometry = Geometry(preview: preview, width: width, inset: inset, pillFrame: pillFrame)
        if self.geometry != geometry {
            self.geometry = geometry
            let size = CGSize(width: width, height: preview.height)
            self.fadeView.image = preview.maskImage(size: size, inset: inset, pillFrame: pillFrame)
            self.fadeView.frame = CGRect(origin: CGPoint(), size: size)
        }
    }

    /// Covers the text as it is now: on its way to the preview the mask still covers the whole one.
    func updateWhole(size: CGSize) {
        self.wholeView.frame = CGRect(origin: CGPoint(), size: CGSize(width: size.width, height: max(size.height, self.wholeView.frame.height)))
    }

    /// How much of the whole text is shown on the screen now.
    var presentedWholeAlpha: CGFloat {
        return CGFloat((self.wholeView.layer.presentation() ?? self.wholeView.layer).opacity)
    }

    /// From what is on the screen now, so that a tap in the middle turns it around.
    func setShowsWhole(_ showsWhole: Bool, duration: Double?, completion: (() -> Void)? = nil) {
        let previousAlpha = self.presentedWholeAlpha
        self.showsWhole = showsWhole
        self.wholeView.alpha = showsWhole ? 1.0 : 0.0
        self.wholeView.layer.removeAnimation(forKey: "opacity")
        if let duration {
            self.wholeView.layer.animateAlpha(from: previousAlpha, to: showsWhole ? 1.0 : 0.0, duration: duration, completion: { finished in
                if finished {
                    completion?()
                }
            })
        } else {
            completion?()
        }
    }
}

/// The tint behind the word being said, under the transcription's text: it moves along a line, and fades from one line to
/// another.
final class TranscriptionWordTintView: UIView {
    private static let cornerRadius: CGFloat = 6.0
    private static let duration: Double = 0.15
    /// Most of the way in the first frames: the word takes its colour at once, and a short one is over in 0.1 s.
    private static let moveTiming = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1.0)

    private var rects: [CGRect] = []
    private var tintLayers: [SimpleLayer] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// `rects`: the word's, one a line (`transcriptionWordTintRects`); none while nothing is said.
    func update(rects: [CGRect], color: UIColor, animated: Bool) {
        let previousRects = self.rects
        self.rects = rects
        if rects == previousRects {
            for tintLayer in self.tintLayers {
                tintLayer.backgroundColor = color.cgColor
            }
            return
        }
        if rects.count == 1, previousRects.count == 1, abs(rects[0].minY - previousRects[0].minY) < 1.0, let tintLayer = self.tintLayers.first {
            let previousFrame = (tintLayer.presentation() ?? tintLayer).frame
            tintLayer.backgroundColor = color.cgColor
            tintLayer.frame = rects[0]
            if animated {
                tintLayer.animateFrame(from: previousFrame, to: rects[0], duration: TranscriptionWordTintView.duration, mediaTimingFunction: TranscriptionWordTintView.moveTiming)
            }
            return
        }
        for tintLayer in self.tintLayers {
            if animated {
                let previousAlpha = CGFloat((tintLayer.presentation() ?? tintLayer).opacity)
                tintLayer.opacity = 0.0
                tintLayer.animateAlpha(from: previousAlpha, to: 0.0, duration: TranscriptionWordTintView.duration, completion: { [weak tintLayer] _ in
                    tintLayer?.removeFromSuperlayer()
                })
            } else {
                tintLayer.removeFromSuperlayer()
            }
        }
        self.tintLayers = rects.map { rect in
            let tintLayer = SimpleLayer()
            tintLayer.cornerRadius = TranscriptionWordTintView.cornerRadius
            tintLayer.cornerCurve = .continuous
            tintLayer.backgroundColor = color.cgColor
            tintLayer.frame = rect
            self.layer.addSublayer(tintLayer)
            if animated {
                tintLayer.animateAlpha(from: 0.0, to: 1.0, duration: TranscriptionWordTintView.duration)
            }
            return tintLayer
        }
    }
}
