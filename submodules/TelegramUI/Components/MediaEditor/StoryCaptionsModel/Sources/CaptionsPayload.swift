import Foundation
import CoreGraphics

/// What a captions entity persists besides its placement and colour: the timed words and the style choices.
public struct CaptionsPayload: Codable, Equatable {
    private enum CodingKeys: String, CodingKey {
        case words
        case language
        case animation
        case alignment
        case background
        case fontName
        case fontSize
    }

    public var words: [CaptionWord]
    public var language: String
    public var animation: CaptionsAnimation
    public var alignment: CaptionsAlignment
    public var background: CaptionsBackground
    public var fontName: String?
    /// Relative size, 0...1, mapped to points from the canvas size the same way the text entity's is.
    public var fontSize: CGFloat

    public init(words: [CaptionWord], language: String, animation: CaptionsAnimation, alignment: CaptionsAlignment, background: CaptionsBackground, fontName: String?, fontSize: CGFloat) {
        self.words = words
        self.language = language
        self.animation = animation
        self.alignment = alignment
        self.background = background
        self.fontName = fontName
        self.fontSize = fontSize
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.words = try container.decode([CaptionWord].self, forKey: .words)
        self.language = try container.decode(String.self, forKey: .language)
        // Raw values with a fallback: a draft saved by a newer build, with a case this build does not know, still opens.
        self.animation = CaptionsAnimation(rawValue: try container.decode(Int32.self, forKey: .animation)) ?? .phrases
        self.alignment = CaptionsAlignment(rawValue: try container.decode(Int32.self, forKey: .alignment)) ?? .center
        self.background = CaptionsBackground(rawValue: try container.decode(Int32.self, forKey: .background)) ?? .regular
        self.fontName = try container.decodeIfPresent(String.self, forKey: .fontName)
        self.fontSize = try container.decode(CGFloat.self, forKey: .fontSize)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.words, forKey: .words)
        try container.encode(self.language, forKey: .language)
        try container.encode(self.animation, forKey: .animation)
        try container.encode(self.alignment, forKey: .alignment)
        try container.encode(self.background, forKey: .background)
        try container.encodeIfPresent(self.fontName, forKey: .fontName)
        try container.encode(self.fontSize, forKey: .fontSize)
    }
}
