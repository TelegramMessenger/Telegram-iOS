import Foundation
import UIKit
import Display
import ComponentFlow
import ComponentDisplayAdapters
import TelegramPresentationData

extension ChatTextInputMediaRecordingButton {
    func updateDoneIcon() {
        let showsDone = self.doneAction != nil
        if showsDone && self.doneIconView == nil {
            let doneIconView = UIImageView(image: UIImage(bundleImageName: "Chat/Context Menu/Read")?.withRenderingMode(.alwaysTemplate))
            doneIconView.tintColor = self.theme.chat.inputPanel.panelControlColor
            doneIconView.contentMode = .center
            doneIconView.isUserInteractionEnabled = false
            doneIconView.frame = self.bounds
            self.insertSubview(doneIconView, at: 0)
            self.doneIconView = doneIconView
        }
        let animated = self.window != nil && !self.doneIconSkipsNextAnimation
        self.doneIconSkipsNextAnimation = false
        if let doneIconView = self.doneIconView {
            self.updateIconVisibility(view: doneIconView, isVisible: showsDone, blurs: true, animated: animated)
        }
        if let view = self.animationView.view {
            self.updateIconVisibility(view: view, isVisible: !showsDone, blurs: true, animated: animated)
        }
        if let animationOutput = self.animationOutput {
            self.updateIconVisibility(view: animationOutput, isVisible: !showsDone, blurs: false, animated: animated)
        }
    }

    private func updateIconVisibility(view: UIView, isVisible: Bool, blurs: Bool, animated: Bool) {
        let layer = view.layer
        layer.removeAnimation(forKey: "opacity")
        layer.removeAnimation(forKey: "transform.scale")
        let blurRadius: CGFloat = 4.0
        if !animated {
            view.isHidden = !isVisible
            if blurs {
                ComponentTransition.immediate.setBlur(layer: layer, radius: 0.0)
            }
        } else if isVisible {
            view.isHidden = false
            if blurs {
                ComponentTransition.immediate.setBlur(layer: layer, radius: blurRadius)
                ComponentTransition.easeInOut(duration: 0.2).setBlur(layer: layer, radius: 0.0)
            }
            layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
            layer.animateSpring(from: 0.4 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.5)
        } else {
            if blurs {
                ComponentTransition.easeInOut(duration: 0.2).setBlur(layer: layer, radius: blurRadius)
            }
            layer.animateScale(from: 1.0, to: 0.4, duration: 0.2, removeOnCompletion: false)
            layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak view] finished in
                guard finished, let view else {
                    return
                }
                view.isHidden = true
                view.layer.removeAnimation(forKey: "opacity")
                view.layer.removeAnimation(forKey: "transform.scale")
            })
        }
    }
}
