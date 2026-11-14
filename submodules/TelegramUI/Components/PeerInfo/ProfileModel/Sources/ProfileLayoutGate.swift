/// Keeps the page's layout from re-entering itself. Laying the page out updates today's tabs, whose container can call
/// back synchronously (it switches pane when the open one disappears) and ask for a layout; a second update started
/// from inside the first traps in `ComponentHostView` (`precondition(!isUpdating)`). The layout in progress already
/// lays the page out, so such a request is absorbed. A class: the body asks the gate while it runs.
public final class ProfileLayoutGate {
    private var depth = 0

    public init() {
    }

    /// Runs `body` as a layout pass.
    @discardableResult
    public func layOut<T>(_ body: () -> T) -> T {
        self.depth += 1
        defer {
            self.depth -= 1
        }
        return body()
    }

    /// Whether a request for a layout should start one now (false while a layout runs).
    public func shouldRelayOutNow() -> Bool {
        return self.depth == 0
    }
}
