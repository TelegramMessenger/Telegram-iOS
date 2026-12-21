import Foundation
import CoreGraphics

/// One call that changed the layout animator: replaying them in order, at their times, on a fresh animator gives
/// the same layout at every moment (`DualRoundVideoLayoutReplay`). Positions are fractions of the circle's square
/// (y down), velocities in its sides per second.
public enum DualRoundVideoLayoutInput: Codable, Equatable {
    case setState(DualRoundVideoState, animated: Bool, flipDirection: CGPoint?)
    case setShape(DualRoundVideoShape, animated: Bool)
    case beginPipDrag
    case updatePipDrag(center: CGPoint)
    case endPipDrag(velocity: CGPoint)
    case reset(DualRoundVideoState, shape: DualRoundVideoShape, corner: DualRoundVideoCorner)
    /// The PiP settles into `corner`, as a received message's PipCorner says (only messages read back from the
    /// server's display metadata have it, never a recording): a drag let go of with `velocity`, or with none held, a
    /// move there (`animated`) or a jump.
    case settlePip(corner: DualRoundVideoCorner, velocity: CGPoint, animated: Bool)
}

/// An input at a time of the file: seconds from its start (negative before it: picked before recording began).
public struct DualRoundVideoTimedInput: Codable, Equatable {
    public var time: Double
    public var input: DualRoundVideoLayoutInput

    public init(time: Double, input: DualRoundVideoLayoutInput) {
        self.time = time
        self.input = input
    }
}

extension DualCameraPosition: Codable {
}

extension DualRoundVideoShape: Codable {
}

extension DualRoundVideoCorner: Codable {
}

extension DualRoundVideoState: Codable {
    private enum CodingKeys: String, CodingKey {
        case mainCamera
        case isDualEnabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(mainCamera: try container.decode(DualCameraPosition.self, forKey: .mainCamera), isDualEnabled: try container.decode(Bool.self, forKey: .isDualEnabled))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.mainCamera, forKey: .mainCamera)
        try container.encode(self.isDualEnabled, forKey: .isDualEnabled)
    }
}
