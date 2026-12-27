import XCTest
@testable import TelegramCore

final class VideoMetadataTests: XCTestCase {
    func testVideoDisplayMetadataMapping() throws {
        try replay("video-metadata", evaluate: observeVideoMetadata)
    }
}

private func observeVideoMetadata(_ input: [String: Any]) -> Any {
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
