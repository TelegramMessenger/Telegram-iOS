import EncryptionProvider
import Foundation
import NetworkPrimitives
import SwiftSignalKit

@objc public protocol MTContextChangeListener: AnyObject {
    @objc optional func contextDatacenterAuthInfoUpdated(_ context: MTContext, datacenterId: Int, authInfo: MTDatacenterAuthInfo?, selector: MTDatacenterAuthInfoSelector)
    @objc optional func contextDatacenterAuthTokenUpdated(_ context: MTContext, datacenterId: Int, authToken: Any?)
    @objc optional func contextDatacenterAuthInfoRequestFailed(_ context: MTContext, datacenterId: Int, selector: MTDatacenterAuthInfoSelector)
    @objc optional func contextDatacenterAuthTokenTransferFailed(_ context: MTContext, datacenterId: Int)
    @objc optional func contextDatacenterTransportSchemesUpdated(_ context: MTContext, datacenterId: Int, shouldReset: Bool)
    @objc optional func contextApiEnvironmentUpdated(_ context: MTContext, apiEnvironment: MTApiEnvironment)
    @objc optional func contextLoggedOut(_ context: MTContext)
    @objc optional func contextDatacenterPermanentKeyUnknown(_ context: MTContext, datacenterId: Int, authKeyId: Int64)
}

public final class MTTransportScheme {
    public let address: MTDatacenterAddress

    init(_ address: MTDatacenterAddress) {
        self.address = address
    }

    public func isEqual(to other: MTTransportScheme) -> Bool {
        return address == other.address
    }
}

public final class MTContext: NSObject, MTDatacenterTransferAuthActionDelegate {
    private static let queue = MTQueue(name: "org.telegram.MTProtoRust.context")!
    public static func contextQueue() -> MTQueue { queue }

    private func sync<T>(_ f: () -> T) -> T {
        if Self.queue.isCurrentQueue() { return f() }
        return Self.queue.nativeQueue().sync(execute: f)
    }

    public func performBatchUpdates(_ f: @escaping () -> Void) {
        Self.queue.dispatch(onQueue: f)
    }

    public let serialization: MTSerialization
    public let encryptionProvider: EncryptionProvider
    public let isTestingEnvironment: Bool
    public let useTempAuthKeys: Bool
    public var tempKeyExpiration: Int32 = 86400
    private var environment: MTApiEnvironment
    public var apiEnvironment: MTApiEnvironment { sync { environment } }
    private let observers = NSHashTable<AnyObject>.weakObjects()
    private var listeners: [MTContextChangeListener] { observers.allObjects.compactMap { $0 as? MTContextChangeListener } }
    private var store: MTKeychain?
    private var keys: [Int64: MTDatacenterAuthInfo] = [:]
    private var tokens: [Int: Any] = [:]
    private var seeds: [Int: MTDatacenterAddressSet] = [:]
    private var addresses: [Int: MTDatacenterAddressSet] = [:]
    private var successful: [Int: MTDatacenterAddress] = [:]
    private var difference: Double = 0
    private var publicKeys: [Int: [[AnyHashable: Any]]] = [:]
    private var fetching: [Int: MetaDisposable] = [:]
    var requestPublicKeys: ((Int) -> Signal<NSArray, NoError>)?
    var discover: (() -> Disposable)?
    private let discovery = MetaDisposable()
    private var lastDiscovery = -Double.infinity
    public var probeProxy: ((Int, MTSocksProxySettings) -> Signal<ProxyServerStatus, NoError>)?
    public var verify: ((String) -> Signal<String?, NoError>)?
    public var recaptcha: ((String, String) -> Signal<String?, NoError>)?
    public var authActionFactory: ((MTDatacenterAuthInfoSelector, Bool, Bool, @escaping (MTDatacenterAuthAction, Bool) -> Void) -> MTDatacenterAuthAction)?
    public var transferAuthActionFactory: (() -> MTDatacenterTransferAuthAction)?
    private var makers: [Int: MTDatacenterAuthAction] = [:]
    private var transfers: [Int: MTDatacenterTransferAuthAction] = [:]
    private var probes: [Int: MTDatacenterAuthAction] = [:]
    private var lastProbe: [Int: Double] = [:]
    private var retries: [Int: Double] = [:]
    private var blocked = Set<Int>()
    @objc public var loggedOutCheckTimeout: Double = 120

    public init(serialization: MTSerialization, encryptionProvider: EncryptionProvider, apiEnvironment: MTApiEnvironment, isTestingEnvironment: Bool, useTempAuthKeys: Bool) {
        self.serialization = serialization
        self.encryptionProvider = encryptionProvider
        self.environment = apiEnvironment
        self.isTestingEnvironment = isTestingEnvironment
        self.useTempAuthKeys = useTempAuthKeys
    }

    deinit {
        discovery.dispose()
        for request in fetching.values { request.dispose() }
        for action in makers.values { action.cancel() }
        for action in probes.values { action.cancel() }
        for action in transfers.values { action.cancel() }
    }

    public var keychain: MTKeychain! {
        get { sync { store } }
        set {
            sync {
                store = newValue
                guard let store else { return }
                difference = store.number(forKey: "globalTimeDifference", group: "temp")?.doubleValue ?? 0
                addresses = store.dictionary(forKey: "datacenterAddressSetById", group: "persistent") as? [Int: MTDatacenterAddressSet] ?? [:]
                tokens = store.dictionary(forKey: "authTokenById", group: "persistent") as? [Int: Any] ?? [:]
                publicKeys = store.dictionary(forKey: "datacenterPublicKeysById", group: "ephemeral") as? [Int: [[AnyHashable: Any]]] ?? [:]
                let saved = store.dictionary(forKey: "datacenterAuthInfoById", group: "persistent") as? [Int64: MTDatacenterAuthInfo] ?? [:]
                let now = Date().timeIntervalSince1970
                keys = saved.filter { $0.key >> 32 == 0 || Double($0.value.validUntilTimestamp) >= now }
            }
        }
    }

    public func add(_ observer: MTContextChangeListener) { sync { observers.add(observer) } }
    public func remove(_ observer: MTContextChangeListener) { sync { observers.remove(observer) } }
    public func globalTime() -> Double { Date().timeIntervalSince1970 + globalTimeDifference() }
    public func globalTimeDifference() -> Double { sync { difference } }
    public func setGlobalTimeDifference(_ value: Double) {
        guard value.isFinite else { return }
        sync {
            difference = value
            store?.setObject(value, forKey: "globalTimeDifference", group: "temp")
        }
    }

    public func updateApiEnvironment(_ update: @escaping (MTApiEnvironment?) -> MTApiEnvironment?) {
        performBatchUpdates { [self] in
            guard let updated = update(self.environment) else { return }
            self.environment = updated
            for listener in self.listeners { listener.contextApiEnvironmentUpdated?(self, apiEnvironment: updated) }
        }
    }

    public func setSeedAddressSetForDatacenterWithId(_ id: Int, seedAddressSet: MTDatacenterAddressSet) {
        sync { seeds[id] = seedAddressSet }
    }

    public func knownDatacenterIds() -> [Int] { sync { Set(seeds.keys).union(addresses.keys).sorted() } }

    public func addressSetForDatacenter(withId id: Int) -> MTDatacenterAddressSet {
        sync {
            if let address = environment.datacenterAddressOverrides?[id] as? MTDatacenterAddress {
                return MTDatacenterAddressSet(addressList: [address])
            }
            return addresses[id] ?? seeds[id] ?? MTDatacenterAddressSet(addressList: [])
        }
    }

    public func updateAddressSetForDatacenter(withId id: Int, addressSet: MTDatacenterAddressSet, forceUpdateSchemes: Bool) {
        sync {
            guard !addressSet.addressList.isEmpty, forceUpdateSchemes || addresses[id] != addressSet else { return }
            addresses[id] = addressSet
            store?.setObject(addresses, forKey: "datacenterAddressSetById", group: "persistent")
            for listener in listeners { listener.contextDatacenterTransportSchemesUpdated?(self, datacenterId: id, shouldReset: forceUpdateSchemes) }
        }
    }

    public func addAddressForDatacenter(withId id: Int, address: MTDatacenterAddress) {
        sync {
            var list = addressSetForDatacenter(withId: id).addressList.compactMap { $0 as? MTDatacenterAddress }
            guard !list.contains(address) else { return }
            list.insert(address, at: 0)
            updateAddressSetForDatacenter(withId: id, addressSet: MTDatacenterAddressSet(addressList: list), forceUpdateSchemes: false)
        }
    }

    public func transportSchemesForDatacenter(withId id: Int, media: Bool, enforceMedia: Bool, isProxy: Bool) -> [MTTransportScheme] {
        let all = addressSetForDatacenter(withId: id).addressList.compactMap { $0 as? MTDatacenterAddress }
        let preferred = all.filter { $0.preferForMedia == media }
        let candidates = media && !enforceMedia && preferred.isEmpty ? all : preferred
        return candidates.sorted { isProxy && $0.preferForProxy && !$1.preferForProxy }.map(MTTransportScheme.init)
    }

    public func chooseTransportSchemeForConnection(toDatacenterId id: Int, schemes: [MTTransportScheme]) -> MTTransportScheme? {
        sync { schemes.first { $0.address == successful[id] } ?? schemes.first }
    }

    public func reportTransportSchemeSuccess(forDatacenterId id: Int, transportScheme: MTTransportScheme) {
        sync { successful[id] = transportScheme.address }
    }

    public func reportTransportSchemeFailure(forDatacenterId id: Int, transportScheme: MTTransportScheme) {
        sync { if successful[id] == transportScheme.address { successful[id] = nil } }
    }

    public func beginExplicitBackupAddressDiscovery() {
        performBatchUpdates { [self] in
            let now = ProcessInfo.processInfo.systemUptime
            guard now - self.lastDiscovery > 60, let discover = self.discover else { return }
            self.lastDiscovery = now
            self.discovery.set(discover())
        }
    }

    private func index(_ id: Int, _ selector: MTDatacenterAuthInfoSelector) -> Int64 {
        (selector.rawValue << 32) | Int64(id)
    }

    public func authInfoForDatacenter(withId id: Int, selector: MTDatacenterAuthInfoSelector) -> MTDatacenterAuthInfo? {
        sync { keys[index(id, selector)] }
    }

    public func updateAuthInfoForDatacenter(withId id: Int, authInfo: MTDatacenterAuthInfo?, selector: MTDatacenterAuthInfoSelector) {
        sync {
            let key = index(id, selector)
            guard id != 0, authInfo != nil || keys[key] != nil else { return }
            keys[key] = authInfo
            store?.setObject(keys, forKey: "datacenterAuthInfoById", group: "persistent")
            for listener in listeners { listener.contextDatacenterAuthInfoUpdated?(self, datacenterId: id, authInfo: authInfo, selector: selector) }
        }
    }

    private func retry(_ key: Int, notify: @escaping (MTContext, MTContextChangeListener) -> Void) {
        let delay = retries[key] ?? 1
        retries[key] = min(delay * 2, 60)
        blocked.insert(key)
        Self.queue.nativeQueue().asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.blocked.remove(key)
            for listener in self.listeners { notify(self, listener) }
        }
    }

    public func updatePublicKeysForDatacenter(withId id: Int, publicKeys: [[AnyHashable: Any]]) {
        sync {
            self.publicKeys[id] = publicKeys
            store?.setObject(self.publicKeys, forKey: "datacenterPublicKeysById", group: "ephemeral")
        }
    }

    public func cdnKeys(_ id: Int) -> [String] {
        sync { publicKeys[id]?.compactMap { $0["key"] as? String } ?? [] }
    }

    public func authInfoForDatacenter(withIdRequired id: Int, isCdn: Bool, selector: MTDatacenterAuthInfoSelector, allowUnboundEphemeralKeys: Bool) {
        performBatchUpdates { [self] in
            guard id > 0, selector == .persistent, self.makers[id] == nil, !self.blocked.contains(id), let factory = self.authActionFactory else { return }
            if let current = self.keys[self.index(id, selector)] {
                for listener in self.listeners { listener.contextDatacenterAuthInfoUpdated?(self, datacenterId: id, authInfo: current, selector: selector) }
                return
            }
            if isCdn && self.cdnKeys(id).isEmpty {
                guard self.fetching[id] == nil, let request = self.requestPublicKeys else { return }
                let disposable = MetaDisposable()
                self.fetching[id] = disposable
                disposable.set((request(id) |> take(1)).start(next: { [weak self] result in
                    self?.performBatchUpdates { [weak self] in
                        guard let self else { return }
                        self.fetching.removeValue(forKey: id)?.dispose()
                        if let list = result as? [[AnyHashable: Any]], !list.isEmpty {
                            self.updatePublicKeysForDatacenter(withId: id, publicKeys: list)
                            self.authInfoForDatacenter(withIdRequired: id, isCdn: true, selector: selector, allowUnboundEphemeralKeys: false)
                        } else {
                            self.keyFailed(id)
                        }
                    }
                }))
                return
            }
            let action = factory(selector, isCdn, false) { [weak self] action, success in
                self?.performBatchUpdates { [weak self] in
                    guard let self, self.makers[id] === action else { return }
                    self.makers[id] = nil
                    if success { self.retries[id] = nil } else { self.keyFailed(id) }
                }
            }
            self.makers[id] = action
            action.execute(self, datacenterId: id)
        }
    }

    private func keyFailed(_ id: Int) {
        retry(id) { $1.contextDatacenterAuthInfoRequestFailed?($0, datacenterId: id, selector: .persistent) }
    }

    public func authTokenForDatacenter(withId id: Int) -> Any? { sync { tokens[id] } }
    public func updateAuthTokenForDatacenter(withId id: Int, authToken: Any?) {
        sync {
            tokens[id] = authToken
            store?.setObject(tokens, forKey: "authTokenById", group: "persistent")
            for listener in listeners { listener.contextDatacenterAuthTokenUpdated?(self, datacenterId: id, authToken: authToken) }
        }
    }

    public func removeAllAuthTokens() {
        sync { for id in Array(tokens.keys) { removeTokenForDatacenter(withId: id) } }
    }

    public func removeTokenForDatacenter(withId id: Int) {
        sync {
            transfers.removeValue(forKey: id)?.cancel()
            updateAuthTokenForDatacenter(withId: id, authToken: nil)
        }
    }

    public func authTokenForDatacenter(withIdRequired id: Int, authToken: Any?, masterDatacenterId: Int) {
        performBatchUpdates { [self] in
            guard let authToken, id > 0, masterDatacenterId > 0, self.transfers[id] == nil, !self.blocked.contains(-id), let action = self.transferAuthActionFactory?() else { return }
            self.transfers[id] = action
            action.delegate = self
            action.execute(self, masterDatacenterId: masterDatacenterId, destinationDatacenterId: id, authToken: authToken)
        }
    }

    public func datacenterTransferAuthActionCompleted(_ action: MTDatacenterTransferAuthAction!) {
        performBatchUpdates { [self] in
            guard let id = self.transfers.first(where: { $0.value === action })?.key else { return }
            self.transfers[id] = nil
            self.retries[-id] = nil
        }
    }

    public func datacenterTransferAuthActionFailed(_ action: MTDatacenterTransferAuthAction!) {
        performBatchUpdates { [self] in
            guard let id = self.transfers.first(where: { $0.value === action })?.key else { return }
            self.transfers[id] = nil
            self.retry(-id) { $1.contextDatacenterAuthTokenTransferFailed?($0, datacenterId: id) }
        }
    }

    public func checkIfLoggedOut(_ id: Int) {
        performBatchUpdates { [self] in
            let now = ProcessInfo.processInfo.systemUptime
            guard let info = self.authInfoForDatacenter(withId: id, selector: .persistent), let bytes = info.authKey,
                  let factory = self.authActionFactory, now - (self.lastProbe[id] ?? -Double.infinity) > 60 else { return }
            self.lastProbe[id] = now
            self.probes[id]?.cancel()
            let action = factory(.ephemeralMain, false, false) { [weak self] action, success in
                self?.performBatchUpdates { [weak self] in
                    guard let self, self.probes[id] === action else { return }
                    self.probes[id] = nil
                    guard !success, let error = action.bindError, error.errorCode == 400, error.errorDescription == "ENCRYPTED_MESSAGE_INVALID",
                          self.authInfoForDatacenter(withId: id, selector: .persistent)?.authKeyId == info.authKeyId else { return }
                    for listener in self.listeners {
                        listener.contextDatacenterPermanentKeyUnknown?(self, datacenterId: id, authKeyId: info.authKeyId)
                        listener.contextLoggedOut?(self)
                    }
                }
            }
            action.replacesExistingKey = true
            action.probedPermanentKey = MTDatacenterAuthKey(authKey: bytes, authKeyId: info.authKeyId, validUntilTimestamp: info.validUntilTimestamp, notBound: false)
            self.probes[id] = action
            action.execute(self, datacenterId: id)
            Self.queue.nativeQueue().asyncAfter(deadline: .now() + self.loggedOutCheckTimeout) { [weak self, weak action] in
                guard let self, let action, self.probes[id] === action else { return }
                self.probes[id] = nil
                action.cancel()
            }
        }
    }
}

open class MTDatacenterAuthAction: NSObject {
    public var replacesExistingKey = false
    public var probedPermanentKey: MTDatacenterAuthKey?
    public var bindError: MTRpcError?
    private weak var owner: MTContext?
    private var dc = 0
    private var callback: ((MTDatacenterAuthAction, Bool) -> Void)?

    public init(completion: @escaping (MTDatacenterAuthAction, Bool) -> Void) {
        callback = completion
    }

    public func attach(to context: MTContext, datacenterId: Int) {
        owner = context
        dc = datacenterId
    }

    open func execute(_ context: MTContext!, datacenterId: Int) { fail() }
    open func cancel() { MTContext.contextQueue().dispatch(onQueue: { self.callback = nil }) }
    public func complete() { finish(true) }
    public func fail() { finish(false) }

    private func finish(_ success: Bool) {
        MTContext.contextQueue().dispatch(onQueue: {
            let callback = self.callback
            self.callback = nil
            callback?(self, success)
        })
    }

    public func complete(with key: MTDatacenterAuthKey, timestamp: Int64, serverSalt: Int64) {
        owner?.performBatchUpdates { [self] in
            guard let owner, callback != nil, probedPermanentKey == nil else { return }
            if owner.authInfoForDatacenter(withId: dc, selector: .persistent) == nil {
                let salt = MTDatacenterSaltInfo(salt: serverSalt, firstValidMessageId: timestamp, lastValidMessageId: timestamp &+ (1740 << 32))!
                let info = MTDatacenterAuthInfo(authKey: key.authKey, authKeyId: key.authKeyId, validUntilTimestamp: key.validUntilTimestamp, saltSet: [salt], authKeyAttributes: nil)
                owner.updateAuthInfoForDatacenter(withId: dc, authInfo: info, selector: .persistent)
            }
            complete()
        }
    }
}

public protocol MTDatacenterTransferAuthActionDelegate: AnyObject {
    func datacenterTransferAuthActionCompleted(_ action: MTDatacenterTransferAuthAction!)
    func datacenterTransferAuthActionFailed(_ action: MTDatacenterTransferAuthAction!)
}

open class MTDatacenterTransferAuthAction: NSObject {
    public weak var delegate: MTDatacenterTransferAuthActionDelegate?
    open func execute(_ context: MTContext!, masterDatacenterId: Int, destinationDatacenterId: Int, authToken: Any!) { fail() }
    open func cancel() { delegate = nil }
    public func complete() { delegate?.datacenterTransferAuthActionCompleted(self) }
    public func fail() { delegate?.datacenterTransferAuthActionFailed(self) }
}
