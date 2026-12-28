#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import SwiftSignalKit
@testable import TelegramCore

private final class LinkedContextEvents {
    private let lock = NSLock()
    private var values: [Any] = []

    func add(_ value: [Any]) {
        lock.lock()
        values.append(value)
        lock.unlock()
    }

    func wait(for expected: Int) {
        let deadline = Date(timeIntervalSinceNow: 20.0)
        while count < expected && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
    }

    private var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return values.count
    }

    func take() -> [Any] {
        lock.lock()
        defer { lock.unlock() }
        let result = values
        values = []
        return result
    }
}

private func linkedContextAddress(_ value: Any) -> MTDatacenterAddress {
    let spec = value as! [Any]
    return MTDatacenterAddress(ip: spec[0] as! String, port: UInt16(spec[1] as! Int), preferForMedia: spec[2] as! Bool, restrictToTcp: false, cdn: false, preferForProxy: spec[3] as! Bool, secret: nil)
}

private func linkedContextAddressSet(_ value: Any) -> MTDatacenterAddressSet {
    return MTDatacenterAddressSet(addressList: (value as! [Any]).map(linkedContextAddress))
}

private func linkedContextDescribe(_ address: MTDatacenterAddress) -> [Any] {
    return [address.ip ?? "", Int(address.port), address.preferForMedia, address.preferForProxy]
}

private func linkedContextDescribe(_ set: MTDatacenterAddressSet) -> [Any] {
    return set.addressList.compactMap { $0 as? MTDatacenterAddress }.map(linkedContextDescribe)
}

private func linkedContextStored(_ object: Any) -> Any {
    if let number = object as? NSNumber {
        return number
    }
    if let sets = object as? [Int: MTDatacenterAddressSet] {
        return sets.keys.sorted().map { [$0, linkedContextDescribe(sets[$0]!)] as [Any] }
    }
    if let infos = object as? [Int64: MTDatacenterAuthInfo] {
        return infos.keys.sorted().map { [$0, infos[$0]!.authKeyId] as [Any] }
    }
    if let publicKeys = object as? [Int: [[AnyHashable: Any]]] {
        return publicKeys.keys.sorted().map { [$0, publicKeys[$0]!.compactMap { $0["key"] as? String }] as [Any] }
    }
    if let tokens = object as? [Int: Any] {
        return tokens.keys.sorted().map { [$0, tokens[$0] as? String ?? ""] as [Any] }
    }
    return "?"
}

private final class LinkedContextKeychain: NSObject, MTKeychain {
    var values: [String: Any] = [:]
    let events: LinkedContextEvents

    init(events: LinkedContextEvents) {
        self.events = events
    }

    func setObject(_ object: Any!, forKey aKey: String!, group: String!) {
        values[group + ":" + aKey] = object
        events.add(["set", group!, aKey!, linkedContextStored(object!)])
    }

    func dictionary(forKey aKey: String!, group: String!) -> [AnyHashable: Any]? {
        return (values[group + ":" + aKey] as? NSDictionary) as? [AnyHashable: Any]
    }

    func number(forKey aKey: String!, group: String!) -> NSNumber? {
        return values[group + ":" + aKey] as? NSNumber
    }

    func removeObject(forKey aKey: String!, group: String!) {
        values.removeValue(forKey: group + ":" + aKey)
    }
}

private final class LinkedContextObserver: NSObject, MTContextChangeListener {
    let events: LinkedContextEvents

    init(events: LinkedContextEvents) {
        self.events = events
    }

    func contextDatacenterAuthInfoUpdated(_ context: MTContext, datacenterId: Int, authInfo: MTDatacenterAuthInfo?, selector: MTDatacenterAuthInfoSelector) {
        events.add(["auth", datacenterId, authInfo.map { $0.authKeyId as Any } ?? NSNull(), selector.rawValue])
    }

    func contextDatacenterAuthTokenUpdated(_ context: MTContext, datacenterId: Int, authToken: Any?) {
        events.add(["token", datacenterId, (authToken as? String).map { $0 as Any } ?? NSNull()])
    }

    func contextDatacenterAuthInfoRequestFailed(_ context: MTContext, datacenterId: Int, selector: MTDatacenterAuthInfoSelector) {
        events.add(["authFailed", datacenterId, selector.rawValue])
    }

    func contextDatacenterAuthTokenTransferFailed(_ context: MTContext, datacenterId: Int) {
        events.add(["transferFailed", datacenterId])
    }

    func contextDatacenterTransportSchemesUpdated(_ context: MTContext, datacenterId: Int, shouldReset: Bool) {
        events.add(["schemes", datacenterId, shouldReset])
    }

    func contextApiEnvironmentUpdated(_ context: MTContext, apiEnvironment: MTApiEnvironment) {
        events.add(["environment", apiEnvironment.langPackCode ?? ""])
    }

    func contextLoggedOut(_ context: MTContext) {
        events.add(["loggedOut"])
    }

    func contextDatacenterPermanentKeyUnknown(_ context: MTContext, datacenterId: Int, authKeyId: Int64) {
        events.add(["permanentKeyUnknown", datacenterId, authKeyId])
    }
}

private final class LinkedContextAuthAction: MTDatacenterAuthAction {
    let index: Int
    let events: LinkedContextEvents

    init(index: Int, events: LinkedContextEvents, completion: @escaping (MTDatacenterAuthAction, Bool) -> Void) {
        self.index = index
        self.events = events
        super.init(completion: completion)
    }

    override func execute(_ context: MTContext!, datacenterId: Int) {
        attach(to: context, datacenterId: datacenterId)
        events.add(["execute", index, datacenterId, replacesExistingKey, probedPermanentKey.map { $0.authKeyId as Any } ?? NSNull()])
    }

    override func cancel() {
        events.add(["cancel", index])
        super.cancel()
    }
}

private final class LinkedContextTransferAction: MTDatacenterTransferAuthAction {
    let index: Int
    let events: LinkedContextEvents

    init(index: Int, events: LinkedContextEvents) {
        self.index = index
        self.events = events
        super.init()
    }

    override func execute(_ context: MTContext!, masterDatacenterId: Int, destinationDatacenterId: Int, authToken: Any!) {
        events.add(["transfer", index, masterDatacenterId, destinationDatacenterId, authToken as? String ?? ""])
    }

    override func cancel() {
        events.add(["transferCancel", index])
        super.cancel()
    }
}

func observeLinkedNetContext(_ input: [String: Any]) throws -> Any {
    let events = LinkedContextEvents()
    var context: MTContext? = MTContext(serialization: Serialization(), encryptionProvider: SessionContractEncryptionProvider(), apiEnvironment: MTApiEnvironment(deviceModelName: nil), isTestingEnvironment: true, useTempAuthKeys: true)
    let observer = LinkedContextObserver(events: events)
    let keychain = LinkedContextKeychain(events: events)
    var actions: [LinkedContextAuthAction] = []
    var baseActions = 0
    var transfers: [LinkedContextTransferAction] = []
    var schemes: [MTTransportScheme] = []
    var keySubscribers: [Int: Subscriber<NSArray, NoError>] = [:]

    func drain() {
        for _ in 0 ..< 4 {
            MTContext.contextQueue().nativeQueue().sync {}
        }
    }
    func value(_ result: Any) {
        events.add(["=", result])
    }
    func selector(_ raw: Any) -> MTDatacenterAuthInfoSelector {
        return MTDatacenterAuthInfoSelector(rawValue: Int64(raw as! Int))!
    }

    var trace: [Any] = []
    for a in input["actions"] as! [[Any]] {
        try autoreleasepool {
            let name = a[0] as! String
            switch name {
            case "observe":
                context!.add(observer)
            case "unobserve":
                context!.remove(observer)
            case "keychain":
                let spec = a[1] as! [String: Any]
                if let difference = spec["difference"] as? Double {
                    keychain.values["temp:globalTimeDifference"] = NSNumber(value: difference)
                }
                if let rows = spec["addresses"] as? [[Any]] {
                    var sets: [Int: MTDatacenterAddressSet] = [:]
                    for row in rows {
                        sets[row[0] as! Int] = linkedContextAddressSet(row[1])
                    }
                    keychain.values["persistent:datacenterAddressSetById"] = sets as NSDictionary
                }
                if let rows = spec["tokens"] as? [[Any]] {
                    var tokens: [Int: Any] = [:]
                    for row in rows {
                        tokens[row[0] as! Int] = row[1]
                    }
                    keychain.values["persistent:authTokenById"] = tokens as NSDictionary
                }
                if let rows = spec["publicKeys"] as? [[Any]] {
                    var publicKeys: [Int: [[AnyHashable: Any]]] = [:]
                    for row in rows {
                        publicKeys[row[0] as! Int] = (row[1] as! [String]).map { ["key": $0] }
                    }
                    keychain.values["ephemeral:datacenterPublicKeysById"] = publicKeys as NSDictionary
                }
                if let rows = spec["auth"] as? [[Any]] {
                    var infos: [Int64: MTDatacenterAuthInfo] = [:]
                    for row in rows {
                        let key = (Int64(row[0] as! Int) << 32) | Int64(row[1] as! Int)
                        infos[key] = MTDatacenterAuthInfo(authKey: Data([1]), authKeyId: Int64(row[2] as! Int), validUntilTimestamp: Int32(row[3] as! Int), saltSet: [], authKeyAttributes: nil)
                    }
                    keychain.values["persistent:datacenterAuthInfoById"] = infos as NSDictionary
                }
                context!.keychain = keychain
                value(context!.keychain === keychain)
            case "noKeychain":
                context!.keychain = nil
                value(context!.keychain == nil)
            case "seed":
                context!.setSeedAddressSetForDatacenterWithId(a[1] as! Int, seedAddressSet: linkedContextAddressSet(a[2]))
            case "add":
                context!.addAddressForDatacenter(withId: a[1] as! Int, address: linkedContextAddress(a[2]))
            case "update":
                context!.updateAddressSetForDatacenter(withId: a[1] as! Int, addressSet: linkedContextAddressSet(a[2]), forceUpdateSchemes: a[3] as! Bool)
            case "addresses":
                value(linkedContextDescribe(context!.addressSetForDatacenter(withId: a[1] as! Int)))
            case "known":
                value(context!.knownDatacenterIds())
            case "environment":
                if let spec = a[1] as? [String: Any] {
                    context!.updateApiEnvironment { environment in
                        let updated = environment!.withUpdatedLangPackCode((spec["code"] as! String))
                        if let row = spec["override"] as? [Any] {
                            updated.datacenterAddressOverrides = [row[0] as! Int: linkedContextAddress(row[1])]
                        }
                        return updated
                    }
                } else {
                    context!.updateApiEnvironment { _ in nil }
                }
                drain()
                value(context!.apiEnvironment.langPackCode ?? "")
            case "schemes":
                schemes = context!.transportSchemesForDatacenter(withId: a[1] as! Int, media: a[2] as! Bool, enforceMedia: a[3] as! Bool, isProxy: a[4] as! Bool)
                value(schemes.map { linkedContextDescribe($0.address) })
            case "choose":
                let chosen = context!.chooseTransportSchemeForConnection(toDatacenterId: a[1] as! Int, schemes: schemes)
                value(chosen.map { linkedContextDescribe($0.address) as Any } ?? NSNull())
            case "success":
                context!.reportTransportSchemeSuccess(forDatacenterId: a[1] as! Int, transportScheme: schemes[a[2] as! Int])
            case "failure":
                context!.reportTransportSchemeFailure(forDatacenterId: a[1] as! Int, transportScheme: schemes[a[2] as! Int])
            case "equal":
                value(schemes[a[1] as! Int].isEqual(to: schemes[a[2] as! Int]))
            case "difference":
                if let text = a[1] as? String {
                    context!.setGlobalTimeDifference(text == "nan" ? Double.nan : Double.infinity)
                } else {
                    context!.setGlobalTimeDifference(a[1] as! Double)
                }
            case "time":
                let difference = context!.globalTimeDifference()
                value([difference, abs(context!.globalTime() - Date().timeIntervalSince1970 - difference) < 5.0] as [Any])
            case "auth":
                let info = (a[2] as? Int).flatMap { MTDatacenterAuthInfo(authKey: Data([1, 2, 3]), authKeyId: Int64($0), validUntilTimestamp: 0, saltSet: [], authKeyAttributes: nil) }
                context!.updateAuthInfoForDatacenter(withId: a[1] as! Int, authInfo: info, selector: selector(a[3]))
            case "authInfo":
                let info = context!.authInfoForDatacenter(withId: a[1] as! Int, selector: selector(a[2]))
                value(info.map { info -> Any in
                    let salts = info.saltSet.compactMap { $0 as? MTDatacenterSaltInfo }.map { [$0.salt, $0.firstValidMessageId, $0.lastValidMessageId - $0.firstValidMessageId] }
                    return [info.authKeyId, Array(info.authKey).map { Int($0) }, Int(info.validUntilTimestamp), salts] as [Any]
                } ?? NSNull())
            case "publicKeys":
                context!.updatePublicKeysForDatacenter(withId: a[1] as! Int, publicKeys: (a[2] as! [String]).map { ["key": $0] })
            case "cdnKeys":
                value(context!.cdnKeys(a[1] as! Int))
            case "token":
                context!.updateAuthTokenForDatacenter(withId: a[1] as! Int, authToken: a[2] as? String)
            case "getToken":
                value((context!.authTokenForDatacenter(withId: a[1] as! Int) as? String).map { $0 as Any } ?? NSNull())
            case "removeToken":
                context!.removeTokenForDatacenter(withId: a[1] as! Int)
            case "removeAllTokens":
                context!.removeAllAuthTokens()
            case "authFactory":
                context!.authActionFactory = { selector, isCdn, skipBind, completion in
                    let action = LinkedContextAuthAction(index: actions.count, events: events, completion: completion)
                    actions.append(action)
                    events.add(["make", action.index, selector.rawValue, isCdn, skipBind])
                    return action
                }
            case "baseAuthFactory":
                context!.authActionFactory = { _, _, _, completion in
                    baseActions += 1
                    events.add(["makeBase", baseActions])
                    return MTDatacenterAuthAction(completion: completion)
                }
            case "required":
                context!.authInfoForDatacenter(withIdRequired: a[1] as! Int, isCdn: a[2] as! Bool, selector: selector(a[3]), allowUnboundEphemeralKeys: false)
            case "finish":
                let action = actions[a[1] as! Int]
                if a.count > 3 {
                    let error = a[3] as! [Any]
                    action.bindError = MTRpcError(errorCode: Int32(error[0] as! Int), errorDescription: error[1] as! String)
                }
                if a[2] as! Bool {
                    action.complete()
                } else {
                    action.fail()
                }
            case "finishKey":
                let key = MTDatacenterAuthKey(authKey: Data([9, 8]), authKeyId: Int64(a[2] as! Int), validUntilTimestamp: Int32(a[3] as! Int), notBound: false)!
                actions[a[1] as! Int].complete(with: key, timestamp: Int64(a[4] as! Int), serverSalt: Int64(a[5] as! Int))
            case "keyRequests":
                context!.requestPublicKeys = { id in
                    return Signal { subscriber in
                        events.add(["requestKeys", id])
                        keySubscribers[id] = subscriber
                        return ActionDisposable {
                            events.add(["requestKeysDisposed", id])
                        }
                    }
                }
            case "keys":
                let subscriber = keySubscribers[a[1] as! Int]!
                let list = NSMutableArray()
                for key in a[2] as! [String] {
                    list.add(["key": key])
                }
                MTContext.contextQueue().nativeQueue().sync {
                    subscriber.putNext(list)
                    subscriber.putCompletion()
                }
            case "transferFactory":
                context!.transferAuthActionFactory = {
                    let action = LinkedContextTransferAction(index: transfers.count, events: events)
                    transfers.append(action)
                    return action
                }
            case "baseTransferFactory":
                context!.transferAuthActionFactory = {
                    events.add(["makeBaseTransfer"])
                    return MTDatacenterTransferAuthAction()
                }
            case "tokenRequired":
                context!.authTokenForDatacenter(withIdRequired: a[1] as! Int, authToken: a[2] as? String, masterDatacenterId: a[3] as! Int)
            case "transferDone":
                if a[2] as! Bool {
                    transfers[a[1] as! Int].complete()
                } else {
                    transfers[a[1] as! Int].fail()
                }
            case "checkTimeout":
                context!.loggedOutCheckTimeout = a[1] as! Double
            case "check":
                context!.checkIfLoggedOut(a[1] as! Int)
            case "discoverer":
                context!.discover = {
                    events.add(["discover"])
                    return ActionDisposable {
                        events.add(["discoverDisposed"])
                    }
                }
            case "discover":
                context!.beginExplicitBackupAddressDiscovery()
            case "sleep":
                Thread.sleep(forTimeInterval: a[1] as! Double)
            case "await":
                events.wait(for: a[1] as! Int)
            case "release":
                context = nil
            default:
                throw CocoaError(.featureUnsupported)
            }
            drain()
            trace.append(events.take())
        }
    }
    return trace
}
#endif
