import Foundation
import Postbox
import FlatBuffers
import FlatSerialization

/// A round video message's layout as events: `display_metadata` of `documentAttributeVideo` (flag 6, layer 239), what a
/// dual round video message (both cameras, drawn at playback) plays from. What each event means is fixed, other apps
/// write and read the same: `docs/superpowers/specs/2026-12-16-video-message-display-metadata-design.md`, "What the
/// events mean". An empty list is never kept: it reads as no value.
public struct TelegramMediaVideoDisplayMetadata: Equatable, PostboxCoding {
    /// A square in the video frame, in tenths of a pixel.
    public struct Rect: Equatable {
        public var x: Int32
        public var y: Int32
        public var w: Int32
        public var h: Int32

        public init(x: Int32, y: Int32, w: Int32, h: Int32) {
            self.x = x
            self.y = y
            self.w = w
            self.h = h
        }
    }

    public enum Shape: Int32, Equatable {
        case circle = 0
        case heart = 1
        case hexagon = 2
        case squircle = 3
    }

    public enum Data: Equatable {
        case trackMap(primary: Rect, secondary: Rect?)
        case layout(swapped: Bool, pip: Bool)
        case shape(Shape)
        case pipMove(x: Int32, y: Int32)
        case pipCorner(left: Bool, bottom: Bool)
    }

    public struct Event: Equatable {
        /// Ticks of the file's video track timescale; 0 is its first frame.
        public var pts: Int64
        public var isInstant: Bool
        public var data: Data

        public init(pts: Int64, isInstant: Bool, data: Data) {
            self.pts = pts
            self.isInstant = isInstant
            self.data = data
        }
    }

    public var events: [Event]

    public init(events: [Event]) {
        self.events = events
    }

    /// An event of a kind or a shape this version does not know empties the whole value (a reader then plays the file as
    /// a plain round video): a layout with an event missing would be wrong from there on.
    public init(decoder: PostboxDecoder) {
        do {
            self.events = try decoder.decodeObjectArrayWithCustomDecoderForKey("e", decoder: { try Event(postboxDecoder: $0) })
        } catch {
            self.events = []
        }
    }

    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeObjectArrayWithEncoder(self.events, forKey: "e", encoder: { event, encoder in
            event.encode(encoder)
        })
    }

    /// Nil for an empty list, or one with an event this version cannot read.
    init?(flatBuffersEvents count: Int32, at event: (Int32) -> TelegramCore_VideoDisplayEvent?) {
        var events: [Event] = []
        for index in 0 ..< count {
            guard let object = event(index), let value = Event(flatBuffersObject: object) else {
                return nil
            }
            events.append(value)
        }
        if events.isEmpty {
            return nil
        }
        self.events = events
    }

    /// The events' offsets, for a vector of `VideoDisplayEvent` (built before the table that holds it).
    func encodeToFlatBuffers(builder: inout FlatBufferBuilder) -> Offset {
        let offsets = self.events.map { $0.encodeToFlatBuffers(builder: &builder) }
        return builder.createVector(ofOffsets: offsets, len: offsets.count)
    }
}

private enum DisplayEventKind: Int32 {
    case trackMap = 0
    case layout = 1
    case shape = 2
    case pipMove = 3
    case pipCorner = 4
}

private struct DisplayMetadataDecodingError: Error {
}

extension TelegramMediaVideoDisplayMetadata.Event {
    fileprivate init(postboxDecoder decoder: PostboxDecoder) throws {
        let pts = decoder.decodeInt64ForKey("p", orElse: 0)
        let isInstant = decoder.decodeBoolForKey("i", orElse: false)
        guard let kind = DisplayEventKind(rawValue: decoder.decodeInt32ForKey("k", orElse: -1)) else {
            throw DisplayMetadataDecodingError()
        }
        let data: TelegramMediaVideoDisplayMetadata.Data
        switch kind {
        case .trackMap:
            let primary = TelegramMediaVideoDisplayMetadata.Rect(x: decoder.decodeInt32ForKey("x", orElse: 0), y: decoder.decodeInt32ForKey("y", orElse: 0), w: decoder.decodeInt32ForKey("w", orElse: 0), h: decoder.decodeInt32ForKey("h", orElse: 0))
            var secondary: TelegramMediaVideoDisplayMetadata.Rect?
            if let sw = decoder.decodeOptionalInt32ForKey("sw") {
                secondary = TelegramMediaVideoDisplayMetadata.Rect(x: decoder.decodeInt32ForKey("sx", orElse: 0), y: decoder.decodeInt32ForKey("sy", orElse: 0), w: sw, h: decoder.decodeInt32ForKey("sh", orElse: 0))
            }
            data = .trackMap(primary: primary, secondary: secondary)
        case .layout:
            data = .layout(swapped: decoder.decodeBoolForKey("sw", orElse: false), pip: decoder.decodeBoolForKey("pp", orElse: false))
        case .shape:
            guard let shape = TelegramMediaVideoDisplayMetadata.Shape(rawValue: decoder.decodeInt32ForKey("s", orElse: -1)) else {
                throw DisplayMetadataDecodingError()
            }
            data = .shape(shape)
        case .pipMove:
            data = .pipMove(x: decoder.decodeInt32ForKey("mx", orElse: 0), y: decoder.decodeInt32ForKey("my", orElse: 0))
        case .pipCorner:
            data = .pipCorner(left: decoder.decodeBoolForKey("l", orElse: false), bottom: decoder.decodeBoolForKey("b", orElse: false))
        }
        self.init(pts: pts, isInstant: isInstant, data: data)
    }

    fileprivate func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64(self.pts, forKey: "p")
        encoder.encodeBool(self.isInstant, forKey: "i")
        switch self.data {
        case let .trackMap(primary, secondary):
            encoder.encodeInt32(DisplayEventKind.trackMap.rawValue, forKey: "k")
            encoder.encodeInt32(primary.x, forKey: "x")
            encoder.encodeInt32(primary.y, forKey: "y")
            encoder.encodeInt32(primary.w, forKey: "w")
            encoder.encodeInt32(primary.h, forKey: "h")
            if let secondary {
                encoder.encodeInt32(secondary.x, forKey: "sx")
                encoder.encodeInt32(secondary.y, forKey: "sy")
                encoder.encodeInt32(secondary.w, forKey: "sw")
                encoder.encodeInt32(secondary.h, forKey: "sh")
            }
        case let .layout(swapped, pip):
            encoder.encodeInt32(DisplayEventKind.layout.rawValue, forKey: "k")
            encoder.encodeBool(swapped, forKey: "sw")
            encoder.encodeBool(pip, forKey: "pp")
        case let .shape(shape):
            encoder.encodeInt32(DisplayEventKind.shape.rawValue, forKey: "k")
            encoder.encodeInt32(shape.rawValue, forKey: "s")
        case let .pipMove(x, y):
            encoder.encodeInt32(DisplayEventKind.pipMove.rawValue, forKey: "k")
            encoder.encodeInt32(x, forKey: "mx")
            encoder.encodeInt32(y, forKey: "my")
        case let .pipCorner(left, bottom):
            encoder.encodeInt32(DisplayEventKind.pipCorner.rawValue, forKey: "k")
            encoder.encodeBool(left, forKey: "l")
            encoder.encodeBool(bottom, forKey: "b")
        }
    }

    fileprivate init?(flatBuffersObject object: TelegramCore_VideoDisplayEvent) {
        guard let kind = DisplayEventKind(rawValue: object.kind) else {
            return nil
        }
        func rect(_ value: TelegramCore_VideoDisplayRect) -> TelegramMediaVideoDisplayMetadata.Rect {
            return TelegramMediaVideoDisplayMetadata.Rect(x: value.x, y: value.y, w: value.w, h: value.h)
        }
        let data: TelegramMediaVideoDisplayMetadata.Data
        switch kind {
        case .trackMap:
            guard let primary = object.primary else {
                return nil
            }
            data = .trackMap(primary: rect(primary), secondary: object.secondary.map(rect))
        case .layout:
            data = .layout(swapped: object.swapped, pip: object.pip)
        case .shape:
            guard let shape = TelegramMediaVideoDisplayMetadata.Shape(rawValue: object.shape) else {
                return nil
            }
            data = .shape(shape)
        case .pipMove:
            data = .pipMove(x: object.x, y: object.y)
        case .pipCorner:
            data = .pipCorner(left: object.isLeft, bottom: object.isBottom)
        }
        self.init(pts: object.pts, isInstant: object.isInstant, data: data)
    }

    fileprivate func encodeToFlatBuffers(builder: inout FlatBufferBuilder) -> Offset {
        func rect(_ value: TelegramMediaVideoDisplayMetadata.Rect, _ builder: inout FlatBufferBuilder) -> Offset {
            let start = TelegramCore_VideoDisplayRect.startVideoDisplayRect(&builder)
            TelegramCore_VideoDisplayRect.add(x: value.x, &builder)
            TelegramCore_VideoDisplayRect.add(y: value.y, &builder)
            TelegramCore_VideoDisplayRect.add(w: value.w, &builder)
            TelegramCore_VideoDisplayRect.add(h: value.h, &builder)
            return TelegramCore_VideoDisplayRect.endVideoDisplayRect(&builder, start: start)
        }
        var primaryOffset: Offset?
        var secondaryOffset: Offset?
        if case let .trackMap(primary, secondary) = self.data {
            primaryOffset = rect(primary, &builder)
            if let secondary {
                secondaryOffset = rect(secondary, &builder)
            }
        }
        let start = TelegramCore_VideoDisplayEvent.startVideoDisplayEvent(&builder)
        TelegramCore_VideoDisplayEvent.add(pts: self.pts, &builder)
        TelegramCore_VideoDisplayEvent.add(isInstant: self.isInstant, &builder)
        switch self.data {
        case .trackMap:
            TelegramCore_VideoDisplayEvent.add(kind: DisplayEventKind.trackMap.rawValue, &builder)
            if let primaryOffset {
                TelegramCore_VideoDisplayEvent.add(primary: primaryOffset, &builder)
            }
            if let secondaryOffset {
                TelegramCore_VideoDisplayEvent.add(secondary: secondaryOffset, &builder)
            }
        case let .layout(swapped, pip):
            TelegramCore_VideoDisplayEvent.add(kind: DisplayEventKind.layout.rawValue, &builder)
            TelegramCore_VideoDisplayEvent.add(swapped: swapped, &builder)
            TelegramCore_VideoDisplayEvent.add(pip: pip, &builder)
        case let .shape(shape):
            TelegramCore_VideoDisplayEvent.add(kind: DisplayEventKind.shape.rawValue, &builder)
            TelegramCore_VideoDisplayEvent.add(shape: shape.rawValue, &builder)
        case let .pipMove(x, y):
            TelegramCore_VideoDisplayEvent.add(kind: DisplayEventKind.pipMove.rawValue, &builder)
            TelegramCore_VideoDisplayEvent.add(x: x, &builder)
            TelegramCore_VideoDisplayEvent.add(y: y, &builder)
        case let .pipCorner(left, bottom):
            TelegramCore_VideoDisplayEvent.add(kind: DisplayEventKind.pipCorner.rawValue, &builder)
            TelegramCore_VideoDisplayEvent.add(isLeft: left, &builder)
            TelegramCore_VideoDisplayEvent.add(isBottom: bottom, &builder)
        }
        return TelegramCore_VideoDisplayEvent.endVideoDisplayEvent(&builder, start: start)
    }
}
