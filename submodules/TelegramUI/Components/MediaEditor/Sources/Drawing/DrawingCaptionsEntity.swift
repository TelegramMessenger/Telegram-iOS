import Foundation
import UIKit
import StoryCaptionsModel

/// Timed captions on a story's canvas. The content depends on the playback time, so nothing is pre-rendered:
/// the canvas view and the export entity both draw `CaptionsLayout`'s state at a time with `CaptionsCanvas`.
public final class DrawingCaptionsEntity: DrawingEntity, Codable {
    private enum CodingKeys: String, CodingKey {
        case uuid
        case payload
        case color
        case referenceDrawingSize
        case position
        case width
        case scale
        case rotation
    }

    public var uuid: UUID
    public var isAnimated: Bool {
        return true
    }
    public var isMedia: Bool {
        return false
    }

    public var payload: CaptionsPayload
    /// The transcription that fills this object is still running: the canvas shows "..." and the object is neither
    /// encoded (`CodableDrawingEntity`, so no draft or posted story has it) nor exported. A runtime state only, never
    /// part of the payload or the encoding.
    public var isPending: Bool = false
    public var color: DrawingColor
    public var lineWidth: CGFloat = 0.0

    public var referenceDrawingSize: CGSize
    public var position: CGPoint
    public var width: CGFloat
    public var scale: CGFloat
    public var rotation: CGFloat

    public var center: CGPoint {
        return self.position
    }

    public var renderImage: UIImage?
    public var renderSubEntities: [DrawingEntity]?

    public init(words: [CaptionWord], language: String) {
        self.uuid = UUID()
        self.payload = CaptionsPayload(words: words, language: language, animation: .phrases, alignment: .center, background: .regular, fontName: nil, fontSize: 1.0)
        self.color = DrawingColor(color: .white)

        self.referenceDrawingSize = .zero
        self.position = .zero
        self.width = 100.0
        self.scale = 1.0
        self.rotation = 0.0
    }

    /// The payload and colour as the layout and renderer take them, with the font size in points of the
    /// reference canvas, mapped from the relative size the way the text entity maps its own.
    public var captionsStyle: CaptionsStyle {
        let referenceSide = max(self.referenceDrawingSize.width, self.referenceDrawingSize.height)
        let minFontSize = max(10.0, referenceSide * 0.025)
        let maxFontSize = max(10.0, referenceSide * 0.25)
        let fontSize = minFontSize + (maxFontSize - minFontSize) * self.payload.fontSize
        return CaptionsStyle(
            animation: self.payload.animation,
            alignment: self.payload.alignment,
            background: self.payload.background,
            fontName: self.payload.fontName,
            fontSize: fontSize,
            color: CaptionsColor(red: self.color.red, green: self.color.green, blue: self.color.blue, alpha: self.color.alpha)
        )
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.uuid = try container.decode(UUID.self, forKey: .uuid)
        self.payload = try container.decode(CaptionsPayload.self, forKey: .payload)
        self.color = try container.decode(DrawingColor.self, forKey: .color)
        self.referenceDrawingSize = try container.decode(CGSize.self, forKey: .referenceDrawingSize)
        self.position = try container.decode(CGPoint.self, forKey: .position)
        self.width = try container.decode(CGFloat.self, forKey: .width)
        self.scale = try container.decode(CGFloat.self, forKey: .scale)
        self.rotation = try container.decode(CGFloat.self, forKey: .rotation)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.uuid, forKey: .uuid)
        try container.encode(self.payload, forKey: .payload)
        try container.encode(self.color, forKey: .color)
        try container.encode(self.referenceDrawingSize, forKey: .referenceDrawingSize)
        try container.encode(self.position, forKey: .position)
        try container.encode(self.width, forKey: .width)
        try container.encode(self.scale, forKey: .scale)
        try container.encode(self.rotation, forKey: .rotation)
    }

    public func duplicate(copy: Bool) -> DrawingEntity {
        let newEntity = DrawingCaptionsEntity(words: self.payload.words, language: self.payload.language)
        if copy {
            newEntity.uuid = self.uuid
        }
        newEntity.payload = self.payload
        newEntity.isPending = self.isPending
        newEntity.color = self.color
        newEntity.referenceDrawingSize = self.referenceDrawingSize
        newEntity.position = self.position
        newEntity.width = self.width
        newEntity.scale = self.scale
        newEntity.rotation = self.rotation
        return newEntity
    }

    public func isEqual(to other: DrawingEntity) -> Bool {
        guard let other = other as? DrawingCaptionsEntity else {
            return false
        }
        if self.uuid != other.uuid {
            return false
        }
        if self.payload != other.payload {
            return false
        }
        if self.isPending != other.isPending {
            return false
        }
        if self.color != other.color {
            return false
        }
        if self.referenceDrawingSize != other.referenceDrawingSize {
            return false
        }
        if self.position != other.position {
            return false
        }
        if self.width != other.width {
            return false
        }
        if self.scale != other.scale {
            return false
        }
        if self.rotation != other.rotation {
            return false
        }
        return true
    }
}
