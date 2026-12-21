import Foundation
import UIKit
import TelegramUIPreferences

/// Which of the two text sizes the Text Size screen's slider edits: the visible preview page's.
enum TextSizeSelectionPage: Equatable {
    /// Page 1, the chat history preview: `fontSize`.
    case chat
    /// Page 2, the chat list preview: `listsFontSize`.
    case list

    /// The page mostly on screen at `contentOffsetX` in a pager whose pages are `pageWidth` wide.
    init(contentOffsetX: CGFloat, pageWidth: CGFloat) {
        if pageWidth <= 0.0 {
            self = .chat
            return
        }
        let pageIndex = Int(round(contentOffsetX / pageWidth))
        self = pageIndex >= 1 ? .list : .chat
    }

    var pageIndex: Int {
        switch self {
        case .chat:
            return 0
        case .list:
            return 1
        }
    }

    func fontSize(in settings: PresentationThemeSettings) -> PresentationFontSize {
        switch self {
        case .chat:
            return settings.fontSize
        case .list:
            return settings.listsFontSize
        }
    }

    func setFontSize(_ fontSize: PresentationFontSize, in settings: inout PresentationThemeSettings) {
        switch self {
        case .chat:
            settings.fontSize = fontSize
        case .list:
            settings.listsFontSize = fontSize
        }
    }
}

/// The Text Size screen's two previews as pages of a pager, with page dots, on every width: on iPad too, where
/// side-by-side previews left the slider on the chat history's size with no way to reach the chat list's (#314).
struct TextSizeSelectionPreviewLayout {
    let pageWidth: CGFloat
    let chatFrame: CGRect
    let chatListFrame: CGRect
    let contentSize: CGSize

    init(size: CGSize) {
        self.pageWidth = size.width
        self.chatFrame = CGRect(x: 0.0, y: 0.0, width: size.width, height: size.height)
        self.chatListFrame = CGRect(x: size.width, y: 0.0, width: size.width, height: size.height)
        self.contentSize = CGSize(width: size.width * 2.0, height: size.height)
    }

    /// Where the pager rests to show `mode`'s page, which keeps it on screen when the width changes (an iPad sheet
    /// rotating or resizing).
    func contentOffsetX(showing mode: TextSizeSelectionPage) -> CGFloat {
        return CGFloat(mode.pageIndex) * self.pageWidth
    }
}
