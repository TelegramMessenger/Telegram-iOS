import Foundation

/// Which call an in-app screen share belongs to, without ScreenCaptureKit (which the simulator SDK
/// lacks), so the rules can be tested.
///
/// The capture is process-wide, but every call attaches its own client to it as soon as the call
/// exists, including one that only rings. So the owner is the client that presented the picker, and a
/// re-pick without a presenter (the system's own) stays with the current owner. Only the owner's stop
/// or detach ends the share. It moves to another client only when handed over explicitly (a private
/// call moving to the conference it was upgraded to names that conference). Clients are held weakly.
///
/// Not thread-safe: the capture keeps it on the main queue.
struct ScreencastShareOwnership<Client: AnyObject> {
    enum PickOutcome {
        /// Nobody asked for this pick: start nothing.
        case ignored
        /// Start the stream for `owner`; `previousOwner` (possibly the same) had the share before.
        case start(owner: Client, previousOwner: Client?)
    }

    enum DetachOutcome {
        /// The client did not own the share.
        case none
        /// The owner left: stop the capture. The owner stays set until `ended()`, which returns it, so
        /// it is told like any other end.
        case stop
    }

    private final class WeakClient {
        weak var value: Client?

        init(_ value: Client) {
            self.value = value
        }
    }

    private var pendingOwner: WeakClient?
    private var ownerReference: WeakClient?

    init() {
    }

    /// The client whose share is running or starting.
    var owner: Client? {
        return self.ownerReference?.value
    }

    func isOwner(_ client: Client) -> Bool {
        return self.owner === client
    }

    /// `client` presented the picker: the next pick is its.
    mutating func presentedPicker(_ client: Client) {
        self.pendingOwner = WeakClient(client)
    }

    /// The picker closed without a pick.
    mutating func cancelledPick() {
        self.pendingOwner = nil
    }

    /// The user picked content to share.
    mutating func picked() -> PickOutcome {
        let previousOwner = self.owner
        guard let newOwner = self.pendingOwner?.value ?? previousOwner else {
            self.pendingOwner = nil
            return .ignored
        }
        self.pendingOwner = nil
        self.ownerReference = WeakClient(newOwner)
        return .start(owner: newOwner, previousOwner: previousOwner)
    }

    /// The share passes from `from` to `to`, if `from` owns it. Returns whether it did.
    mutating func handOver(from: Client, to: Client) -> Bool {
        guard self.isOwner(from) else {
            return false
        }
        self.ownerReference = WeakClient(to)
        return true
    }

    /// `client` detached its sink.
    mutating func detached(_ client: Client) -> DetachOutcome {
        if self.pendingOwner?.value === client {
            self.pendingOwner = nil
        }
        return self.isOwner(client) ? .stop : .none
    }

    /// The share ended (no stream remains). Returns the client it belonged to.
    mutating func ended() -> Client? {
        let previousOwner = self.owner
        self.ownerReference = nil
        return previousOwner
    }
}
