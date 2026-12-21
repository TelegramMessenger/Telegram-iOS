import Foundation
import SwiftSignalKit
import NetworkPrimitives
import TelegramCore
import MTProtoRustEngineMapping

final class RustNetworkEngine: NetworkEngine {
    let kind: NetworkEngineKind = .rust

    private let runtime: RustEngineRuntime
    private let context: MTContext
    private let serverPublicKeys: [String]
    private let httpPort: UInt16
    private let actions: RustEngineActions
    private let mainDatacenterIds = Atomic<Set<Int>>(value: Set())

    init(runtime: RustEngineRuntime, context: MTContext, serverPublicKeys: [String]? = nil, httpPort: UInt16 = 80) {
        self.runtime = runtime
        self.context = context
        let serverPublicKeys: [String] = serverPublicKeys ?? MTDatacenterAuthDefaultPublicKeys(!context.isTestingEnvironment)
        self.serverPublicKeys = serverPublicKeys
        self.httpPort = httpPort
        self.actions = RustEngineActions(runtime: runtime, context: context, serverPublicKeys: serverPublicKeys, httpPort: httpPort)
    }

    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession {
        if case .main = role {
            let _ = self.mainDatacenterIds.modify { $0.union([datacenterId]) }
        }
        return RustNetworkSession(runtime: self.runtime, context: self.context, datacenterId: datacenterId, role: role, usageCalculationInfo: usageCalculationInfo, delegate: delegate, serverPublicKeys: self.serverPublicKeys, httpPort: self.httpPort)
    }

    /// Permanent keys, the logout check and authorization transfers of the context go over this engine.
    func activate() {
        self.actions.install()
        self.context.probeProxy = { [weak self] id, settings in
            guard let self else { return .single(.notAvailable) }
            let probe = MTContext(serialization: self.context.serialization, encryptionProvider: self.context.encryptionProvider, apiEnvironment: self.context.apiEnvironment.withUpdatedSocksProxySettings(settings), isTestingEnvironment: self.context.isTestingEnvironment, useTempAuthKeys: false)
            probe.setSeedAddressSetForDatacenterWithId(id, seedAddressSet: self.context.addressSetForDatacenter(withId: id))
            let queue = Queue(name: "org.telegram.MTProtoRust.session")
            return Signal<ProxyServerStatus, NoError> { subscriber in
                let start = rustEngineMonotonicNow()
                let session = RustKeySession(runtime: self.runtime, context: probe, datacenterId: id, purpose: .makePermanentKey, serverPublicKeys: self.serverPublicKeys, httpPort: self.httpPort, queue: queue) { event in
                    if event.kind == .authKeyCreated {
                        subscriber.putNext(.available(rustEngineMonotonicNow() - start))
                    }
                }
                return ActionDisposable { queue.async { withExtendedLifetime(probe) { session.stop() } } }
            }
            |> runOn(queue)
            |> take(1)
            |> timeout(10, queue: queue, alternate: .single(.notAvailable))
        }
    }

    func deactivate() {
        self.actions.uninstall()
        let context = self.context
        for datacenterId in self.mainDatacenterIds.with({ $0 }) {
            context.performBatchUpdates {
                guard let stored = context.authInfoForDatacenter(withId: datacenterId, selector: .ephemeralMain), rustEngineMadeTemporaryKey(attributes: stored.authKeyAttributes) else {
                    return
                }
                rustEngineImportantLog("[MTProtoRust] the engine's temporary key \(stored.authKeyId) for dc\(datacenterId) leaves the context with the engine")
                context.updateAuthInfoForDatacenter(withId: datacenterId, authInfo: nil, selector: .ephemeralMain)
            }
        }
    }
}

public struct RustNetworkEngineFactory: NetworkEngineFactory {
    public init() {}

    public func makeEngine(context: MTContext) -> NetworkEngine {
        guard let runtime = RustEngineRuntime.shared else {
            preconditionFailure("MTProto runtime failed to initialize")
        }
        return RustNetworkEngine(runtime: runtime, context: context)
    }
}

func MTDatacenterAuthDefaultPublicKeys(_ production: Bool) -> [String] {
    [production ? "-----BEGIN RSA PUBLIC KEY-----\nMIIBCgKCAQEA6LszBcC1LGzyr992NzE0ieY+BSaOW622Aa9Bd4ZHLl+TuFQ4lo4g\n5nKaMBwK/BIb9xUfg0Q29/2mgIR6Zr9krM7HjuIcCzFvDtr+L0GQjae9H0pRB2OO\n62cECs5HKhT5DZ98K33vmWiLowc621dQuwKWSQKjWf50XYFw42h21P2KXUGyp2y/\n+aEyZ+uVgLLQbRA1dEjSDZ2iGRy12Mk5gpYc397aYp438fsJoHIgJ2lgMv5h7WY9\nt6N/byY9Nw9p21Og3AoXSL2q/2IJ1WRUhebgAdGVMlV1fkuOQoEzR7EdpqtQD9Cs\n5+bfo3Nhmcyvk5ftB0WkJ9z6bNZ7yxrP8wIDAQAB\n-----END RSA PUBLIC KEY-----" : "-----BEGIN RSA PUBLIC KEY-----\nMIIBCgKCAQEAyMEdY1aR+sCR3ZSJrtztKTKqigvO/vBfqACJLZtS7QMgCGXJ6XIR\nyy7mx66W0/sOFa7/1mAZtEoIokDP3ShoqF4fVNb6XeqgQfaUHd8wJpDWHcR2OFwv\nplUUI1PLTktZ9uW2WE23b+ixNwJjJGwBDJPQEQFBE+vfmH0JP503wr5INS1poWg/\nj25sIWeYPHYeOrFp/eXaqhISP6G+q2IeTaWTXpwZj4LzXq5YOpk4bYEQ6mvRq7D1\naHWfYmlEGepfaYR8Q0YqvvhYtMte3ITnuSJs171+GDqpdKcSwHnd6FudwGO4pcCO\nj4WcDuXc2CTHgH8gFTNhp/Y8/SpDOhvn9QIDAQAB\n-----END RSA PUBLIC KEY-----"]
}
