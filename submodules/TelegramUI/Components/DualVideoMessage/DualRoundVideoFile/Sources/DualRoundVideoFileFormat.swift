import Foundation

/// The names a dual round video's file uses for what it carries besides its video and audio. The layout is not in the
/// file: it travels in the message's derived data until the API's Video attribute has a field for it (spec, decision 10).
public enum DualRoundVideoFileFormat {
    /// The identifier of the timed metadata track whose samples say which camera is on the left ("front" / "back").
    public static let sideTrackIdentifier = "mdta/org.telegram.dual-round-video.left-camera"
}
