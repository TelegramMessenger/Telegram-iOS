import Foundation
import CoreGraphics

/// What the header draws over the avatar while a contact's avatar uploads (slice 3b; today's
/// `PeerInfoEditingAvatarOverlayNode`): the picked image under a progress ring. `progress` nil is indefinite.
public struct ProfileAvatarUploadOverlay: Equatable {
    public var progress: CGFloat?

    public init(progress: CGFloat?) {
        self.progress = progress
    }

    /// Today's least visible arc.
    public static let minimumProgress: CGFloat = 0.027
}

/// The overlay for an upload: a custom photo's and an own bot's photo's (a suggestion shows the global overlay
/// instead), its fraction no less than `minimumProgress` (also before the first report), none once the upload has ended.
public func profileAvatarUploadOverlay(mode: ProfileAvatarEditMode, progress: ProfileAvatarUploadProgress?, isEnded: Bool) -> ProfileAvatarUploadOverlay? {
    if isEnded || !mode.showsUploadOnAvatar {
        return nil
    }
    switch progress {
    case .none:
        return ProfileAvatarUploadOverlay(progress: ProfileAvatarUploadOverlay.minimumProgress)
    case let .value(value):
        return ProfileAvatarUploadOverlay(progress: max(ProfileAvatarUploadOverlay.minimumProgress, value))
    case .indefinite:
        return ProfileAvatarUploadOverlay(progress: nil)
    }
}
