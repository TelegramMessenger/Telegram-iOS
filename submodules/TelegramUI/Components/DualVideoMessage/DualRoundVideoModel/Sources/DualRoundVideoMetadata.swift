import Foundation
import CoreGraphics

/// What a dual round video message carries besides its file (as JSON, in the message's derived data, on the
/// sending device only): enough to replay its layout at any time of the file, and so to cut the opaque file to
/// what was on screen, and its reactions and flips.
public struct DualRoundVideoMetadata: Codable, Equatable {
    public static let derivedDataKey = "dualRoundVideo"
    public static let currentVersion = 1

    public var version: Int
    /// `DualRoundVideoLayout.canvasInset` when recorded: the circle's square is the file's middle.
    public var canvasInset: Double
    public var hadDual: Bool
    /// Where each camera's side sits in the file's frame. A revision-1 metadata (`outputSide`, no frame) does not
    /// decode: such a message plays as a plain round video.
    public var frame: DualRoundVideoFrameGeometry
    /// Seconds of the sent file.
    public var duration: Double
    public var initialState: DualRoundVideoState
    /// In file time; negative before the file starts (what was picked before recording began).
    public var inputs: [DualRoundVideoTimedInput]
    /// Time: file seconds; position: the circle's square.
    public var reactions: [DualRoundVideoReaction]
    /// When the single-camera flips run, in file seconds.
    public var flips: [ClosedRange<Double>]

    public init(hadDual: Bool, frame: DualRoundVideoFrameGeometry, duration: Double, initialState: DualRoundVideoState, inputs: [DualRoundVideoTimedInput], reactions: [DualRoundVideoReaction], flips: [ClosedRange<Double>]) {
        self.version = DualRoundVideoMetadata.currentVersion
        self.canvasInset = Double(DualRoundVideoLayout.canvasInset)
        self.hadDual = hadDual
        self.frame = frame
        self.duration = duration
        self.initialState = initialState
        self.inputs = inputs
        self.reactions = reactions
        self.flips = flips
    }

    public func encodedData() -> Data {
        return (try? JSONEncoder().encode(self)) ?? Data()
    }

    /// Nil for anything that is not a whole metadata of the current version with a frame that holds its two sides (see
    /// `DualRoundVideoFrameGeometry.isSane`). One decode of the struct, no shared state: it runs on every layout of a
    /// dual bubble, off the main thread too.
    public static func decodeIfSupported(_ data: Data) -> DualRoundVideoMetadata? {
        guard let value = try? JSONDecoder().decode(DualRoundVideoMetadata.self, from: data), value.version == self.currentVersion, value.frame.isSane else {
            return nil
        }
        return value
    }

    /// The metadata of the part `range` of the file, as its own file: times shift to its start, inputs before it
    /// keep their (now negative) times so the layout at the cut replays, what lies past its end goes.
    public func trimmed(to range: ClosedRange<Double>) -> DualRoundVideoMetadata {
        let shift = range.lowerBound
        var result = self
        result.duration = range.upperBound - range.lowerBound
        result.inputs = self.inputs.filter { $0.time <= range.upperBound }.map { DualRoundVideoTimedInput(time: $0.time - shift, input: $0.input) }
        result.reactions = self.reactions.filter { range.contains($0.time) }.map { reaction in
            var reaction = reaction
            reaction.time -= shift
            return reaction
        }
        result.flips = self.flips.filter { $0.overlaps(range) }.map { flip in
            flip.clamped(to: range).lowerBound - shift ... flip.clamped(to: range).upperBound - shift
        }
        return result
    }

    /// Parts recorded one after another (recording went on after a stop) as one file, part k starting `offsets[k]`
    /// seconds into it. Each part after the first starts with a reset at its time 0 (the pipeline logs one at its first
    /// frame), so its inputs replay as they did alone: those from before its start wait for it, and a part's inputs from
    /// the next part's start on go. The first part's initial state, frame geometry and inset stand for all. Nil when the counts
    /// differ or there is no part.
    public static func joined(_ parts: [DualRoundVideoMetadata], offsets: [Double]) -> DualRoundVideoMetadata? {
        guard let first = parts.first, let last = parts.last, let lastOffset = offsets.last, parts.count == offsets.count else {
            return nil
        }
        var result = first
        result.hadDual = parts.contains(where: { $0.hadDual })
        result.duration = lastOffset + last.duration
        result.inputs = []
        result.reactions = []
        result.flips = []
        for (index, part) in parts.enumerated() {
            let offset = offsets[index]
            let end = index + 1 < offsets.count ? offsets[index + 1] - offset : nil
            for input in part.inputs {
                if let end, input.time >= end {
                    continue
                }
                let time = index == 0 ? input.time : max(input.time, 0.0)
                result.inputs.append(DualRoundVideoTimedInput(time: time + offset, input: input.input))
            }
            result.reactions.append(contentsOf: part.reactions.map { reaction in
                var reaction = reaction
                reaction.time += offset
                return reaction
            })
            result.flips.append(contentsOf: part.flips.map { $0.lowerBound + offset ... $0.upperBound + offset })
        }
        return result
    }

    public func makeReplay() -> DualRoundVideoLayoutReplay {
        return DualRoundVideoLayoutReplay(initialState: self.initialState, inputs: self.inputs)
    }

    /// How far the message's shapes reach past its circle's square above and below it, at rest, as fractions of the
    /// circle's diameter: the room a chat keeps there so they don't draw over the messages around it. Zero for a
    /// message that keeps to the circle. A morph's bounce past a shape (for a moment, at most 0.03 of the radius
    /// farther) is left to the spacing between messages.
    public var overhang: (top: CGFloat, bottom: CGFloat) {
        // Shown: the shape the message starts in, any it may still be morphing out of then (the inputs before its start
        // stay when it was cut; a morph has long settled after 2 s), and every one picked until its end.
        let settled = -2.0
        var start: (time: Double, shape: DualRoundVideoShape)?
        var shown: [DualRoundVideoShape] = []
        for item in self.inputs where item.time <= self.duration {
            let shape: DualRoundVideoShape
            switch item.input {
            case let .setShape(value, _):
                shape = value
            case let .reset(_, value, _):
                shape = value
            case .setState, .beginPipDrag, .updatePipDrag, .endPipDrag, .settlePip:
                continue
            }
            if item.time > settled {
                shown.append(shape)
            } else if item.time >= (start?.time ?? -Double.greatestFiniteMagnitude) {
                start = (item.time, shape)
            }
        }
        shown.append(start?.shape ?? .circle)
        return Self.overhang(of: shown)
    }

    /// How far `shapes` reach past the circle's square above and below it, at rest (see `overhang`).
    static func overhang(of shapes: [DualRoundVideoShape]) -> (top: CGFloat, bottom: CGFloat) {
        var up: CGFloat = 1.0
        var down: CGFloat = 1.0
        for shape in shapes {
            let reach = shape.profile.verticalReach
            up = max(up, reach.up)
            down = max(down, reach.down)
        }
        return ((up - 1.0) / 2.0, (down - 1.0) / 2.0)
    }
}

extension DualRoundVideoReaction.Kind: Codable {
}

extension DualRoundVideoReaction: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind
        case time
        case position
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(kind: try container.decode(Kind.self, forKey: .kind), time: try container.decode(Double.self, forKey: .time), position: try container.decode(CGPoint.self, forKey: .position))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.kind, forKey: .kind)
        try container.encode(self.time, forKey: .time)
        try container.encode(self.position, forKey: .position)
    }
}
