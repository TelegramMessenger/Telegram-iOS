import Foundation
import UIKit
import Display
import AccountContext
import NavigationBarNode
import NavigationBarComponent
import NavigationExpansionTransition

/// Today's QR key (`PeerInfoScreen.openQrCode(fromNavigationButton:)`): the chat's QR screen, temporary while the
/// account has no username and hides its phone number from discovery; from the bar's key it expands out of the key's
/// capsule once prepared (`prepareForNavigationExpansion`), and collapses back into it.
extension SettingsScreen {
    func openQrCode(fromNavigationButton: Bool) {
        guard let data = self.currentData, let peer = data.peer else {
            return
        }
        var temporary = false
        if data.globalSettings?.privacySettings?.phoneDiscoveryEnabled == false && (peer.addressName ?? "").isEmpty {
            temporary = true
        }
        let qrController = self.context.sharedContext.makeChatQrCodeScreen(context: self.context, peer: peer, threadId: nil, temporary: temporary)
        if fromNavigationButton, let qrController = qrController as? ChatQrCodeScreen {
            guard !self.isPreparingQrCode else {
                return
            }
            self.isPreparingQrCode = true
            let layout = (self.parent as? ViewController)?.currentlyAppliedLayout ?? self.currentlyAppliedLayout
            qrController.prepareForNavigationExpansion(layout: layout, ready: { [weak self] in
                guard let self else {
                    return
                }
                self.isPreparingQrCode = false
                guard self.view.window != nil else {
                    return
                }
                self.expansionQrCodeToPush = qrController
                self.push(qrController)
            })
            return
        }
        self.push(qrController)
    }

    /// The QR screen's expansion out of the bar's left capsule (push) and back (pop).
    func settingsQrExpansionSource(above controller: ViewController, operation: NavigationExpansionOperation) -> NavigationExpansionSource? {
        switch operation {
        case .push:
            guard let qrCode = self.expansionQrCodeToPush, qrCode === controller else {
                return nil
            }
            self.expansionQrCodeToPush = nil
        case .pop, .interactivePop:
            guard let qrCode = self.expandedQrCode, qrCode === controller else {
                return nil
            }
        }
        guard self.isNodeLoaded, let navigationBar = self.navigationBar as? NavigationBarNode else {
            return nil
        }
        if case .push = operation {
            self.expandedQrCode = controller
        }
        return SettingsQrCodeExpansionSource(navigationBar: navigationBar)
    }
}

/// Today's `PeerInfoQrCodeExpansionSource`: lends the bar's left capsule (the QR key) as the expansion's origin.
final class SettingsQrCodeExpansionSource: NavigationExpansionSourceProviding {
    private weak var navigationBar: NavigationBarNode?
    private var isLent = false

    init(navigationBar: NavigationBarNode) {
        self.navigationBar = navigationBar
    }

    var expansionBarExclusions: NavigationBarTransitionExclusions {
        return .none
    }

    func lendExpansionSource(in screenView: UIView) -> NavigationExpansionSourceLoan? {
        guard let navigationBar = self.navigationBar, let capsule = navigationBar.lendLeftCapsule(in: screenView) else {
            return nil
        }
        self.isLent = true
        var press = ExpansionPress.none
        press.origin = max(0.0, (capsule.pressScale - 1.0) / (ExpansionChoreography.liftPoints / max(1.0, capsule.frame.width)))
        return NavigationExpansionSourceLoan(origin: capsule.frame, originTint: capsule.tint, isDark: capsule.isDark, companion: nil, companionPhotoDiameter: 0.0, companionView: nil, labels: [], press: press, originContent: capsule.content)
    }

    func returnExpansionSource() {
        guard self.isLent else {
            return
        }
        self.isLent = false
        self.navigationBar?.returnLeftCapsule()
    }
}
