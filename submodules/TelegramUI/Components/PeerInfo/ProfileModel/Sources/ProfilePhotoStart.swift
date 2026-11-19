import CoreGraphics

/// A profile opened from a chat's avatar (`avatarInitiallyExpanded`) starts on the expanded photo when the peer has a
/// photo and the photo fits the layout (`profilePhotoExpansionFits`); otherwise it opens at rest.
public func profileStartsExpanded(avatarInitiallyExpanded: Bool, hasPhoto: Bool, fits: Bool) -> Bool {
    return avatarInitiallyExpanded && hasPhoto && fits
}
