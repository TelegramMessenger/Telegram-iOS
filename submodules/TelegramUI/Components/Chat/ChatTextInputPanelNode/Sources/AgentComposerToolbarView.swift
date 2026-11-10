import Foundation
import UIKit
import Display
import TelegramPresentationData
import ComponentFlow
import GlassBackgroundComponent

/// The agent composer's bottom row, inside the input container: the attachment button and one chip for the model and
/// the effort ("Opus 5.5 Max": the model in the primary color, the effort in gray).
/// The emoji button and the mic/send button share the row but stay the panel's own nodes, placed at its right end.
final class AgentComposerToolbarView: UIView {
    /// The chip is its menu's morph source. UIKit's morph goes astray when its source takes a touch while it runs (a tap
    /// on the chip as its menu closes sends the menu up and the chip back down from there), so the chip takes none:
    /// its button is a sibling laid over it by the toolbar.
    final class Chip: UIView {
        let button: HighlightTrackingButton
        private let contentView: UIView
        private let backgroundView: UIView
        private let titleView: ImmediateTextView
        private let effortView: ImmediateTextView
        /// At Max the chip carries a little of the slider's Max, quietly: a violet capsule with faint dust drifting
        /// inside.
        private var maxDustLayer: CAEmitterLayer?

        var action: ((Chip) -> Void)?

        override init(frame: CGRect) {
            self.button = HighlightTrackingButton()
            self.contentView = UIView()
            self.contentView.isUserInteractionEnabled = false
            self.backgroundView = UIView()
            self.backgroundView.isUserInteractionEnabled = false
            self.backgroundView.clipsToBounds = true
            self.titleView = ImmediateTextView()
            self.titleView.isUserInteractionEnabled = false
            self.titleView.maximumNumberOfLines = 1
            self.effortView = ImmediateTextView()
            self.effortView.isUserInteractionEnabled = false
            self.effortView.maximumNumberOfLines = 1

            super.init(frame: frame)

            self.contentView.addSubview(self.backgroundView)
            self.contentView.addSubview(self.titleView)
            self.contentView.addSubview(self.effortView)
            self.addSubview(self.contentView)
            self.isUserInteractionEnabled = false

            self.button.highligthedChanged = { [weak self] highlighted in
                guard let self else {
                    return
                }
                if highlighted {
                    self.contentView.alpha = 0.6
                } else {
                    let transition: ContainedViewLayoutTransition = .animated(duration: 0.2, curve: .easeInOut)
                    transition.updateAlpha(layer: self.contentView.layer, alpha: 1.0)
                }
            }
            self.button.addTarget(self, action: #selector(self.pressed), for: .touchUpInside)

            // The chip's menu grows out of the chip (iOS 26 liquid morph). The chip is not glass, so the morph takes
            // its outline from the layer's corner radius, which draws nothing as the layer does not clip.
            self.morphsIntoContextMenu = true
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        @objc private func pressed() {
            self.action?(self)
        }

        /// `isAction`: the chip is a button that does something ("Add Your Key"), its title in the accent color.
        func update(model: String, effort: String, isMax: Bool, isAction: Bool, theme: PresentationTheme, height: CGFloat) -> CGSize {
            let sideInset: CGFloat = 12.0
            let isDark = theme.overallDarkAppearance

            // A long model name ("Llama 3.3 Nemotron Super 49B") is cut short, never the effort after it.
            let maxTextWidth: CGFloat = 200.0

            // A model without effort shows its name alone.
            var effortSize = CGSize()
            var effortSpacing: CGFloat = 0.0
            if !effort.isEmpty {
                let effortColor: UIColor
                if isMax {
                    effortColor = isDark ? UIColor(rgb: 0xb18cff) : UIColor(rgb: 0x7b45ff)
                } else {
                    effortColor = theme.list.itemSecondaryTextColor
                }
                self.effortView.attributedText = NSAttributedString(string: effort, font: Font.medium(15.0), textColor: effortColor)
                effortSize = self.effortView.updateLayout(CGSize(width: maxTextWidth, height: height))
                effortSpacing = 4.0
            }
            self.effortView.isHidden = effort.isEmpty

            self.titleView.attributedText = NSAttributedString(string: model, font: Font.medium(15.0), textColor: isAction ? theme.chat.inputPanel.panelControlAccentColor : theme.chat.inputPanel.primaryTextColor)
            let titleSize = self.titleView.updateLayout(CGSize(width: max(40.0, maxTextWidth - effortSize.width - effortSpacing), height: height))

            let size = CGSize(width: ceil(titleSize.width + effortSpacing + effortSize.width) + sideInset * 2.0, height: height)
            self.titleView.frame = CGRect(origin: CGPoint(x: sideInset, y: floorToScreenPixels((height - titleSize.height) * 0.5)), size: titleSize)
            self.effortView.frame = CGRect(origin: CGPoint(x: sideInset + titleSize.width + effortSpacing, y: floorToScreenPixels((height - effortSize.height) * 0.5)), size: effortSize)

            if isMax {
                // At Max the capsule takes the violet of the Max slider instead of gray.
                self.backgroundView.backgroundColor = isDark ? UIColor(rgb: 0x8f6bff, alpha: 0.26) : UIColor(rgb: 0x7b45ff, alpha: 0.12)
            } else {
                self.backgroundView.backgroundColor = theme.chat.inputPanel.primaryTextColor.withMultipliedAlpha(0.06)
            }
            self.backgroundView.layer.cornerRadius = height * 0.5
            self.layer.cornerRadius = height * 0.5
            self.contentView.frame = CGRect(origin: CGPoint(), size: size)
            self.backgroundView.frame = CGRect(origin: CGPoint(), size: size)
            self.updateMaxDust(isMax: isMax, size: size)

            return size
        }

        private func updateMaxDust(isMax: Bool, size: CGSize) {
            if !isMax {
                if let maxDustLayer = self.maxDustLayer {
                    self.maxDustLayer = nil
                    maxDustLayer.removeFromSuperlayer()
                }
                return
            }
            let dustLayer: CAEmitterLayer
            if let current = self.maxDustLayer {
                dustLayer = current
            } else {
                dustLayer = CAEmitterLayer()
                dustLayer.emitterShape = .rectangle
                dustLayer.emitterMode = .surface
                dustLayer.emitterCells = ([0x9b6bff, 0xc9a8ff] as [UInt32]).map { color in
                    let cell = makeAgentComposerParticleCell(name: "dust", image: agentComposerSandImage)
                    cell.birthRate = 5.0
                    cell.lifetime = 2.6
                    cell.lifetimeRange = 0.8
                    cell.velocity = 6.0
                    cell.velocityRange = 5.0
                    cell.emissionRange = .pi * 2.0
                    cell.xAcceleration = 2.5
                    cell.scale = 0.22
                    cell.scaleRange = 0.1
                    cell.alphaRange = 0.3
                    cell.alphaSpeed = -0.3
                    cell.color = UIColor(rgb: color, alpha: 0.45).cgColor
                    return cell
                }
                self.backgroundView.layer.addSublayer(dustLayer)
                self.maxDustLayer = dustLayer
            }
            dustLayer.frame = CGRect(origin: CGPoint(), size: size)
            dustLayer.emitterPosition = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            dustLayer.emitterSize = CGSize(width: max(1.0, size.width - 8.0), height: max(1.0, size.height - 8.0))
        }
    }

    /// The attachment menu grows out of the glass the attachment button sits on and hides it meanwhile. This glass draws
    /// nothing (the button is plain, inside the composer's glass), but gives the menu the button's own glass to take,
    /// rather than the whole composer.
    let attachmentGlassView: GlassBackgroundView
    let attachmentButton: HighlightTrackingButton
    private let attachmentIconView: UIImageView
    let chip: Chip

    override init(frame: CGRect) {
        self.attachmentGlassView = GlassBackgroundView()
        self.attachmentButton = HighlightTrackingButton()
        self.attachmentIconView = UIImageView()
        self.attachmentIconView.isUserInteractionEnabled = false
        self.chip = Chip()

        super.init(frame: frame)

        self.attachmentGlassView.contentView.addSubview(self.attachmentIconView)
        self.attachmentGlassView.contentView.addSubview(self.attachmentButton)
        self.addSubview(self.attachmentGlassView)
        self.addSubview(self.chip)
        self.addSubview(self.chip.button)

        self.attachmentButton.highligthedChanged = { [weak self] highlighted in
            guard let self else {
                return
            }
            if highlighted {
                self.attachmentIconView.alpha = 0.6
            } else {
                let transition: ContainedViewLayoutTransition = .animated(duration: 0.2, curve: .easeInOut)
                transition.updateAlpha(layer: self.attachmentIconView.layer, alpha: 1.0)
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(size: CGSize, theme: PresentationTheme, glassTintColor: GlassBackgroundView.TintColor, modelTitle: String, effortTitle: String, isMax: Bool, isChipAction: Bool = false, isChipHidden: Bool, isAttachmentEnabled: Bool, transition: ContainedViewLayoutTransition) {
        let chipHeight: CGFloat = 34.0

        // Measured from the design: the attachment icon is centred 25pt from the container's left edge and the chip
        // starts at 45.3pt.
        let attachmentFrame = CGRect(origin: CGPoint(x: 5.0, y: floorToScreenPixels((size.height - 40.0) * 0.5)), size: CGSize(width: 40.0, height: 40.0))
        transition.updateFrame(view: self.attachmentGlassView, frame: attachmentFrame)
        self.attachmentGlassView.update(size: attachmentFrame.size, cornerRadius: attachmentFrame.height * 0.5, isDark: theme.overallDarkAppearance, tintColor: glassTintColor, isVisible: false, transition: ComponentTransition(transition))
        let attachmentBounds = CGRect(origin: CGPoint(), size: attachmentFrame.size)
        transition.updateFrame(view: self.attachmentButton, frame: attachmentBounds)
        self.attachmentButton.isEnabled = isAttachmentEnabled
        if self.attachmentIconView.image == nil {
            self.attachmentIconView.image = UIImage(bundleImageName: "Chat/Input/Text/IconAttachment")?.withRenderingMode(.alwaysTemplate)
        }
        self.attachmentIconView.tintColor = theme.chat.inputPanel.panelControlColor
        if let image = self.attachmentIconView.image {
            transition.updateFrame(view: self.attachmentIconView, frame: image.size.centered(in: attachmentBounds))
        }
        self.attachmentIconView.alpha = isAttachmentEnabled ? 1.0 : 0.4

        let chipSize = self.chip.update(model: modelTitle, effort: effortTitle, isMax: isMax, isAction: isChipAction, theme: theme, height: chipHeight)
        let chipFrame = CGRect(origin: CGPoint(x: 45.3, y: floorToScreenPixels((size.height - chipHeight) * 0.5)), size: chipSize)
        transition.updateFrame(view: self.chip, frame: chipFrame)
        transition.updateFrame(view: self.chip.button, frame: chipFrame)
        transition.updateAlpha(layer: self.chip.layer, alpha: isChipHidden ? 0.0 : 1.0)
        self.chip.button.isUserInteractionEnabled = !isChipHidden
    }

    /// Only the buttons take touches: the rest of the row, which in the collapsed composer is the whole field, passes
    /// them on to the text.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let result = super.hitTest(point, with: event)
        if result === self {
            return nil
        }
        return result
    }
}
