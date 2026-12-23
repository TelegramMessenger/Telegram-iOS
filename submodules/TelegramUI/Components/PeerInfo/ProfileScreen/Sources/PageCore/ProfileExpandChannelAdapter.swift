import Foundation
import UIKit
import CoreList
import ProfileMotion

/// The photo's expansion on the profile's motion clock (`ProfileMotion`'s `.expand` channel), as `ProfilePageMotion` reads
/// it. Under Reduce Motion the spring does not bounce, as the clock's own spring does not.
final class ProfileExpandChannelAdapter: ProfilePageExpandChannel {
    private let motion: ProfileMotion

    init(motion: ProfileMotion) {
        self.motion = motion
    }

    var isRunning: Bool {
        return self.motion.isRunning(.expand)
    }

    var value: CGFloat {
        return self.motion.value(.expand)
    }

    var velocity: CGFloat {
        return self.motion.velocity(.expand)
    }

    var target: CGFloat {
        return self.motion.target(.expand)
    }

    var spring: ScrollSpring? {
        guard let spring = self.motion.spring(.expand) else {
            return nil
        }
        let bounce = self.motion.isReducingMotion ? 0.0 : CGFloat(spring.bounce)
        return ScrollSpring(duration: spring.duration, bounce: bounce)
    }
}
