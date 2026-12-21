import Foundation
import CoreGraphics

/// A post row's measures (Feed2 FeedRow.swift:379-460, Appearance.swift:41-101). Fonts and line spacing are the
/// app's own; only the geometry follows the mockup.
public enum NewsPostRowMetrics {
    public static let sideInset: CGFloat = 16.0
    public static let topInset: CGFloat = 8.0
    public static let headerSpacing: CGFloat = 4.0
    /// A channel's third-party verification icon, left of its name in both modes, as the chat header and the chat list
    /// draw it: the verified check's size, 3 pt before the name.
    public static let verificationIconSize: CGFloat = 16.0
    public static let verificationIconSpacing: CGFloat = 3.0
    public static let bottomInset: CGFloat = 8.0
    /// The fonts' sizes at the default text size (`NewsFeedTypography`): the text, the channel name, the time.
    public static let textFontSize: CGFloat = 15.0
    public static let titleFontSize: CGFloat = 15.0
    public static let timeFontSize: CGFloat = 13.0
    /// The header line, 22 pt at the default text size, grows with its name.
    public static func headerHeight(_ typography: NewsFeedTypography) -> CGFloat {
        return typography.lineMeasure(22.0)
    }
    /// The avatar in the header line, 16 pt at the default text size, grows with the line as a glyph would.
    public static func avatarSize(_ typography: NewsFeedTypography) -> CGFloat {
        return typography.fontSize(16.0)
    }
    /// The design of 2026-11-27 sets the text in 20 pt lines (15 pt on 20, the system's Subheadline leading) with each
    /// line's glyphs centred in it; the text's own lines put their spacing below the glyphs, so the text starts 1 pt
    /// lower and the row ends 1 pt closer under it: three lines still make a 98 pt row.
    public static let textTopOffset: CGFloat = 1.0
    public static let textBottomInset: CGFloat = 7.0
    public static let thumbnailSize: CGFloat = 82.0
    public static let thumbnailSpacing: CGFloat = 16.0
    public static let thumbnailCornerRadius: CGFloat = 10.0
    /// "▶ 0:12" on a video's thumbnail sits this far in from its bottom-left corner (Feed2 FeedRow.swift:436-442).
    public static let videoLabelInset: CGFloat = 6.0
    /// The text starts under the header line.
    public static func textTop(_ typography: NewsFeedTypography) -> CGFloat {
        return topInset + headerHeight(typography) + textTopOffset
    }
    /// A row with a thumbnail is never shorter than the thumbnail with its padding.
    public static var minimumThumbnailRowHeight: CGFloat {
        return topInset + thumbnailSize + bottomInset
    }
}

/// The width of the text column, and of the header line: the row less its side insets and, with a thumbnail, the
/// thumbnail and the 16 pt before it.
public func newsPostTextWidth(width: CGFloat, hasThumbnail: Bool) -> CGFloat {
    let metrics = NewsPostRowMetrics.self
    return max(1.0, width - metrics.sideInset * 2.0 - (hasThumbnail ? metrics.thumbnailSize + metrics.thumbnailSpacing : 0.0))
}

/// Where a name line's parts start from `x`: the channel's third-party verification icon, if it has one, then the name
/// 3 pt after it.
public func newsNameLineStart(x: CGFloat, verificationIconWidth: CGFloat?) -> (iconX: CGFloat?, titleX: CGFloat) {
    guard let verificationIconWidth, verificationIconWidth > 0.0 else {
        return (nil, x)
    }
    return (x, x + verificationIconWidth + NewsPostRowMetrics.verificationIconSpacing)
}

/// How wide the channel name may be: the header line less the avatar, the third-party verification icon (3 pt from
/// the name), the verified badge, a translation's badge and the time, 4 pt apart. The name truncates, never the icons.
public func newsPostTitleMaxWidth(textWidth: CGFloat, verificationIconWidth: CGFloat = 0.0, credibilityWidth: CGFloat, translationBadgeWidth: CGFloat = 0.0, timeWidth: CGFloat, typography: NewsFeedTypography) -> CGFloat {
    let spacing = NewsPostRowMetrics.headerSpacing
    var result = textWidth - NewsPostRowMetrics.avatarSize(typography) - spacing - spacing - timeWidth
    let nameStart = newsNameLineStart(x: 0.0, verificationIconWidth: verificationIconWidth)
    result -= nameStart.titleX
    if credibilityWidth > 0.0 {
        result -= credibilityWidth + spacing
    }
    if translationBadgeWidth > 0.0 {
        result -= translationBadgeWidth + spacing
    }
    return max(1.0, result)
}

public struct NewsPostRowLayout: Equatable {
    public let avatar: CGRect
    public let title: CGRect
    /// The channel's third-party verification icon, between the avatar and the name.
    public let verificationIcon: CGRect?
    public let credibility: CGRect?
    /// A translated post's "RU → EN", after the name and its verified badge.
    public let translationBadge: CGRect?
    public let time: CGRect
    public let text: CGRect
    public let thumbnail: CGRect?
    public let separator: CGRect
    public let height: CGFloat
}

/// Every frame of a post row from its measured parts. The avatar, name, badges and time are centred in the header line
/// 8 pt from the top (22 pt at the default text size); the text starts 1 pt under it (at 31) and ends 7 above the row's
/// bottom; the thumbnail is 82 pt at top 8, right 16, at every text size.
public func newsPostRowLayout(width: CGFloat, titleSize: CGSize, verificationIconSize: CGSize? = nil, credibilitySize: CGSize?, translationBadgeSize: CGSize? = nil, timeSize: CGSize, textSize: CGSize, hasThumbnail: Bool, screenScale: CGFloat, typography: NewsFeedTypography) -> NewsPostRowLayout {
    let metrics = NewsPostRowMetrics.self
    let lineMidY = metrics.topInset + metrics.headerHeight(typography) * 0.5
    func centred(x: CGFloat, size: CGSize) -> CGRect {
        return CGRect(origin: CGPoint(x: x, y: floor((lineMidY - size.height * 0.5) * screenScale) / screenScale), size: size)
    }

    let avatarSize = metrics.avatarSize(typography)
    let avatar = centred(x: metrics.sideInset, size: CGSize(width: avatarSize, height: avatarSize))
    let nameStart = newsNameLineStart(x: avatar.maxX + metrics.headerSpacing, verificationIconWidth: verificationIconSize?.width)
    let verificationIcon = verificationIconSize.flatMap { size in nameStart.iconX.map { centred(x: $0, size: size) } }
    let title = centred(x: nameStart.titleX, size: titleSize)
    var nextX = title.maxX + metrics.headerSpacing
    var credibility: CGRect?
    if let credibilitySize, credibilitySize.width > 0.0 {
        let frame = centred(x: nextX, size: credibilitySize)
        credibility = frame
        nextX = frame.maxX + metrics.headerSpacing
    }
    var translationBadge: CGRect?
    if let translationBadgeSize, translationBadgeSize.width > 0.0 {
        let frame = centred(x: nextX, size: translationBadgeSize)
        translationBadge = frame
        nextX = frame.maxX + metrics.headerSpacing
    }
    let time = centred(x: nextX, size: timeSize)

    let text = CGRect(origin: CGPoint(x: metrics.sideInset, y: metrics.textTop(typography)), size: textSize)
    var height = text.maxY + metrics.textBottomInset
    var thumbnail: CGRect?
    if hasThumbnail {
        thumbnail = CGRect(x: width - metrics.sideInset - metrics.thumbnailSize, y: metrics.topInset, width: metrics.thumbnailSize, height: metrics.thumbnailSize)
        height = max(height, metrics.minimumThumbnailRowHeight)
    }

    let pixel = 1.0 / screenScale
    let separator = CGRect(x: metrics.sideInset, y: height - pixel, width: width - metrics.sideInset * 2.0, height: pixel)
    return NewsPostRowLayout(avatar: avatar, title: title, verificationIcon: verificationIcon, credibility: credibility, translationBadge: translationBadge, time: time, text: text, thumbnail: thumbnail, separator: separator, height: height)
}
