import Foundation
import SwiftSignalKit
import MtProtoKit


public enum ProxyServerStatus: Equatable {
    case checking
    case notAvailable
    case available(Double)
}

/// Each check opens a connection per datacenter address, and a host name lookup blocks a thread, so checking a long list
/// at once can use up the app's sockets and threads.
private let maxConcurrentProxyChecks = 8

/// Covers the whole check. The connection's own timeouts leave out the proxy handshake, so a server that accepts the
/// connection and never answers would otherwise stay in the "checking" state and keep its place among the running checks.
private let proxyCheckTimeout: Double = 10.0

/// Whoever shows the statuses rebuilds its whole list for every update, so the results of a long list are published
/// together, at most once in this interval.
private let proxyStatusesUpdateInterval: Double = 0.5

private final class ProxyServerItemContext {
    private var disposable: Disposable?
    var value: ProxyServerStatus = .checking
    
    init(queue: Queue, context: MTContext, datacenterId: Int, server: ProxyServerSettings, updated: @escaping (ProxyServerStatus) -> Void) {
        self.disposable = (Signal<ProxyServerStatus, NoError> { subscriber in
            let disposable = MTProxyConnectivity.pingProxy(with: context, datacenterId: datacenterId, settings: server.mtProxySettings).start(next: { next in
                if let next = next as? MTProxyConnectivityStatus {
                    if !next.reachable {
                        subscriber.putNext(.notAvailable)
                    } else {
                        subscriber.putNext(.available(next.roundTripTime))
                    }
                }
            })
            
            return ActionDisposable {
                disposable?.dispose()
            }
        }
        |> runOn(queue)
        |> timeout(proxyCheckTimeout, queue: queue, alternate: .single(.notAvailable))
        |> take(1)).start(next: { status in
            updated(status)
        })
    }
    
    deinit {
        self.disposable?.dispose()
    }
}

final class ProxyServersStatusesImpl {
    private let queue: Queue
    
    private let network: Network
    private var checkQueue = ProxyCheckQueue<ProxyServerSettings>(limit: maxConcurrentProxyChecks)
    private var contexts: [ProxyServerSettings: ProxyServerItemContext] = [:]
    private var serversDisposable: Disposable?
    
    private var isWaitingToUpdateValues = false
    private var needsUpdateValues = false
    
    private var currentValues: [ProxyServerSettings: ProxyServerStatus] = [:] {
        didSet {
            self.values.set(.single(self.currentValues))
        }
    }
    let values = Promise<[ProxyServerSettings: ProxyServerStatus]>([:])
    
    init(queue: Queue, network: Network, servers: Signal<[ProxyServerSettings], NoError>) {
        self.queue = queue
        self.network = network
        
        self.serversDisposable = (servers
            |> deliverOn(self.queue)).start(next: { [weak self] servers in
                if let strongSelf = self {
                    let update = strongSelf.checkQueue.update(keys: servers.filter { server in
                        if case .web = server.connection {
                            return false
                        }
                        return true
                    })
                    var removedValues = false
                    for key in update.removed {
                        if strongSelf.contexts.removeValue(forKey: key) != nil {
                            removedValues = true
                        }
                    }
                    strongSelf.startChecks(update.started)
                    if removedValues {
                        strongSelf.setNeedsUpdateValues()
                    }
                }
            })
    }
    
    deinit {
        self.serversDisposable?.dispose()
    }
    
    private func startChecks(_ checks: [ProxyCheckQueue<ProxyServerSettings>.Check]) {
        assert(self.queue.isCurrent())
        
        for check in checks {
            self.contexts[check.key] = ProxyServerItemContext(queue: self.queue, context: self.network.context, datacenterId: self.network.datacenterId, server: check.key, updated: { [weak self, queue = self.queue] value in
                // Never inline: a check can finish before its context is stored.
                queue.justDispatch {
                    self?.finishCheck(check, value: value)
                }
            })
        }
    }
    
    private func finishCheck(_ check: ProxyCheckQueue<ProxyServerSettings>.Check, value: ProxyServerStatus) {
        assert(self.queue.isCurrent())
        
        guard let nextChecks = self.checkQueue.finish(check) else {
            return
        }
        self.contexts[check.key]?.value = value
        self.startChecks(nextChecks)
        self.setNeedsUpdateValues()
    }
    
    /// Publishes the first change at once, and the changes of the following interval together when it ends.
    private func setNeedsUpdateValues() {
        assert(self.queue.isCurrent())
        
        if self.isWaitingToUpdateValues {
            self.needsUpdateValues = true
            return
        }
        
        self.isWaitingToUpdateValues = true
        self.updateValues()
        self.queue.after(proxyStatusesUpdateInterval, { [weak self] in
            guard let self else {
                return
            }
            self.isWaitingToUpdateValues = false
            if self.needsUpdateValues {
                self.needsUpdateValues = false
                self.setNeedsUpdateValues()
            }
        })
    }
    
    private func updateValues() {
        assert(self.queue.isCurrent())
        
        var values: [ProxyServerSettings: ProxyServerStatus] = [:]
        for (key, context) in self.contexts {
            values[key] = context.value
        }
        self.currentValues = values
    }
}

public final class ProxyServersStatuses {
    private let impl: QueueLocalObject<ProxyServersStatusesImpl>
    
    public init(network: Network, servers: Signal<[ProxyServerSettings], NoError>) {
        let queue = Queue()
        self.impl = QueueLocalObject(queue: queue, generate: {
            return ProxyServersStatusesImpl(queue: queue, network: network, servers: servers)
        })
    }
    
    public func statuses() -> Signal<[ProxyServerSettings: ProxyServerStatus], NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.values.get().start(next: { value in
                    subscriber.putNext(value)
                }))
            }
            return ActionDisposable {
                self.impl.with({ _ in })
                disposable.dispose()
            }
        }
    }
}
