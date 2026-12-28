#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import SwiftSignalKit
@testable import TelegramCore

final class LinkedTimedNetworkEvents {
    private let settle: TimeInterval

    init(settle: TimeInterval) { self.settle = settle }
    private let lock = NSLock()
    private var values: [Any] = []

    func add(_ value: [Any]) {
        lock.lock()
        values.append(value)
        lock.unlock()
    }

    private var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return values.count
    }

    func take(_ expected: Int) -> [Any] {
        let deadline = Date(timeIntervalSinceNow: 20.0)
        while count < expected && Date() < deadline { Thread.sleep(forTimeInterval: 0.002) }
        Thread.sleep(forTimeInterval: settle)
        lock.lock()
        defer { lock.unlock() }
        let result = values
        values = []
        return result
    }
}

private final class LinkedProxyProbes {
    private let lock = NSLock()
    private var values: [String: Subscriber<ProxyServerStatus, NoError>] = [:]

    func set(_ host: String, _ subscriber: Subscriber<ProxyServerStatus, NoError>) {
        lock.lock()
        values[host] = subscriber
        lock.unlock()
    }

    func get(_ host: String) -> Subscriber<ProxyServerStatus, NoError> {
        lock.lock()
        defer { lock.unlock() }
        return values[host]!
    }
}

private func linkedProxyServer(_ value: Any) -> ProxyServerSettings {
    let spec = value as! [String: Any]
    let connection: ProxyServerConnection
    switch spec["kind"] as! String {
    case "mtp":
        connection = .mtp(secret: Data([1, 2]))
    case "web":
        connection = .web(secret: Data([3]), path: "/p")
    default:
        connection = .socks5(username: spec["user"] as? String, password: spec["password"] as? String)
    }
    return ProxyServerSettings(host: spec["host"] as! String, port: Int32(spec["port"] as! Int), connection: connection)
}

private func linkedProxyStatus(_ value: ProxyServerStatus) -> Any {
    switch value {
    case .checking:
        return "checking"
    case .notAvailable:
        return "notAvailable"
    case let .available(latency):
        return latency
    }
}

private func linkedProxyValue(_ value: Any) -> ProxyServerStatus {
    if let text = value as? String { return text == "checking" ? .checking : .notAvailable }
    return .available(value as! Double)
}

private func linkedProxyKind(_ connection: ProxyServerConnection) -> String {
    switch connection {
    case .socks5:
        return "socks"
    case .mtp:
        return "mtp"
    case .web:
        return "web"
    }
}

func observeLinkedNetProxy(_ input: [String: Any]) throws -> Any {
    _ = contractLogger
    let root = NSTemporaryDirectory() + "net-proxy-" + UUID().uuidString
    try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true, attributes: nil)
    defer { try? FileManager.default.removeItem(atPath: root) }

    let engine = ScriptedEngine()
    let network = Network.makeForTesting(engine: engine, basePath: root, encryptionProvider: SessionContractEncryptionProvider(), datacenterId: input["dc"] as? Int ?? 2)
    let events = LinkedTimedNetworkEvents(settle: 0.08)
    let probes = LinkedProxyProbes()
    let servers = ValuePromise<[ProxyServerSettings]>()
    var statuses: ProxyServersStatuses?
    var disposables: [String: Disposable] = [:]
    defer { disposables.values.forEach { $0.dispose() } }

    var trace: [Any] = []
    for a in input["actions"] as! [[Any]] {
        try autoreleasepool {
            switch a[0] as! String {
            case "take":
                trace.append(events.take(a[1] as! Int))
            case "probe":
                if a[1] as! String == "none" {
                    network.context.probeProxy = nil
                } else {
                    network.context.probeProxy = { datacenterId, settings in
                        let host = settings.ip
                        return Signal { subscriber in
                            probes.set(host, subscriber)
                            events.add(["probe", datacenterId, host, Int(settings.port), settings.username.map { $0 as Any } ?? NSNull(), settings.password.map { $0 as Any } ?? NSNull(), settings.secret.map { $0.map { Int($0) } as Any } ?? NSNull()])
                            return ActionDisposable { events.add(["disposed", host]) }
                        }
                    }
                }
            case "start":
                statuses = ProxyServersStatuses(network: network, servers: servers.get())
            case "subscribe":
                let name = a[1] as! String
                disposables[name] = statuses!.statuses().start(next: { value in
                    let rows = value.sorted(by: { $0.key.host < $1.key.host }).map { server, status in
                        return [server.host, Int(server.port), linkedProxyKind(server.connection), linkedProxyStatus(status)] as [Any]
                    }
                    events.add(["statuses", name, rows])
                })
            case "servers":
                servers.set((a[1] as! [Any]).map(linkedProxyServer))
            case "status":
                probes.get(a[1] as! String).putNext(linkedProxyValue(a[2]))
            case "single":
                let name = a[1] as! String
                disposables[name] = network.proxyStatus(linkedProxyServer(a[2])).start(next: { status in
                    events.add(["status", name, linkedProxyStatus(status)])
                }, completed: {
                    events.add(["completed", name])
                })
            case "dispose":
                disposables.removeValue(forKey: a[1] as! String)!.dispose()
            case "release":
                statuses = nil
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif
