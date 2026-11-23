import Foundation
import UIKit
import Display

/// The glass of the header's back and "…" buttons over a colour the Mini App gave its header (`web_app_set_header_color`
/// or the bot's header colour): the header's own colour, a step lighter on a dark header and a step darker on a light
/// one, so the circles keep to the header as the profile's buttons keep to its cover (#301). `glyphColor` is also the
/// header's title colour (`updateHeaderBackgroundColor`), so the glass is dark exactly when the title is white. Without
/// a colour of its own the header keeps the theme's panel glass.
struct WebAppHeaderButtonsGlass: Equatable {
    let isDark: Bool
    let tintColor: UIColor
    let glyphColor: UIColor
}

func webAppHeaderButtonsGlass(headerColor: UIColor) -> WebAppHeaderButtonsGlass {
    let isDark = !(headerColor.lightness > 0.5)
    if isDark {
        return WebAppHeaderButtonsGlass(isDark: true, tintColor: headerColor.mixedWith(.white, alpha: 0.1), glyphColor: UIColor(rgb: 0xffffff))
    } else {
        return WebAppHeaderButtonsGlass(isDark: false, tintColor: headerColor.mixedWith(.black, alpha: 0.06), glyphColor: UIColor(rgb: 0x000000))
    }
}
