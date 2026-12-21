import Foundation
import UIKit
import Display
import TelegramPresentationData
import ComponentFlow
import GlassBackgroundComponent
import AppBundle

/// The extra side inset of a bottom panel's controls with a small bottom inset on a screen with rounded corners, which
/// they keep clear of (the chat's bottom panels: `chatInputPanelCompactBottomSideInset`).
public func glassBottomPanelCompactSideInset(bottomInset: CGFloat, deviceMetrics: DeviceMetrics) -> CGFloat {
    if bottomInset <= 32.0 && deviceMetrics.screenCornerRadius > 0.0 {
        return 18.0
    } else {
        return 0.0
    }
}

/// A round glass button with a template icon: the buttons of the chat's message selection panel, and of the selection
/// panels that look like it.
public final class GlassIconButtonView: UIView {
    private struct Params: Equatable {
        let theme: PresentationTheme
        let preferClearGlass: Bool
        let size: CGSize

        init(theme: PresentationTheme, preferClearGlass: Bool, size: CGSize) {
            self.theme = theme
            self.preferClearGlass = preferClearGlass
            self.size = size
        }

        static func ==(lhs: Params, rhs: Params) -> Bool {
            if lhs.theme !== rhs.theme {
                return false
            }
            if lhs.preferClearGlass != rhs.preferClearGlass {
                return false
            }
            if lhs.size != rhs.size {
                return false
            }
            return true
        }
    }

    /// The size of the buttons in a selection panel's row.
    public static let rowButtonSize = CGSize(width: 40.0, height: 40.0)

    private let backgroundView: GlassBackgroundView
    public let button: HighlightTrackingButton
    private let iconView: GlassBackgroundView.ContentImageView

    private var params: Params?

    /// Dims the button. It stops taking taps too unless `isImplicitlyDisabledInteractive` is set.
    public var isImplicitlyDisabled: Bool = false {
        didSet {
            self.updateIsEnabled()
        }
    }

    /// Whether an implicitly disabled button still takes taps (as `ButtonNode`'s does), for a press handler that explains
    /// why the action is unavailable.
    public var isImplicitlyDisabledInteractive: Bool = false {
        didSet {
            self.updateIsEnabled()
        }
    }

    public var isEnabled: Bool = true {
        didSet {
            self.updateIsEnabled()
        }
    }

    public var icon: String? {
        didSet {
            if self.icon == oldValue {
                return
            }
            if let icon = self.icon {
                self.iconView.image = UIImage(bundleImageName: icon)?.withRenderingMode(.alwaysTemplate)
            } else {
                self.iconView.image = nil
            }
            if let params = self.params {
                self.updateImpl(params: params, transition: .immediate)
            }
        }
    }

    /// The source for a context menu this button opens: its glass, which morphs into the menu.
    public var menuSourceView: UIView {
        return self.backgroundView
    }

    override public init(frame: CGRect) {
        self.backgroundView = GlassBackgroundView()
        self.backgroundView.morphsIntoContextMenu = true

        self.iconView = GlassBackgroundView.ContentImageView()
        self.backgroundView.contentView.addSubview(self.iconView)

        self.button = HighlightTrackingButton()
        self.backgroundView.contentView.addSubview(self.button)

        super.init(frame: frame)

        self.addSubview(self.backgroundView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func update(theme: PresentationTheme, preferClearGlass: Bool, size: CGSize, transition: ComponentTransition) {
        let params = Params(theme: theme, preferClearGlass: preferClearGlass, size: size)
        if self.params != params {
            self.iconView.tintColor = params.theme.chat.inputPanel.panelControlColor
            self.params = params
            self.updateImpl(params: params, transition: transition)
        }
    }

    private func updateImpl(params: Params, transition: ComponentTransition) {
        let isEnabled = self.isEnabled && !self.isImplicitlyDisabled
        let isInteractive = self.isEnabled && (!self.isImplicitlyDisabled || self.isImplicitlyDisabledInteractive)

        if let image = self.iconView.image {
            let iconFrame = image.size.centered(in: CGRect(origin: CGPoint(), size: params.size))
            transition.setFrame(view: self.iconView, frame: iconFrame)
        }

        transition.setFrame(view: self.button, frame: CGRect(origin: CGPoint(), size: params.size))

        transition.setFrame(view: self.backgroundView, frame: CGRect(origin: CGPoint(), size: params.size))
        self.backgroundView.update(size: params.size, cornerRadius: min(params.size.width, params.size.height) * 0.5, isDark: params.theme.overallDarkAppearance, tintColor: .init(kind: params.preferClearGlass ? .clear : .panel), isInteractive: true, transition: transition)
        self.backgroundView.isUserInteractionEnabled = isInteractive

        self.iconView.alpha = isEnabled ? 1.0 : 0.5
        self.iconView.tintMask.alpha = self.iconView.alpha

        self.button.isEnabled = isInteractive
        self.accessibilityTraits = isInteractive ? .button : [.button, .notEnabled]
    }

    private func updateIsEnabled() {
        if let params = self.params {
            self.updateImpl(params: params, transition: .immediate)
        }
    }

    /// How far a selection panel's row steps in from each side, past the panel's own side insets.
    public static func rowSideInset(bottomInset: CGFloat, deviceMetrics: DeviceMetrics) -> CGFloat {
        return 8.0 + glassBottomPanelCompactSideInset(bottomInset: bottomInset, deviceMetrics: deviceMetrics)
    }
    
    /// The frames of a selection panel's row of `count` buttons, spread evenly from `leftInset` to `rightInset` (the
    /// last one pinned to the right edge), at the top of a panel `width` wide.
    public static func rowFrames(count: Int, width: CGFloat, leftInset: CGFloat, rightInset: CGFloat, buttonSize: CGSize = GlassIconButtonView.rowButtonSize) -> [CGRect] {
        if count <= 0 {
            return []
        }
        let availableWidth = width - leftInset - rightInset
        let spacing: CGFloat = count > 1 ? floor((availableWidth - buttonSize.width * CGFloat(count)) / CGFloat(count - 1)) : 0.0
        var frames: [CGRect] = []
        var offset: CGFloat = leftInset
        for i in 0 ..< count {
            if i == count - 1 {
                frames.append(CGRect(origin: CGPoint(x: width - rightInset - buttonSize.width, y: 0.0), size: buttonSize))
            } else {
                frames.append(CGRect(origin: CGPoint(x: offset, y: 0.0), size: buttonSize))
            }
            offset += buttonSize.width + spacing
        }
        return frames
    }
}
