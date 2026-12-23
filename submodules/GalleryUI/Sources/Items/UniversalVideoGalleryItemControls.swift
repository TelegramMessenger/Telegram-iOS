import Foundation

// The buttons a gallery video shows beside its scrubber. Secret media (view-once and self-destructing timer media,
// shown by SecretMediaPreviewController) gets neither, as on Android: picture-in-picture would let it keep playing
// outside the protected viewer, and the settings menu cannot open there.
struct UniversalVideoGalleryItemControls: Equatable {
    var pictureInPicture: Bool
    var settings: Bool

    init(isSecret: Bool, isMessage: Bool, isAnimated: Bool, disablePlayerControls: Bool, disablePictureInPicture: Bool, forceEnablePictureInPicture: Bool) {
        if isSecret {
            self.pictureInPicture = false
            self.settings = false
            return
        }
        self.pictureInPicture = forceEnablePictureInPicture || (!isAnimated && !disablePlayerControls && !disablePictureInPicture)
        self.settings = isMessage && !isAnimated && !disablePlayerControls
    }
}
