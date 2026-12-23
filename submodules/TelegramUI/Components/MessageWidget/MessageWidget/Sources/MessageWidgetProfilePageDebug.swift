import Foundation

/// The bot-profile widget design's debug path (§6.8): Debug Settings ▸ "Open widget profile page" sets a widget's HTML
/// here, and the next bot profile opened shows it as the page in place of the server's widget, before Start (no flags:
/// no request leaves, no viewer, no wallet), its button inert and its storage in memory only. Main thread only.
public enum MessageWidgetProfilePageDebug {
    private static var nextOpenHTML: String?

    public static func setNextOpen(html: String?) {
        MessageWidgetProfilePageDebug.nextOpenHTML = html
    }

    /// Whether the next bot profile opened shows the debug page, without taking it (the profile factory opens that
    /// profile on Profile v2, where the page lives).
    public static var hasNextOpen: Bool {
        return MessageWidgetProfilePageDebug.nextOpenHTML != nil
    }

    /// The HTML for the bot profile opened now, once.
    public static func takeNextOpen() -> String? {
        let html = MessageWidgetProfilePageDebug.nextOpenHTML
        MessageWidgetProfilePageDebug.nextOpenHTML = nil
        return html
    }
}
