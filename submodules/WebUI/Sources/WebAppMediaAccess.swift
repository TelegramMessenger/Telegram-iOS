import Foundation
import AVFoundation

/// A mini app's access to the camera or the microphone, as the `media_access_*` events report it.
enum WebAppMediaAccessStatus: String {
    case notRequested = "not_requested"
    case granted = "granted"
    case denied = "denied"
    case unavailable = "unavailable"
}

struct WebAppMediaAccessStatuses: Equatable {
    var camera: WebAppMediaAccessStatus
    var microphone: WebAppMediaAccessStatus

    /// The fields the three `media_access_*` events share. `reload_required` is the web clients' (an iframe's
    /// `allow` takes effect on reload); a web view applies a decision at once.
    var eventData: [String: Any] {
        return [
            "camera": self.camera.rawValue,
            "microphone": self.microphone.rawValue,
            "reload_required": false
        ]
    }
}

/// The bot's decision combined with the system's: a bot the user allowed is still denied while iOS denies the app.
/// An undetermined system authorization keeps the bot's decision, since the system asks on first use.
func webAppMediaAccessStatus(decision: WebAppPermissionsState.MediaAccess?, authorization: AVAuthorizationStatus, isAvailable: Bool) -> WebAppMediaAccessStatus {
    guard isAvailable else {
        return .unavailable
    }
    guard let decision, decision.isRequested else {
        return .notRequested
    }
    guard decision.isAllowed else {
        return .denied
    }
    switch authorization {
    case .denied, .restricted:
        return .denied
    default:
        return .granted
    }
}

func currentWebAppMediaAccessStatuses(state: WebAppPermissionsState?) -> WebAppMediaAccessStatuses {
    return WebAppMediaAccessStatuses(
        camera: webAppMediaAccessStatus(
            decision: state?.camera,
            authorization: AVCaptureDevice.authorizationStatus(for: .video),
            isAvailable: AVCaptureDevice.default(for: .video) != nil
        ),
        microphone: webAppMediaAccessStatus(
            decision: state?.microphone,
            authorization: AVCaptureDevice.authorizationStatus(for: .audio),
            isAvailable: AVCaptureDevice.default(for: .audio) != nil
        )
    )
}
