import Foundation
import CoreMotion
import Camera

final class ChatCameraOrientationSampler {
    private let motionManager = CMMotionManager()
    private(set) var orientation: CameraVideoOrientation = .portrait

    func start() {
        guard self.motionManager.isAccelerometerAvailable, !self.motionManager.isAccelerometerActive else {
            return
        }
        self.motionManager.accelerometerUpdateInterval = 0.1
        self.motionManager.startAccelerometerUpdates(to: .main, withHandler: { [weak self] data, _ in
            guard let self, let acceleration = data?.acceleration else {
                return
            }
            self.orientation = CameraVideoOrientation(gravityX: acceleration.x, gravityY: acceleration.y, gravityZ: acceleration.z, previous: self.orientation)
        })
    }

    func stop() {
        self.motionManager.stopAccelerometerUpdates()
    }

    deinit {
        self.motionManager.stopAccelerometerUpdates()
    }
}
