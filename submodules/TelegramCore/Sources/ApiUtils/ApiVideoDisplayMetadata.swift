import Foundation
import Postbox
internal import TelegramApi

/// Layer 239's `videoMessageDisplayMetadata` both ways.
extension TelegramMediaVideoDisplayMetadata {
    /// Nil for an empty list: a round video message without a layout plays plain.
    init?(apiDisplayMetadata: Api.VideoMessageDisplayMetadata) {
        switch apiDisplayMetadata {
        case let .videoMessageDisplayMetadata(data):
            let events = data.events.map(Event.init(apiEvent:))
            if events.isEmpty {
                return nil
            }
            self.init(events: events)
        }
    }

    var apiDisplayMetadata: Api.VideoMessageDisplayMetadata {
        return .videoMessageDisplayMetadata(.init(events: self.events.map(\.apiEvent)))
    }
}

private extension TelegramMediaVideoDisplayMetadata.Rect {
    init(apiTrack: Api.VideoMessageMappedTrack) {
        switch apiTrack {
        case let .videoMessageMappedTrack(track):
            switch track.rect {
            case let .rect(rect):
                self.init(x: rect.x, y: rect.y, w: rect.w, h: rect.h)
            }
        }
    }

    var apiTrack: Api.VideoMessageMappedTrack {
        return .videoMessageMappedTrack(.init(rect: .rect(.init(x: self.x, y: self.y, w: self.w, h: self.h))))
    }
}

private extension TelegramMediaVideoDisplayMetadata.Event {
    init(apiEvent: Api.VideoMessageTrackEvent) {
        switch apiEvent {
        case let .videoMessageTrackEvent(event):
            let data: TelegramMediaVideoDisplayMetadata.Data
            switch event.data {
            case let .videoMessageTrackEventDataTrackMap(trackMap):
                data = .trackMap(primary: TelegramMediaVideoDisplayMetadata.Rect(apiTrack: trackMap.primary), secondary: trackMap.secondary.map(TelegramMediaVideoDisplayMetadata.Rect.init(apiTrack:)))
            case let .videoMessageTrackEventDataLayout(layout):
                data = .layout(swapped: (layout.flags & (1 << 0)) != 0, pip: (layout.flags & (1 << 1)) != 0)
            case let .videoMessageTrackEventDataShape(shape):
                switch shape.shape {
                case .videoMessageShapeCircle:
                    data = .shape(.circle)
                case .videoMessageShapeHeart:
                    data = .shape(.heart)
                case .videoMessageShapeHexagon:
                    data = .shape(.hexagon)
                case .videoMessageShapeSquircle:
                    data = .shape(.squircle)
                }
            case let .videoMessageTrackEventDataPipMove(move):
                data = .pipMove(x: move.x, y: move.y)
            case let .videoMessageTrackEventDataPipCorner(corner):
                data = .pipCorner(left: (corner.flags & (1 << 0)) != 0, bottom: (corner.flags & (1 << 1)) != 0)
            }
            self.init(pts: event.pts, isInstant: (event.flags & (1 << 0)) != 0, data: data)
        }
    }

    var apiEvent: Api.VideoMessageTrackEvent {
        let data: Api.VideoMessageTrackEventData
        switch self.data {
        case let .trackMap(primary, secondary):
            data = .videoMessageTrackEventDataTrackMap(.init(flags: secondary == nil ? 0 : (1 << 0), primary: primary.apiTrack, secondary: secondary?.apiTrack))
        case let .layout(swapped, pip):
            data = .videoMessageTrackEventDataLayout(.init(flags: (swapped ? (1 << 0) : 0) | (pip ? (1 << 1) : 0)))
        case let .shape(shape):
            let value: Api.VideoMessageShape
            switch shape {
            case .circle:
                value = .videoMessageShapeCircle
            case .heart:
                value = .videoMessageShapeHeart
            case .hexagon:
                value = .videoMessageShapeHexagon
            case .squircle:
                value = .videoMessageShapeSquircle
            }
            data = .videoMessageTrackEventDataShape(.init(shape: value))
        case let .pipMove(x, y):
            data = .videoMessageTrackEventDataPipMove(.init(x: x, y: y))
        case let .pipCorner(left, bottom):
            data = .videoMessageTrackEventDataPipCorner(.init(flags: (left ? (1 << 0) : 0) | (bottom ? (1 << 1) : 0)))
        }
        return .videoMessageTrackEvent(.init(flags: self.isInstant ? (1 << 0) : 0, pts: self.pts, data: data))
    }
}
