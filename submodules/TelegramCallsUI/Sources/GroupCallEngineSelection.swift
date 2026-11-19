import Foundation

/// Which tgcalls engine a group call's connections run on, decided once, when the call creates its engine.
struct GroupCallEngineSelection: Equatable {
    /// The main connection runs `GroupInstanceReferenceImpl`, and so does an in-app share's connection
    /// (`shareUsesReferenceEngine`).
    var usesReferenceEngine: Bool
    /// An in-app share goes out as the main connection's camera video instead of a share connection of its
    /// own (Debug Settings ▸ "Group calls: screen share as camera"): a share then reaches viewers the way a
    /// camera does, which tells the server's handling of share connections apart from the rest.
    var sendsScreenAsCamera: Bool

    /// - debugReferenceEngine: Debug Settings ▸ "Group calls: reference engine".
    /// - appConfigReferenceEngine: the `ios_calls_group_reference_impl` app-config flag (non-zero).
    /// - debugScreenAsCamera: Debug Settings ▸ "Group calls: screen share as camera", which runs on the
    ///   reference engine only and so selects it.
    /// - isStream: a stream-audio call (an RTC live story's viewer) keeps the custom engine whatever is asked:
    ///   the reference engine has no connection modes, and a stream's viewer is always a broadcast listener.
    static func resolve(debugReferenceEngine: Bool, appConfigReferenceEngine: Bool, debugScreenAsCamera: Bool, isStream: Bool) -> GroupCallEngineSelection {
        if isStream {
            return GroupCallEngineSelection(usesReferenceEngine: false, sendsScreenAsCamera: false)
        }
        return GroupCallEngineSelection(
            usesReferenceEngine: debugReferenceEngine || appConfigReferenceEngine || debugScreenAsCamera,
            sendsScreenAsCamera: debugScreenAsCamera
        )
    }

    /// A share's connection runs the reference engine with the call's main connection, when the share is
    /// the in-app capture; a share fed by the ReplayKit broadcast alone keeps the custom engine, which is the
    /// only one that encodes it as before (software H264, the old caps).
    func shareUsesReferenceEngine(capturesInApp: Bool) -> Bool {
        return self.usesReferenceEngine && capturesInApp
    }
}
