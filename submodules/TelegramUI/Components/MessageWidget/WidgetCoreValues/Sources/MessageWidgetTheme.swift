import Foundation

/// SDK v1 §2.3 and §2.4 (WidgetTheme): the chat's colour scheme, its palette (theme key → #rrggbb), the client's
/// button tokens and its text tokens. Two themes are equal when all four are, so a palette or text-size change in
/// the same scheme is a change.
public struct MessageWidgetTheme: Equatable {
    public enum ColorScheme: Equatable {
        case light
        case dark
    }

    /// §2.4's tokens; a token left nil keeps the UA stylesheet's default.
    public struct ButtonTokens: Equatable {
        public var bg: String?
        public var text: String?
        public var radius: String?
        public var font: String?
        public var padding: String?
        public var height: String?
        public var pressedOpacity: Double?
        public var disabledOpacity: Double?

        public init(bg: String? = nil, text: String? = nil, radius: String? = nil, font: String? = nil, padding: String? = nil, height: String? = nil, pressedOpacity: Double? = nil, disabledOpacity: Double? = nil) {
            self.bg = bg
            self.text = text
            self.radius = radius
            self.font = font
            self.padding = padding
            self.height = height
            self.pressedOpacity = pressedOpacity
            self.disabledOpacity = disabledOpacity
        }

        /// As WRSession takes them.
        public var dictionary: [String: Any] {
            var out: [String: Any] = [:]
            out["bg"] = self.bg
            out["text"] = self.text
            out["radius"] = self.radius
            out["font"] = self.font
            out["padding"] = self.padding
            out["height"] = self.height
            out["pressedOpacity"] = self.pressedOpacity
            out["disabledOpacity"] = self.disabledOpacity
            return out
        }
    }

    /// §2.4's text tokens (v0.1.1): the chat's message text. A token left nil is the reference value (15 px, 1.35,
    /// `8px 12px`); the runtime checks each against its grammar.
    public struct TextTokens: Equatable {
        /// CSS px (points), 8–64: the Text Size setting.
        public var fontSize: Double?
        /// Unitless, 1–3.
        public var lineHeight: Double?
        /// The body's margin: one to four lengths in px, em or rem.
        public var padding: String?

        public init(fontSize: Double? = nil, lineHeight: Double? = nil, padding: String? = nil) {
            self.fontSize = fontSize
            self.lineHeight = lineHeight
            self.padding = padding
        }

        /// As WRSession takes them.
        public var dictionary: [String: Any] {
            var out: [String: Any] = [:]
            out["fontSize"] = self.fontSize
            out["lineHeight"] = self.lineHeight
            out["padding"] = self.padding
            return out
        }
    }

    public var colorScheme: ColorScheme
    public var params: [String: String]
    public var button: ButtonTokens
    public var text: TextTokens

    public init(colorScheme: ColorScheme, params: [String: String] = [:], button: ButtonTokens = ButtonTokens(), text: TextTokens = TextTokens()) {
        self.colorScheme = colorScheme
        self.params = params
        self.button = button
        self.text = text
    }

    /// The scheme alone: the framework's defaults for every colour and token.
    public static let light = MessageWidgetTheme(colorScheme: .light)
    public static let dark = MessageWidgetTheme(colorScheme: .dark)

    public var isDark: Bool {
        return self.colorScheme == .dark
    }
}

extension MessageWidgetTheme: Codable {}
extension MessageWidgetTheme.ColorScheme: Codable {}
extension MessageWidgetTheme.ButtonTokens: Codable {}
extension MessageWidgetTheme.TextTokens: Codable {}
