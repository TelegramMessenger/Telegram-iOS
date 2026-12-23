import CoreGraphics

/// Where a one-line label draws its baseline in a box `boxHeight` tall, from the box's top: the font's line height centred
/// in the box, the offset rounded to a pixel, then an ascender below it, rounded to a pixel again (measured on the iOS 27
/// simulator, `ProfileLabelBaselineTests`). `ProfileTintText` places its text there, as the labels it replaced did.
public func profileLabelBaseline(boxHeight: CGFloat, ascender: CGFloat, lineHeight: CGFloat, scale: CGFloat) -> CGFloat {
    let lineTop = ((boxHeight - lineHeight) / 2.0 * scale).rounded() / scale
    return ((lineTop + ascender) * scale).rounded() / scale
}
