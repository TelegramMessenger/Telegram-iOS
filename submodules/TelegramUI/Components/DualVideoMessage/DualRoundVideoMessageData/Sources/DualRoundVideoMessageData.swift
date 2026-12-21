import Foundation
import TelegramCore
import DualRoundVideoModel

public extension TelegramMediaVideoDisplayMetadata {
    /// The events as the file's attribute keeps them.
    init(_ events: [DualRoundVideoDisplayEvent]) {
        self.init(events: events.map { event in
            let data: TelegramMediaVideoDisplayMetadata.Data
            switch event.data {
            case let .trackMap(primary, secondary):
                data = .trackMap(primary: Rect(primary), secondary: secondary.map(Rect.init))
            case let .layout(swapped, pip):
                data = .layout(swapped: swapped, pip: pip)
            case let .shape(shape):
                data = .shape(Shape(shape))
            case let .pipMove(x, y):
                data = .pipMove(x: x, y: y)
            case let .pipCorner(left, bottom):
                data = .pipCorner(left: left, bottom: bottom)
            }
            return Event(pts: event.pts, isInstant: event.isInstant, data: data)
        })
    }
}

/// A dual round video message's layout: a round video whose attribute carries display metadata (layer 239) that passes
/// its check; otherwise an older message's derived-data entry (kept on the device that sent it before the layer), its
/// signs removed, since no sent message draws them; otherwise display metadata that fails its check, played plain as
/// its first TrackMap's primary rect (`DualRoundVideoMessageLayout.failing`); otherwise nil, a plain round video. A failed
/// check is logged, once a message.
public func dualRoundVideoMessageLayout(of message: EngineMessage) -> DualRoundVideoMessageLayout? {
    var failed: DualRoundVideoMessageLayout?
    for media in message.media {
        guard let file = media as? TelegramMediaFile, let events = dualRoundVideoDisplayEvents(of: file) else {
            continue
        }
        switch events.check() {
        case .valid:
            return .events(events)
        case let .invalid(problem):
            if DualRoundVideoFailedChecks.shared.isFirst(message.id) {
                Logger.shared.log("DualRoundVideo", "message \(message.id): its display metadata fails the check (\(problem)); it plays plain")
            }
            if failed == nil {
                failed = DualRoundVideoMessageLayout.failing(events)
            }
        }
    }
    for attribute in message.attributes {
        if let attribute = attribute as? DerivedDataMessageAttribute, let entry = attribute.data[DualRoundVideoMetadata.derivedDataKey], var metadata = DualRoundVideoMetadata.decodeIfSupported(entry.data) {
            metadata.reactions = []
            return .recorded(metadata)
        }
    }
    return failed
}

/// The layout of a round video shown as a small picture, in a reply header or a list's row: its message's. A file shown
/// without the message it was sent in (`message` nil, or holding it in a poll or a quote) has only the display metadata
/// it carries itself: an older message's entry is the message's. Nil for any other file.
public func dualRoundVideoMessageLayout(of file: TelegramMediaFile, in message: EngineMessage?) -> DualRoundVideoMessageLayout? {
    guard file.isInstantVideo else {
        return nil
    }
    if let message, let layout = dualRoundVideoMessageLayout(of: message) {
        return layout
    }
    guard let events = dualRoundVideoDisplayEvents(of: file) else {
        return nil
    }
    if case .valid = events.check() {
        return .events(events)
    }
    return DualRoundVideoMessageLayout.failing(events)
}

/// The display metadata a round video's file carries, unchecked.
private func dualRoundVideoDisplayEvents(of file: TelegramMediaFile) -> DualRoundVideoDisplayEvents? {
    for attribute in file.attributes {
        if case let .Video(_, _, flags, _, _, _, displayMetadata) = attribute, flags.contains(.instantRoundVideo), let displayMetadata {
            return DualRoundVideoDisplayEvents(displayMetadata, file: file)
        }
    }
    return nil
}

/// The messages whose failed check is logged already (the lookup runs on every layout of the message).
private final class DualRoundVideoFailedChecks {
    static let shared = DualRoundVideoFailedChecks()

    private let lock = NSLock()
    private var ids = Set<EngineMessage.Id>()

    func isFirst(_ id: EngineMessage.Id) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.ids.insert(id).inserted
    }
}

public extension DualRoundVideoDisplayEvents {
    /// `value`'s events with the frame and the length of `file`'s video; nil for a file without a video attribute.
    init?(_ value: TelegramMediaVideoDisplayMetadata, file: TelegramMediaFile) {
        for attribute in file.attributes {
            if case let .Video(duration, size, _, _, _, _, _) = attribute {
                self.init(events: value.events.map(DualRoundVideoDisplayEvent.init), frameWidth: Int(size.width), frameHeight: Int(size.height), duration: duration)
                return
            }
        }
        return nil
    }
}

private extension TelegramMediaVideoDisplayMetadata.Rect {
    init(_ rect: DualRoundVideoDisplayRect) {
        self.init(x: rect.x, y: rect.y, w: rect.w, h: rect.h)
    }
}

private extension TelegramMediaVideoDisplayMetadata.Shape {
    init(_ shape: DualRoundVideoShape) {
        switch shape {
        case .circle:
            self = .circle
        case .heart:
            self = .heart
        case .hexagon:
            self = .hexagon
        case .squircle:
            self = .squircle
        }
    }
}

private extension DualRoundVideoDisplayEvent {
    init(_ event: TelegramMediaVideoDisplayMetadata.Event) {
        func rect(_ rect: TelegramMediaVideoDisplayMetadata.Rect) -> DualRoundVideoDisplayRect {
            return DualRoundVideoDisplayRect(x: rect.x, y: rect.y, w: rect.w, h: rect.h)
        }
        let data: DualRoundVideoDisplayEvent.Data
        switch event.data {
        case let .trackMap(primary, secondary):
            data = .trackMap(primary: rect(primary), secondary: secondary.map(rect))
        case let .layout(swapped, pip):
            data = .layout(swapped: swapped, pip: pip)
        case let .shape(shape):
            switch shape {
            case .circle:
                data = .shape(.circle)
            case .heart:
                data = .shape(.heart)
            case .hexagon:
                data = .shape(.hexagon)
            case .squircle:
                data = .shape(.squircle)
            }
        case let .pipMove(x, y):
            data = .pipMove(x: x, y: y)
        case let .pipCorner(left, bottom):
            data = .pipCorner(left: left, bottom: bottom)
        }
        self.init(pts: event.pts, isInstant: event.isInstant, data: data)
    }
}
