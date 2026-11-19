import Foundation
import UIKit
import Display

/// A pane whose islands (the rounded list backgrounds) can show v2's coloured profile through them.
public protocol PeerInfoIslandPane: AnyObject {
    /// The screen-fixed view the islands show through a position-matching portal, as chat bubbles show the wallpaper
    /// (the user's decision of 2026-11-12); nil: the islands take the theme's colour. The change takes `transition`.
    func updateIslandBackgroundSource(_ source: PortalSourceView?, transition: ContainedViewLayoutTransition)
    /// The page's colour around the islands (their corner masks paint it); nil: the theme's grouped background (today's).
    func updateIslandMaskColor(_ color: UIColor?, transition: ContainedViewLayoutTransition)
}

/// An island's see-through background: a portal of a screen-fixed source (`PortalView(matchPosition: true)`), so it
/// shows the part of the source under it wherever the island is, also while it scrolls, inside the island's rounded
/// shape. It lies over the pane's own theme-coloured island and fades in and out over it.
public final class PeerInfoIslandView: UIView {
    private var source: PortalSourceView?
    private var portalView: PortalView?

    public init(cornerRadius: CGFloat) {
        super.init(frame: CGRect())
        self.isUserInteractionEnabled = false
        self.accessibilityElementsHidden = true
        self.clipsToBounds = true
        self.layer.cornerRadius = cornerRadius
        self.alpha = 0.0
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let source = self.source, let portalView = self.portalView {
            source.removePortal(view: portalView)
        }
    }

    public func update(source: PortalSourceView?, transition: ContainedViewLayoutTransition) {
        guard let source else {
            // The portal stays while the island fades out.
            transition.updateAlpha(layer: self.layer, alpha: 0.0)
            return
        }
        if source !== self.source {
            if let previousSource = self.source, let portalView = self.portalView {
                previousSource.removePortal(view: portalView)
                portalView.view.removeFromSuperview()
            }
            self.source = source
            self.portalView = nil
            if let portalView = PortalView(matchPosition: true) {
                portalView.view.isUserInteractionEnabled = false
                portalView.view.frame = self.bounds
                self.addSubview(portalView.view)
                source.addPortal(view: portalView)
                self.portalView = portalView
            }
        }
        transition.updateAlpha(layer: self.layer, alpha: self.portalView != nil ? 1.0 : 0.0)
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        self.portalView?.view.frame = self.bounds
    }
}

/// v2's page colour on a pane's own surface (an island's corner masks, a pane's background), as the page switches between
/// a coloured profile's see-through look (clear) and the plain or grouped colour. A colour growing more opaque holds the
/// previous one until the transition ends; one growing clearer switches at once; between two opaque colours it animates.
/// The page under the surface fades by itself, and a colour fading in or out over it adds to it: a bright band along an
/// island's edge, mid-switch, where the page shows (the user, 2026-11-14: "Groups still have 'flashing' white corners").
/// `set` applies the new colour to the model; `previous` is what `layer` shows under `keyPath` before it.
public func peerInfoApplyPageColor(layer: CALayer, keyPath: String, previous: CGColor?, color: UIColor, transition: ContainedViewLayoutTransition, set: () -> Void) {
    let target = color.cgColor
    if let previous, previous == target {
        return
    }
    set()
    guard case let .animated(duration, curve) = transition, let previous else {
        return
    }
    let fromAlpha = previous.alpha
    let toAlpha = target.alpha
    if toAlpha > fromAlpha + 0.001 {
        // The page fades to this colour under it: shown once the page has.
        layer.animate(from: previous, to: previous, keyPath: keyPath, timingFunction: CAMediaTimingFunctionName.linear.rawValue, duration: duration)
    } else if toAlpha < fromAlpha - 0.001 {
        // The page under it shows from the start.
        layer.removeAnimation(forKey: keyPath)
    } else {
        layer.animate(from: previous, to: target, keyPath: keyPath, timingFunction: curve.timingFunction, duration: duration, mediaTimingFunction: curve.mediaTimingFunction)
    }
}

/// `peerInfoApplyPageColor` for a template image view's tint (an island's corner masks).
public func peerInfoApplyPageTint(view: UIView, color: UIColor, transition: ContainedViewLayoutTransition) {
    // The previous colour only once this has set one: a multiply colour reads opaque white until set (never nil), and a
    // first colour from white would fade in.
    let previous: CGColor? = (view.layer.value(forKey: peerInfoPageTintedKey) as? Bool) == true ? view.layer.layerTintColor : nil
    peerInfoApplyPageColor(layer: view.layer, keyPath: "contentsMultiplyColor", previous: previous, color: color, transition: transition, set: {
        view.tintColor = color
        view.layer.layerTintColor = color.cgColor
        view.layer.setValue(true, forKey: peerInfoPageTintedKey)
    })
}

private let peerInfoPageTintedKey = "peerInfoPageTinted"
