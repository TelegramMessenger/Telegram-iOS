import Foundation
import CoreGraphics

public struct CaptionWord: Codable, Equatable {
    public var text: String
    public var start: Double
    public var end: Double

    public init(text: String, start: Double, end: Double) {
        self.text = text
        self.start = start
        self.end = end
    }
}

public enum CaptionsAnimation: Int32, Codable, CaseIterable {
    case words
    case typewriter
    case phrases
    case highlight
    /// The whole phrase, as `phrases`, with a plate behind the word being spoken.
    case wordHighlight
}

public enum CaptionsAlignment: Int32, Codable {
    case left
    case center
    case right
}

public enum CaptionsBackground: Int32, Codable {
    case regular
    case filled
    case semi
    case stroke
}

public struct CaptionsColor: Codable, Equatable {
    public var red: CGFloat
    public var green: CGFloat
    public var blue: CGFloat
    public var alpha: CGFloat

    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}

public struct CaptionsStyle: Equatable {
    public var animation: CaptionsAnimation
    public var alignment: CaptionsAlignment
    public var background: CaptionsBackground
    public var fontName: String?
    public var fontSize: CGFloat
    public var color: CaptionsColor

    public init(animation: CaptionsAnimation, alignment: CaptionsAlignment, background: CaptionsBackground, fontName: String?, fontSize: CGFloat, color: CaptionsColor) {
        self.animation = animation
        self.alignment = alignment
        self.background = background
        self.fontName = fontName
        self.fontSize = fontSize
        self.color = color
    }
}

public enum CaptionsFace: Equatable {
    case system(bold: Bool)
    case heavy
    case monospaced
    case named(String)
}

public protocol CaptionsTextMeasurer {
    func width(of text: String, face: CaptionsFace, fontSize: CGFloat) -> CGFloat
    func lineHeight(face: CaptionsFace, fontSize: CGFloat) -> CGFloat
}

public struct CaptionsPhrase: Equatable {
    public let words: Range<Int>
    public let start: Double
    public let end: Double

    public init(words: Range<Int>, start: Double, end: Double) {
        self.words = words
        self.start = start
        self.end = end
    }
}
