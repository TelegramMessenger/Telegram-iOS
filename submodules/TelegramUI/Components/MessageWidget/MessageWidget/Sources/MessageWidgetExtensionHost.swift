import Foundation
#if canImport(ExtensionFoundation)
import ExtensionFoundation
import XPC
#endif

import WidgetExtensionProtocol

/// Why a request to the message widget runtime extension got no reply.
public enum MessageWidgetExtensionError: Error, Equatable {
    /// No extension is bound to this app's `widgetRuntime` point (a build without it).
    case unavailable
    /// The extension died, or its session ended, before answering, on a fresh process too.
    case interrupted
    /// No reply within the request's timeout.
    case timedOut
    /// A reply of another protocol version.
    case versionMismatch
}

#if canImport(ExtensionFoundation)

@available(iOS 26.0, *)
extension AppExtensionPoint {
    /// The app's extension point for the message widget runtime, `<app bundle id>.widgetRuntime`; the build writes it
    /// to `Extensions/<app>.appexpt` (`WidgetRuntimeExtension/extension.bzl`).
    @Definition
    static var widgetRuntime: AppExtensionPoint {
        Name("widgetRuntime")
        EnhancedSecurity()
    }
}

/// The app's side of the message widget runtime extension (design 2026-11-12): finds the extension bound to this app's
/// `widgetRuntime` point, launches it on first use and talks to it over one XPC session; after the extension dies, the
/// next request launches a new process. A request, its launch included, ends within its timeout, and nothing waits on a
/// thread meanwhile, so nothing on the main thread ever waits on the extension.
@available(iOS 26.0, *)
public final class MessageWidgetExtensionHost: @unchecked Sendable {
    public static let shared = MessageWidgetExtensionHost()

    private let launches = WidgetExtensionCounter()
    private let connector: WidgetExtensionConnector
    private let lock = NSLock()
    private var available = false

    /// Whether a request has found the extension (false until one has, and in a build without it).
    public var isAvailable: Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.available
    }

    /// How many extension processes this host has launched (tests).
    public var launchCountForTesting: Int {
        return self.launches.value
    }

    private init() {
        self.connector = WidgetExtensionConnector(launches: self.launches)
    }

    private func noteAvailable() {
        self.lock.lock()
        self.available = true
        self.lock.unlock()
    }

    /// Sends `request` and returns the reply, launching the extension if it is not running. A session that ends before
    /// replying (the extension died) is retried once on a new process for a request that means the same there (`ping`,
    /// `selfTest`, `open`); any other fails `.interrupted`, so the widget whose request was in flight when the process
    /// died knows it (it is the death's suspect). A `.close`, an `.exit` or a query never launches a process: with none
    /// running it fails `.interrupted` at once (after the extension is stopped for the session nothing launches it). Everything, the
    /// launch included, ends within `timeout` (`.timedOut`); every error is a `MessageWidgetExtensionError`.
    public func send(_ request: WidgetExtensionRequest, timeout: TimeInterval = 2.0) async throws -> WidgetExtensionReply {
        return try await widgetExtensionDeadline(timeout) {
            return try await self.attempt(request)
        }
    }

    private func attempt(_ request: WidgetExtensionRequest) async throws -> WidgetExtensionReply {
        let attempts: Int
        switch request {
        case .ping, .selfTest, .open:
            attempts = 2
        default:
            attempts = 1
        }
        let launches: Bool
        switch request {
        case .close, .exit, .documentElementAttribute, .stressStats:
            launches = false
        default:
            launches = true
        }
        for _ in 0 ..< attempts {
            let connection: WidgetExtensionConnection
            if launches {
                connection = try await self.connector.connection()
            } else {
                guard let running = await self.connector.running() else {
                    throw MessageWidgetExtensionError.interrupted
                }
                connection = running
            }
            self.noteAvailable()
            do {
                let reply = try await connection.send(request)
                guard reply.protocolVersion == WidgetExtensionProtocol.version else {
                    throw MessageWidgetExtensionError.versionMismatch
                }
                return reply
            } catch let error as MessageWidgetExtensionError {
                throw error
            } catch {
                await self.connector.drop(connection)
            }
        }
        throw MessageWidgetExtensionError.interrupted
    }
}

/// Discovery and launch: one launch at a time, shared by every request that arrives while it runs.
@available(iOS 26.0, *)
private actor WidgetExtensionConnector {
    private let launches: WidgetExtensionCounter
    private var current: WidgetExtensionConnection?
    private var launching: Task<WidgetExtensionConnection, Error>?
    private var identity: AppExtensionIdentity?
    /// Discovery found no extension: the bundle cannot gain one, so every later request fails at once.
    private var missing = false

    init(launches: WidgetExtensionCounter) {
        self.launches = launches
    }

    func connection() async throws -> WidgetExtensionConnection {
        if let current = self.current {
            if !current.isInterrupted {
                return current
            }
            self.current = nil
            current.close()
        }
        if let launching = self.launching {
            return try await launching.value
        }
        if self.missing {
            throw MessageWidgetExtensionError.unavailable
        }
        let launching = Task { try await self.launch() }
        self.launching = launching
        defer {
            self.launching = nil
        }
        let connection = try await launching.value
        self.current = connection
        return connection
    }

    /// The process's connection if one runs, never a launch.
    func running() -> WidgetExtensionConnection? {
        guard let current = self.current, !current.isInterrupted else {
            return nil
        }
        return current
    }

    func drop(_ connection: WidgetExtensionConnection) {
        if self.current === connection {
            self.current = nil
        }
        connection.close()
    }

    private func launch() async throws -> WidgetExtensionConnection {
        let identity = try await self.findIdentity()
        self.launches.increment()
        do {
            return try await WidgetExtensionConnection(identity: identity)
        } catch {
            throw MessageWidgetExtensionError.interrupted
        }
    }

    /// The extension bound to the app's point; the monitor may take a moment to list it.
    private func findIdentity() async throws -> AppExtensionIdentity {
        if let identity = self.identity {
            return identity
        }
        do {
            let monitor = try await AppExtensionPoint.Monitor(appExtensionPoint: .widgetRuntime)
            for _ in 0 ..< 10 {
                if let identity = monitor.identities.first {
                    self.identity = identity
                    return identity
                }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
        }
        self.missing = true
        throw MessageWidgetExtensionError.unavailable
    }
}

/// One launched extension process and its session.
@available(iOS 26.0, *)
private final class WidgetExtensionConnection: @unchecked Sendable {
    private let process: AppExtensionProcess
    private let session: XPCSession
    private let interruption: WidgetExtensionFlag
    private let closed = WidgetExtensionFlag()

    var isInterrupted: Bool {
        return self.interruption.isSet
    }

    init(identity: AppExtensionIdentity) async throws {
        let interruption = WidgetExtensionFlag()
        self.interruption = interruption
        let process = try await AppExtensionProcess(configuration: .init(appExtensionIdentity: identity, onInterruption: {
            interruption.set()
        }))
        do {
            let session = try process.makeXPCSession()
            try session.activate()
            self.process = process
            self.session = session
        } catch {
            process.invalidate()
            throw error
        }
    }

    /// The reply, or the session's failure; the caller's deadline bounds the wait.
    func send(_ request: WidgetExtensionRequest) async throws -> WidgetExtensionReply {
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<WidgetExtensionReply, Error>) in
            let once = WidgetExtensionResumeOnce(continuation)
            do {
                try self.session.send(request, replyHandler: { (result: Result<WidgetExtensionReply, any Error>) in
                    once.resume(with: result)
                })
            } catch {
                once.resume(with: .failure(error))
            }
        }
    }

    /// Ends the session and lets the process go; only the first call does anything.
    func close() {
        guard self.closed.setIfUnset() else {
            return
        }
        self.session.cancel(reason: "widget runtime connection closed")
        self.process.invalidate()
    }
}

/// Runs `operation` and returns its result, or throws `.timedOut` after `timeout`, whichever comes first; the operation
/// is cancelled when the deadline wins and is never waited for.
@available(iOS 26.0, *)
private func widgetExtensionDeadline<T: Sendable>(_ timeout: TimeInterval, _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
    return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
        let once = WidgetExtensionResumeOnce(continuation)
        let task = Task {
            do {
                once.resume(with: .success(try await operation()))
            } catch let error as MessageWidgetExtensionError {
                once.resume(with: .failure(error))
            } catch {
                once.resume(with: .failure(MessageWidgetExtensionError.interrupted))
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
            if once.resume(with: .failure(MessageWidgetExtensionError.timedOut)) {
                task.cancel()
            }
        }
    }
}

private final class WidgetExtensionCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.count
    }

    func increment() {
        self.lock.lock()
        self.count += 1
        self.lock.unlock()
    }
}

private final class WidgetExtensionFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.value
    }

    func set() {
        self.lock.lock()
        self.value = true
        self.lock.unlock()
    }

    /// Sets the flag; true only for the call that set it.
    func setIfUnset() -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        if self.value {
            return false
        }
        self.value = true
        return true
    }
}

/// Resumes a continuation once: whichever of its resumers comes first wins.
private final class WidgetExtensionResumeOnce<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    /// True for the call that resumed it.
    @discardableResult
    func resume(with result: Result<T, Error>) -> Bool {
        self.lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        self.lock.unlock()
        continuation?.resume(with: result)
        return continuation != nil
    }
}

#endif
