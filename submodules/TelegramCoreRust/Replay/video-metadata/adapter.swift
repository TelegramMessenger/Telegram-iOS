struct TelegramMediaVideoDisplayMetadata: Equatable {
    struct Rect: Equatable {
        let x: Int32
        let y: Int32
        let w: Int32
        let h: Int32
    }

    enum Shape: Int32, Equatable {
        case circle = 0
        case heart = 1
        case hexagon = 2
        case squircle = 3
    }

    enum Data: Equatable {
        case trackMap(primary: Rect, secondary: Rect?)
        case layout(swapped: Bool, pip: Bool)
        case shape(Shape)
        case pipMove(x: Int32, y: Int32)
        case pipCorner(left: Bool, bottom: Bool)
    }

    struct Event: Equatable {
        let pts: Int64
        let isInstant: Bool
        let data: Data
    }

    let events: [Event]
}

enum Api {
    struct RectFields {
        let x: Int32
        let y: Int32
        let w: Int32
        let h: Int32
    }

    enum Rect {
        case rect(RectFields)
    }

    struct MappedTrackFields {
        let rect: Rect
    }

    enum VideoMessageMappedTrack {
        case videoMessageMappedTrack(MappedTrackFields)
    }

    enum VideoMessageShape {
        case videoMessageShapeCircle
        case videoMessageShapeHeart
        case videoMessageShapeHexagon
        case videoMessageShapeSquircle
    }

    struct TrackMapFields {
        let flags: Int32
        let primary: VideoMessageMappedTrack
        let secondary: VideoMessageMappedTrack?
    }

    struct LayoutFields {
        let flags: Int32
    }

    struct ShapeFields {
        let shape: VideoMessageShape
    }

    struct PipMoveFields {
        let x: Int32
        let y: Int32
    }

    struct PipCornerFields {
        let flags: Int32
    }

    enum VideoMessageTrackEventData {
        case videoMessageTrackEventDataTrackMap(TrackMapFields)
        case videoMessageTrackEventDataLayout(LayoutFields)
        case videoMessageTrackEventDataShape(ShapeFields)
        case videoMessageTrackEventDataPipMove(PipMoveFields)
        case videoMessageTrackEventDataPipCorner(PipCornerFields)
    }

    struct EventFields {
        let flags: Int32
        let pts: Int64
        let data: VideoMessageTrackEventData
    }

    enum VideoMessageTrackEvent {
        case videoMessageTrackEvent(EventFields)
    }

    struct MetadataFields {
        let events: [VideoMessageTrackEvent]
    }

    enum VideoMessageDisplayMetadata {
        case videoMessageDisplayMetadata(MetadataFields)
    }
}

func run(_ input: [String: Any]) -> Any {
    let inputEvents = input["events"] as! [[String: Any]]
    let metadata = TelegramMediaVideoDisplayMetadata(apiDisplayMetadata: .videoMessageDisplayMetadata(.init(events: inputEvents.map { event in
        let flags = Int32(event["flags"] as! Int)
        let pts = Int64(event["pts"] as! String)!
        return .videoMessageTrackEvent(.init(flags: flags, pts: pts, data: {
            switch event["kind"] as! String {
            case "trackMap":
                let primary = (event["primary"] as! [Int]).map { Int32($0) }
                return .videoMessageTrackEventDataTrackMap(.init(
                    flags: Int32(event["dataFlags"] as! Int),
                    primary: .videoMessageMappedTrack(.init(rect: .rect(.init(x: primary[0], y: primary[1], w: primary[2], h: primary[3])))),
                    secondary: (event["secondary"] as? [Int]).map { values in
                        let rect = values.map { Int32($0) }
                        return .videoMessageMappedTrack(.init(rect: .rect(.init(x: rect[0], y: rect[1], w: rect[2], h: rect[3]))))
                    }
                ))
            case "layout":
                return .videoMessageTrackEventDataLayout(.init(flags: Int32(event["dataFlags"] as! Int)))
            case "shape":
                switch event["shape"] as! Int {
                case 0: return .videoMessageTrackEventDataShape(.init(shape: .videoMessageShapeCircle))
                case 1: return .videoMessageTrackEventDataShape(.init(shape: .videoMessageShapeHeart))
                case 2: return .videoMessageTrackEventDataShape(.init(shape: .videoMessageShapeHexagon))
                case 3: return .videoMessageTrackEventDataShape(.init(shape: .videoMessageShapeSquircle))
                default: fatalError("Unknown fixture shape")
                }
            case "pipMove":
                return .videoMessageTrackEventDataPipMove(.init(x: Int32(event["x"] as! Int), y: Int32(event["y"] as! Int)))
            case "pipCorner":
                return .videoMessageTrackEventDataPipCorner(.init(flags: Int32(event["dataFlags"] as! Int)))
            default:
                fatalError("Unknown fixture event")
            }
        }()))
    })))
    guard let metadata else { return NSNull() }

    func encodeRect(_ rect: TelegramMediaVideoDisplayMetadata.Rect) -> [Int32] {
        [rect.x, rect.y, rect.w, rect.h]
    }

    let decoded = metadata.events.map { event -> [String: Any] in
        var result: [String: Any] = ["pts": String(event.pts), "instant": event.isInstant]
        switch event.data {
        case let .trackMap(primary, secondary):
            result["kind"] = "trackMap"
            result["primary"] = encodeRect(primary)
            result["secondary"] = secondary.map { encodeRect($0) as Any } ?? NSNull()
        case let .layout(swapped, pip):
            result["kind"] = "layout"
            result["swapped"] = swapped
            result["pip"] = pip
        case let .shape(shape):
            result["kind"] = "shape"
            result["shape"] = shape.rawValue
        case let .pipMove(x, y):
            result["kind"] = "pipMove"
            result["x"] = x
            result["y"] = y
        case let .pipCorner(left, bottom):
            result["kind"] = "pipCorner"
            result["left"] = left
            result["bottom"] = bottom
        }
        return result
    }
    let encoded = metadata.apiDisplayMetadata
    let wireFlags: [[String: Any]]
    switch encoded {
    case let .videoMessageDisplayMetadata(data):
        wireFlags = data.events.map { value in
            switch value {
            case let .videoMessageTrackEvent(event):
                let dataFlags: Any
                switch event.data {
                case let .videoMessageTrackEventDataTrackMap(trackMap): dataFlags = trackMap.flags
                case let .videoMessageTrackEventDataLayout(layout): dataFlags = layout.flags
                case let .videoMessageTrackEventDataPipCorner(corner): dataFlags = corner.flags
                case .videoMessageTrackEventDataShape, .videoMessageTrackEventDataPipMove: dataFlags = NSNull()
                }
                return ["event": event.flags, "data": dataFlags]
            }
        }
    }
    return [
        "decoded": decoded,
        "wireFlags": wireFlags,
        "roundTrips": TelegramMediaVideoDisplayMetadata(apiDisplayMetadata: encoded) == metadata
    ] as [String: Any]
}
