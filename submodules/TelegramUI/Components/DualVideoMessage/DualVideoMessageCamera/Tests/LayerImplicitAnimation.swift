import QuartzCore

/// Whether a change of `key` on `layer`, on screen, is drawn at once rather than animated: the first answers of the
/// layer's search for an action (`-[CALayer actionForKey:]`: its delegate, then its `actions`) stop it with `NSNull`.
/// Asked of the answers themselves because a layer that has never been on screen gets no action at all, and a test's
/// layers cannot be (no window in this process), so `action(forKey:)` and `animationKeys()` would tell nothing.
func layerChangesAtOnce(_ layer: CALayer, forKey key: String) -> Bool {
    if let answer = layer.delegate?.action?(for: layer, forKey: key) {
        return answer is NSNull
    }
    return layer.actions?[key] is NSNull
}
