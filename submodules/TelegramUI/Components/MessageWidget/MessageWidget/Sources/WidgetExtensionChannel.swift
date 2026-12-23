import Foundation
import WidgetExtensionProtocol

/// How `ExtensionWidgetCoreTransport` reaches the runtime extension: one request, its reply or why there is none.
/// Called on a widget's queue in the pool, which it may block for up to `timeout`; never on main.
protocol WidgetExtensionChannel: AnyObject {
    func send(_ request: WidgetExtensionRequest, timeout: TimeInterval) -> Result<WidgetExtensionReply, MessageWidgetExtensionError>
}

/// A channel to no extension: where isolation is required and there is none, a widget fails to start (the pill).
final class UnavailableWidgetExtensionChannel: WidgetExtensionChannel {
    func send(_ request: WidgetExtensionRequest, timeout: TimeInterval) -> Result<WidgetExtensionReply, MessageWidgetExtensionError> {
        return .failure(.unavailable)
    }
}

#if canImport(ExtensionFoundation)
/// The real channel: the app's one session with the extension (`MessageWidgetExtensionHost`, which launches it on first
/// use and bounds every request, its launch included, by the timeout).
@available(iOS 26.0, *)
final class XPCWidgetExtensionChannel: WidgetExtensionChannel {
    static let shared = XPCWidgetExtensionChannel()

    func send(_ request: WidgetExtensionRequest, timeout: TimeInterval) -> Result<WidgetExtensionReply, MessageWidgetExtensionError> {
        let done = DispatchSemaphore(value: 0)
        let box = WidgetExtensionResultBox()
        Task.detached {
            do {
                box.result = .success(try await MessageWidgetExtensionHost.shared.send(request, timeout: timeout))
            } catch let error as MessageWidgetExtensionError {
                box.result = .failure(error)
            } catch {
                box.result = .failure(.interrupted)
            }
            done.signal()
        }
        // The host's own deadline ends the request; this wait only adds the margin for its task to report.
        if done.wait(timeout: .now() + timeout + 1.0) == .timedOut {
            return .failure(.timedOut)
        }
        return box.result ?? .failure(.interrupted)
    }
}

private final class WidgetExtensionResultBox: @unchecked Sendable {
    var result: Result<WidgetExtensionReply, MessageWidgetExtensionError>?
}
#endif
