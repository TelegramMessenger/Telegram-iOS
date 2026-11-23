import Foundation
import UIKit
import Display

/// A gaussian blur on `layer` animated between two radii (after `delay`, at `from` until then), removed at the end if it
/// ends at zero.
public func chatInputDictationAnimateBlur(layer: CALayer, from: CGFloat, to: CGFloat, duration: Double, delay: Double = 0.0) {
    guard let blur = CALayer.blur() else {
        return
    }
    blur.setValue(to as NSNumber, forKey: "inputRadius")
    layer.filters = [blur]
    layer.animate(from: from as NSNumber, to: to as NSNumber, keyPath: "filters.gaussianBlur.inputRadius", timingFunction: CAMediaTimingFunctionName.easeOut.rawValue, duration: duration, delay: delay, removeOnCompletion: true, completion: { [weak layer] _ in
        if to == 0.0 {
            layer?.filters = nil
        }
    })
}
