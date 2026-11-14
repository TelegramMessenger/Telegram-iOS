import Foundation
@testable import MessageWidget
import WidgetExtensionProtocol
import WidgetRuntimeExtensionLib

/// The runtime extension in this process (the design's "in-memory stand-in for XPC"): every request and reply crosses
/// the binary property-list coder, so the same Codable conformances XPC uses are exercised, and the extension's service
/// answers on its own pool. `rewrite` lets a test play a hostile or failing extension. The service runs in the test's
/// process, whose footprint is no extension's: replies carry `footprint` (0 unless a test sets it), never the process's.
final class InMemoryWidgetExtensionChannel: WidgetExtensionChannel {
    /// The extension "process": a new service, and a new pid in every reply, after `kill` (or an `.exit` it obeys).
    private(set) var service: WidgetExtensionService
    private(set) var pid: Int32 = 1000
    var rewrite: ((WidgetExtensionRequest, Result<WidgetExtensionReply, MessageWidgetExtensionError>) -> Result<WidgetExtensionReply, MessageWidgetExtensionError>)?
    private(set) var requests: [WidgetExtensionRequest] = []
    /// The footprint every reply carries, for the budget (M6); with `footprintPerWidget`, that much per open widget.
    var footprint: UInt64 = 0
    var footprintPerWidget: UInt64?
    private var openWidgets = Set<UInt64>()
    private let lock = NSLock()

    init(service: WidgetExtensionService? = nil) {
        self.service = service ?? WidgetExtensionService()
        if service == nil {
            self.service = self.makeService()
        }
    }

    private func makeService() -> WidgetExtensionService {
        return WidgetExtensionService(exitProcess: { [weak self] in
            self?.kill()
        })
    }

    /// The process dies: its widgets are gone, and the next request reaches a new one.
    func kill() {
        self.lock.lock()
        self.service = self.makeService()
        self.pid += 1
        self.openWidgets.removeAll()
        self.lock.unlock()
    }

    func send(_ request: WidgetExtensionRequest, timeout: TimeInterval) -> Result<WidgetExtensionReply, MessageWidgetExtensionError> {
        self.lock.lock()
        self.requests.append(request)
        self.lock.unlock()
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let sent = try? PropertyListDecoder().decode(WidgetExtensionRequest.self, from: encoder.encode(request)) else {
            return .failure(.interrupted)
        }
        self.lock.lock()
        let service = self.service
        let pid = self.pid
        self.lock.unlock()
        let reply = service.handle(sent)
        guard var received = try? PropertyListDecoder().decode(WidgetExtensionReply.self, from: encoder.encode(reply)) else {
            return .failure(.interrupted)
        }
        received.pid = pid
        self.lock.lock()
        switch sent {
        case let .open(widget, _) where received.failure == nil:
            self.openWidgets.insert(widget)
        case let .close(widget):
            self.openWidgets.remove(widget)
        default:
            break
        }
        let footprint = self.footprintPerWidget.map { $0 * UInt64(self.openWidgets.count) } ?? self.footprint
        self.lock.unlock()
        if received.task != nil {
            received.task?.footprintBytes = footprint
        }
        if received.footprintBytes != nil {
            received.footprintBytes = footprint
        }
        let result: Result<WidgetExtensionReply, MessageWidgetExtensionError> = .success(received)
        return self.rewrite?(request, result) ?? result
    }
}

/// Wakes a test fires by hand, on the core's media clock (`MessageWidgetCore.mediaTimeForTesting`).
final class ManualWakeScheduler: WidgetWakeScheduling {
    private final class Entry: WidgetWakeHandle {
        let key: String
        let at: Double
        let body: () -> Void
        var cancelled = false

        init(key: String, at: Double, body: @escaping () -> Void) {
            self.key = key
            self.at = at
            self.body = body
        }

        func cancel() {
            self.cancelled = true
        }
    }

    private let lock = NSLock()
    private var entries: [Entry] = []

    func schedule(after delay: TimeInterval, key: String, _ body: @escaping () -> Void) -> WidgetWakeHandle {
        let entry = Entry(key: key, at: MessageWidgetCore.mediaTime() + max(0.0, delay), body: body)
        self.lock.lock()
        self.entries.append(entry)
        self.lock.unlock()
        return entry
    }

    /// The live entries' keys and times, in scheduling order.
    var pending: [(key: String, at: Double)] {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.entries.filter { !$0.cancelled }.map { ($0.key, $0.at) }
    }

    /// Hands every live entry due by `now` to `fire` (as a timer's fire on main), oldest first, and forgets it.
    func fireDue(at now: Double, _ fire: (_ key: String, _ body: @escaping () -> Void) -> Void) {
        self.lock.lock()
        let due = self.entries.filter { !$0.cancelled && $0.at <= now }
        self.entries.removeAll { $0.cancelled || $0.at <= now }
        self.lock.unlock()
        for entry in due {
            fire(entry.key, { if !entry.cancelled { entry.body() } })
        }
    }
}
