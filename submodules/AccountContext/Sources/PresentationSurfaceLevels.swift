import Foundation
import Display

public extension PresentationSurfaceLevel {
    static let calls = PresentationSurfaceLevel(rawValue: 1)
    static let overlayMedia = PresentationSurfaceLevel(rawValue: 2)
    static let notifications = PresentationSurfaceLevel(rawValue: 3)
    /// The SIM-binding block (India): in the window's top layer, over the covering view, below the passcode lock.
    static let simBinding = PresentationSurfaceLevel(rawValue: 4)
    static let passcode = PresentationSurfaceLevel(rawValue: 5)
    static let update = PresentationSurfaceLevel(rawValue: 6)
}
